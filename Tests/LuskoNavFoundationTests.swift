// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// IA restructure T0: the nav catalog, the menu placement lists and the defaults
// migration. Fixtures are real UserDefaults suites; expected values are written
// out by hand, not derived from the code under test.

import Foundation

enum LuskoNavFoundationTests {
    static func run(_ suite: TestSuite) {
        catalog(suite)
        legacyKeysPinned(suite)
        defaultsAndBackup(suite)
        migrationFresh(suite)
        migrationInstalledGate(suite)
        migrationHiddenSections(suite)
        migrationReorderedSections(suite)
        migrationToolIcons(suite)
        migrationOrganizerAlias(suite)
        migrationTiles(suite)
        migrationExplicitSections(suite)
        migrationSecondRun(suite)
        migrationNeverTouchesLegacyKeys(suite)
        placement(suite)
        pruneStale(suite)
        appLaunch(suite)
    }

    // MARK: Fixtures

    private static func fixture(_ name: String) -> (defaults: UserDefaults, domain: String, done: () -> Void) {
        let domain = "vorss.tests.nav-foundation-\(name)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        return (defaults, domain, { defaults.removePersistentDomain(forName: domain) })
    }

    private static let everythingInstalled: (String) -> Bool = { _ in true }

    private static func migrated(_ f: (defaults: UserDefaults, domain: String, done: () -> Void),
                                 installed: @escaping (String) -> Bool = everythingInstalled) -> [String] {
        LuskoMenuPlacement.migrateIfNeeded(in: f.defaults, persistentDomain: f.domain, isInstalled: installed)
        return f.defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? ["<not written>"]
    }

    /// The default placement of the sections, in the order the legacy layout shows them with nothing changed.
    /// Nine rows, the curated set: track C narrowed this from sixteen (every section the old strip
    /// showed). A section outside the set comes back only when its show key was switched on by hand.
    private static let untouched = ["keepAwake", "brightness", "mixer", "systemMonitor", "clipboardHistory", "scratchpad",
                                    "cameraMic", "cloudMount", "downloader"]

    // MARK: Catalog

