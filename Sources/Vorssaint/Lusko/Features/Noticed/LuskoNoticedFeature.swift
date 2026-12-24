// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: the descriptor and the persisted switches. It spots a line someone types or copies again and again
// and offers to make it a text snippet, and files moved the same way again and again, for which it offers a move
// rule. Everything stays on this Mac: no network, no model.
//
// TEST-LINKED (build.sh's `Features/*/*.swift`). The live half (key tap, clipboard watch, notification) is in `Live/`,
// the views in `Surface/`, both app-only.
//
// Ships UNINSTALLED with the master switch and every source switch off: nothing is watched until someone says so.

import Foundation

enum LuskoNoticedFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "noticed",
        group: .tools,
        symbolName: "sparkles",
        title: LuskoNoticedStrings.en.title,
        summary: LuskoNoticedStrings.en.summary,
        // The master switch. A first install leaves it off (`AppFeature.initialEnableKeys`).
        enabledKeys: [LuskoNoticedDefaults.enabledKey],
        // Only the typed source needs the first and only moved files the second (`AppFeature.activeFeatures`).
        permissions: [.accessibility, .filesAndFolders],
        energy: .periodic,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "noticed",
        panelSectionID: "noticed",
        isInstanced: false)
}

enum LuskoNoticedDefaults {
    // The switches are deliberately NOT registered: unregistered keys are left out of the settings backup, so
    // importing a backup never starts the watching on another Mac.
    static let enabledKey = "mixer.noticed.enabled"
    static let typedKey = "mixer.noticed.typed"
    static let copiedKey = "mixer.noticed.copied"
    static let movedKey = "mixer.noticed.moved"
    /// The folders whose files are noticed when they are moved away.
    static let fromFoldersKey = "mixer.noticed.fromFolders"
    static let defaultFromFolders = ["~/Downloads", "~/Desktop", "~/Documents"]
    /// Bundle identifiers the person added to the apps never looked at.
    static let excludedAppsKey = "mixer.noticed.excludedApps"

    static var registered: [String: Any] { [excludedAppsKey: [String](), fromFoldersKey: defaultFromFolders] }

    static func key(for source: LuskoNoticedSource) -> String {
        switch source {
        case .typed: return typedKey
        case .copied: return copiedKey
        case .moved: return movedKey
        }
    }

    /// Master and source both on.
    static func isWatching(_ source: LuskoNoticedSource, in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey) && defaults.bool(forKey: key(for: source))
    }

    /// Every added app never looked at, for typing and copying alike: these and the clipboard history's ignored apps.
    static func neverLookedAt(in defaults: UserDefaults = .standard) -> [String] {
        excludedApps(in: defaults) + (defaults.stringArray(forKey: DefaultsKey.clipboardHistoryIgnoredApps) ?? [])
    }

    static func fromFolders(in defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: fromFoldersKey) ?? defaultFromFolders
    }

    static func excludedApps(in defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: excludedAppsKey) ?? []
    }
}
