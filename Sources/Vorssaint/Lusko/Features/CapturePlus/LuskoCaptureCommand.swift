// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4. The pure half of Capture+ automation (docs/lusko/WPG-SHOTTR.md
// section 4.6 and section 21): parsing and validating what a script asked for,
// deciding whether it is allowed, and formatting what goes back.
//
// TEST-LINKED and PURE. The scripting classes and the engine
// (`Live/LuskoCaptureScripting.swift`, `Live/LuskoCaptureAutomation.swift`) only
// execute what is decided here.
//
// THREAT MODEL, in one paragraph. The callers are processes on this Mac that hold
// the macOS Automation (Apple events) grant for Lusko: Script Editor, Terminal,
// Raycast, a Shortcut. There is NO URL scheme: a web page can open a custom URL
// with no prompt, so a URL handler that captures or sends would let any page do
// it silently. AppleScript cannot be reached from a page. On top of the OS grant
// there are two Lusko switches, both off: `automation.enabled` (capture, open an
// image, list) and `automation.allowSend` (send). A destination is named by its
// configured id and nothing else; an id that is not configured is an error, never
// a path. A send goes through the same sink as the menu: the MEGA first-link
// confirmation still asks on screen. A reply never carries a credential: it is
// built from a fixed set of fields, and an error sentence is redacted on the way
// out.

import Foundation

// MARK: - Request model

enum LuskoCaptureKind: String, Equatable, Sendable {
    case area
    case fullScreen
    case window
    case scrolling
    /// The last area the selection overlay confirmed, without drawing it again.
    case repeatArea
}

/// What may follow a capture, in the order the caller wrote them.
enum LuskoCaptureAction: String, CaseIterable, Equatable, Sendable {
    case copy, save, edit, pin, thumbnail, send
}

/// Which window `capture window` means.
struct LuskoWindowSelector: Equatable, Sendable {
    var windowID: UInt32?
    var app: String?
    var title: String?

    static let frontmost = LuskoWindowSelector()
    var isFrontmost: Bool { windowID == nil && app == nil && title == nil }
}

struct LuskoCommandError: Error, Equatable, Sendable {
    let message: String
}

struct LuskoCapturePlan: Equatable, Sendable {
    var kind: LuskoCaptureKind
    var delaySeconds: Int
    var actions: [LuskoCaptureAction]
    /// Resolved id of the destination a `send` goes to; nil when no send.
    var destinationID: String?
    var window: LuskoWindowSelector
    /// G6: the shadow mode the caller asked for ("shadow" on `capture window`);
    /// nil means the Capture+ setting decides.
    var windowShadow: LuskoWindowShadow? = nil
    /// G7: what the caller asked of a scrolling capture; nil means Settings decide.
    var scroll: LuskoScrollRequest? = nil

    var sends: Bool { actions.contains(.send) }
}

// MARK: - Parsing and planning

enum LuskoCaptureCommand {
    static let maxDelaySeconds = 300
    static let actionNames = "copy, save, edit, pin, thumbnail, send"

    /// Turns the raw script parameters into a plan, or the sentence that tells the
    /// caller what to fix. Nothing is ignored: an unknown action, a destination
    /// with no send, a window selector on a non-window capture are all errors.
    static func plan(kind: LuskoCaptureKind,
                     delay: Int?,
                     then rawActions: [String]?,
                     destination: String?,
                     windowID: Int?,
                     app: String?,
                     title: String?,
                     config: LuskoCapturePlusConfig,
                     shadow: String? = nil,
                     scroll: LuskoScrollRequest? = nil) -> Result<LuskoCapturePlan, LuskoCommandError> {
        let seconds = delay ?? 0
        if seconds < 0 || seconds > maxDelaySeconds {
            return fail("The delay must be between 0 and \(maxDelaySeconds) seconds.")
        }

        var actions: [LuskoCaptureAction] = []
        for raw in rawActions ?? [] {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !name.isEmpty else { return fail("An empty action was given. Use: \(actionNames).") }
            guard let action = LuskoCaptureAction(rawValue: name) else {
                return fail("Unknown action \"\(clip(raw))\". Use: \(actionNames).")
            }
            guard !actions.contains(action) else { return fail("The action \"\(name)\" is listed twice.") }
            actions.append(action)
        }

        let selector: LuskoWindowSelector
        switch windowSelector(windowID: windowID, app: app, title: title) {
        case .failure(let error): return .failure(error)
        case .success(let value): selector = value
        }
        if kind != .window, !selector.isFrontmost {
            return fail("A window id, app or title only applies to \"capture window\".")
        }

        var windowShadow: LuskoWindowShadow?
        if let shadow, !shadow.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard kind == .window else { return fail("A shadow only applies to \"capture window\".") }
            guard let parsed = LuskoWindowShadow.parse(shadow) else {
                return fail("Unknown shadow \"\(clip(shadow))\". Use: with, without, system.")
            }
            windowShadow = parsed
        }

