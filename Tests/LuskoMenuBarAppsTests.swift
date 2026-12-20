// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Apps in the menu bar: list edits, slots, click routing, right-click menu and
// the persisted preference. Foundation-only; the AppKit half
// (`Live/LuskoMenuBarAppsLive.swift`) is checked in the running app.
// Expected values are hardcoded.

import Foundation

enum LuskoMenuBarAppsTests {
    typealias M = LuskoMenuBarAppsModel

    static func run(_ suite: TestSuite) {
        preference(suite)
        listEdits(suite)
        slots(suite)
        routing(suite)
        menu(suite)
        tools(suite)
        scratchpadRouting(suite)
        LuskoLaunchersTests.run(suite)  // user-built launcher icons
    }

    private static func preference(_ suite: TestSuite) {
        suite.expect((Defaults.registeredDefaults[DefaultsKey.luskoMenuBarApps] as? [String])?.isEmpty == true
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoMenuBarApps),
                     "menu bar apps: registered empty by default and part of a settings backup")
        suite.expect(DefaultsKey.luskoMenuBarApps == "mixerMenuBarApps",
                     "menu bar apps: the stored key name is stable")
    }

    private static func listEdits(_ suite: TestSuite) {
        suite.expect(M.adding("com.a", to: []) == ["com.a"], "add: first entry is appended")
        suite.expect(M.adding("com.b", to: ["com.a"]) == ["com.a", "com.b"], "add: order is append order")
        suite.expect(M.adding("com.a", to: ["com.a", "com.b"]) == ["com.a", "com.b"],
                     "add: a duplicate is not added twice")
        suite.expect(M.adding("  com.a \n", to: ["com.a"]) == ["com.a"],
                     "add: surrounding whitespace does not defeat the duplicate check")
        suite.expect(M.adding("   ", to: ["com.a"]) == ["com.a"], "add: blank input is ignored")
        suite.expect(M.adding("COM.A", to: ["com.a"]) == ["com.a", "COM.A"],
                     "add: matching is exact, not case-folded")

        suite.expect(M.removing("com.b", from: ["com.a", "com.b", "com.c"]) == ["com.a", "com.c"],
                     "remove: only the named entry goes")
        suite.expect(M.removing("com.x", from: ["com.a"]) == ["com.a"], "remove: an unknown entry is a no-op")

        let abc = ["a", "b", "c"]
        suite.expect(M.moving(at: 0, by: 1, in: abc) == ["b", "a", "c"], "move: down one")
        suite.expect(M.moving(at: 2, by: -1, in: abc) == ["a", "c", "b"], "move: up one")
        suite.expect(M.moving(at: 0, by: -1, in: abc) == abc, "move: up from the top stays put")
        suite.expect(M.moving(at: 2, by: 1, in: abc) == abc, "move: down from the bottom stays put")
        suite.expect(M.moving(at: 0, by: 9, in: abc) == ["b", "c", "a"], "move: a large delta clamps to the end")
        suite.expect(M.moving(at: 7, by: 1, in: abc) == abc, "move: an out-of-range index is a no-op")

        let alive: Set<String> = ["a", "c"]
        suite.expect(M.pruned(["a", "b", "c"], exists: { alive.contains($0) }) == ["a", "c"],
                     "prune: entries whose app is gone are dropped, order kept")
        suite.expect(M.pruned(["c", "a", "c", "", "a"], exists: { _ in true }) == ["c", "a"],
                     "prune: duplicates (first wins) and blanks are dropped")
        suite.expect(M.pruned([], exists: { _ in true }).isEmpty, "prune: empty stays empty")
    }

    private static func slots(_ suite: TestSuite) {
        let made = M.slots(for: ["com.apple.Safari", "/Users/x/Apps/Foo.app"], title: { "T:\($0)" })
        suite.expect(made.map(\.id) == ["menubar.app/com.apple.Safari", "menubar.app/|Users|x|Apps|Foo.app"],
                     "slots: ids are feature/instance with path slashes made safe, in list order")
        suite.expect(made.map(\.autosaveName)
                     == ["mixer.status.menubar.app/com.apple.Safari",
                         "mixer.status.menubar.app/|Users|x|Apps|Foo.app"],
                     "slots: autosave names are stable and unique per app")
        suite.expect(made.first?.title == "T:com.apple.Safari", "slots: the title comes from the resolver")
        suite.expect(made.map { LuskoStatusItemPlan.parse(buttonIdentifier: $0.buttonIdentifier)?.feature }
                     == ["menubar.app", "menubar.app"],
                     "slots: a click can be traced back to this feature")
        suite.expect(M.slots(for: [], title: { $0 }).isEmpty, "slots: no apps, no items")
    }

    private static func routing(_ suite: TestSuite) {
        suite.expect(M.route(.left, isRunning: false) == .launch, "click: left on a stopped app launches it")
        suite.expect(M.route(.left, isRunning: true) == .activate,
                     "click: left on a running app brings it to the front")
        suite.expect(M.route(.right, isRunning: true) == .showMenu, "click: right opens the menu")
        suite.expect(M.route(.right, isRunning: false) == .showMenu, "click: right opens the menu when stopped too")
        suite.expect(M.route(.controlLeft, isRunning: false) == .showMenu, "click: control-left is a right click")
    }

    private static func menu(_ suite: TestSuite) {
        suite.expect(M.menu(isRunning: false)
                     == [.open(title: "Open"), .showInFinder, .separator, .removeFromMenuBar, .addApp],
                     "menu: stopped app offers Open, Show in Finder, Remove, Add App")
        suite.expect(M.menu(isRunning: true).first == .open(title: "Bring to Front"),
                     "menu: a running app's first entry is Bring to Front")
        suite.expect(M.menu(isRunning: false).compactMap(\.title)
                     == ["Open", "Show in Finder", "Remove from Menu Bar", "Add App\u{2026}"],
                     "menu: titles read as specified")
    }

    // MARK: Lusko tools

    private static let dl = LuskoPanelSection(featureID: "downloader", panelSectionID: "downloader",
                                              title: "Downloader", summary: "", symbolName: "arrow.down.circle")
    private static let cam = LuskoPanelSection(featureID: "camera", panelSectionID: "cam",
                                               title: "Camera", summary: "", symbolName: "video")
    private typealias T = LuskoMenuBarTools

    private static func tools(_ suite: TestSuite) {
        suite.expect(T.entry(forToolID: "scratchpad") == "tool:scratchpad", "tools: entry id is tool:<id>")
        suite.expect(T.toolID(fromEntry: "tool:downloader") == "downloader", "tools: id parsed back from the entry")
        suite.expect(T.toolID(fromEntry: "com.apple.Safari") == nil, "tools: a bundle id is not a tool")
        suite.expect(T.toolID(fromEntry: "/Applications/tool:x.app") == nil, "tools: an app path is not a tool")
        suite.expect(T.toolID(fromEntry: "tool:") == nil, "tools: an empty tool id is not a tool")
        suite.expect(T.isToolEntry("tool:scratchpad") && !T.isToolEntry("com.tool.app"),
                     "tools: only the tool: prefix marks a tool entry")

        let catalog = T.catalog(sections: [dl, cam])
        suite.expect(catalog.first { $0.id == "scratchpad" }?.behavior == .scratchpad
                     && catalog.first { $0.id == "scratchpad" }?.symbolName == "note.text",
                     "tools: Scratchpad keeps its standalone-pad click")
        suite.expect(catalog.first { $0.id == "downloader" }?.behavior == .openApp(itemID: "downloader")
                     && catalog.first { $0.id == "downloader" }?.panel
                        == T.PanelRef(featureID: "downloader", panelSectionID: "downloader"),
                     "tools: an app opens its window and keeps its panel as the fallback")
        suite.expect(catalog.first { $0.id == "keepAwake" }?.behavior
                     == .panelSection(featureID: "keepAwake", panelSectionID: "keepAwake")
                     && catalog.first { $0.id == "brightness" }?.behavior
                        == .panelSection(featureID: "brightness", panelSectionID: "brightness")
                     && catalog.first { $0.id == "quickToggles" }?.behavior
                        == .panelSection(featureID: "quickToggles", panelSectionID: "toggles"),
                     "tools: a utility with an upstream section shows it in a popover")
        suite.expect(catalog.first { $0.id == "scrollInverter" }?.behavior == .toggle(featureID: "scrollInverter")
                     && catalog.first { $0.id == "screenshot" }?.behavior == .toggle(featureID: "screenshot"),
                     "tools: a plain utility toggles")
        suite.expect(Set(catalog.map(\.id)).count == catalog.count, "tools: every tool id is unique")
        let cameraTool = catalog.first { $0.id == "cam" }
        suite.expect(cameraTool?.legacyOnly == true && cameraTool?.title == "Camera"
                     && cameraTool?.behavior == .panelSection(featureID: "camera", panelSectionID: "cam"),
                     "tools: a section no item claims stays resolvable as legacy-only")
        suite.expect(T.catalog(sections: [dl, dl]).filter { $0.id == "downloader" }.count == 1,
                     "tools: a repeated section id is listed once")

        // Every nav item that can have an Own icon resolves to a behavior.
        let real = T.catalog()
        let ownIconItems = LuskoNavCatalog.all.filter {
            $0.supportedPlacements.contains(.ownIcon) && $0.id != LuskoMenuPlacement.playerID
        }
        suite.expect(ownIconItems.count > 60, "tools: the catalog has the expected number of own-icon items (\(ownIconItems.count))")
        let missing = ownIconItems.filter { item in !real.contains { $0.itemID == item.id } }.map(\.id)
        suite.expect(missing.isEmpty, "tools: every own-icon item has a tool (missing \(missing))")
        for item in ownIconItems {
            guard let tool = real.first(where: { $0.itemID == item.id }) else { continue }
            let ok: Bool
            switch tool.behavior {
            case .scratchpad: ok = item.id == "scratchpad"
            case .openApp(let id): ok = item.isApp && id == item.id
            case .panelSection: ok = !item.isApp
            case .toggle(let feature): ok = !item.isApp && feature == item.primary
            }
            suite.expect(ok, "tools: \(item.id) has a behavior that fits its kind")
        }
        suite.expect(!real.contains { $0.itemID == "player" || $0.itemID == "systemMonitor" && !$0.legacyOnly },
                     "tools: Player (its pill) and System Monitor have no tool of their own")

        // Entries stored by older builds keep resolving.
        let sectionless = LuskoPanelSections.all.filter { T.tool(forEntry: T.entry(forToolID: $0.panelSectionID)) == nil }
        suite.expect(LuskoPanelSections.all.count > 3 && sectionless.isEmpty,
                     "tools: every tool:<panelSectionID> entry still resolves")
        suite.expect(T.tool(forEntry: "tool:processes")?.legacyOnly == true
                     && T.tool(forEntry: "tool:config")?.legacyOnly == true
                     && T.tool(forEntry: "tool:cloudMount")?.behavior != nil,
                     "tools: the monitor's Processes and Lusko Config keep their icons")
        suite.expect(T.tool(forEntry: "tool:nope") == nil && T.tool(forEntry: "com.a") == nil,
                     "tools: unknown entries resolve to nothing")

        let all: (String) -> Bool = { _ in true }
        let onlyScratch: (String) -> Bool = { $0 == "scratchpad" }
        let addable = T.addable(to: [], sections: [dl, cam], featureAvailable: all).map(\.id)
        suite.expect(addable.contains("downloader") && addable.contains("scratchpad") && !addable.contains("cam"),
                     "tools: everything available is addable, legacy-only tools are not")
        suite.expect(!T.addable(to: ["tool:scratchpad", "com.a"], sections: [dl], featureAvailable: all)
                        .contains { $0.id == "scratchpad" }, "tools: an added tool is no longer offered")
        suite.expect(T.addable(to: [], sections: [dl, cam], featureAvailable: onlyScratch).map(\.id)
                     == ["scratchpad"], "tools: an unavailable feature's tool is not offered")
        suite.expect(T.isDrawable(entry: "tool:downloader", sections: [dl], featureAvailable: all)
                     && !T.isDrawable(entry: "tool:downloader", sections: [dl], featureAvailable: onlyScratch)
                     && !T.isDrawable(entry: "tool:gone", sections: [dl], featureAvailable: all)
                     && !T.isDrawable(entry: "com.a", sections: [dl], featureAvailable: all),
                     "tools: drawable needs a known tool with an available feature")

        suite.expect(T.route(.left) == .toggle && T.route(.right) == .showMenu && T.route(.controlLeft) == .showMenu,
                     "tools: left toggles, right and control-left open the menu")
        let downloaderTool = catalog.first { $0.id == "downloader" }!
        suite.expect(T.menu(for: downloaderTool).compactMap(\.title)
                     == ["Open Downloader", "Settings\u{2026}", "Show in menu bar", "Own icon", "In Lusko menu", "Off",
                         "Remove from Menu Bar"],
                     "tools: menu has Open, Settings, the three placement modes, Remove")
        suite.expect(T.menu(for: downloaderTool, current: .inMenu).contains(.placement(.inMenu, isCurrent: true))
                     && T.menu(for: downloaderTool, current: .inMenu).contains(.placement(.ownIcon, isCurrent: false)),
                     "tools: the current placement is the ticked one")
        suite.expect(T.menu(for: cameraTool!).compactMap(\.title) == ["Open Camera", "Settings\u{2026}", "Remove from Menu Bar"],
                     "tools: a tool with no item offers no placement modes")

        // Click on a toggle icon.
        let keys = ["a", "b"]
        suite.expect(T.toggledValues(keys: keys, isOn: { _ in false }) == ["a": true],
                     "toggle: off turns the first switch on")
        suite.expect(T.toggledValues(keys: keys, isOn: { $0 == "b" }) == ["b": false]
                     && T.toggledValues(keys: keys, isOn: { _ in true }) == ["a": false, "b": false],
                     "toggle: on turns every switch that is on off")
        suite.expect(T.toggledValues(keys: [], isOn: { _ in true }).isEmpty, "toggle: a feature with no switch writes nothing")
        suite.expect(T.isEngaged(keys: keys, isOn: { $0 == "b" }) == true && T.isEngaged(keys: keys, isOn: { _ in false }) == false
                     && T.isEngaged(keys: [], isOn: { _ in false }) == nil,
                     "toggle: engaged when any switch is on; nil (never dimmed) with no switch")
        suite.expect(AppFeature.scrollInverter.enabledKeys.first == DefaultsKey.scrollInverterEnabled
                     && T.toggledValues(keys: AppFeature.scrollInverter.enabledKeys, isOn: { _ in false })
                        == [DefaultsKey.scrollInverterEnabled: true],
                     "toggle: Reverse scroll flips its real switch")

        // Setting a mode keeps the item out of both lists at once.
        let suiteName = "com.vorssaint.tests.menubarapps.placement"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        func lists() -> (own: [String], menu: [String]) {
            (defaults.stringArray(forKey: DefaultsKey.luskoMenuBarApps) ?? [],
             defaults.stringArray(forKey: LuskoNavDefaults.menuItems) ?? [])
        }
        defaults.set(["com.a", "tool:scratchpad"], forKey: DefaultsKey.luskoMenuBarApps)
        suite.expect(LuskoMenuPlacement.set(.ownIcon, for: "downloader", in: defaults, persistentDomain: nil)
                     && lists().own == ["com.a", "tool:scratchpad", "tool:downloader"]
                     && !lists().menu.contains("downloader")
                     && LuskoMenuPlacement.mode(for: "downloader", in: defaults) == .ownIcon,
                     "placement: Own icon adds the tool entry and keeps the item out of the menu list")
        suite.expect(LuskoMenuPlacement.set(.inMenu, for: "downloader", in: defaults, persistentDomain: nil)
                     && lists().own == ["com.a", "tool:scratchpad"] && lists().menu.contains("downloader")
                     && LuskoMenuPlacement.mode(for: "downloader", in: defaults) == .inMenu,
                     "placement: In Lusko menu removes the icon and adds the row, other entries untouched")
        suite.expect(LuskoMenuPlacement.set(.ownIcon, for: "keepAwake", in: defaults, persistentDomain: nil)
                     && lists().own.contains("tool:keepAwake")
                     && LuskoMenuPlacement.set(.off, for: "keepAwake", in: defaults, persistentDomain: nil)
                     && !lists().own.contains("tool:keepAwake") && !lists().menu.contains("keepAwake"),
                     "placement: Off clears both lists")
        suite.expect(!LuskoMenuPlacement.set(.ownIcon, for: "systemMonitor", in: defaults, persistentDomain: nil)
                     && lists().own == ["com.a", "tool:scratchpad"],
                     "placement: System Monitor refuses an own icon and nothing is written")
        for id in ["downloader", "keepAwake", "scrollInverter", "cloudMount", "clipboardHistory"] {
            _ = LuskoMenuPlacement.set(.ownIcon, for: id, in: defaults, persistentDomain: nil)
            _ = LuskoMenuPlacement.set(.inMenu, for: id, in: defaults, persistentDomain: nil)
        }
        suite.expect(Set(lists().own.compactMap(T.toolID(fromEntry:))).isDisjoint(with: Set(lists().menu))
                     && lists().own.contains("com.a"),
                     "placement: no item ends up in both lists, app entries are kept")

        let list = M.adding("tool:scratchpad", to: ["com.a"])
        suite.expect(list == ["com.a", "tool:scratchpad"]
                     && M.pruned(list, exists: { _ in true }) == list,
                     "tools: tool entries ride the existing list edits unchanged")
        let slot = M.slots(for: ["tool:scratchpad"], title: { _ in "Scratchpad" },
                           symbol: { _ in "note.text" })[0]
        suite.expect(slot.instanceID == "tool:scratchpad" && slot.symbolName == "note.text"
                     && slot.id == "menubar.app/tool:scratchpad",
                     "tools: slot id and symbol for a tool entry")
        suite.expect(M.slots(for: ["com.a"], title: { $0 })[0].symbolName == "app",
                     "tools: app slots keep the app symbol by default")
    }

    private static func scratchpadRouting(_ suite: TestSuite) {
        typealias R = LuskoScratchpadRouting
        suite.expect(R.triesIsland(callerAllows: true, opensStandalone: false),
                     "scratchpad: default behaviour still tries the island")
        suite.expect(!R.triesIsland(callerAllows: true, opensStandalone: true),
                     "scratchpad: the standalone preference skips the island")
        suite.expect(!R.triesIsland(callerAllows: false, opensStandalone: false)
                     && !R.triesIsland(callerAllows: false, opensStandalone: true),
                     "scratchpad: a caller that forbids the island is always honoured")
        suite.expect((Defaults.registeredDefaults[DefaultsKey.luskoScratchpadStandalone] as? Bool) == false
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoScratchpadStandalone)
                     && DefaultsKey.luskoScratchpadStandalone == "mixerScratchpadStandalone",
                     "scratchpad: standalone preference defaults off, is backed up, key is stable")

        suite.expect(R.iconToggle(isVisible: true, hasKey: true, secondsSinceHidden: nil) == .hide,
                     "scratchpad icon: a focused pad is hidden")
        suite.expect(R.iconToggle(isVisible: true, hasKey: false, secondsSinceHidden: nil) == .show,
                     "scratchpad icon: a visible but unfocused pad is brought forward")
        suite.expect(R.iconToggle(isVisible: false, hasKey: false, secondsSinceHidden: nil) == .show,
                     "scratchpad icon: a hidden pad is shown")
        suite.expect(R.iconToggle(isVisible: false, hasKey: false, secondsSinceHidden: 0.1) == .ignore,
                     "scratchpad icon: the click that just closed the pad does not reopen it")
        suite.expect(R.iconToggle(isVisible: false, hasKey: false, secondsSinceHidden: 0.5) == .show,
                     "scratchpad icon: a later click shows it again")
    }
}