    private static func catalog(_ suite: TestSuite) {
        suite.expect(LuskoNavHealth.isNotReady(itemID: "superKey", missesPermission: false,
                                               superKeyFailure: .systemRefused),
                     "LuskoNavHealth: a refused key mapping is not On")
        suite.expect(!LuskoNavHealth.isNotReady(itemID: "superKey", missesPermission: false, superKeyFailure: nil),
                     "LuskoNavHealth: a mapped Super key is On")
        suite.expect(!LuskoNavHealth.isNotReady(itemID: "keyboardDebounce", missesPermission: false,
                                                superKeyFailure: .systemRefused),
                     "LuskoNavHealth: the refusal is Super key's alone")
        suite.expect(LuskoNavHealth.isNotReady(itemID: "bluetoothSleep", missesPermission: false,
                                               superKeyFailure: nil, bluetoothRefused: true)
                        && !LuskoNavHealth.isNotReady(itemID: "bluetoothSleep", missesPermission: false,
                                                      superKeyFailure: nil, bluetoothRefused: false)
                        && !LuskoNavHealth.isNotReady(itemID: "keepAwake", missesPermission: false,
                                                      superKeyFailure: nil, bluetoothRefused: true),
                     "LuskoNavHealth: Bluetooth sleep with access refused is not On")
        suite.expect(LuskoAppLaunch.requestedID(in: ["Lusko"] + LuskoAppLaunch.arguments(opening: "flash")) == "flash"
                        && LuskoAppLaunch.requestedID(in: ["Lusko"]) == nil
                        && LuskoAppLaunch.requestedID(in: ["Lusko", "--open-app"]) == nil,
                     "LuskoAppLaunch: a relaunch carries the window to reopen")
        suite.expect(LuskoNavHealth.notReadyText("Not ready.", needsSentence: " Needs Accessibility.",
                                                 missesPermission: false) == "Not ready.",
                     "LuskoNavHealth: a granted permission is not asked for again")
        suite.expect(LuskoNavHealth.notReadyText("Not ready.", needsSentence: " Needs Accessibility.",
                                                 missesPermission: true) == "Not ready. Needs Accessibility.",
                     "LuskoNavHealth: a missing permission is named")
        let n = "LuskoNavCatalog"
        suite.expect(LuskoNavCatalog.integrityProblems().isEmpty,
                     "\(n): every AppFeature belongs to exactly one item (\(LuskoNavCatalog.integrityProblems()))")
        // The check itself discriminates: a new upstream case, a double claim and a stray member all show.
        let features = AppFeature.allCases.map(\.rawValue)
        suite.expect(LuskoNavCatalog.integrityProblems(features: features + ["brandNewUpstreamCase"])
                        == ["feature brandNewUpstreamCase belongs to no item"],
                     "\(n): a new AppFeature case with no item fails loudly")
        let doubled = LuskoNavCatalog.all + [LuskoNavItem(id: "dup", title: "Dup", symbolName: "x", kind: .utility,
                                                           category: .files, members: ["shelf"], primary: "shelf",
                                                           defaultPlacement: .off, supportedPlacements: [])]
        suite.expect(LuskoNavCatalog.integrityProblems(items: doubled) == ["feature shelf is in both shelf and dup"],
                     "\(n): a feature claimed twice fails loudly")
        let stray = LuskoNavCatalog.all + [LuskoNavItem(id: "ghost", title: "Ghost", symbolName: "x", kind: .utility,
                                                         category: .files, members: ["ghostFeature"], primary: "ghostFeature",
                                                         defaultPlacement: .off, supportedPlacements: [])]
        suite.expect(LuskoNavCatalog.integrityProblems(items: stray) == ["ghost: ghostFeature is not an AppFeature"],
                     "\(n): an item naming a feature that does not exist fails loudly")

        suite.expect(LuskoNavCatalog.all.count == 86, "\(n): 86 items (got \(LuskoNavCatalog.all.count))")
        suite.expect(LuskoNavCategory.navigable.count == 10, "\(n): ten sidebar categories")
        suite.expect(LuskoNavCatalog.items(in: .gear).map(\.id) == ["mixerConfig"], "\(n): Lusko Config sits under the gear")

        for id in ["writer", "measure", "capturePlus", "mediaTools", "downloader", "flash", "folderRules", "float",
                   "player", "scratchpad", "clipboardHistory", "clipboardOrganizer"] {
            suite.expect(LuskoNavCatalog.item(forID: id)?.kind == .app, "\(n): \(id) is an app")
        }
        suite.expect(LuskoNavCatalog.item(forID: "shelf")?.kind == .utility, "\(n): Shelf is a utility")
        // WEB-PORTAL-REDESIGN §0: Web Portal is only its settings page; each site is its own icon or menu row.
        let portal = LuskoNavCatalog.item(forID: "webPortal")
        suite.expect(portal?.kind == .utility && portal?.supportedPlacements == [],
                     "\(n): Web Portal is a utility with no menu bar placement of its own")
        suite.expect(LuskoNavCatalog.item(forID: "systemMonitor")?.kind == .monitor, "\(n): System Monitor is the monitor")
        suite.expect(LuskoNavCatalog.item(forID: "processes") == nil
                        && LuskoNavCatalog.item(forFeature: "processes")?.id == "systemMonitor",
                     "\(n): Processes is only a monitor tab")
        for feature in ["monitorCPU", "monitorGPU", "monitorMemory", "monitorNetwork", "monitorDisk", "monitorPower",
                        "connectedDevices", "fanControl", "killProcess", "portManager"] {
            suite.expect(LuskoNavCatalog.item(forFeature: feature)?.id == "systemMonitor",
                         "\(n): \(feature) is part of System Monitor")
        }
        let notch = LuskoNavCatalog.item(forID: "notch")
        suite.expect(notch?.members.count == 13 && notch?.primary == "notch",
                     "\(n): Dynamic Island groups the island and its 12 extensions")
        suite.expect(LuskoNavCatalog.item(forFeature: "notchMascot")?.id == "notch", "\(n): an extension maps to the island")
        suite.expect(LuskoNavCatalog.item(forID: "systemMonitor")?.supportedPlacements == [.inMenu, .off],
                     "\(n): System Monitor offers only In Lusko menu and Off")
        suite.expect(LuskoNavCatalog.item(forID: "mixerConfig")?.supportedPlacements.isEmpty == true,
                     "\(n): Lusko Config has no menu bar picker")
        suite.expect(LuskoNavCatalog.all.filter { $0.defaultPlacement == .inMenu }.map(\.id).sorted()
                        == ["brightness", "cameraMic", "clipboardHistory", "cloudMount", "convert", "downloader", "editFile", "jotCalc", "keepAwake", "meetingNotes", "mixer", "scratchpad", "systemMonitor"],
                     "\(n): the curated Lusko menu set")
        suite.expect(LuskoNavCatalog.legacyToolID(for: LuskoNavCatalog.item(forID: "mixerConfig")!) == "config"
                        && LuskoNavCatalog.item(forLegacyToolID: "config")?.id == "mixerConfig"
                        && LuskoNavCatalog.legacyToolID(for: LuskoNavCatalog.item(forID: "downloader")!) == "downloader",
                     "\(n): a legacy tool id and an item id resolve to each other")
    }

