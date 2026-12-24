// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield. `./build.sh --test-suite=lusko-share-shield`. The shipped engine and journal run against a fake Mac and
// a real journal file in a temporary folder; a "crash" is a second engine reading the file the first one left.

import Foundation

private final class FakeMac: LuskoShareShieldSystem {
    var apps: [LuskoShareShieldRunningApp] = []
    var covered = false
    var log: [String] = []
    var shortcutSucceeds = true
    var holdShortcuts = false
    var held: [(Bool) -> Void] = []
    /// Read at the moment of each hide, to prove the journal is written first.
    var journalAtHide: [LuskoShareShieldJournal?] = []
    var store: LuskoShareShieldJournalStore?

    func runningApps() -> [LuskoShareShieldRunningApp] { apps }
    func hide(_ app: LuskoShareShieldApp) {
        journalAtHide.append(store?.load())
        log.append("hide \(app.bundleID)")
        mark(app, hidden: true)
    }
    func unhide(_ app: LuskoShareShieldApp) {
        log.append("unhide \(app.bundleID)")
        mark(app, hidden: false)
    }
    func coverDesktop() { covered = true }
    func uncoverDesktop() { covered = false }
    func runShortcut(_ id: String, completion: @escaping (Bool) -> Void) {
        log.append("run \(id)")
        if holdShortcuts { held.append(completion) } else { completion(shortcutSucceeds) }
    }
    func runShortcutAndWait(_ id: String) -> Bool {
        log.append("wait \(id)")
        return shortcutSucceeds
    }

    private func mark(_ app: LuskoShareShieldApp, hidden: Bool) {
        for index in apps.indices where apps[index].app == app { apps[index].isHidden = hidden }
    }
    var hiddenIDs: [String] { apps.filter(\.isHidden).map(\.app.bundleID).sorted() }
}

