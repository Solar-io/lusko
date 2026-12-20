// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G. `config.json` -> `extras["capturePlus"]` (docs/lusko/WPG-SHOTTR.md §4.8).
//
// Same arrangement as Camera & Mic: no edit to `LuskoConfigDocument`, which
// keeps unknown top-level keys verbatim, and this codec does the same one level
// down, so a round trip never loses what a hand or an agent typed.
//
// Decoding never throws. A wrong type degrades to the default for that field
// and becomes a `LuskoConfigProblem` that `--config-validate` shows.
//
// THE CONFIG HOLDS NO SECRET. Slice G1 has none to hold; the schema has no
// field for one, and `testEncodedConfigHasNoSecretShapedKey` fails if a key
// matching /pass|secret|session|token|code/ is ever added.
//
// `shareGate` is the one piece of state that is not the user's choice: the
// values upstream's two share switches had before Capture+ forced them off,
// kept so uninstalling can put them back (§6 U6).

import Foundation

/// What upstream's screenshot and recorder share switches held before Capture+
/// switched them off.
struct LuskoShareGateMemory: Equatable, Sendable {
    var screenshot: Bool
    var recorder: Bool
}

/// G4 (docs/lusko/WPG-SHOTTR.md section 21): the two switches that let
/// AppleScript and Raycast drive Capture+. Both default to off.
struct LuskoAutomationConfig: Equatable, Sendable {
    /// Scripts may start captures, open images and list destinations/captures.
    var enabled = false
    /// Scripts may also SEND a capture to a destination. A second switch because
    /// sending moves pixels off this Mac (MEGA) or into a folder the caller names
    /// by id; capturing alone does neither.
    var allowSend = false
    /// Unknown keys of the `automation` object, kept verbatim.
    var extras: [String: LuskoJSONValue] = [:]
}

struct LuskoCapturePlusConfig: Equatable, Sendable {
    static let extrasKey = "capturePlus"

    var destinations: [LuskoDestination] = []
    /// Destinations of a kind this build does not know, kept verbatim.
    var unknownDestinations: [LuskoJSONValue] = []
    var defaultDestination: String?
    /// Default true: the owner decision (2026-10-11) is to hide the built-in
    /// cloud share while Capture+ is installed.
    var hideUpstreamShare = true
    var shareGate: LuskoShareGateMemory?
    /// G4: what scripts may do. Everything off until the owner turns it on.
    var automation = LuskoAutomationConfig()
    /// G5: the format Save, Send and scripted saves write, its JPEG quality,
    /// and whether OCR text has its line breaks joined.
    var output = LuskoOutputSettings()
    /// G6: whether window captures carry the system shadow. `system` leaves
    /// upstream's window capture as it is.
    var windowShadow = LuskoWindowShadow.default
    /// G7: whether Lusko scrolls for the person, which way, and the tallest picture.
    var scrolling = LuskoScrollSettings()
    /// Unknown keys of the `capturePlus` object itself.
    var extras: [String: LuskoJSONValue] = [:]
    /// Wrong-typed fields found while decoding. Surfaced by `problems(...)`.
    fileprivate var decodeProblems: [String] = []
    /// Numbers that were readable but outside their range and were clamped.
    fileprivate var rangeProblems: [String] = []

    /// The first destination with this id. A later duplicate is unreachable.
    func destination(id: String) -> LuskoDestination? {
        destinations.first { $0.id == id }
    }

    /// The destination Send uses when none is named: the configured default if
    /// it exists, otherwise the only destination, otherwise none.
    var effectiveDefault: LuskoDestination? {
        if let id = defaultDestination, let found = destination(id: id) { return found }
        return destinations.count == 1 ? destinations.first : nil
    }
}

// MARK: - Decode

extension LuskoCapturePlusConfig {
    init(document: LuskoConfigDocument) {
        self.init(json: document.extras[Self.extrasKey])
    }