    private static func legacyKeysPinned(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.LegacyMap"
        suite.expect(LuskoMenuPlacement.LegacyMap.upstreamSections
                        == ["keepAwake", "brightness", "mixer", "system", "network", "disk", "power", "fanControl",
                            "utilities", "controls", "toggles", "wallpaper"],
                     "\(n): upstream's twelve section ids, in order")
        suite.expect(DefaultsKey.panelShowKeepAwake == "panelShowKeepAwake" && DefaultsKey.monitorShowMixer == "monitorShowMixer"
                        && DefaultsKey.panelControlShelf == "panelControlShelf"
                        && DefaultsKey.panelUtilityClipboard == "panelUtilityClipboard"
                        && DefaultsKey.panelUtilityScratchpad == "panelUtilityScratchpad",
                     "\(n): the legacy key spellings the migration reads")
        for tile in LuskoMenuPlacement.LegacyMap.utilityTiles + LuskoMenuPlacement.LegacyMap.controlTiles {
            suite.expect(LuskoNavCatalog.item(forID: tile.item) != nil && !tile.keys.isEmpty,
                         "\(n): tile \(tile.item) names a real item")
        }
        suite.expect(LuskoMenuPlacement.LegacyMap.utilityTiles.count == 17 && LuskoMenuPlacement.LegacyMap.controlTiles.count == 21,
                     "\(n): 17 utility tiles and 21 control tiles")
    }

    // MARK: Keys and backup

    private static func defaultsAndBackup(_ suite: TestSuite) {
        let n = "LuskoNavDefaults"
        suite.expect(LuskoNavDefaults.menuItems == "mixer.menuItems"
                        && LuskoNavDefaults.menuPlacementVersion == "mixer.menuPlacement.version"
                        && LuskoNavDefaults.favorites == "mixer.nav.favorites"
                        && LuskoNavDefaults.lastItem == "mixer.nav.lastItem"
                        && LuskoNavDefaults.monitorTab == "mixer.systemMonitor.tab"
                        && LuskoNavDefaults.monitorMenuTab == "mixer.systemMonitor.menuTab",
                     "\(n): key names are the plan's")
        let registered = Defaults.registeredDefaults
        suite.expect((registered[LuskoNavDefaults.favorites] as? [String])?.isEmpty == true
                        && registered[LuskoNavDefaults.monitorTab] as? String == "cpu"
                        && registered[LuskoNavDefaults.monitorMenuTab] as? String == "cpu",
                     "\(n): favorites empty, both monitor tabs cpu, registered through the registry")
        suite.expect(registered[LuskoNavDefaults.menuItems] == nil && registered[LuskoNavDefaults.menuPlacementVersion] == nil
                        && registered[LuskoNavDefaults.lastItem] == nil,
                     "\(n): menuItems, stamp and lastItem are not registered, so absence still means 'not migrated'")
        let export = SettingsBackupSupport.exportKeys()
        for key in [LuskoNavDefaults.menuItems, LuskoNavDefaults.menuPlacementVersion, LuskoNavDefaults.favorites,
                    LuskoNavDefaults.lastItem, LuskoNavDefaults.monitorTab, LuskoNavDefaults.monitorMenuTab,
                    DefaultsKey.luskoMenuBarApps] {
            suite.expect(export.contains(key), "\(n): \(key) is in a settings backup export")
        }
        let payload = SettingsBackupSupport.payload(appVersion: "t") { key in
            key == LuskoNavDefaults.menuItems ? ["keepAwake", "downloader"] : nil
        }
        let restored = SettingsBackupSupport.sanitizedSettings(from: payload)
        suite.expect(restored?[LuskoNavDefaults.menuItems] as? [String] == ["keepAwake", "downloader"],
                     "\(n): menu rows survive an export and an import")

        let f = fixture("favorites"); defer { f.done() }
        LuskoNavDefaults.setFavoriteIDs(["shelf", "downloader", "shelf", "nonsense"], in: f.defaults)
        suite.expect(LuskoNavDefaults.favoriteIDs(in: f.defaults) == ["shelf", "downloader"],
                     "\(n): favourites keep order, drop duplicates and unknown ids")
    }