        var scrollRequest: LuskoScrollRequest?
        if let scroll, !scroll.isEmpty {
            guard kind == .scrolling else {
                return fail("Reverse, automatic and height cap only apply to \"capture scrolling\".")
            }
            if let cap = scroll.heightCap,
               cap < LuskoScrollLimits.minimumHeightCap || cap > LuskoScrollLimits.maximumHeightCap {
                return fail("The height cap must be between \(LuskoScrollLimits.minimumHeightCap) and "
                            + "\(LuskoScrollLimits.maximumHeightCap) pixels.")
            }
            if scroll.automatic == false {
                if scroll.reverse == true { return fail("Reverse needs automatic scrolling.") }
                if scroll.heightCap != nil { return fail("A height cap needs automatic scrolling.") }
            }
            scrollRequest = scroll
        }

        var destinationID: String?
        if actions.contains(.send) {
            switch resolveDestination(named: destination, in: config) {
            case .failure(let error): return .failure(error)
            case .success(let found): destinationID = found.id
            }
        } else if let destination, !destination.trimmingCharacters(in: .whitespaces).isEmpty {
            return fail("A destination only applies when the actions include send.")
        }

        return .success(LuskoCapturePlan(kind: kind, delaySeconds: seconds, actions: actions,
                                         destinationID: destinationID, window: selector,
                                         windowShadow: windowShadow, scroll: scrollRequest))
    }

    /// The whole front door for a capture command, in the order that matters:
    /// installed and switched on first, so a caller who is not allowed learns
    /// nothing about the configuration (no destination ids in an error), then the
    /// parse, then the send switch for a plan that sends.
    static func prepare(kind: LuskoCaptureKind,
                        installed: Bool,
                        config: LuskoCapturePlusConfig,
                        delay: Int?,
                        then rawActions: [String]?,
                        destination: String?,
                        windowID: Int?,
                        app: String?,
                        title: String?,
                        shadow: String? = nil,
                        scroll: LuskoScrollRequest? = nil) -> Result<LuskoCapturePlan, LuskoCommandError> {
        if let refusal = LuskoAutomationGate.refusal(installed: installed, automation: config.automation, sends: false) {
            return .failure(refusal)
        }
        let result = plan(kind: kind, delay: delay, then: rawActions, destination: destination,
                          windowID: windowID, app: app, title: title, config: config, shadow: shadow,
                          scroll: scroll)
        guard case .success(let planned) = result else { return result }
        if let refusal = LuskoAutomationGate.refusal(installed: installed, automation: config.automation,
                                                     sends: planned.sends) {
            return .failure(refusal)
        }
        return result
    }

    /// The destination `send last capture` and a `send` action use: the one named
    /// by id, or else the configured default. An id that is not configured is
    /// rejected; it is never read as a path.
    static func resolveDestination(named name: String?, in config: LuskoCapturePlusConfig)
        -> Result<LuskoDestination, LuskoCommandError> {
        let id = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if id.isEmpty {
            guard let found = config.effectiveDefault else {
                return config.destinations.isEmpty
                    ? fail("No destination is set up. Add one in Capture+ settings.")
                    : fail("Name a destination: no default is chosen. Known ids: \(knownIDs(config)).")
            }
            return .success(found)
        }
        guard let found = LuskoDestinationLookup.resolve(id: id, in: config) else {
            return fail("No destination with id \"\(clip(id))\". Known ids: \(knownIDs(config)).")
        }
        return .success(found)
    }

    private static func knownIDs(_ config: LuskoCapturePlusConfig) -> String {
        config.destinations.isEmpty ? "none" : config.destinations.map(\.id).joined(separator: ", ")
    }

    private static func windowSelector(windowID: Int?, app: String?, title: String?)
        -> Result<LuskoWindowSelector, LuskoCommandError> {
        let appName = app?.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasApp = !(appName ?? "").isEmpty
        let hasTitle = !(windowTitle ?? "").isEmpty
        if let windowID {
            guard windowID > 0, windowID <= Int(UInt32.max) else { return fail("That window id is not valid.") }
            if hasApp || hasTitle { return fail("Give a window id, or an app and title, not both.") }
            return .success(LuskoWindowSelector(windowID: UInt32(windowID), app: nil, title: nil))
        }
        if hasTitle, !hasApp { return fail("A title needs an app too.") }
        if hasApp { return .success(LuskoWindowSelector(windowID: nil, app: appName, title: hasTitle ? windowTitle : nil)) }
        return .success(.frontmost)
    }

    private static func fail<T>(_ message: String) -> Result<T, LuskoCommandError> {
        .failure(LuskoCommandError(message: message))
    }

    /// A caller-supplied word echoed back in an error is cut short and stripped of
    /// control characters, so an error line stays one line.
    static func clip(_ text: String, limit: Int = 40) -> String {
        let cleaned = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let string = String(String.UnicodeScalarView(cleaned))
        return string.count > limit ? String(string.prefix(limit)) + "..." : string
    }
}

