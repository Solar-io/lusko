// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Every new preference key of the navigation restructure, in one place: name,
// registered default, and what a settings backup carries.
//
// `mixer.menuItems`, `mixer.menuPlacement.version` and `mixer.nav.lastItem` are
// deliberately NOT registered. A registered default would make them look
// present, and the migration decides by whether `mixer.menuItems` exists. They
// still travel with a backup (`backupKeys`): restoring a backup that predates
// them clears both, so the next launch migrates from the restored legacy keys.

import Foundation

enum LuskoNavDefaults {
    /// Ordered rows of the Lusko menu (item ids). Written by the migration.
    static let menuItems = "mixer.menuItems"
    /// The migration stamp. Absent until it has run.
    static let menuPlacementVersion = "mixer.menuPlacement.version"
    static let favorites = "mixer.nav.favorites"
    /// Restored on open. Absent: first favourite, then the gear page.
    static let lastItem = "mixer.nav.lastItem"
    /// The last System Monitor tab, in its window and in the dropdown.
    static let monitorTab = "mixer.systemMonitor.tab"
    static let monitorMenuTab = "mixer.systemMonitor.menuTab"

    static let currentPlacementVersion = 2

    /// What `Defaults.register()` registers (through `LuskoRegistry.preferenceDefaults`).
    static var registered: [String: Any] {
        [
            favorites: [String](),
            monitorTab: "cpu",
            monitorMenuTab: "cpu",
        ]
    }

    /// The keys with no registered default that a backup still carries.
    static let unregisteredBackupKeys: Set<String> = [menuItems, menuPlacementVersion, lastItem]

    /// Everything a backup carries from this file.
    static var backupKeys: Set<String> { Set(registered.keys).union(unregisteredBackupKeys) }

    // MARK: Favorites

    static func favoriteIDs(in defaults: UserDefaults = .standard) -> [String] {
        (defaults.stringArray(forKey: favorites) ?? []).filter { LuskoNavCatalog.item(forID: $0) != nil }
    }

    static func setFavoriteIDs(_ ids: [String], in defaults: UserDefaults = .standard) {
        var seen = Set<String>()
        defaults.set(ids.filter { seen.insert($0).inserted }, forKey: favorites)
    }
}