    // MARK: Migration

    private static func migrationFresh(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(fresh install)"
        let f = fixture("fresh"); defer { f.done() }
        suite.expect(f.defaults.object(forKey: LuskoNavDefaults.menuItems) == nil, "\(n): starts with no rows")
        suite.expect(migrated(f) == untouched, "\(n): the legacy layout with nothing changed, in canonical order (got \(migrated(f)))")
        suite.expect(f.defaults.integer(forKey: LuskoNavDefaults.menuPlacementVersion) == 2, "\(n): the stamp is 2")
    }

    private static func migrationInstalledGate(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(installed gate)"
        let f = fixture("gate"); defer { f.done() }
        // Volume mixer, Brightness, Clipboard and Scratchpad only come in when installed.
        let rows = migrated(f) { !["mixer", "audioPriority", "brightness", "clipboardHistory", "scratchpad"].contains($0) }
        // Track C: five rows, was twelve (the untouched sections outside the curated set no longer join).
        suite.expect(rows == ["keepAwake", "systemMonitor", "cameraMic", "cloudMount", "downloader"],
                     "\(n): uninstalled curated items stay out (got \(rows))")
        let g = fixture("gate2"); defer { g.done() }
        let audioOnly = migrated(g) { $0 != "mixer" }
        suite.expect(audioOnly.contains("audioPriority") && !audioOnly.contains("mixer"),
                     "\(n): the Lusko section becomes Audio priority when only that is installed")
    }

    private static func migrationHiddenSections(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(hidden sections)"
        let f = fixture("hidden"); defer { f.done() }
        f.defaults.set(false, forKey: DefaultsKey.panelShowKeepAwake)
        f.defaults.set(false, forKey: DefaultsKey.panelShowWallpaper)
        f.defaults.set(false, forKey: DefaultsKey.panelShowUtilities)
        f.defaults.set(false, forKey: "mixer.panelShow.float")
        f.defaults.set(false, forKey: DefaultsKey.monitorShowSystem)  // one monitor section hidden: the monitor stays
        let rows = migrated(f)
        // Track C: six rows, was eleven (untouched sections outside the curated set no longer join).
        suite.expect(rows == ["brightness", "mixer", "systemMonitor", "cameraMic", "cloudMount", "downloader"],
                     "\(n): hidden sections stay out, the grid hidden takes its curated tiles with it (got \(rows))")

        let g = fixture("monitorOff"); defer { g.done() }
        for key in [DefaultsKey.monitorShowSystem, DefaultsKey.monitorShowNetwork, DefaultsKey.monitorShowDisk,
                    DefaultsKey.monitorShowPower, DefaultsKey.panelShowFanControl, "mixer.panelShow.processes"] {
            g.defaults.set(false, forKey: key)
        }
        suite.expect(!migrated(g).contains("systemMonitor"), "\(n): System Monitor is out only when all six monitor sections were hidden")
    }