enum LuskoShareShieldTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoShareShield.onAndOff") { onAndOff(suite) }
        suite.run("LuskoShareShield.journalIsWrittenBeforeHiding") { journalFirst(suite) }
        suite.run("LuskoShareShield.onlyWhatItHidComesBack") { onlyOwn(suite) }
        suite.run("LuskoShareShield.crashThenNextLaunchRestores") { crash(suite) }
        suite.run("LuskoShareShield.aRunningOwnerIsLeftAlone") { liveOwner(suite) }
        suite.run("LuskoShareShield.quitRestores") { quit(suite) }
        suite.run("LuskoShareShield.failedOffShortcutIsRetriedThenGivenUp") { retries(suite) }
        suite.run("LuskoShareShield.unwritableJournalChangesNothing") { unwritable(suite) }
        suite.run("LuskoShareShield.lateShortcutCannotTouchANewerTurn") { lateCompletion(suite) }
        suite.run("LuskoShareShield.shortcutsRunInOrder") { order(suite) }
        suite.run("LuskoShareShield.onlyShortcutIdentifiersAreRead") { identifiersOnly(suite) }
        suite.run("LuskoShareShield.preferencesAndRegistration") { preferences(suite) }
        suite.run("LuskoShareShield.hotKeyIsNotMeetingNotes") {
            suite.expect(LuskoShareShieldDefaults.hotkeyID != LuskoMeetingDefaults.hotkeyID,
                         "one hot key id for two tools: \(LuskoShareShieldDefaults.hotkeyID)")
        }
    }

    private static let launched = Date(timeIntervalSince1970: 1_000_000)

    private static func app(_ pid: Int32, _ id: String, hidden: Bool = false) -> LuskoShareShieldRunningApp {
        LuskoShareShieldRunningApp(app: LuskoShareShieldApp(pid: pid, bundleID: id, launched: launched), isHidden: hidden)
    }

    private static func store() -> LuskoShareShieldJournalStore {
        LuskoShareShieldJournalStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-share-shield-\(UUID().uuidString)/journal.json"))
    }

    private static func rig(pid: Int32 = 100, store: LuskoShareShieldJournalStore)
        -> (LuskoShareShieldEngine, FakeMac) {
        let mac = FakeMac()
        mac.store = store
        mac.apps = [app(1, "chat"), app(2, "mail", hidden: true), app(3, "editor")]
        return (LuskoShareShieldEngine(store: store, system: mac, ownPID: pid), mac)
    }

    private static let settings = LuskoShareShieldSettings(coversDesktop: true, apps: ["chat", "mail", "absent"],
                                                           onShortcut: "focusOn", offShortcut: "focusOff")

    private static func onAndOff(_ suite: TestSuite) {
        let journal = store()
        let (engine, mac) = rig(store: journal)
        engine.turnOn(settings)
        suite.expect(engine.isOn && mac.covered, "on: the desktop is covered")
        suite.expect(mac.log == ["hide chat", "run focusOn"], "on: only the running, visible, picked app (got \(mac.log))")
        engine.turnOff()
        suite.expect(!engine.isOn && !mac.covered, "off: the cover is gone")
        suite.expect(mac.log == ["hide chat", "run focusOn", "unhide chat", "run focusOff"], "off (got \(mac.log))")
        suite.expect(!FileManager.default.fileExists(atPath: journal.file.path), "nothing left to restore, no journal")

        let plain = rig(store: store())
        plain.0.turnOn(LuskoShareShieldSettings(coversDesktop: false))
        suite.expect(plain.0.isOn && !plain.1.covered && plain.1.log.isEmpty, "every part is optional")
    }

    private static func journalFirst(_ suite: TestSuite) {
        let journal = store()
        let (engine, mac) = rig(store: journal)
        engine.turnOn(settings)
        suite.expect(mac.journalAtHide.count == 1, "one app was hidden (got \(mac.journalAtHide.count))")
        let written = mac.journalAtHide.first ?? nil
        suite.expect(written?.hidden.map(\.bundleID) == ["chat"] && written?.offShortcut == "focusOff",
                     "the app and the off shortcut are on disk before anything is hidden")
    }

    private static func onlyOwn(_ suite: TestSuite) {
        let (engine, mac) = rig(store: store())
        engine.turnOn(settings)
        engine.turnOff()
        suite.expect(mac.hiddenIDs == ["mail"], "an app the person had hidden stays hidden (got \(mac.hiddenIDs))")

        let again = rig(store: store())
        again.0.turnOn(settings)
        // The app quit and was opened again, and hidden by the person.
        again.1.apps[0] = app(9, "chat", hidden: true)
        again.0.turnOff()
        suite.expect(!again.1.log.contains("unhide chat"), "a later launch of the same app is not ours to unhide")

        let reused = LuskoShareShieldApp(pid: 1, bundleID: "chat", launched: launched.addingTimeInterval(60))
        suite.expect(!reused.isSameProcess(as: app(1, "chat").app), "a reused pid with another launch time is another process")
    }

    private static func crash(_ suite: TestSuite) {
        let journal = store()
        let (engine, mac) = rig(store: journal)
        engine.turnOn(settings)
        // No turnOff and no quit: the process is gone. The apps stay as they were left.
        let (next, after) = rig(pid: 200, store: journal)
        after.apps = mac.apps
        next.recover { _ in false }
        suite.expect(after.log == ["unhide chat", "run focusOff"], "next launch restores (got \(after.log))")
        suite.expect(after.hiddenIDs == ["mail"], "only what the shield hid (got \(after.hiddenIDs))")
        suite.expect(!next.isOn && !FileManager.default.fileExists(atPath: journal.file.path), "and the journal is done")

        let (third, idle) = rig(pid: 300, store: journal)
        third.recover { _ in false }
        suite.expect(idle.log.isEmpty, "a later launch does nothing")
    }

    private static func liveOwner(_ suite: TestSuite) {
        let journal = store()
        let (engine, _) = rig(store: journal)
        engine.turnOn(settings)
        let (second, mac) = rig(pid: 200, store: journal)
        second.recover { $0 == 100 }
        second.restoreForTermination()
        suite.expect(mac.log.isEmpty, "a second copy neither restores nor, on quitting, touches the first one's shield")
        suite.expect(journal.load()?.ownerPID == 100, "the journal is still the first one's")
    }

    private static func quit(_ suite: TestSuite) {
        let journal = store()
        let (engine, mac) = rig(store: journal)
        engine.turnOn(settings)
        engine.restoreForTermination()
        suite.expect(!mac.covered && mac.hiddenIDs == ["mail"], "quit puts the desk back")
        suite.expect(mac.log.last == "wait focusOff", "and waits for the off shortcut")
        suite.expect(!FileManager.default.fileExists(atPath: journal.file.path), "nothing left")

        let slow = store()
        let (stuck, failing) = rig(store: slow)
        stuck.turnOn(settings)
        failing.shortcutSucceeds = false
        stuck.restoreForTermination()
        suite.expect(slow.load()?.offShortcut == "focusOff" && slow.load()?.hidden == [],
                     "an off shortcut that did not finish is left for the next launch")
    }

    private static func retries(_ suite: TestSuite) {
        let journal = store()
        let (engine, _) = rig(store: journal)
        engine.turnOn(settings)
        for launch in 1...3 {
            let (next, mac) = rig(pid: Int32(200 + launch), store: journal)
            mac.shortcutSucceeds = false
            next.recover { _ in false }
            suite.expect(mac.log.last == "run focusOff" && next.problem == .offShortcutFailed, "launch \(launch) tries and says so")
            suite.expect((journal.load() != nil) == (launch < 3), "kept for two launches, dropped on the third (\(launch))")
        }
    }

    private static func unwritable(_ suite: TestSuite) {
        // A file where the journal's folder should be.
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-share-shield-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        let (engine, mac) = rig(store: LuskoShareShieldJournalStore(file: blocker.appendingPathComponent("journal.json")))
        engine.turnOn(settings)
        suite.expect(!engine.isOn && engine.problem == .notSaved, "the shield stays off and says why")
        suite.expect(mac.log.isEmpty && !mac.covered, "and nothing was changed (got \(mac.log))")
    }

    private static func lateCompletion(_ suite: TestSuite) {
        let journal = store()
        let (engine, mac) = rig(store: journal)
        mac.holdShortcuts = true
        engine.turnOn(settings)
        engine.turnOff()
        engine.turnOn(settings)
        suite.expect(mac.held.count == 3, "on, off, on (got \(mac.held.count))")
        mac.held.forEach { $0(true) }
        suite.expect(journal.load()?.offShortcut == "focusOff", "the first off ending late leaves the new turn's journal")
    }

    private static func order(_ suite: TestSuite) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-share-shield-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stub = folder.appendingPathComponent("shortcuts")
        let out = folder.appendingPathComponent("order")
        try? "#!/bin/sh\n[ \"$2\" = slow ] && sleep 0.3\necho \"$1 $2\" >> '\(out.path)'\n[ \"$2\" != bad ]\n"
            .write(to: stub, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let runner = LuskoShareShieldShortcutRunner(executable: stub.path, timeLimit: 10)
        runner.run("slow") { _ in }
        suite.expect(runner.runAndWait("off", limit: 10), "the quitting run succeeds")
        let written = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
        suite.expect(written == "run slow\nrun off\n", "off does not overtake on (got \(written))")
        suite.expect(!runner.runAndWait("bad", limit: 10), "a failing shortcut is reported")
    }

    private static func identifiersOnly(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.share-shield-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("--help", forKey: LuskoShareShieldDefaults.onShortcutKey)
        defaults.set("Focus On", forKey: LuskoShareShieldDefaults.offShortcutKey)
        let bad = LuskoShareShieldSettings.read(defaults)
        suite.expect(bad.onShortcut == nil && bad.offShortcut == nil, "an option or a plain name reads as none")
        let id = "0B8F3C1E-5A2D-4E7B-9C61-1D2E3F4A5B6C"
        defaults.set(id, forKey: LuskoShareShieldDefaults.offShortcutKey)
        suite.expect(LuskoShareShieldSettings.read(defaults).offShortcut == id, "an identifier is read")
    }

    private static func preferences(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.share-shield-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let fresh = LuskoShareShieldSettings.read(defaults)
        suite.expect(fresh == LuskoShareShieldSettings(coversDesktop: true, apps: [], onShortcut: nil, offShortcut: nil),
                     "cover on, no apps, no shortcuts")
        suite.expect(LuskoShareShieldDefaults.hotkeyEnabled(defaults), "the shortcut is on by default")
        let key = LuskoShareShieldDefaults.defaultHotkey
        suite.expect(key.keyCode == 4 && key.modifiers == [.control, .option, .shift, .command], "Control-Option-Shift-Command-H")
        suite.expect(Set(LuskoShareShieldDefaults.registered.keys) == Set(LuskoShareShieldDefaults.allKeys),
                     "every key is registered, so it is backed up")

        suite.expect(LuskoShortcutOwners.holder(of: key, defaults: defaults, deskSetups: []) == nil,
                     "not installed, it holds no shortcut")
        defaults.set(true, forKey: "featureAvailable.shareShield")
        defaults.set(true, forKey: LuskoShareShieldDefaults.hotkeyEnabledKey)
        suite.expect(LuskoShortcutOwners.holder(of: key, defaults: defaults, deskSetups: []) == "Share shield",
                     "installed, it is named")

        let d = LuskoShareShieldFeature.descriptor
        suite.expect(!d.availableByDefault && d.settingsPageID == "shareShield" && d.panelSectionID == "shareShield",
                     "ships uninstalled, with a page and a menu section")
        suite.expect(!LuskoShareShieldPlacement.placeOnFirstInstall(isInstalled: false, in: defaults, persistentDomain: name),
                     "not installed, no menu row")
        suite.expect(LuskoShareShieldPlacement.placeOnFirstInstall(isInstalled: true, in: defaults, persistentDomain: name)
                     && LuskoMenuPlacement.mode(for: "shareShield", in: defaults) == .inMenu, "first install adds the menu row")
        LuskoMenuPlacement.set(.off, for: "shareShield", in: defaults, persistentDomain: name)
        LuskoShareShieldPlacement.placeOnFirstInstall(isInstalled: true, in: defaults, persistentDomain: name)
        suite.expect(LuskoMenuPlacement.mode(for: "shareShield", in: defaults) == .off, "a removed row stays removed")
    }
}
