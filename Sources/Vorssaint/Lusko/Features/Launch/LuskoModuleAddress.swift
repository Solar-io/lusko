// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L. The address of a Lusko module: the thing `mixer://open/<kind>/<id>`, the AppleScript
// `open module` command, the Raycast command and a generated launcher bundle all name.
// Foundation-only, so the shipped code is what the tests drive.
//
// An address is a NAME, never an action. It carries no URL, environment or argument, which is
// what keeps a web-reachable link from steering anything (docs/lusko/PLAN-SOLVE-RAYCAST-RULES.md L.3).

import Foundation

enum LuskoModuleKind: String, CaseIterable, Sendable {
    case web, tool, settings
}

struct LuskoModuleAddress: Hashable, Sendable {
    let kind: LuskoModuleKind
    let id: String

    static let maxIDLength = 64

    /// `[A-Za-z0-9._-]{1,64}`, and not made only of dots (so `.` and `..` are never an id).
    static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= maxIDLength else { return false }
        guard id.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return id.contains { $0 != "." }
    }

    private static let allowed: Set<Unicode.Scalar> = {
        var set = Set<Unicode.Scalar>()
        for range in [("a", "z"), ("A", "Z"), ("0", "9")] {
            for value in range.0.unicodeScalars.first!.value...range.1.unicodeScalars.first!.value {
                set.insert(Unicode.Scalar(value)!)
            }
        }
        for scalar in "._-".unicodeScalars { set.insert(scalar) }
        return set
    }()

    init?(kind: LuskoModuleKind, id: String) {
        guard Self.isValidID(id) else { return nil }
        self.kind = kind
        self.id = id
    }

    /// `<kind>/<id>`, the form AppleScript and the extension use.
    var text: String { "\(kind.rawValue)/\(id)" }

    /// `mixer://open/<kind>/<id>`.
    var url: String { "\(LuskoURLScheme.primary)://open/\(text)" }

    /// Parses `<kind>/<id>` and nothing else.
    init?(text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let kind = LuskoModuleKind(rawValue: String(parts[0])),
              Self.isValidID(String(parts[1])) else { return nil }
        self.kind = kind
        self.id = String(parts[1])
    }
}

/// Addresses that named the standalone Organizer feature, which is now part of Filer. They are not listed as modules
/// any more; a saved link, a launcher or an installed Raycast command that still uses one is answered here.
enum LuskoLegacyAddresses {
    enum Resolution: Equatable {
        /// `tool/aiOrganizer`: the Organizer window (also the `--organizer-open` hand-off to a running copy).
        case organizerWindow
        /// `settings/aiOrganizer`: Filer's page, where Organizer's settings now live.
        case redirect(LuskoModuleAddress)
    }

    static let organizerID = "aiOrganizer"

    static func resolve(_ address: LuskoModuleAddress) -> Resolution? {
        guard address.id == organizerID else { return nil }
        switch address.kind {
        case .tool: return .organizerWindow
        case .settings: return LuskoModuleAddress(kind: .settings, id: "folderRules").map(Resolution.redirect)
        case .web: return nil
        }
    }
}

/// One thing that can be opened by address, with what a launcher or a list needs to show it.
struct LuskoModule: Equatable, Sendable {
    let address: LuskoModuleAddress
    let title: String
    let symbolName: String
}

enum LuskoModules {
    struct WebApp: Equatable, Sendable {
        let id: String
        let title: String
        let symbolName: String
    }

    struct SettingsPage: Equatable, Sendable {
        let pageID: String
        let featureID: String
        let title: String
        let symbolName: String
    }

    /// Every module that can be opened right now, against the LIVE registry: web apps (the caller
    /// passes the running portal's instances), tools whose feature is available, settings pages
    /// whose feature is available. Anything whose id is not a legal address id is left out rather
    /// than escaped, so an address is always round-trippable.
    static func allAddressable(webApps: [WebApp],
                               tools: [LuskoMenuBarTools.Tool],
                               settingsPages: [SettingsPage],
                               isFeatureAvailable: (String) -> Bool) -> [LuskoModule] {
        var modules: [LuskoModule] = []
        var seen = Set<LuskoModuleAddress>()
        func add(_ kind: LuskoModuleKind, _ id: String, _ title: String, _ symbol: String) {
            guard let address = LuskoModuleAddress(kind: kind, id: id), seen.insert(address).inserted
            else { return }
            modules.append(LuskoModule(address: address, title: title, symbolName: symbol))
        }
        for app in webApps { add(.web, app.id, app.title, app.symbolName) }
        for tool in tools where isFeatureAvailable(tool.featureID) {
            add(.tool, tool.id, tool.title, tool.symbolName)
        }
        for page in settingsPages where isFeatureAvailable(page.featureID) {
            add(.settings, page.pageID, page.title, page.symbolName)
        }
        return modules
    }

    static func module(for address: LuskoModuleAddress, in modules: [LuskoModule]) -> LuskoModule? {
        modules.first { $0.address == address }
    }
}

/// What `mixer://open/<kind>/<id>` does once the gate lets it through. One decision, so the
/// app and the tests run the same code: an app item opens through `LuskoAppLaunch`, which
/// refuses an item that is not installed; anything else must be an available module.
enum LuskoOpenRoute: Equatable {
    /// An app item opened through its registered action.
    case app
    /// Not an app (or not openable as one); perform this module.
    case module(LuskoModule)
    /// Nothing available answers to the address. Nothing was performed.
    case unknown

    static func resolve(_ address: LuskoModuleAddress, launchApp: (String) -> Bool,
                        modules: () -> [LuskoModule]) -> LuskoOpenRoute {
        // Every non-user caller (links, AppleScript `open module`, the command bar's module rows) comes
        // through here, so the user-only rule lives here too: nothing routed may start a recording.
        if address.kind != .settings, LuskoOpenLink.userOnlyIDs.contains(address.id) { return .unknown }
        if address.kind == .tool, launchApp(address.id) { return .app }
        if let module = LuskoModules.module(for: address, in: modules()) { return .module(module) }
        return .unknown
    }
}

/// The `list modules` reply: a JSON array of `{address, kind, id, title, symbol}`. No URLs and no
/// environments, so reading the list reveals nothing a page could use.
enum LuskoModulesReply {
    static func list(_ modules: [LuskoModule]) -> String {
        let objects: [[String: Any]] = modules.map {
            ["address": $0.address.text, "kind": $0.address.kind.rawValue, "id": $0.address.id,
             "title": $0.title, "symbol": $0.symbolName]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: objects,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