    private static func migrationReorderedSections(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(reordered sections)"
        let f = fixture("reorder"); defer { f.done() }
        f.defaults.set("wallpaper,mixer.panel/downloader,fanControl,keepAwake", forKey: DefaultsKey.panelSectionOrder)
        let rows = migrated(f)
        // downloader, then fanControl opens the monitor slot, keepAwake, and the rest in canonical order.
        // Track C: nine rows, was sixteen; Wallpaper was only reordered, never switched on, so it stays out.
        suite.expect(rows == ["downloader", "systemMonitor", "keepAwake", "brightness", "mixer",
                              "clipboardHistory", "scratchpad", "cameraMic", "cloudMount"],
                     "\(n): rows follow the saved order and the monitor sits where its first section was (got \(rows))")
    }

    private static func migrationToolIcons(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(tool icons)"
        let f = fixture("tools"); defer { f.done() }
        f.defaults.set(["com.apple.Safari", "tool:downloader", "tool:cloudMount"], forKey: DefaultsKey.luskoMenuBarApps)
        let rows = migrated(f)
        suite.expect(!rows.contains("downloader") && !rows.contains("cloudMount") && rows.contains("cameraMic"),
                     "\(n): an item with its own icon is not also a row")
        suite.expect(f.defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == ["com.apple.Safari", "tool:downloader", "tool:cloudMount"],
                     "\(n): the icon list itself is untouched")
        suite.expect(LuskoMenuPlacement.mode(for: "downloader", in: f.defaults) == .ownIcon
                        && LuskoMenuPlacement.mode(for: "cameraMic", in: f.defaults) == .inMenu,
                     "\(n): the placement answers agree")

        let g = fixture("pill"); defer { g.done() }
        g.defaults.set(true, forKey: LuskoPlayerDefaults.pillEnabledKey)
        g.defaults.set(["player"], forKey: LuskoNavDefaults.menuItems)  // already present: migration must not run
        suite.expect(LuskoMenuPlacement.mode(for: "player", in: g.defaults) == .ownIcon,
                     "\(n): Player's pill makes it an own icon even if a row names it")
    }

    private static func migrationOrganizerAlias(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(organizer alias)"
        let f = fixture("alias"); defer { f.done() }
        f.defaults.set("mixer.panel/aiOrganizer,keepAwake", forKey: DefaultsKey.panelSectionOrder)
        // Filer is outside the curated rows (track C), so it needs the old section's switch, set by hand.
        f.defaults.set(true, forKey: "mixer.panelShow.aiOrganizer")
        let rows = migrated(f)
        suite.expect(rows.first == "folderRules" && rows.filter { $0 == "folderRules" }.count == 1,
                     "\(n): the old Organizer slot and switch are Filer's (got \(rows))")
        let h = fixture("aliasUntouched"); defer { h.done() }
        h.defaults.set("mixer.panel/aiOrganizer,keepAwake", forKey: DefaultsKey.panelSectionOrder)
        suite.expect(!migrated(h).contains("folderRules"), "\(n): an Organizer only showing by default stays out")

        let g = fixture("aliasIcon"); defer { g.done() }
        g.defaults.set(["tool:aiOrganizer"], forKey: DefaultsKey.luskoMenuBarApps)
        suite.expect(!migrated(g).contains("folderRules"), "\(n): a saved Organizer icon counts as Filer's own icon")
        suite.expect(g.defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == ["tool:aiOrganizer"],
                     "\(n): and the saved list is left as it was")
    }

