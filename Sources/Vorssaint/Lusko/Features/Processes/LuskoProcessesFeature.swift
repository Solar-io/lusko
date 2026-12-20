// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §2: the descriptor and the persisted preferences (docs/lusko/PROCESSES_MODULE_PLAN.md).
//
// TEST-LINKED (build.sh's `Features/*/*.swift`): names only what the test binary links. The `sync()` witness
// lives in `Live/LuskoProcessesService.swift` and the surfaces in `Surface/`, both app-only.
//
// The module ships ON by default (2026-11-05): it needs no permission and does nothing while its window
// is closed, so `energy` is `.periodic` only in the sense that it samples while the window is visible.

import Foundation

enum LuskoProcessesFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "processes",
        group: .monitor,
        symbolName: "memorychip",
        title: LuskoProcessesStrings.title,
        summary: LuskoProcessesStrings.summary,
        enabledKeys: [],
        permissions: [],
        energy: .periodic,
        availableByDefault: true,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "processes",
        panelSectionID: "processes",
        isInstanced: false)
}

enum LuskoProcessesDefaults {
    static let refreshSecondsKey = "mixer.processes.refreshSeconds"
    static let expandMacOSKey = "mixer.processes.expandMacOS"
    static let flatKey = "mixer.processes.flat"

    static let allKeys = [refreshSecondsKey, expandMacOSKey, flatKey]
    static let refreshChoices = [2, 3, 5, 10]
    static let defaultRefreshSeconds = 3

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`), so every key enters
    /// the settings backup. All three are plist primitives.
    static var registered: [String: Any] {
        [refreshSecondsKey: defaultRefreshSeconds, expandMacOSKey: false, flatKey: false]
    }

    /// Anything that is not one of the choices reads as the default, so a hand-edited value cannot make the
    /// sampler spin.
    static func refreshSeconds(defaults: UserDefaults = .standard) -> Int {
        let stored = (defaults.object(forKey: refreshSecondsKey) as? Int) ?? defaultRefreshSeconds
        return refreshChoices.contains(stored) ? stored : defaultRefreshSeconds
    }

    static func expandMacOS(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: expandMacOSKey) as? Bool) ?? false
    }

    static func flat(defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: flatKey) as? Bool) ?? false
    }
}
