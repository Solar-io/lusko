// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Desk setups: window matching, monitors, resolutions, the restore session and the saved file.
// Runs as `./build.sh --test-suite=lusko-desk-setups`. Expected values are hand-worked.

import Foundation

enum LuskoDeskSetupsTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoDeskSetups.capture") { capture(suite) }
        suite.run("LuskoDeskSetups.severalWindowsOfOneApp") { severalWindows(suite) }
        suite.run("LuskoDeskSetups.changedTitles") { changedTitles(suite) }
        suite.run("LuskoDeskSetups.goneWindows") { goneWindows(suite) }
        suite.run("LuskoDeskSetups.closedApps") { closedApps(suite) }
        suite.run("LuskoDeskSetups.openingApps") { openingApps(suite) }
        suite.run("LuskoDeskSetups.missingMonitor") { missingMonitor(suite) }
        suite.run("LuskoDeskSetups.rearrangedMonitors") { rearrangedMonitors(suite) }
        suite.run("LuskoDeskSetups.resolutions") { resolutions(suite) }
        suite.run("LuskoDeskSetups.store") { store(suite) }
        suite.run("LuskoDeskSetups.backupLeavesTitlesOut") { backup(suite) }
        suite.run("LuskoDeskSetups.oldAndMalformedFiles") { malformed(suite) }
        suite.run("LuskoDeskSetups.note") { note(suite) }
        suite.run("LuskoDeskSetups.germanAndRows") { germanAndRows(suite) }
        suite.run("LuskoDeskSetups.shortcuts") { shortcuts(suite) }
    }

    // MARK: Fixtures

    private static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> LuskoDeskRect {
        LuskoDeskRect(x: x, y: y, width: width, height: height)
    }

    /// A monitor with a 25 point menu bar.
    private static func monitor(_ id: String, x: Double, width: Double = 1920, height: Double = 1080,
                                name: String = "DELL") -> LuskoDeskMonitor {
        LuskoDeskMonitor(id: id, name: name, frame: rect(x, 0, width, height),
                         usable: rect(x, 25, width, height - 25))
    }

    private static let laptop = monitor("L", x: 0, width: 1512, height: 982, name: "Built-in")
    private static let dell = monitor("D", x: 1512)
    private static let side = monitor("S", x: -1080, width: 1080, height: 1920, name: "LG")

    private static func live(_ app: String, _ id: UInt32, _ title: String, _ frame: LuskoDeskRect,
                             launch: Double = 1) -> LuskoDeskLiveWindow {
        LuskoDeskLiveWindow(key: WindowLayoutWindowKey(processID: 100, processLaunchTime: launch, windowID: id),
                            app: app, appName: app, title: title, frame: frame)
    }

    private static func setup(_ windows: [LuskoDeskLiveWindow], monitors: [LuskoDeskMonitor]) -> LuskoDeskSetup {
        LuskoDeskSetup(id: "s1", name: "Setup 1", shortcut: nil, monitors: monitors,
                       windows: LuskoDeskPlacement.capture(windows, monitors: monitors))
    }

    private static func session(_ setup: LuskoDeskSetup, monitors: [LuskoDeskMonitor], running: Set<String>,
                                open: Bool = true) -> LuskoDeskRestoreSession {
        LuskoDeskRestoreSession(setup: setup, monitors: monitors, running: running, launching: [],
                                openClosedApps: open, now: 0)
    }

    private static func targets(_ moves: [LuskoDeskRestoreSession.Move]) -> [UInt32: LuskoDeskRect] {
        Dictionary(uniqueKeysWithValues: moves.map { ($0.window.key.windowID, $0.frame) })
    }

    private static let first = rect(100, 100, 800, 600)
    private static let second = rect(1600, 200, 700, 500)
    private static let moved = rect(10, 30, 400, 300)

    private static var threeWindows: LuskoDeskSetup {
        setup([live("edit", 2, "b.txt", second), live("edit", 1, "a.txt", first),
               live("finder", 3, "Home", rect(300, 300, 500, 400))], monitors: [laptop, dell])
    }

    // MARK: Saving

    private static func capture(_ suite: TestSuite) {
        var full = live("edit", 4, "full", first)
        full.isFullScreen = true
        let saved = setup([live("edit", 2, "b", second), full, live("edit", 1, "a", first)], monitors: [laptop, dell])
        suite.expect(saved.windows.map(\.windowID) == [1, 2], "saved in window id order, full screen left out")
        suite.expect(saved.windows.map(\.monitor.id) == ["L", "D"], "each window belongs to the monitor it is on")
        suite.expect(saved.windows.map(\.x) == [100, 88] && saved.windows.map(\.y) == [75, 175],
                     "positions are relative to the monitor's usable area")
        let off = LuskoDeskPlacement.monitor(for: rect(5000, 0, 100, 100), in: [laptop, dell])
        suite.expect(off?.id == "D", "a window on no monitor goes to the nearest")
    }

    // MARK: Matching

    private static func severalWindows(_ suite: TestSuite) {
        var run = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let moves = run.step(.init(windows: [live("edit", 1, "a.txt", moved), live("edit", 2, "b.txt", moved),
                                             live("finder", 3, "Home", moved), live("edit", 9, "new.txt", moved)],
                                   monitors: [laptop, dell]), now: 0)
        suite.expect(targets(moves) == [1: first, 2: second, 3: rect(300, 300, 500, 400)],
                     "every saved window goes back and the window opened afterwards is not touched")
        suite.expect(run.isFinished && run.outcomes == [.placed, .placed, .placed], "all placed")
    }

    private static func changedTitles(_ suite: TestSuite) {
        var same = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let byWindow = same.step(.init(windows: [live("edit", 1, "b.txt", moved), live("edit", 2, "a.txt", moved)],
                                       monitors: [laptop, dell]), now: 0)
        suite.expect(targets(byWindow) == [1: first, 2: second], "the same window wins over its new title")

        var restarted = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let byTitle = restarted.step(.init(windows: [live("edit", 7, "b.txt", moved, launch: 2),
                                                     live("edit", 8, "a.txt", moved, launch: 2)],
                                           monitors: [laptop, dell]), now: 0)
        suite.expect(targets(byTitle) == [8: first, 7: second], "after a restart the title decides")

        var renamed = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let byOrder = renamed.step(.init(windows: [live("edit", 8, "y", moved, launch: 2),
                                                   live("edit", 7, "b.txt", moved, launch: 2)],
                                         monitors: [laptop, dell]), now: 0)
        suite.expect(targets(byOrder) == [7: second, 8: first],
                     "titles first, then the rest of the app's windows in saved order")

        var other = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let stranger = other.step(.init(windows: [live("notes", 1, "a.txt", moved)], monitors: [laptop, dell]), now: 0)
        suite.expect(stranger.isEmpty, "another app's window never matches, whatever its title and number")
    }

    private static func goneWindows(_ suite: TestSuite) {
        var run = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let moves = run.step(.init(windows: [live("edit", 2, "b.txt", moved)], monitors: [laptop, dell]), now: 0)
        suite.expect(targets(moves) == [2: second], "what exists is placed")
        suite.expect(run.outcomes == [.missed(.noWindow), .placed, .missed(.noWindow)],
                     "windows that no longer exist are counted")

        var elsewhere = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        _ = elsewhere.step(.init(windows: [], monitors: [laptop, dell], appsElsewhere: ["finder"]), now: 0)
        suite.expect(elsewhere.outcomes == [.missed(.noWindow), .missed(.noWindow), .missed(.otherDesktop)],
                     "a window on another desktop is named as that")

        var fullWindow = live("edit", 1, "a.txt", moved)
        fullWindow.isFullScreen = true
        var full = session(threeWindows, monitors: [laptop, dell], running: ["edit", "finder"])
        let none = full.step(.init(windows: [fullWindow], monitors: [laptop, dell]), now: 0)
        suite.expect(none.isEmpty && full.outcomes[0] == .missed(.fullScreen), "full screen windows stay")
        full.refused(1)
        suite.expect(full.outcomes[1] == .missed(.refused), "a move the window did not take is counted")
    }

    private static func closedApps(_ suite: TestSuite) {
        var off = session(threeWindows, monitors: [laptop, dell], running: ["finder"], open: false)
        suite.expect(off.appsToOpen.isEmpty, "nothing is opened with the switch off")
        _ = off.step(.init(windows: [live("finder", 3, "Home", moved)], monitors: [laptop, dell]), now: 0)
        suite.expect(off.isFinished && off.outcomes == [.missed(.appClosed), .missed(.appClosed), .placed],
                     "the closed app's windows are counted at once")

        var failed = session(threeWindows, monitors: [laptop, dell], running: ["finder"])
        suite.expect(failed.appsToOpen == ["edit"], "the closed app is opened, once")
        failed.couldNotOpen("edit")
        _ = failed.step(.init(windows: [], monitors: [laptop, dell]), now: 0)
        suite.expect(failed.outcomes[0] == .missed(.couldNotOpen), "an app that could not be opened says so")

        suite.expect(LuskoDeskSetupsDefaults.openClosedApps(UserDefaults(suiteName: "vorss.tests.desk")!),
                     "opening closed apps is on by default")
    }

    private static func openingApps(_ suite: TestSuite) {
        let monitors = [laptop, dell]
        var run = session(threeWindows, monitors: monitors, running: ["finder"])
        let finder = live("finder", 3, "Home", moved)
        let none = run.step(.init(windows: [finder], monitors: monitors), now: 0)
        suite.expect(none.count == 1 && !run.isFinished, "the opened app is waited for")
        let early = run.step(.init(windows: [finder, live("edit", 11, "", moved, launch: 2)], monitors: monitors), now: 3)
        suite.expect(early.isEmpty, "one window of two is not guessed at straight away")
        let settled = run.step(.init(windows: [finder, live("edit", 11, "", moved, launch: 2)], monitors: monitors), now: 5)
        suite.expect(targets(settled) == [11: first], "after two seconds the first window is placed")
        suite.expect(run.isFinished && run.outcomes[1] == .missed(.noWindow), "the second is counted")

        var late = session(threeWindows, monitors: monitors, running: ["finder"])
        _ = late.step(.init(windows: [finder], monitors: monitors), now: 0)
        _ = late.step(.init(windows: [finder], monitors: monitors), now: 19.5)
        suite.expect(!late.isFinished, "still waiting before the limit")
        let both = late.step(.init(windows: [finder, live("edit", 12, "b.txt", moved, launch: 2)],
                                   monitors: monitors), now: 20)
        suite.expect(targets(both) == [12: second], "at 20 seconds what is there is placed")
        suite.expect(late.isFinished && late.outcomes[0] == .missed(.noWindow), "and the wait ends")
    }

    // MARK: Monitors

    private static var threeMonitors: LuskoDeskSetup {
        setup([live("edit", 1, "a", first), live("edit", 2, "b", second),
               live("edit", 3, "c", rect(-1000, 100, 600, 900))], monitors: [laptop, dell, side])
    }

    private static func missingMonitor(_ suite: TestSuite) {
        let saved = threeMonitors
        suite.expect(saved.windows.map(\.monitor.id) == ["L", "D", "S"], "one window on each of three monitors")
        var run = session(saved, monitors: [laptop, side], running: ["edit"])
        let moves = run.step(.init(windows: [live("edit", 1, "a", moved), live("edit", 2, "b", moved),
                                             live("edit", 3, "c", moved)], monitors: [laptop, side]), now: 0)
        suite.expect(targets(moves) == [1: first, 3: rect(-1000, 100, 600, 900)],
                     "the other monitors, one left of the main one, are restored")
        suite.expect(run.outcomes[1] == .missed(.missingMonitor), "the missing monitor's window stays and is counted")

        var gone = session(saved, monitors: [laptop, side], running: ["edit"])
        let renamed = gone.step(.init(windows: [live("edit", 9, "x", moved, launch: 2), live("edit", 1, "a", moved)],
                                      monitors: [laptop, side]), now: 0)
        suite.expect(renamed.map(\.window.key.windowID) == [1],
                     "the missing monitor's entry claims its window, so no other entry takes it")

        var two = saved
        two.windows[1].app = "notes"
        let closed = session(two, monitors: [laptop, side], running: ["edit"])
        suite.expect(closed.appsToOpen.isEmpty, "an app is not opened only for a monitor that is not there")

        // Acceptance check 6: one window's monitor edited to one that does not exist.
        var edited = threeWindows
        edited.windows[0].monitor = monitor("unknown", x: 0, width: 800, height: 600, name: "Nope")
        var check = session(edited, monitors: [laptop, dell], running: ["edit", "finder"])
        let rest = check.step(.init(windows: [live("edit", 1, "a.txt", moved), live("edit", 2, "b.txt", moved),
                                              live("finder", 3, "Home", moved)], monitors: [laptop, dell]), now: 0)
        suite.expect(rest.map(\.window.key.windowID).sorted() == [2, 3] && check.outcomes[0] == .missed(.missingMonitor),
                     "that window does not move and is counted")
    }

    private static func rearrangedMonitors(_ suite: TestSuite) {
        let saved = threeMonitors
        // The Dell now sits left of the laptop.
        let dellLeft = monitor("D", x: -1920)
        var run = session(saved, monitors: [laptop, dellLeft], running: ["edit"])
        let moves = run.step(.init(windows: [live("edit", 2, "b", moved)], monitors: [laptop, dellLeft]), now: 0)
        suite.expect(targets(moves) == [2: rect(-1832, 200, 700, 500)], "the window follows its monitor")

        let newID = monitor("D2", x: 1512)
        let byName = LuskoDeskPlacement.MonitorMap(setup: saved, current: [laptop, newID])
        suite.expect(byName.connected(for: dell)?.id == "D2", "a new id is matched by name and size")
        suite.expect(byName.connected(for: side) == nil, "a different monitor is not")

        let leftTwin = monitor("A", x: 0), rightTwin = monitor("B", x: 1920)
        let twins = setup([live("edit", 1, "a", rect(100, 100, 500, 500)), live("edit", 2, "b", rect(2000, 100, 500, 500))],
                          monitors: [leftTwin, rightTwin])
        let swapped = [monitor("B", x: 0), monitor("A", x: 1920)]
        let map = LuskoDeskPlacement.MonitorMap(setup: twins, current: swapped)
        suite.expect(map.connected(for: leftTwin)?.id == "B" && map.connected(for: rightTwin)?.id == "A",
                     "identical monitors that swapped ids are taken left to right")
        let one = LuskoDeskPlacement.MonitorMap(setup: twins, current: [monitor("B", x: 0)])
        suite.expect(one.connected(for: rightTwin)?.id == "B" && one.connected(for: leftTwin) == nil,
                     "with one of the two unplugged the id decides")
    }

    private static func resolutions(_ suite: TestSuite) {
        let big = monitor("D", x: 0, width: 2000, height: 1025)
        let saved = setup([live("edit", 1, "a", rect(1000, 525, 1000, 500))], monitors: [big])
        let half = monitor("D", x: 0, width: 1000, height: 525)
        suite.expect(LuskoDeskPlacement.frame(of: saved.windows[0], on: half) == rect(500, 275, 500, 250),
                     "half the usable area halves position and size")
        suite.expect(LuskoDeskPlacement.frame(of: saved.windows[0], on: big) == rect(1000, 525, 1000, 500),
                     "an unchanged monitor gives the exact frame back")
        var outside = saved.windows[0]
        outside.x = 1900
        outside.width = 2500
        suite.expect(LuskoDeskPlacement.frame(of: outside, on: half) == rect(0, 275, 1000, 250),
                     "a scaled window is kept on screen")
    }

    // MARK: File

    private static func store(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LuskoDeskSetupsStore(container: folder)
        suite.expect(store.load().isEmpty, "no file, no setups")
        var saved = threeWindows
        saved.shortcut = LuskoDeskSetupsDefaults.firstShortcut.storageValue
        suite.expect(store.save([saved]), "saves")
        suite.expect(store.load() == [saved], "loads what was saved")
        let mode = (try? FileManager.default.attributesOfItem(atPath: store.url!.path))?[.posixPermissions] as? Int
        suite.expect(mode == 0o600, "readable by the user only")
        try? Data("not json".utf8).write(to: store.url!)
        suite.expect(store.load().isEmpty && store.save([saved]), "an unreadable file does not block saving")
        let aside = try? Data(contentsOf: folder.appendingPathComponent("desk-setups.unreadable.json"))
        suite.expect(aside == Data("not json".utf8), "and is kept aside")
        suite.expect(LuskoSettingsBundle.isIncludedFile("desk-setups.json"), "the settings backup keeps it")
        suite.expect(LuskoDeskSetupsStore.nextName([saved], name: { "Setup \($0)" }) == "Setup 2", "next free name")
    }

    // MARK: Settings backup and imported files

    private static let secret = "Offer for Jane Example.pages"

    private static func backup(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)")
        let name = "vorss.tests.desk.backup"
        let defaults = UserDefaults(suiteName: name)!
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: name)
        }
        let saved = setup([live("edit", 1, secret, first), live("edit", 2, "b.txt", second)], monitors: [laptop, dell])
        let store = LuskoDeskSetupsStore(container: folder)
        suite.expect(store.save([saved]), "saved")
        guard let exported = SettingsBackupSupport.exportData(appVersion: "test", defaults: defaults,
                                                              domainName: name, container: folder),
              let payload = (try? PropertyListSerialization.propertyList(from: exported, format: nil)) as? [String: Any],
              let file = (payload[LuskoSettingsBundle.filesKey] as? [String: Data])?["desk-setups.json"] else {
            return suite.expect(false, "the export carries desk-setups.json")
        }
        let needle = Data(secret.utf8)
        suite.expect(exported.range(of: needle) == nil, "the title is nowhere in the bundle")
        // An XML property list holds files as base64, so the bytes alone would prove nothing.
        suite.expect(file.range(of: needle) == nil && file.range(of: Data("b.txt".utf8)) == nil,
                     "nor in the file inside it")

        let merged = LuskoSettingsBundle.extras(from: payload)
        suite.expect((try? LuskoSettingsBundle.apply(merged, to: defaults, domainName: name,
                                                     container: folder)) != nil, "restores")
        suite.expect(store.load() == [saved], "this Mac keeps its own titles")
        try? FileManager.default.removeItem(at: store.url!)
        try? LuskoSettingsBundle.apply(merged, to: defaults, domainName: name, container: folder)
        suite.expect(store.load().first?.windows.map(\.title) == ["", ""]
                        && store.load().first?.windows.map(\.windowID) == [1, 2], "a new Mac gets the setup without titles")

        try? Data("{\"version\":1,\"setups\":\"\(secret)\"}".utf8).write(to: store.url!)
        let broken = LuskoSettingsBundle.exportedFiles(container: folder)
        suite.expect(broken["desk-setups.json"] == nil, "a file that cannot be read is left out, not passed through")
        suite.expect(LuskoDeskSetupsStore.portable(Data(secret.utf8)) == nil, "not JSON is left out too")
    }

    private static func malformed(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LuskoDeskSetupsStore(container: folder)
        var saved = threeWindows
        suite.expect(store.save([saved]), "saved")
        let old = String(decoding: (try? Data(contentsOf: store.url!)) ?? Data(), as: UTF8.self)
            .replacingOccurrences(of: "\"appName\"", with: "\"appPath\" : \"/tmp/Planted.app\", \"appName\"")
        try? Data(old.utf8).write(to: store.url!)
        suite.expect(old.contains("Planted") && store.load() == [saved], "a file with appPath still loads")
        let carried = LuskoDeskSetupsStore.portable(Data(old.utf8)) ?? Data()
        suite.expect(!carried.isEmpty && carried.range(of: Data("appPath".utf8)) == nil, "and the path is not carried on")

        for bad in ["", "x", "control:-1", "control:99999999999999", "control:9223372036854775807", "hyper:11", "11"] {
            saved.shortcut = bad
            suite.expect(saved.globalShortcut == nil, "shortcut \(bad) is none")
        }
        let many = (0..<14).map { index -> LuskoDeskSetup in
            var copy = threeWindows
            copy.id = "s\(index)"
            copy.shortcut = "control+option:\(index)"
            return copy
        }
        suite.expect(store.save(many + [many[0]]) && store.load().count == 14, "a repeated id is dropped")
        let slots = LuskoDeskSetupsStore.registrations(store.load())
        suite.expect(slots.map(\.slot) == Array(0..<9) && slots.last?.id == "s8", "nine shortcuts at most")

        var window = threeWindows.windows[0]
        for (x, width) in [(1e308, 800.0), (-1e9, 800), (100, 1e308), (100, -5), (100, 0)] {
            window.x = x
            window.width = width
            for monitor in [window.monitor, monitor("L", x: 0, width: 800, height: 600)] {
                let frame = LuskoDeskPlacement.frame(of: window, on: monitor)
                suite.expect(frame.width >= 80 && frame.x >= monitor.usable.x && frame.maxX <= monitor.usable.maxX,
                             "x \(x) width \(width) stays on screen: \(frame)")
            }
        }
        window.x = 100
        window.width = 800
        window.monitor.usable.width = 1e-308
        let tiny = LuskoDeskPlacement.frame(of: window, on: laptop)
        suite.expect(tiny.x.isFinite && tiny.maxX <= laptop.usable.maxX, "a degenerate saved monitor does no harm")
    }

    // MARK: Words

    private static func note(_ suite: TestSuite) {
        let english = LuskoDeskSetupsStrings(language: .enUS)
        suite.expect(english.note([LuskoDeskOutcome.placed, .placed]) == nil, "no note when everything went back")
        let outcomes: [LuskoDeskOutcome?] = Array(repeating: LuskoDeskOutcome.placed, count: 7)
            + Array(repeating: .missed(.missingMonitor), count: 2)
        suite.expect(english.note(outcomes)
                        == "7 of 9 windows placed. 2 belong to a monitor that is not connected.", "the plan's note")
        suite.expect(LuskoDeskSetupsStrings(language: .de).note(outcomes)
                        == "7 von 9 Fenstern platziert. 2 gehören zu einem Monitor, der nicht angeschlossen ist.",
                     "in German")
    }

    private static func germanAndRows(_ suite: TestSuite) {
        let de = LuskoDeskSetupsStrings(language: .de), en = LuskoDeskSetupsStrings(language: .enUS)
        func all(_ s: LuskoDeskSetupsStrings) -> [String] {
            [s.title, s.intro, s.save, s.full, s.openClosedApps, s.openClosedAppsDetail, s.bringBack, s.update,
             s.updateHelp, s.delete, s.namePlaceholder, s.shortcut, s.noShortcut, s.shortcutRefused,
             s.needsAccessibility, s.needsAccessibilityShort, s.grantAccessibility, s.nothingToSave, s.saveFailed, s.bringBack("X"), s.saved("X"),
             s.summary(monitors: 2, windows: 9), s.usedBy("X")]
                + LuskoDeskMissReason.allCases.flatMap { [s.reason($0, 1), s.reason($0, 2)] }
        }
        let same = zip(all(de), all(en)).filter { $0 == $1 }.map(\.0)
        suite.expect(same.isEmpty, "every sentence has German: \(same)")
        suite.expect(de.summary(monitors: 2, windows: 9) == "2 Monitore, 9 Fenster", "card line")
        let descriptor = LuskoDeskSetupsFeature.descriptor
        suite.expect(LuskoLocale.featureTitle(descriptor, language: .de) == "Schreibtisch-Setups"
                        && LuskoLocale.featureSummary(descriptor, language: .de) != descriptor.summary,
                     "hub name and description in German")
        suite.expect(!descriptor.availableByDefault, "off until added")

        suite.expect(LuskoDeskSetupsCommandBarRows.rows(installed: false, setups: [threeWindows], strings: de).isEmpty,
                     "no rows until added")
        let rows = LuskoDeskSetupsCommandBarRows.rows(installed: true, setups: [threeWindows], strings: de)
        suite.expect(rows.map(\.title) == ["Setup 1 zurückholen", "Aktuelle Fenster speichern"]
                        && rows.map(\.setupID) == ["s1", nil], "one row per setup, then Save")
    }

    private static func shortcuts(_ suite: TestSuite) {
        let name = "vorss.tests.desk.shortcuts"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let chord = LuskoDeskSetupsDefaults.firstShortcut
        suite.expect(chord.storageValue == "control+option+command:11", "Control-Option-Command-B")
        var saved = threeWindows
        saved.shortcut = chord.storageValue
        suite.expect(LuskoDeskSetupsStore.holder(of: chord, in: [saved])?.id == "s1"
                        && LuskoDeskSetupsStore.holder(of: chord, in: [saved], excluding: "s1") == nil,
                     "a setup holds its shortcut against the others")
        suite.expect(LuskoShortcutOwners.holder(of: chord, defaults: defaults, deskSetups: [saved]) == nil,
                     "not while the module is not added")
        defaults.set(true, forKey: AppFeature.deskSetups.availabilityKey)
        suite.expect(LuskoShortcutOwners.holder(of: chord, defaults: defaults, deskSetups: [saved])
                        == "Desk setups (Setup 1)", "the conflict check knows the saved setups")
    }
}