    private static func migrationTiles(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(tiles)"
        let f = fixture("tiles"); defer { f.done() }
        // An untouched registered default is not a choice.
        // The process-wide registration domain is what the app itself registers; suites see it too.
        UserDefaults.standard.register(defaults: Defaults.registeredDefaults)
        suite.expect(f.defaults.bool(forKey: DefaultsKey.panelControlShelf) && f.defaults.bool(forKey: DefaultsKey.panelUtilityHomebrew)
                        && f.defaults.persistentDomain(forName: f.domain)?[DefaultsKey.panelControlShelf] == nil,
                     "\(n): the Shelf and Homebrew tiles are on by registered default only")
        f.defaults.set(true, forKey: DefaultsKey.panelControlMiddleClick)
        f.defaults.set(true, forKey: DefaultsKey.panelControlDockClickCycle)
        f.defaults.set(false, forKey: DefaultsKey.panelUtilityClipboard)
        f.defaults.set(true, forKey: DefaultsKey.panelUtilityURLCleaner)
        let rows = migrated(f)
        // Track C: eleven rows, was eighteen (untouched sections outside the curated set no longer join).
        suite.expect(rows == ["keepAwake", "brightness", "mixer", "systemMonitor", "urlCleaner", "scratchpad",
                              "dockClick", "middleClick", "cameraMic", "cloudMount", "downloader"],
                     "\(n): explicit true tiles join, a registered default does not, explicit false removes a curated tile (got \(rows))")
    }

    /// Track C: a section outside the curated set joins only when its show key was switched on by hand.
    private static func migrationExplicitSections(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(explicit sections)"
        let f = fixture("explicit"); defer { f.done() }
        f.defaults.set(true, forKey: DefaultsKey.panelShowWallpaper)
        f.defaults.set(true, forKey: DefaultsKey.panelShowToggles)
        f.defaults.set(true, forKey: "mixer.panelShow.float")
        let rows = migrated(f)
        suite.expect(rows == ["keepAwake", "brightness", "mixer", "systemMonitor", "clipboardHistory", "scratchpad",
                              "quickToggles", "wallpaper", "cameraMic", "float", "cloudMount", "downloader"],
                     "\(n): switched-on sections join the curated rows at their old place (got \(rows))")
        suite.expect(!rows.contains("measure") && !rows.contains("writer") && !rows.contains("folderRules"),
                     "\(n): sections only showing by default stay out")

        let g = fixture("explicitOff"); defer { g.done() }
        g.defaults.set(false, forKey: "mixer.panelShow.downloader")
        suite.expect(!migrated(g).contains("downloader"), "\(n): a curated section switched off by hand stays out")
    }

    private static func migrationSecondRun(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(second run)"
        let f = fixture("twice"); defer { f.done() }
        let first = migrated(f)
        f.defaults.set(false, forKey: DefaultsKey.panelShowKeepAwake)
        f.defaults.set("wallpaper", forKey: DefaultsKey.panelSectionOrder)
        suite.expect(migrated(f) == first, "\(n): a second run changes nothing, whatever the legacy keys now say")

        let g = fixture("existing"); defer { g.done() }
        g.defaults.set(["shelf"], forKey: LuskoNavDefaults.menuItems)
        suite.expect(migrated(g) == ["shelf"] && g.defaults.integer(forKey: LuskoNavDefaults.menuPlacementVersion) == 2,
                     "\(n): existing rows are never overwritten (an installed one is kept), and the profile is stamped")
    }

    private static func migrationNeverTouchesLegacyKeys(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.migrate(old keys kept)"
        let f = fixture("keep"); defer { f.done() }
        let legacy: [String: Any] = [
            DefaultsKey.panelSectionOrder: "wallpaper,mixer.panel/aiOrganizer,keepAwake",
            DefaultsKey.panelShowKeepAwake: false,
            DefaultsKey.monitorShowDisk: false,
            DefaultsKey.panelControlShelf: true,
            DefaultsKey.panelUtilityClipboard: false,
            DefaultsKey.luskoMenuBarApps: ["com.apple.Safari", "tool:aiOrganizer", "tool:downloader"],
            DefaultsKey.panelCollapsedSections: "mixer.panel/aiOrganizer",
            "mixer.panelShow.float": false,
        ]
        for (key, value) in legacy { f.defaults.set(value, forKey: key) }
        _ = migrated(f)
        let after = f.defaults.persistentDomain(forName: f.domain) ?? [:]
        for (key, value) in legacy {
            suite.expect((after[key] as? NSObject)?.isEqual(value) == true, "\(n): \(key) is exactly as the user left it")
        }
        suite.expect(Set(after.keys) == Set(legacy.keys).union([LuskoNavDefaults.menuItems, LuskoNavDefaults.menuPlacementVersion]),
                     "\(n): the only keys written are the two new ones (got \(Set(after.keys).subtracting(legacy.keys)))")
    }

