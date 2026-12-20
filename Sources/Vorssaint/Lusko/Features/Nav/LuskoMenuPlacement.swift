// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where each item shows in the menu bar: Own icon, In Lusko menu, or Off.
// Foundation-only, so the test binary drives the shipped code.
//
// STORAGE is two lists. Own icons are `luskoMenuBarApps` (`tool:<id>` entries,
// the key that already exists). Rows of the Lusko menu are `mixer.menuItems`.
// An item in both is an Own icon (Own icon wins). Neither is Off.
//
// LEGACY MIRROR. Setters also write the old key wherever one maps 1:1 (the
// panel-section show switch, the Utilities/Controls tile switch, the Player pill
// switch), so an older build opened on the same defaults agrees with what this
// one shows.
//
// MIGRATION. `migrateIfNeeded` runs once, at launch, and derives
// `mixer.menuItems` from the old panel layout. It READS the old keys and NEVER
// writes or deletes one: nothing the user set is lost, and a downgrade still
// finds every legacy key exactly as it left it. If `mixer.menuItems` exists it
// does nothing.

import Foundation

enum LuskoMenuPlacement {
    // MARK: Reading

    /// The item ids in the Lusko menu, in order. Unknown ids and items that do
    /// not support the menu are skipped (not erased).
    static func menuItemIDs(in defaults: UserDefaults = .standard) -> [String] {
        (defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? []).filter {
            LuskoNavCatalog.item(forID: $0)?.supportedPlacements.contains(.inMenu) == true
        }
    }

    /// The item ids that have their own icon.
    static func ownIconIDs(in defaults: UserDefaults = .standard) -> [String] {
        var ids: [String] = []
        for entry in defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? [] {
            guard let toolID = LuskoMenuBarTools.toolID(fromEntry: entry),
                  let item = LuskoNavCatalog.item(forLegacyToolID: toolID),
                  !ids.contains(item.id) else { continue }
            ids.append(item.id)
        }
        if pillEnabled(in: defaults), !ids.contains(playerID) { ids.append(playerID) }
        return ids
    }

    static func mode(for itemID: String, in defaults: UserDefaults = .standard) -> LuskoMenuPlacementMode {
        guard LuskoNavCatalog.item(forID: itemID) != nil else { return .off }
        if ownIconIDs(in: defaults).contains(itemID) { return .ownIcon }
        if menuItemIDs(in: defaults).contains(itemID) { return .inMenu }
        return .off
    }

    // MARK: Writing

    /// Sets an item's placement. A mode the item does not support is refused
    /// (returns false) and nothing is written.
    @discardableResult
    static func set(_ mode: LuskoMenuPlacementMode, for itemID: String,
                    in defaults: UserDefaults = .standard,
                    persistentDomain: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard let item = LuskoNavCatalog.item(forID: itemID),
              item.supportedPlacements.contains(mode) else { return false }
        // The lists must exist before they are edited, or a later migration
        // would find `mixer.menuItems` and skip.
        migrateIfNeeded(in: defaults, persistentDomain: persistentDomain)

        // Own icons.
        let legacyID = LuskoNavCatalog.legacyToolID(for: item)
        var entries = defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? []
        entries.removeAll { entry in
            guard let id = LuskoMenuBarTools.toolID(fromEntry: entry) else { return false }
            return LuskoNavCatalog.item(forLegacyToolID: id)?.id == itemID
        }
        // Player's own icon is its pill, written below; it never gets a list entry.
        if mode == .ownIcon, itemID != playerID {
            entries.append(LuskoMenuBarTools.entry(forToolID: legacyID))
        }
        defaults.set(entries, forKey: DefaultsKey.luskoMenuBarApps)

        // Lusko menu rows.
        var rows = defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? []
        rows.removeAll { $0 == itemID }
        if mode == .inMenu { rows.append(itemID) }
        defaults.set(rows, forKey: LuskoNavDefaults.menuItems)

        // Legacy mirror.
        if itemID == playerID { defaults.set(mode == .ownIcon, forKey: LuskoPlayerDefaults.pillEnabledKey) }
        if let key = LegacyMap.visibilityKey(for: item) { defaults.set(mode == .inMenu, forKey: key) }
        return true
    }

    static let playerID = "player"