    private static let knownKeys: Set<String> =
        ["destinations", "defaultDestination", "hideUpstreamShare", "shareGate", "automation",
         "format", "jpegQuality", "ocrJoinLines", "windowShadow",
         "autoScroll", "scrollReverse", "scrollHeightCap"]

    init(json: LuskoJSONValue?) {
        self.init()
        guard let object = json?.objectValue else { return }
        extras = object.filter { !Self.knownKeys.contains($0.key) }

        if let raw = object["destinations"] {
            if let entries = raw.arrayValue {
                for entry in entries {
                    switch Self.decodeDestination(entry) {
                    case .known(let destination): destinations.append(destination)
                    case .unknown: unknownDestinations.append(entry)
                    case .unreadable: decodeProblems.append("destinations")
                    }
                }
            } else {
                decodeProblems.append("destinations")
            }
        }
        if let raw = object["defaultDestination"] {
            if let text = raw.stringValue { defaultDestination = text.isEmpty ? nil : text }
            else if case .null = raw { defaultDestination = nil }
            else { decodeProblems.append("defaultDestination") }
        }
        if let raw = object["hideUpstreamShare"] {
            if let flag = raw.boolValue { hideUpstreamShare = flag }
            else { decodeProblems.append("hideUpstreamShare") }
        }
        if let raw = object["automation"] {
            if let node = raw.objectValue {
                var decoded = LuskoAutomationConfig()
                for (key, value) in node {
                    switch key {
                    case "enabled", "allowSend":
                        if let flag = value.boolValue {
                            if key == "enabled" { decoded.enabled = flag } else { decoded.allowSend = flag }
                        } else {
                            decodeProblems.append("automation.\(key)")
                        }
                    default: decoded.extras[key] = value
                    }
                }
                automation = decoded
            } else if case .null = raw {
                automation = LuskoAutomationConfig()
            } else {
                decodeProblems.append("automation")
            }
        }
        if let raw = object["format"] {
            if let text = raw.stringValue, let known = LuskoOutputFormat(rawValue: text) { output.format = known }
            else { decodeProblems.append("format") }
        }
        if let raw = object["jpegQuality"] {
            if let number = raw.doubleValue, number.isFinite {
                output.jpegQuality = LuskoOutputFormat.clampedQuality(number)
                if output.jpegQuality != number { rangeProblems.append("jpegQuality") }
            } else { decodeProblems.append("jpegQuality") }
        }
        if let raw = object["ocrJoinLines"] {
            if let flag = raw.boolValue { output.ocrJoinLines = flag }
            else { decodeProblems.append("ocrJoinLines") }
        }
        if let raw = object["windowShadow"] {
            if let text = raw.stringValue, let known = LuskoWindowShadow(rawValue: text) { windowShadow = known }
            else { decodeProblems.append("windowShadow") }
        }
        if let raw = object["autoScroll"] {
            if let flag = raw.boolValue { scrolling.automatic = flag }
            else { decodeProblems.append("autoScroll") }
        }
        if let raw = object["scrollReverse"] {
            if let flag = raw.boolValue { scrolling.reverse = flag }
            else { decodeProblems.append("scrollReverse") }
        }
        if let raw = object["scrollHeightCap"] {
            if let number = raw.doubleValue, number.isFinite, number == number.rounded(),
               abs(number) < 1e9 {
                let cap = LuskoScrollLimits.clampedHeightCap(Int(number))
                scrolling.heightCap = cap
                if cap != Int(number) { rangeProblems.append("scrollHeightCap") }
            } else { decodeProblems.append("scrollHeightCap") }
        }
        if let raw = object["shareGate"] {
            if let gate = raw.objectValue,
               let screenshot = gate["screenshot"]?.boolValue,
               let recorder = gate["recorder"]?.boolValue {
                shareGate = LuskoShareGateMemory(screenshot: screenshot, recorder: recorder)
            } else if case .null = raw {
                shareGate = nil
            } else {
                decodeProblems.append("shareGate")
            }
        }
    }