    // MARK: Placement

    /// A profile migrated by the first build of the migration held a row for Wallpaper (default Off) while
    /// it was not installed, so installing it from Available showed "In Lusko menu". Placement version 2
    /// prunes such rows once; a curated item keeps its row, so it comes back where it was.
    private static func pruneStale(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement.pruneStaleRows"
        let f = fixture("pruneStale"); defer { f.done() }
        let stale = ["keepAwake", "wallpaper", "downloader", "measure", "noSuchItem"]
        f.defaults.set(stale, forKey: LuskoNavDefaults.menuItems)
        f.defaults.set(1, forKey: LuskoNavDefaults.menuPlacementVersion)
        let installed: Set<String> = ["keepAwake", "measure"]
        suite.expect(LuskoNavCatalog.item(forID: "wallpaper")?.defaultPlacement == .off
                        && LuskoNavCatalog.item(forID: "downloader")?.defaultPlacement == .inMenu
                        && LuskoNavCatalog.item(forID: "measure")?.defaultPlacement == .off,
                     "\(n): fixture facts: Wallpaper and Measure default Off, Downloader In Lusko menu")
        LuskoMenuPlacement.migrateIfNeeded(in: f.defaults, persistentDomain: f.domain, isInstalled: { installed.contains($0) })
        suite.expect(f.defaults.stringArray(forKey: LuskoNavDefaults.menuItems) == ["keepAwake", "downloader", "measure", "noSuchItem"],
                     "\(n): the uninstalled Off-by-default row goes; curated, installed and unknown rows stay")
        // Installing Wallpaper afterwards: it is not In Lusko menu.
        suite.expect(LuskoMenuPlacement.mode(for: "wallpaper", in: f.defaults) == .off,
                     "\(n): Wallpaper installed later shows Off")
        suite.expect(f.defaults.integer(forKey: LuskoNavDefaults.menuPlacementVersion) == 2, "\(n): stamped 2")
        // Once: a row the user adds afterwards for an uninstalled item is not pruned again.
        f.defaults.set(["keepAwake", "wallpaper"], forKey: LuskoNavDefaults.menuItems)
        LuskoMenuPlacement.migrateIfNeeded(in: f.defaults, persistentDomain: f.domain, isInstalled: { installed.contains($0) })
        suite.expect(f.defaults.stringArray(forKey: LuskoNavDefaults.menuItems) == ["keepAwake", "wallpaper"],
                     "\(n): runs once per profile")
    }

    private static func placement(_ suite: TestSuite) {
        let n = "LuskoMenuPlacement"
        let f = fixture("place"); defer { f.done() }
        func set(_ mode: LuskoMenuPlacementMode, _ id: String) -> Bool {
            LuskoMenuPlacement.set(mode, for: id, in: f.defaults, persistentDomain: f.domain)
        }
        suite.expect(LuskoMenuPlacement.mode(for: "shelf", in: f.defaults) == .off, "\(n): an unplaced item is Off")
        suite.expect(set(.inMenu, "shelf") && LuskoMenuPlacement.mode(for: "shelf", in: f.defaults) == .inMenu,
                     "\(n): In Lusko menu")
        suite.expect(f.defaults.bool(forKey: DefaultsKey.panelControlShelf), "\(n): mirrored to the legacy tile key")
        suite.expect(set(.ownIcon, "shelf") && LuskoMenuPlacement.mode(for: "shelf", in: f.defaults) == .ownIcon
                        && !LuskoMenuPlacement.menuItemIDs(in: f.defaults).contains("shelf")
                        && f.defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps)?.contains("tool:shelf") == true,
                     "\(n): Own icon moves it out of the menu and into the icon list")
        suite.expect(!f.defaults.bool(forKey: DefaultsKey.panelControlShelf), "\(n): and the legacy tile goes off")
        suite.expect(set(.off, "shelf") && LuskoMenuPlacement.mode(for: "shelf", in: f.defaults) == .off
                        && f.defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == [],
                     "\(n): Off clears both")
        _ = set(.inMenu, "downloader"); _ = set(.inMenu, "shelf")
        suite.expect(LuskoMenuPlacement.menuItemIDs(in: f.defaults).suffix(2) == ["downloader", "shelf"],
                     "\(n): menu rows keep the order they were added in")
        suite.expect(set(.inMenu, "keepAwake") && f.defaults.bool(forKey: DefaultsKey.panelShowKeepAwake),
                     "\(n): a panel section's show key mirrors too")
        _ = set(.off, "downloader")
        suite.expect(f.defaults.object(forKey: "mixer.panelShow.downloader") as? Bool == false,
                     "\(n): and a Lusko section's")

