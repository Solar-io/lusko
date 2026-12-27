// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// IA track B (app windows): the window rules, the open plan against the catalog, the open/close
// lifecycle, and the one case that must hold for real: closing or reopening Flash's window never touches
// a write in flight. Track B is the only track that edits this file; its suite line is in MetricsTests.

import Foundation

enum LuskoAppWindowTests {
    static func run(_ suite: TestSuite) {
        var hold = LuskoProcessesWindowHold()
        suite.expect(hold.windowOpened() && !hold.windowOpened() && hold.windowClosed() && !hold.windowClosed(),
                     "app window: the activation hold is taken once on open and given back once on close")

        rules(suite)
        plan(suite)
        lifecycle(suite)
        flashWriteSurvivesItsWindow(suite)
        flashOptionsAreSettings(suite)
    }

    // MARK: Window rules

    private static func rules(_ suite: TestSuite) {
        let rules = LuskoAppWindowRules.all
        suite.expect(rules.map(\.id) == ["flash", "renamer", "diskUsage", "downloader", "player", "mediaTools", "editFile", "convert", "jotCalc",
                                         "cleaner",
                                         "uninstaller", "homebrew", "appUpdates", "colorPicker"],
                     "app window: each of these apps gets a window of its own, in this order, got \(rules.map(\.id))")
        suite.expect(Set(rules.map(\.frameName)).count == rules.count, "app window: every app has its own frame name")
        suite.expect(LuskoAppWindowRules.rule(for: "downloader")?.frameName == "MixerApp.downloader"
                        && LuskoAppWindowRules.rule(for: "flash")?.frameName == "MixerApp.flash"
                        && LuskoAppWindowRules.frameName(for: "player") == "MixerApp.player",
                     "app window: frame names are MixerApp.<id>, so a saved size and position come back")
        suite.expect(LuskoAppWindowRules.rule(for: "folderRules") == nil && LuskoAppWindowRules.rule(for: "writer") == nil,
                     "app window: Filer and Strike keep the windows and frame names they already have")
        suite.expect(rules.allSatisfy { $0.defaultSize.width >= $0.minimumSize.width && $0.defaultSize.height >= $0.minimumSize.height },
                     "app window: every default size is at least its minimum")

        let minimum = CGSize(width: 480, height: 420)
        let small = CGRect(x: 100, y: 500, width: 300, height: 200)
        let grown = LuskoAppWindowRules.clamped(small, minimum: minimum)
        suite.expect(grown.size == minimum && grown.minX == 100 && grown.maxY == 700,
                     "app window: a frame below the minimum grows to it and keeps its top-left corner, got \(grown)")
        let big = CGRect(x: 10, y: 20, width: 900, height: 800)
        suite.expect(LuskoAppWindowRules.clamped(big, minimum: minimum) == big, "app window: a frame above the minimum is left alone")

        let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
        suite.expect(LuskoAppWindowRules.fitted(CGRect(x: 2000, y: 900, width: 640, height: 700), into: screen)
                        == CGRect(x: 800, y: 200, width: 640, height: 700),
                     "app window: a saved frame on a screen that is gone is moved back onto this one")
        suite.expect(LuskoAppWindowRules.fitted(CGRect(x: -50, y: 0, width: 2000, height: 1200), into: screen) == screen,
                     "app window: a frame larger than the screen is cut to it")
        let inside = CGRect(x: 100, y: 100, width: 640, height: 700)
        suite.expect(LuskoAppWindowRules.fitted(inside, into: screen) == inside, "app window: a frame that fits is left alone")
    }

    // MARK: Open plan

    private static func plan(_ suite: TestSuite) {
        let apps = LuskoNavCatalog.all.filter(\.isApp)
        suite.expect(apps.count == 25, "open plan: the catalog has 25 apps (Web Portal is a settings page), got \(apps.count)")
        let unplanned = apps.filter { LuskoAppOpenPlan.kind(for: $0.id) == nil }.map(\.id)
        suite.expect(unplanned.isEmpty, "open plan: every app in the catalog has an open handler, missing \(unplanned)")
        let strays = LuskoAppOpenPlan.kinds.keys.filter { id in !apps.contains { $0.id == id } }
        suite.expect(strays.isEmpty, "open plan: no handler for something that is not an app, got \(strays)")
        let windowed = LuskoAppOpenPlan.kinds.filter { $0.value == .ownWindow }.keys.sorted()
        suite.expect(windowed == LuskoAppWindowRules.all.map(\.id).sorted(),
                     "open plan: an app has its own window exactly when it has a window rule")
        suite.expect(LuskoAppOpenPlan.kind(for: "measure") == .action && LuskoAppOpenPlan.kind(for: "float") == .action
                        && LuskoAppOpenPlan.kind(for: "capturePlus") == .action,
                     "open plan: Measure, Float and Capture+ are actions with no window")
        suite.expect(LuskoAppOpenPlan.kind(for: "folderRules") == .existingWindow && LuskoAppOpenPlan.kind(for: "writer") == .existingWindow
                        && LuskoAppOpenPlan.kind(for: "scratchpad") == .existingWindow,
                     "open plan: Filer, Strike and Scratchpad open the windows they already have")
        suite.expect(LuskoAppPart.whole.showsApp && LuskoAppPart.whole.showsSettings
                        && LuskoAppPart.app.showsApp && !LuskoAppPart.app.showsSettings
                        && !LuskoAppPart.settings.showsApp && LuskoAppPart.settings.showsSettings,
                     "open plan: a page splits into the app half and the settings half")
    }