// MARK: - Gate

enum LuskoAutomationGate {
    /// nil means allowed. `sends` is true for a plan with a send action and for
    /// `send last capture`.
    static func refusal(installed: Bool, automation: LuskoAutomationConfig, sends: Bool) -> LuskoCommandError? {
        guard installed else {
            return LuskoCommandError(message: "Capture+ is not installed. Install it from the Lusko hub first.")
        }
        guard automation.enabled else {
            return LuskoCommandError(
                message: "Scripting is off. Turn on \"Allow scripts and Raycast\" in Capture+ settings.")
        }
        if sends, !automation.allowSend {
            return LuskoCommandError(
                message: "Sending from scripts is off. Turn on \"Allow scripts to send\" in Capture+ settings.")
        }
        return nil
    }
}

// MARK: - Replies

enum LuskoCaptureReply {
    struct Captured: Equatable, Sendable {
        var id: String
        var kind: LuskoCaptureKind
        var width: Int
        var height: Int
        var path: String?
        var link: String?
        var actions: [LuskoCaptureAction]
        /// G7: how a scrolling capture ended short of a clean finish (it hit a limit, lost
        /// the page, was interrupted); nil for every other capture and for a clean finish.
        var note: String? = nil
    }

    /// `{"actions":[...],"format"?:..,"height":..,"id":"..","kind":"..","link"?:..,"note"?:..,"path"?:..,"width":..}`.
    /// Sorted keys, so the same capture always reads the same. `format` ("png" or
    /// "jpeg") is read from the saved file's extension and only appears with a path (G5).
    static func captured(_ value: Captured) -> String {
        var object: [String: Any] = [
            "id": value.id, "kind": value.kind.rawValue,
            "width": value.width, "height": value.height,
            "actions": value.actions.map(\.rawValue),
        ]
        if let path = value.path {
            object["path"] = path
            if let format = LuskoOutputFormat(fileExtension: (path as NSString).pathExtension) {
                object["format"] = format.rawValue
            }
        }
        if let link = value.link { object["link"] = link }
        if let note = value.note { object["note"] = LuskoCaptureCommand.clip(note, limit: 160) }
        return json(object)
    }

    /// The one string `send last capture` returns: the link when there is one,
    /// otherwise where the file went.
    static func sendResult(path: String?, link: String?) -> String {
        if let link, !link.isEmpty { return link }
        return path ?? ""
    }

    /// Destinations as a JSON array. Holds the id to pass back, the label, the
    /// kind and whether it is the default; for a folder its path, for MEGA its
    /// folder. Never an account address, a handle or anything from the Keychain.
    static func destinations(_ config: LuskoCapturePlusConfig) -> String {
        let defaultID = config.effectiveDefault?.id
        let rows: [[String: Any]] = config.destinations.map { destination in
            var row: [String: Any] = [
                "id": destination.id, "label": destination.label,
                "kind": destination.kind.rawValue, "default": destination.id == defaultID,
            ]
            switch destination {
            case .local(let local): row["path"] = local.path
            case .mega(let mega):
                row["folder"] = mega.folderPath
                row["link"] = mega.exportLink
            }
            return row
        }
        return json(rows)
    }

    /// The sentence for a step that failed. The reason is redacted (a link
    /// fragment, a session id, an address) and cut to one line; steps that already
    /// happened are named, because a capture that was copied and then failed to
    /// send has still been copied.
    static func failure(step: String, reason: String, completed: [LuskoCaptureAction]) -> String {
        let clean = LuskoCaptureCommand.clip(LuskoRedaction.redact(reason), limit: 160)
        var sentence = "The \(step) step failed: \(clean)."
        if !completed.isEmpty { sentence += " Already done: \(completed.map(\.rawValue).joined(separator: ", "))." }
        return sentence
    }

    struct Recent: Equatable, Sendable {
        var id: String
        var kind: String
        var created: Date
        var width: Int?
        var height: Int?
        var path: String?
    }

    static let defaultRecentLimit = 10
    static let maxRecentLimit = 50

    static func clampedLimit(_ requested: Int?) -> Int {
        guard let requested else { return defaultRecentLimit }
        return min(max(requested, 1), maxRecentLimit)
    }