        suite.expect(!set(.ownIcon, "systemMonitor") && LuskoMenuPlacement.mode(for: "systemMonitor", in: f.defaults) == .inMenu,
                     "\(n): System Monitor refuses an own icon")
        suite.expect(!set(.inMenu, "mixerConfig") && !set(.inMenu, "noSuchItem"), "\(n): no picker items and unknown ids are refused")

        // Own icon wins when an item is in both lists.
        f.defaults.set(["tool:float"], forKey: DefaultsKey.luskoMenuBarApps)
        f.defaults.set(["float"], forKey: LuskoNavDefaults.menuItems)
        suite.expect(LuskoMenuPlacement.mode(for: "float", in: f.defaults) == .ownIcon, "\(n): Own icon wins over a row")

        // A legacy entry under an older tool id is the same item.
        f.defaults.set(["tool:config"], forKey: DefaultsKey.luskoMenuBarApps)
        suite.expect(LuskoMenuPlacement.ownIconIDs(in: f.defaults).contains("mixerConfig"),"\(n): tool:config is Lusko Config")

        // Player's own icon is its pill.
        let p = fixture("player"); defer { p.done() }
        suite.expect(LuskoMenuPlacement.set(.ownIcon, for: "player", in: p.defaults, persistentDomain: p.domain)
                        && p.defaults.bool(forKey: LuskoPlayerDefaults.pillEnabledKey)
                        && LuskoMenuPlacement.mode(for: "player", in: p.defaults) == .ownIcon
                        && p.defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) == [],
                     "\(n): Player's own icon is the pill, and nothing is added to the icon list")
        suite.expect(LuskoMenuPlacement.set(.off, for: "player", in: p.defaults, persistentDomain: p.domain)
                        && !p.defaults.bool(forKey: LuskoPlayerDefaults.pillEnabledKey)
                        && LuskoMenuPlacement.mode(for: "player", in: p.defaults) == .off,
                     "\(n): Off hides the pill")

        // set() seeds the rows first, so a later launch cannot skip the migration.
        let s = fixture("seed"); defer { s.done() }
        s.defaults.set(false, forKey: DefaultsKey.panelShowKeepAwake)
        _ = LuskoMenuPlacement.set(.inMenu, for: "shelf", in: s.defaults, persistentDomain: s.domain)
        suite.expect(s.defaults.integer(forKey: LuskoNavDefaults.menuPlacementVersion) == 2,
                     "\(n): the first write migrates before it edits")
    }

    // MARK: Launch

    private static func appLaunch(_ suite: TestSuite) {
        let n = "LuskoAppLaunch"
        let id = "test.launch.item"
        defer { LuskoAppLaunch.unregister(id) }
        suite.expect(!LuskoAppLaunch.canOpen(id) && !LuskoAppLaunch.open(id), "\(n): nothing registered, nothing opens")
        var opened = 0
        var available = false
        LuskoAppLaunch.register(id, .init(opening: .overlay, isAvailable: { available }, perform: { opened += 1 }))
        suite.expect(!LuskoAppLaunch.canOpen(id) && !LuskoAppLaunch.open(id) && opened == 0,
                     "\(n): an unavailable item does not open")
        available = true
        suite.expect(LuskoAppLaunch.canOpen(id) && LuskoAppLaunch.open(id) && opened == 1
                        && LuskoAppLaunch.opening(for: id) == .overlay,
                     "\(n): an available item opens once")
        LuskoAppLaunch.unregister(id)
        suite.expect(!LuskoAppLaunch.canOpen(id), "\(n): unregistered again")
    }
}