    // MARK: Lifecycle

    private static func lifecycle(_ suite: TestSuite) {
        var log: [String] = []
        var window = LuskoAppWindowLifecycle(id: "downloader", begin: { log.append("begin") }, end: { log.append("end") })
        suite.expect(window.opened() && !window.opened() && window.isOpen,
                     "app window lifecycle: opening twice takes the hold once (one window, focused)")
        suite.expect(window.closed() && !window.closed() && !window.isOpen,
                     "app window lifecycle: closing gives the hold back once, so the Dock icon leaves with the last window")
        suite.expect(log.isEmpty, "app window lifecycle: a window that owns no service runs no begin or end, got \(log)")

        var owned: [String] = []
        let owner = LuskoAppWindowRule(id: "x", title: "X", defaultSize: CGSize(width: 1, height: 1),
                                       minimumSize: CGSize(width: 1, height: 1), frameName: "x", ownsService: true)
        let hooks = LuskoAppWindowRules.serviceHooks(for: owner, begin: { owned.append("begin") }, end: { owned.append("end") })
        hooks.begin?(); hooks.end?()
        suite.expect(owned == ["begin", "end"], "app window lifecycle: a window that owns a service does run its hooks")
        let none = LuskoAppWindowRules.serviceHooks(for: nil, begin: { owned.append("no") }, end: { owned.append("no") })
        none.begin?(); none.end?()
        suite.expect(owned == ["begin", "end"], "app window lifecycle: an id with no rule gets no hooks")
    }

    // MARK: Flash

    /// Flash writes disks. Its window must never own the write: a close or reopen with a run in flight leaves
    /// the write running, un-cancelled, with its sleep hold kept. The hooks handed to the lifecycle here would
    /// cancel the write if the window were allowed to own it, so this fails if Flash's rule ever says it does.
    private static func flashWriteSurvivesItsWindow(_ suite: TestSuite) {
        suite.expect(LuskoAppWindowRules.rule(for: "flash")?.ownsService == false,
                     "flash window: the rule says the window owns no session")
        let rig = FlashRig(script: FlashScripts.waitsForTerm(phase: "write", wrote: 2_097_152)); defer { rig.cleanup() }
        suite.expect(rig.prepare("image.img"), "flash window: image prepared")
        rig.selectAndConfirm()
        rig.coordinator.start()
        suite.expect(FlashRig.waitUntil { rig.state.tracker?.stage == .flashing }, "flash window: the write is under way")

        let coordinator = rig.coordinator!
        var window = LuskoAppWindowLifecycle(id: "flash",
                                             begin: { coordinator.reset() },
                                             end: { coordinator.cancel(force: true); coordinator.shutdown() })
        suite.expect(window.opened(), "flash window: opens")
        suite.expect(window.closed(), "flash window: closes in the middle of the write")
        suite.expect(window.opened() && window.closed(), "flash window: reopens and closes again")
        Thread.sleep(forTimeInterval: 0.4)

        suite.expect(coordinator.isWriting && rig.state.step == .progress && !rig.state.cancelling,
                     "flash window: the write is still running after the window closed and reopened, step \(rig.state.step)")
        suite.expect(rig.launcher.launches.count == 1 && rig.sleep.holds == 1 && rig.sleep.releases == 0,
                     "flash window: one helper launch, sleep hold still held, nothing restarted")

        coordinator.cancel()
        suite.expect(FlashRig.waitUntil { rig.state.step == .result }, "flash window: the run still ends on its own cancel")
    }

    private static func flashOptionsAreSettings(_ suite: TestSuite) {
        let settings = FlashOptionRows.settingsRows
        suite.expect(Set(settings) == [.decompressFirst, .allowHTTP, .notifications, .extraFree, .keepRaw, .trim],
                     "flash settings: the Settings page lists every option")
        let used = Set([FlashPageMode.write, .restore, .backup, .disks].flatMap { FlashOptionRows.rows(mode: $0) })
        suite.expect(used.isSubset(of: Set(settings)), "flash settings: no option the flow offers is missing from Settings")
    }
}