    private enum DecodedDestination {
        case known(LuskoDestination)
        case unknown
        case unreadable
    }

    private static func decodeDestination(_ json: LuskoJSONValue) -> DecodedDestination {
        guard let object = json.objectValue else { return .unreadable }
        guard let kindText = object["kind"]?.stringValue else { return .unreadable }
        guard let kind = LuskoDestinationKind(rawValue: kindText) else { return .unknown }
        switch kind {
        case .local:
            guard let id = object["id"]?.stringValue, !id.isEmpty,
                  let path = object["path"]?.stringValue else { return .unreadable }
            let bookmark = object["bookmark"]?.stringValue.flatMap { Data(base64Encoded: $0) }
            let label = object["label"]?.stringValue ?? URL(fileURLWithPath: path).lastPathComponent
            let known: Set<String> = ["id", "kind", "label", "path", "bookmark"]
            return .known(.local(LuskoLocalDestination(
                id: id, label: label, path: path, bookmark: bookmark,
                extras: object.filter { !known.contains($0.key) })))
        case .mega:
            guard let id = object["id"]?.stringValue, !id.isEmpty,
                  let account = object["account"]?.stringValue else { return .unreadable }
            let path = object["folderPath"]?.stringValue ?? LuskoMegaDestination.defaultFolderPath
            let handle = object["folderHandle"]?.stringValue.flatMap { UInt64($0) }
            let label = object["label"]?.stringValue ?? "MEGA"
            let known: Set<String> = ["id", "kind", "label", "account", "folderHandle", "folderPath",
                                      "exportLink", "linkConfirmed"]
            return .known(.mega(LuskoMegaDestination(
                id: id, label: label, account: LuskoMegaKeychainSpec.account(forEmail: account),
                folderHandle: handle, folderPath: path,
                exportLink: object["exportLink"]?.boolValue ?? true,
                linkConfirmed: object["linkConfirmed"]?.boolValue ?? false,
                extras: object.filter { !known.contains($0.key) })))
        }
    }
}

// MARK: - Encode

extension LuskoCapturePlusConfig {
    var json: LuskoJSONValue {
        var object = extras
        var list: [LuskoJSONValue] = destinations.map(Self.encodeDestination)
        list.append(contentsOf: unknownDestinations)
        object["destinations"] = .array(list)
        object["defaultDestination"] = defaultDestination.map(LuskoJSONValue.string) ?? .null
        object["hideUpstreamShare"] = .bool(hideUpstreamShare)
        object["format"] = .string(output.format.rawValue)
        object["jpegQuality"] = .double(LuskoOutputFormat.clampedQuality(output.jpegQuality))
        object["ocrJoinLines"] = .bool(output.ocrJoinLines)
        object["windowShadow"] = .string(windowShadow.rawValue)
        object["autoScroll"] = .bool(scrolling.automatic)
        object["scrollReverse"] = .bool(scrolling.reverse)
        object["scrollHeightCap"] = .int(LuskoScrollLimits.clampedHeightCap(scrolling.heightCap))
        var automationObject = automation.extras
        automationObject["enabled"] = .bool(automation.enabled)
        automationObject["allowSend"] = .bool(automation.allowSend)
        object["automation"] = .object(automationObject)
        if let shareGate {
            object["shareGate"] = .object(["screenshot": .bool(shareGate.screenshot),
                                           "recorder": .bool(shareGate.recorder)])
        }
        return .object(object)
    }

    /// Writes this config into `document.extras["capturePlus"]`.
    func store(into document: inout LuskoConfigDocument) {
        document.extras[Self.extrasKey] = json
    }