    /// Newest first, cut to `limit`. `created` is ISO 8601 in UTC.
    static func recent(_ items: [Recent], limit: Int?) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let rows: [[String: Any]] = items.sorted { $0.created > $1.created }
            .prefix(clampedLimit(limit)).map { item in
                var row: [String: Any] = ["id": item.id, "kind": item.kind,
                                          "created": formatter.string(from: item.created)]
                if let width = item.width { row["width"] = width }
                if let height = item.height { row["height"] = height }
                if let path = item.path { row["path"] = path }
                return row
            }
        return json(rows)
    }

    private static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}

// MARK: - Open image

struct LuskoFileFacts: Equatable, Sendable {
    var exists: Bool
    var isRegularFile: Bool
    var size: Int64
}

enum LuskoOpenImageSource: Equatable, Sendable {
    case clipboard
    case file(String)
}

enum LuskoOpenImage {
    static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "bmp", "webp"]
    static let maxBytes: Int64 = 200 * 1024 * 1024

    /// Exactly one of a file path or the clipboard. The path is checked before
    /// anything opens it: absolute (after `~`), no NUL, an image extension, a
    /// regular file, within the size cap. `facts` reads the file system, so a
    /// test can answer for a path that does not exist.
    static func source(path: String?, clipboard: Bool, home: String,
                       facts: (String) -> LuskoFileFacts) -> Result<LuskoOpenImageSource, LuskoCommandError> {
        let given = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if clipboard {
            guard given.isEmpty else {
                return .failure(LuskoCommandError(message: "Give a file or the clipboard, not both."))
            }
            return .success(.clipboard)
        }
        guard !given.isEmpty else {
            return .failure(LuskoCommandError(message: "Give a file path, or say clipboard."))
        }
        guard !given.contains("\0") else {
            return .failure(LuskoCommandError(message: "That path is not valid."))
        }
        var expanded = given
        if given == "~" || given.hasPrefix("~/") { expanded = home + String(given.dropFirst()) }
        guard expanded.hasPrefix("/") else {
            return .failure(LuskoCommandError(message: "Give the full path of the image, starting with /."))
        }
        let resolved = (expanded as NSString).standardizingPath
        let ext = (resolved as NSString).pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else {
            return .failure(LuskoCommandError(message: "That is not an image file Lusko can open."))
        }
        let info = facts(resolved)
        guard info.exists, info.isRegularFile else {
            return .failure(LuskoCommandError(message: "There is no image file at that path."))
        }
        guard info.size <= maxBytes else {
            return .failure(LuskoCommandError(message: "That image is larger than 200 MB."))
        }
        return .success(.file(resolved))
    }
}

// MARK: - Waiting for a capture

/// How long a scripted capture is waited for. The caller of an area capture
/// blocks until the person finishes drawing it, so the wait has to end when the
/// person gives up: nothing on screen for `idleLimit` seconds means cancelled.
struct LuskoCaptureWatchdog: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case keepWaiting, cancelled, timedOut }

    let idleLimit: TimeInterval
    let overallLimit: TimeInterval
    private var idleSince: TimeInterval?

    init(idleLimit: TimeInterval, overallLimit: TimeInterval) {
        self.idleLimit = idleLimit
        self.overallLimit = overallLimit
    }

    /// Seconds of nothing on screen before a capture counts as given up. The
    /// person's own screenshot delay is added, because upstream's countdown for it
    /// shows no overlay. Repeating the last area has no pick to wait for: if the
    /// overlay is gone within two seconds there was no area to repeat.
    static func idleLimit(kind: LuskoCaptureKind, userDelaySeconds: Int) -> TimeInterval {
        if kind == .repeatArea { return 2 }
        return 5 + TimeInterval(max(0, userDelaySeconds))
    }

    /// The sentence for a wait that ended without a capture.
    static func sentence(for verdict: Verdict, kind: LuskoCaptureKind) -> String {
        switch verdict {
        case .timedOut: return "The capture did not finish within 10 minutes."
        case .cancelled:
            return kind == .repeatArea ? "There is no previous area to repeat." : "The capture was cancelled."
        case .keepWaiting: return ""
        }
    }

    /// `active` is true while the selection overlay, a countdown or the
    /// scrolling controls are on screen. `elapsed` counts from the start.
    mutating func observe(active: Bool, elapsed: TimeInterval) -> Verdict {
        if elapsed >= overallLimit { return .timedOut }
        if active {
            idleSince = nil
            return .keepWaiting
        }
        let since = idleSince ?? elapsed
        idleSince = since
        return elapsed - since >= idleLimit ? .cancelled : .keepWaiting
    }
}

enum LuskoCaptureCountdown {
    /// Whole seconds to show: 3.2 s left reads 4, so the last tick shows 1.
    static func secondsLeft(deadline: TimeInterval, now: TimeInterval) -> Int {
        max(0, Int((deadline - now).rounded(.up)))
    }
}
