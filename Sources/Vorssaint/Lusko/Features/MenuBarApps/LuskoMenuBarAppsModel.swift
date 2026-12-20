// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Apps in the menu bar": any macOS app the user picks gets its own status item
// showing the app's icon, one click to launch or bring forward. This file is
// the DECISIONS, Foundation-only: the list edits, which slots are wanted, what
// a click does, what the right-click menu holds. `Live/LuskoMenuBarAppsLive.swift`
// carries them out and is not linked into the test build.
//
// An entry is the app's bundle identifier when it has one (survives the app
// being moved or updated), otherwise its absolute path.

import Foundation

enum LuskoMenuBarAppsModel {
    static let featureID = "menubar.app"

    // MARK: List edits

    /// Appends `identity` unless the list already holds it. Blank input is
    /// ignored; the match is exact because bundle ids and paths are
    /// case-significant to the resolver that produced them.
    static func adding(_ identity: String, to list: [String]) -> [String] {
        let trimmed = identity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !list.contains(trimmed) else { return list }
        return list + [trimmed]
    }

    static func removing(_ identity: String, from list: [String]) -> [String] {
        list.filter { $0 != identity }
    }

    /// Moves the entry at `index` by `delta` places, clamped to the list.
    static func moving(at index: Int, by delta: Int, in list: [String]) -> [String] {
        guard list.indices.contains(index) else { return list }
        let target = min(max(index + delta, 0), list.count - 1)
        guard target != index else { return list }
        var copy = list
        let entry = copy.remove(at: index)
        copy.insert(entry, at: target)
        return copy
    }

    /// Drops blank and duplicate entries (first wins) and every entry whose
    /// app `exists` no longer reports. Order is preserved.
    static func pruned(_ list: [String], exists: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        return list.filter { identity in
            guard !identity.isEmpty, seen.insert(identity).inserted else { return false }
            return exists(identity)
        }
    }

    // MARK: Slots

    /// `LuskoStatusItemSlot` ids are split on the first `/`, and an
    /// autosave name should not carry path separators, so a path entry has its
    /// slashes swapped for `|`. Stable per entry, unique per distinct entry.
    static func instanceID(for identity: String) -> String {
        identity.replacingOccurrences(of: "/", with: "|")
    }

    static func slots(for list: [String], title: (String) -> String,
                      symbol: (String) -> String = { _ in "app" }) -> [LuskoStatusItemSlot] {
        list.map {
            LuskoStatusItemSlot(featureID: featureID, instanceID: instanceID(for: $0),
                                title: title($0), symbolName: symbol($0))
        }
    }

    // MARK: Clicks

    enum Click: Equatable { case left, right, controlLeft }

    enum Action: Equatable {
        case launch
        /// Running: bring it forward (unhiding it if it was hidden).
        case activate
        case showMenu
    }

    static func route(_ click: Click, isRunning: Bool) -> Action {
        switch click {
        case .right, .controlLeft: return .showMenu
        case .left: return isRunning ? .activate : .launch
        }
    }

    // MARK: Right-click menu

    enum MenuEntry: Equatable {
        case open(title: String)
        case showInFinder
        case separator
        case removeFromMenuBar
        case addApp
        /// Tool icons only.
        case settings
        case header(String)
        case placement(LuskoMenuPlacementMode, isCurrent: Bool)

        var title: String? {
            switch self {
            case .open(let title): return title
            case .showInFinder: return "Show in Finder"
            case .removeFromMenuBar: return "Remove from Menu Bar"
            case .addApp: return "Add App\u{2026}"
            case .settings: return "Settings\u{2026}"
            case .header(let title): return title
            case .placement(let mode, _):
                switch mode {
                case .ownIcon: return "Own icon"
                case .inMenu: return "In Lusko menu"
                case .off: return "Off"
                }
            case .separator: return nil
            }
        }
    }

    static func menu(isRunning: Bool) -> [MenuEntry] {
        [.open(title: isRunning ? "Bring to Front" : "Open"),
         .showInFinder,
         .separator,
         .removeFromMenuBar,
         .addApp]
    }
}