    private static func pillEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: LuskoPlayerDefaults.pillEnabledKey)
    }

    // MARK: Migration

    /// Derives `mixer.menuItems` from the old panel layout, once.
    ///
    /// - Parameters:
    ///   - persistentDomain: the domain the user's own writes live in. A
    ///     Utilities/Controls tile counts only when it appears there set to
    ///     true; a registered default never does.
    ///   - isInstalled: whether an `AppFeature` raw value is installed. Default
    ///     reads the availability key.
    static func migrateIfNeeded(in defaults: UserDefaults = .standard,
                                persistentDomain: String? = Bundle.main.bundleIdentifier,
                                isInstalled: ((String) -> Bool)? = nil) {
        let installed: (String) -> Bool = isInstalled ?? { id in
            AppFeature(rawValue: id)?.isAvailable(in: defaults) ?? false
        }
        guard defaults.object(forKey: LuskoNavDefaults.menuItems) == nil else {
            pruneStaleRows(in: defaults, installed: installed)
            return
        }
        let written = persistentDomain.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        let rows = derivedRows(defaults: defaults, written: written, installed: installed)
        defaults.set(rows, forKey: LuskoNavDefaults.menuItems)
        defaults.set(LuskoNavDefaults.currentPlacementVersion, forKey: LuskoNavDefaults.menuPlacementVersion)
    }

    /// Placement version 2: a list written by the first build of this migration could hold
    /// rows for items that were not installed and are not in the curated set (it kept every
    /// section the old strip showed). Nothing draws such a row, so nobody chose it, but it
    /// came back as "In Lusko menu" the moment the item was installed from Available
    /// (Wallpaper, whose default is Off). Run once per profile: drops those rows. A curated
    /// item keeps its row while uninstalled, so it returns where it was; an id the catalog
    /// does not know is left alone.
    static func pruneStaleRows(in defaults: UserDefaults, installed: (String) -> Bool) {
        guard defaults.integer(forKey: LuskoNavDefaults.menuPlacementVersion) < 2 else { return }
        let rows = defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? []
        let kept = rows.filter { id in
            guard let item = LuskoNavCatalog.item(forID: id) else { return true }
            return item.defaultPlacement == .inMenu || installed(item.primary)
        }
        if kept != rows { defaults.set(kept, forKey: LuskoNavDefaults.menuItems) }
        defaults.set(LuskoNavDefaults.currentPlacementVersion, forKey: LuskoNavDefaults.menuPlacementVersion)
    }

    /// The pure half of the migration, for tests and for `migrateIfNeeded`.
    static func derivedRows(defaults: UserDefaults, written: [String: Any],
                            installed: (String) -> Bool) -> [String] {
        func shown(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
        func explicitTrue(_ key: String) -> Bool { written[key] as? Bool == true }
        func explicitFalse(_ key: String) -> Bool { written[key] as? Bool == false }

        // The renamed Organizer first, so its slot is Filer's.
        let aliasOld = "\(LuskoPanelSections.sectionIDPrefix)\(LuskoOrganizerFilerMigration.oldFeatureID)"
        let aliasNew = "\(LuskoPanelSections.sectionIDPrefix)\(LuskoOrganizerFilerMigration.filerFeatureID)"
        let saved = LuskoOrganizerFilerMigration.replacing(
            old: aliasOld, with: aliasNew, in: defaults.string(forKey: DefaultsKey.panelSectionOrder) ?? "",
            separator: LuskoPanelOrder.separator)
        let order = LuskoPanelOrder.resolve(saved: saved,
                                            canonical: LegacyMap.upstreamSections + LuskoPanelSections.sectionIDs,
                                            insertAfter: LegacyMap.canonicalInsertAfter)

        var rows: [String] = []
        func add(_ id: String) { if !rows.contains(id) { rows.append(id) } }

        // A section becomes a row when the user switched it on themselves, or
        // when it is in the curated set and was showing. An untouched install
        // gets the short curated list, not every section the old strip had
        // (IA track C, the maintainer 2026-11-20).
        // Filer also honours the switch the renamed Organizer section had.
        let aliasKey = "mixer.panelShow.\(LuskoOrganizerFilerMigration.oldFeatureID)"
        func wanted(_ itemID: String, key: String) -> Bool {
            explicitTrue(key) || (itemID == "folderRules" && explicitTrue(aliasKey))
                || (LuskoNavCatalog.item(forID: itemID)?.defaultPlacement == .inMenu && shown(key))
        }

        // Tiles: explicit true, or the curated default, when the grid shows.
        func addTiles(_ tiles: [LegacyMap.Tile], gridShown: Bool) {
            guard gridShown else { return }
            for tile in tiles {
                guard let item = LuskoNavCatalog.item(forID: tile.item) else { continue }
                let explicit = tile.keys.contains(where: explicitTrue)
                let curated = item.defaultPlacement == .inMenu && installed(item.primary)
                    && !tile.keys.contains(where: explicitFalse)
                if explicit || curated { add(item.id) }
            }
        }

        var monitorSlot: Int?
        var monitorShown = false
        func noteMonitor(isShown: Bool) {
            if monitorSlot == nil {
                monitorSlot = rows.count
                rows.append(LegacyMap.monitorID)
            }
            monitorShown = monitorShown || isShown
        }

        for sectionID in order {
            switch sectionID {
            case "keepAwake": if shown(DefaultsKey.panelShowKeepAwake) { add("keepAwake") }
            case "brightness":
                if shown(DefaultsKey.panelShowBrightness), installed("brightness") { add("brightness") }
            case "mixer":
                if shown(DefaultsKey.monitorShowMixer) {
                    if installed("mixer") { add("mixer") } else if installed("audioPriority") { add("audioPriority") }
                }
            case "system": noteMonitor(isShown: shown(DefaultsKey.monitorShowSystem))
            case "network": noteMonitor(isShown: shown(DefaultsKey.monitorShowNetwork))
            case "disk": noteMonitor(isShown: shown(DefaultsKey.monitorShowDisk))
            case "power": noteMonitor(isShown: shown(DefaultsKey.monitorShowPower))
            case "fanControl": noteMonitor(isShown: shown(DefaultsKey.panelShowFanControl))
            case "utilities": addTiles(LegacyMap.utilityTiles, gridShown: shown(DefaultsKey.panelShowUtilities))
            case "controls": addTiles(LegacyMap.controlTiles, gridShown: shown(DefaultsKey.panelShowControls))
            case "toggles": if wanted("quickToggles", key: DefaultsKey.panelShowToggles) { add("quickToggles") }
            case "wallpaper": if wanted("wallpaper", key: DefaultsKey.panelShowWallpaper) { add("wallpaper") }
            default:
                guard let section = LuskoPanelSections.all.first(where: { $0.id == sectionID }),
                      let item = LuskoNavCatalog.item(forFeature: section.featureID) else { continue }
                if item.id == LegacyMap.monitorID {
                    noteMonitor(isShown: shown(section.visibilityKey))
                } else if item.supportedPlacements.contains(.inMenu), wanted(item.id, key: section.visibilityKey) {
                    add(item.id)
                }
            }
        }
        if let slot = monitorSlot, !monitorShown { rows.remove(at: slot) }

        // Own icon wins, and so does Player's pill.
        var own = Set(ownIconIDs(in: defaults))
        for entry in aliasedMenuBarApps(defaults) {
            if let id = LuskoMenuBarTools.toolID(fromEntry: entry),
               let item = LuskoNavCatalog.item(forLegacyToolID: id) { own.insert(item.id) }
        }
        return rows.filter { !own.contains($0) }
    }

    /// `luskoMenuBarApps` with the Organizer alias applied (read only).
    private static func aliasedMenuBarApps(_ defaults: UserDefaults) -> [String] {
        (defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? []).map {
            $0 == LuskoMenuBarTools.entry(forToolID: LuskoOrganizerFilerMigration.oldFeatureID)
                ? LuskoMenuBarTools.entry(forToolID: LuskoOrganizerFilerMigration.filerFeatureID) : $0
        }
    }

    // MARK: Legacy keys

    /// What the old panel knew. Upstream's section ids and tile keys are
    /// transcribed here because `PanelLayout.swift` is SwiftUI and not in the
    /// test binary; `LuskoNavTests` pins them against `DefaultsKey`.
    enum LegacyMap {
        static let monitorID = "systemMonitor"

        /// `PanelSectionID.upstreamCases`, in order.
        static let upstreamSections = ["keepAwake", "brightness", "mixer", "system", "network", "disk",
                                       "power", "fanControl", "utilities", "controls", "toggles", "wallpaper"]
        /// `PanelSectionID.canonicalInsertAfter`.
        static let canonicalInsertAfter = ["disk": "network", "controls": "utilities", "brightness": "keepAwake"]

        struct Tile { let item: String; let keys: [String] }

        /// The Utilities grid, in legacy order. Scratchpad's tile is its own key.
        static let utilityTiles: [Tile] = [
            Tile(item: "cleaningMode", keys: [DefaultsKey.panelUtilityCleaning]),
            Tile(item: "urlCleaner", keys: [DefaultsKey.panelUtilityURLCleaner]),
            Tile(item: "uninstaller", keys: [DefaultsKey.panelUtilityUninstaller]),
            Tile(item: "cleaner", keys: [DefaultsKey.panelUtilityCleaner]),
            Tile(item: "homebrew", keys: [DefaultsKey.panelUtilityHomebrew]),
            Tile(item: "appUpdates", keys: [DefaultsKey.panelUtilityAppUpdates]),
            Tile(item: "mediaTools", keys: [DefaultsKey.panelUtilityMedia]),
            Tile(item: "clipboardHistory", keys: [DefaultsKey.panelUtilityClipboard]),
            Tile(item: "windowLayout", keys: [DefaultsKey.panelUtilityWindowLayout]),
            Tile(item: "screenOCR", keys: [DefaultsKey.panelUtilityScreenOCR]),
            Tile(item: "screenshot", keys: [DefaultsKey.panelUtilityScreenshot]),
            Tile(item: "quickLauncher", keys: [DefaultsKey.panelUtilityQuickLauncher]),
            Tile(item: "colorPicker", keys: [DefaultsKey.panelUtilityColorPicker]),
            Tile(item: "cameraPreview", keys: [DefaultsKey.panelUtilityCameraPreview]),
            Tile(item: "scratchpad", keys: [DefaultsKey.panelUtilityScratchpad]),
            Tile(item: "commandBar", keys: [DefaultsKey.panelUtilityCommandBar]),
            Tile(item: "screenRecorder", keys: [DefaultsKey.panelUtilityScreenRecorder]),
        ]

        /// The Controls grid, in legacy order. Dock clicks are three tiles.
        static let controlTiles: [Tile] = [
            Tile(item: "scrollInverter", keys: [DefaultsKey.panelControlMouseScroll]),
            Tile(item: "focusFollowsMouse", keys: [DefaultsKey.panelControlFocusFollowsMouse]),
            Tile(item: "mouseNavigation", keys: [DefaultsKey.panelControlMouseNavigation]),
            Tile(item: "switcher", keys: [DefaultsKey.panelControlSwitcher]),
            Tile(item: "dockPreview", keys: [DefaultsKey.panelControlDockPreview]),
            Tile(item: "finderCutPaste", keys: [DefaultsKey.panelControlCutPaste]),
            Tile(item: "autoQuit", keys: [DefaultsKey.panelControlAutoQuit]),
            Tile(item: "shelf", keys: [DefaultsKey.panelControlShelf]),
            Tile(item: "windowMaximizer", keys: [DefaultsKey.panelControlWindowMaximize]),
            Tile(item: "keyboardDebounce", keys: [DefaultsKey.panelControlKeyDebounce]),
            Tile(item: "dockClick", keys: [DefaultsKey.panelControlDockClick,
                                           DefaultsKey.panelControlDockClickHide,
                                           DefaultsKey.panelControlDockClickCycle]),
            Tile(item: "middleClick", keys: [DefaultsKey.panelControlMiddleClick]),
            Tile(item: "textSnippets", keys: [DefaultsKey.panelControlTextSnippets]),
            Tile(item: "superKey", keys: [DefaultsKey.panelControlSuperKey]),
            Tile(item: "radialMenu", keys: [DefaultsKey.panelControlRadialMenu]),
            Tile(item: "mouseButtonShortcuts", keys: [DefaultsKey.panelControlMouseButtonShortcuts]),
            Tile(item: "mouseAcceleration", keys: [DefaultsKey.panelControlMouseAcceleration]),
            Tile(item: "linearScroll", keys: [DefaultsKey.panelControlLinearScroll]),
            Tile(item: "mouseClickDebounce", keys: [DefaultsKey.panelControlMouseClickDebounce]),
            Tile(item: "spacesOrder", keys: [DefaultsKey.panelControlSpacesOrder]),
            Tile(item: "notch", keys: [DefaultsKey.panelControlNotch]),
        ]

        /// The old show/hide key that maps 1:1 to an item, if there is one.
        static func visibilityKey(for item: LuskoNavItem) -> String? {
            switch item.id {
            case "keepAwake": return DefaultsKey.panelShowKeepAwake
            case "brightness": return DefaultsKey.panelShowBrightness
            case "mixer": return DefaultsKey.monitorShowMixer
            case "wallpaper": return DefaultsKey.panelShowWallpaper
            case "quickToggles": return DefaultsKey.panelShowToggles
            case monitorID, "mixerConfig": return nil
            default: break
            }
            if let section = LuskoPanelSections.all.first(where: { item.members.contains($0.featureID) }) {
                return section.visibilityKey
            }
            for tile in utilityTiles + controlTiles where tile.item == item.id && tile.keys.count == 1 {
                return tile.keys[0]
            }
            return nil
        }
    }
}