    private static func encodeDestination(_ destination: LuskoDestination) -> LuskoJSONValue {
        switch destination {
        case .local(let local):
            var object = local.extras
            object["id"] = .string(local.id)
            object["kind"] = .string(LuskoDestinationKind.local.rawValue)
            object["label"] = .string(local.label)
            object["path"] = .string(local.path)
            if let bookmark = local.bookmark {
                object["bookmark"] = .string(bookmark.base64EncodedString())
            }
            return .object(object)
        case .mega(let mega):
            var object = mega.extras
            object["id"] = .string(mega.id)
            object["kind"] = .string(LuskoDestinationKind.mega.rawValue)
            object["label"] = .string(mega.label)
            object["account"] = .string(mega.account)
            if let handle = mega.folderHandle { object["folderHandle"] = .string(String(handle)) }
            object["folderPath"] = .string(mega.folderPath)
            object["exportLink"] = .bool(mega.exportLink)
            object["linkConfirmed"] = .bool(mega.linkConfirmed)
            return .object(object)
        }
    }
}

// MARK: - Problems

extension LuskoCapturePlusConfig {
    /// `resolves` answers "can this destination's folder be found?" (bookmark
    /// first, path second, exactly as a send does); it is a parameter so the
    /// check runs against a scratch directory in a test and against the real
    /// file system in `--config-validate`.
    func problems(resolves: (LuskoLocalDestination) -> Bool) -> [LuskoConfigProblem] {
        let scope = Self.extrasKey
        var found: [LuskoConfigProblem] = []
        for field in decodeProblems {
            found.append(LuskoConfigProblem(scope: "\(scope).\(field)", severity: .warning,
                                            detail: LuskoCapturePlusStrings.problemWrongType(field)))
        }
        for field in rangeProblems {
            found.append(LuskoConfigProblem(scope: "\(scope).\(field)", severity: .warning,
                                            detail: LuskoCapturePlusStrings.problemOutOfRange(field)))
        }
        var seen: Set<String> = []
        for destination in destinations {
            if !seen.insert(destination.id).inserted {
                found.append(LuskoConfigProblem(
                    scope: "\(scope).destinations", severity: .error,
                    detail: LuskoCapturePlusStrings.problemDuplicateID(destination.id)))
            }
            switch destination {
            case .local(let local):
                if !local.path.hasPrefix("/") {
                    found.append(LuskoConfigProblem(
                        scope: "\(scope).destinations[\(local.id)]", severity: .error,
                        detail: LuskoCapturePlusStrings.problemRelativePath(local.label)))
                } else if !resolves(local) {
                    found.append(LuskoConfigProblem(
                        scope: "\(scope).destinations[\(local.id)]", severity: .warning,
                        detail: LuskoCapturePlusStrings.problemFolderGone(local.label, local.path)))
                }
            case .mega(let mega):
                if !mega.account.contains("@") {
                    found.append(LuskoConfigProblem(
                        scope: "\(scope).destinations[\(mega.id)]", severity: .error,
                        detail: LuskoCapturePlusStrings.problemMegaAccount(mega.label)))
                }
                if !mega.folderPath.hasPrefix("/") {
                    found.append(LuskoConfigProblem(
                        scope: "\(scope).destinations[\(mega.id)]", severity: .error,
                        detail: LuskoCapturePlusStrings.problemMegaFolderPath(mega.label)))
                }
            }
        }
        for raw in unknownDestinations {
            let kind = raw.objectValue?["kind"]?.stringValue ?? "?"
            found.append(LuskoConfigProblem(
                scope: "\(scope).destinations", severity: .warning,
                detail: LuskoCapturePlusStrings.problemUnknownKind(kind)))
        }
        if let id = defaultDestination, destination(id: id) == nil {
            found.append(LuskoConfigProblem(
                scope: "\(scope).defaultDestination", severity: .warning,
                detail: LuskoCapturePlusStrings.problemDefaultUnknown(id)))
        }
        return found
    }
}

// MARK: - Lookup by id

/// Finding a destination by id. Scripts and automation name a destination by
/// its id; an id that is not configured is rejected, never interpreted as a path.
enum LuskoDestinationLookup {
    static func resolve(id: String, in config: LuskoCapturePlusConfig) -> LuskoDestination? {
        config.destinations.first { $0.id == id }
    }
}
