// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Jiggler module. `./build.sh --test-suite=lusko-jiggler`. The engine is driven with a fake event poster, a fake idle
// clock, a fake wall clock and a fake Accessibility switch, so the shipped scheduling code runs without posting a
// single real event. Every expected value is written out by hand, never derived from the constant it pins.

import Foundation

private final class FakePoster: LuskoJigglerPosting {
    var mouseNudges = 0
    var taps: [Int] = []
    var succeeds = true
    func nudgeMouse() -> Bool { guard succeeds else { return false }; mouseNudges += 1; return true }
    func tap(_ key: LuskoJigglerKey) -> Bool { guard succeeds else { return false }; taps.append(key.code); return true }
}

private final class Rig {
    var settings = LuskoJigglerSettings(mouseEnabled: false, mouseInterval: 60, keyEnabled: false, keyInterval: 60,
                                        key: .default, onlyWhileIdle: false)
    var clock = Date(timeIntervalSince1970: 1_000_000)
    var idle: TimeInterval = 0
    var trusted = true
    let poster = FakePoster()
    lazy var engine = LuskoJigglerEngine(settings: { [unowned self] in self.settings },
                                         poster: poster,
                                         idleSeconds: { [unowned self] in self.idle },
                                         accessibilityGranted: { [unowned self] in self.trusted },
                                         now: { [unowned self] in self.clock })

    /// Advances the wall clock and ticks once; the result is what fired.
    @discardableResult
    func tick(after seconds: TimeInterval) -> [LuskoJigglerKind] {
        clock = clock.addingTimeInterval(seconds)
        return engine.tick()
    }
}

enum LuskoJigglerTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoJigglerTests.testMouseFiresOnceAnIntervalHasPassed") { mouseInterval(suite) }
        suite.run("LuskoJigglerTests.testKeyboardTapsTheConfiguredKey") { keyboardKey(suite) }
        suite.run("LuskoJigglerTests.testTheTwoJigglersAreIndependent") { independent(suite) }
        suite.run("LuskoJigglerTests.testEachJigglerKeepsItsOwnInterval") { ownIntervals(suite) }
        suite.run("LuskoJigglerTests.testOnlyWhileIdleWaitsForAWholeIntervalOfNoInput") { idleOnly(suite) }
        suite.run("LuskoJigglerTests.testWithoutAccessibilityNothingIsPostedAndItIsReported") { noAccessibility(suite) }
        suite.run("LuskoJigglerTests.testSwitchingOffForgetsTheInterval") { switchOffResets(suite) }
        suite.run("LuskoJigglerTests.testAFailedPostIsRetriedNextTick") { failedPostRetries(suite) }
        suite.run("LuskoJigglerTests.testSettingsPersistAndSanitize") { settingsRoundTrip(suite) }
        suite.run("LuskoJigglerTests.testKeyChoicesAreHarmlessAndF15IsTheDefault") { keyChoices(suite) }
        suite.run("LuskoJigglerTests.testMigrationCarriesTheKeepAwakeMouseJiggle") { migrationCarries(suite) }
        suite.run("LuskoJigglerTests.testMigrationOfAnOffSettingKeepsOnlyTheInterval") { migrationOff(suite) }
        suite.run("LuskoJigglerTests.testMigrationDoesNotOverwriteAChoiceMadeInTheNewModule") { migrationNewWins(suite) }
        suite.run("LuskoJigglerTests.testMigrationIsIdempotentAndNoOpWithNothingToMigrate") { migrationIdempotent(suite) }
        suite.run("LuskoJigglerTests.testPointerTargetStaysOnTheDisplay") { geometry(suite) }
        suite.run("LuskoJigglerTests.testCommandBarRows") { commandBarRows(suite) }
        suite.run("LuskoJigglerTests.testTheModuleIsRegisteredWithBothSwitches") { registered(suite) }
    }

    // MARK: Scheduling

    private static func mouseInterval(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.settings.mouseInterval = 60
        suite.expect(rig.tick(after: 0).isEmpty, "the tick that switches it on never fires")
        suite.expect(rig.tick(after: 59).isEmpty && rig.poster.mouseNudges == 0, "nothing at 59 seconds")
        suite.expect(rig.tick(after: 1) == [.mouse] && rig.poster.mouseNudges == 1, "fires at 60 seconds")
        suite.expect(rig.tick(after: 30).isEmpty, "the interval restarts after a jiggle")
        suite.expect(rig.tick(after: 30) == [.mouse] && rig.poster.mouseNudges == 2, "fires again 60 seconds later")
        suite.expect(rig.poster.taps.isEmpty, "the keyboard never fired")
    }

    private static func keyboardKey(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.keyEnabled = true
        rig.settings.keyInterval = 30
        rig.tick(after: 0)
        suite.expect(rig.tick(after: 30) == [.key], "the key fires at its interval")
        suite.expect(rig.poster.taps == [113], "the default key is F15, virtual key code 113")
        rig.settings.key = LuskoJigglerKey.resolve(79)
        rig.tick(after: 30)
        suite.expect(rig.poster.taps == [113, 79], "a configured key (F18, code 79) is the one tapped next")
        suite.expect(rig.poster.mouseNudges == 0, "the mouse never fired")
    }

    private static func independent(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.settings.keyEnabled = false
        rig.tick(after: 0)
        suite.expect(rig.tick(after: 60) == [.mouse] && rig.poster.taps.isEmpty, "mouse on, keyboard off: only the mouse")
        rig.settings.mouseEnabled = false
        rig.settings.keyEnabled = true
        rig.tick(after: 0)
        suite.expect(rig.tick(after: 60) == [.key] && rig.poster.mouseNudges == 1, "keyboard on, mouse off: only the keyboard")
        rig.settings.mouseEnabled = false
        rig.settings.keyEnabled = false
        suite.expect(rig.tick(after: 600).isEmpty && rig.poster.taps.count == 1 && rig.poster.mouseNudges == 1,
                     "both off: nothing fires however long it waits")
    }

    private static func ownIntervals(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.settings.mouseInterval = 15
        rig.settings.keyEnabled = true
        rig.settings.keyInterval = 60
        rig.tick(after: 0)
        suite.expect(rig.tick(after: 15) == [.mouse], "at 15 s only the mouse is due")
        rig.tick(after: 15)
        rig.tick(after: 15)
        suite.expect(rig.poster.mouseNudges == 3 && rig.poster.taps.isEmpty, "three mouse jiggles by 45 s, no key yet")
        suite.expect(Set(rig.tick(after: 15)) == [.mouse, .key], "at 60 s both are due")
    }

    private static func idleOnly(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.settings.mouseInterval = 60
        rig.settings.keyEnabled = true
        rig.settings.keyInterval = 60
        rig.settings.onlyWhileIdle = true
        rig.tick(after: 0)
        rig.idle = 5   // typing a moment ago
        suite.expect(rig.tick(after: 60).isEmpty, "a person who touched the keyboard 5 s ago is left alone")
        rig.idle = 59
        suite.expect(rig.tick(after: 5).isEmpty, "59 s of idleness is not a whole interval")
        rig.idle = 60
        suite.expect(Set(rig.tick(after: 5)) == [.mouse, .key], "after a whole idle interval both jiggle")
        rig.settings.onlyWhileIdle = false
        rig.idle = 0
        suite.expect(rig.tick(after: 60).count == 2, "with the option off it jiggles even while the person is active")
    }

    private static func noAccessibility(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.settings.keyEnabled = true
        rig.trusted = false
        rig.tick(after: 0)
        suite.expect(rig.engine.needsAccessibility, "a jiggler on without Accessibility is reported at once")
        suite.expect(rig.tick(after: 600).isEmpty && rig.poster.mouseNudges == 0 && rig.poster.taps.isEmpty,
                     "nothing is posted without Accessibility")
        rig.trusted = true
        suite.expect(Set(rig.tick(after: 5)) == [.mouse, .key] && !rig.engine.needsAccessibility,
                     "once granted, the overdue jiggles fire and the warning clears")
        rig.settings.mouseEnabled = false
        rig.settings.keyEnabled = false
        rig.trusted = false
        rig.tick(after: 1)
        suite.expect(!rig.engine.needsAccessibility, "nothing on, nothing to warn about")
    }

    private static func switchOffResets(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.mouseEnabled = true
        rig.tick(after: 0)
        rig.tick(after: 50)
        rig.settings.mouseEnabled = false
        rig.tick(after: 5)
        rig.settings.mouseEnabled = true
        rig.tick(after: 0)
        suite.expect(rig.tick(after: 59).isEmpty, "switching back on starts a fresh interval, not the old one")
        suite.expect(rig.tick(after: 1) == [.mouse], "and it fires a full interval later")
    }

    private static func failedPostRetries(_ suite: TestSuite) {
        let rig = Rig()
        rig.settings.keyEnabled = true
        rig.tick(after: 0)
        rig.poster.succeeds = false
        suite.expect(rig.tick(after: 60).isEmpty && rig.engine.lastFired[.key] == nil, "a post that failed is not a jiggle")
        rig.poster.succeeds = true
        suite.expect(rig.tick(after: 5) == [.key], "it is retried on the next tick, not a whole interval later")
    }

    // MARK: Preferences

    private static func freshDefaults() -> (UserDefaults, String) {
        let id = UUID().uuidString
        return (UserDefaults(suiteName: "com.vorssaint.tests.jiggler-\(id)")!, "com.vorssaint.tests.jiggler-\(id)")
    }

    private static func settingsRoundTrip(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let fresh = LuskoJigglerSettings.read(defaults)
        suite.expect(!fresh.mouseEnabled && !fresh.keyEnabled && !fresh.onlyWhileIdle
                     && fresh.mouseInterval == 120 && fresh.keyInterval == 120 && fresh.key.code == 113,
                     "defaults: both off, two minutes, F15, idle-only off")
        defaults.set(true, forKey: "mixer.jiggler.mouse.enabled")
        defaults.set(900, forKey: "mixer.jiggler.mouse.intervalSeconds")
        defaults.set(true, forKey: "mixer.jiggler.key.enabled")
        defaults.set(15, forKey: "mixer.jiggler.key.intervalSeconds")
        defaults.set(90, forKey: "mixer.jiggler.key.code")
        defaults.set(true, forKey: "mixer.jiggler.onlyWhileIdle")
        let chosen = LuskoJigglerSettings.read(defaults)
        suite.expect(chosen.mouseEnabled && chosen.keyEnabled && chosen.onlyWhileIdle
                     && chosen.mouseInterval == 900 && chosen.keyInterval == 15 && chosen.key.name == "F20",
                     "what the user chose reads back")
        defaults.set(7, forKey: "mixer.jiggler.mouse.intervalSeconds")
        defaults.set(1, forKey: "mixer.jiggler.key.intervalSeconds")
        defaults.set(0, forKey: "mixer.jiggler.key.code")
        let bad = LuskoJigglerSettings.read(defaults)
        suite.expect(bad.mouseInterval == 120 && bad.keyInterval == 120 && bad.key.code == 113,
                     "an interval or key that is not on offer reads as the default")
        let registered = LuskoJigglerDefaults.registered
        suite.expect(registered.count == 6 && Set(registered.keys) == Set(LuskoJigglerDefaults.allKeys),
                     "all six keys are registered, so they travel with a settings backup")
    }

    private static func keyChoices(_ suite: TestSuite) {
        suite.expect(LuskoJigglerKey.choices.map(\.name) == ["F13", "F14", "F15", "F16", "F17", "F18", "F19", "F20",
                                                             "Shift", "Control", "Option"],
                     "the offered keys, in order")
        suite.expect(LuskoJigglerKey.choices.map(\.code) == [105, 107, 113, 106, 64, 79, 80, 90, 56, 59, 58],
                     "their virtual key codes")
        suite.expect(LuskoJigglerKey.choices.filter(\.isModifier).map(\.name) == ["Shift", "Control", "Option"],
                     "only Shift, Control and Option are modifiers")
        suite.expect(LuskoJigglerKey.default.name == "F15", "the default is F15")
        suite.expect(Set(LuskoJigglerKey.choices.map(\.code)).count == 11, "no key code is offered twice")
    }

    // MARK: Migration

    private static func migrationCarries(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "keepAwakeMouseJiggleEnabled")
        defaults.set(10, forKey: "keepAwakeMouseJiggleIntervalMinutes")
        suite.expect(LuskoJigglerMigration.run(defaults: defaults), "something was migrated")
        let moved = LuskoJigglerSettings.read(defaults)
        suite.expect(!moved.mouseEnabled && moved.mouseInterval == 600,
                     "the mouse jiggle is NOT switched on (wider scope than Keep Awake), the 10 minutes (600 s) are kept")
        suite.expect(!moved.keyEnabled, "the keyboard jiggle stays off")
        suite.expect(defaults.bool(forKey: "featureAvailable.jiggler"), "the module is installed so the user finds it")
        suite.expect(defaults.object(forKey: "keepAwakeMouseJiggleEnabled") == nil
                     && defaults.object(forKey: "keepAwakeMouseJiggleIntervalMinutes") == nil,
                     "the old keys are gone")
        for minutes in [1, 2, 5, 15] {
            let (d, n) = freshDefaults()
            defer { d.removePersistentDomain(forName: n) }
            d.set(true, forKey: "keepAwakeMouseJiggleEnabled")
            d.set(minutes, forKey: "keepAwakeMouseJiggleIntervalMinutes")
            LuskoJigglerMigration.run(defaults: d)
            suite.expect(LuskoJigglerSettings.read(d).mouseInterval == minutes * 60, "\(minutes) minutes become \(minutes * 60) seconds")
        }
    }

    private static func migrationOff(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "keepAwakeMouseJiggleEnabled")
        defaults.set(15, forKey: "keepAwakeMouseJiggleIntervalMinutes")
        LuskoJigglerMigration.run(defaults: defaults)
        let moved = LuskoJigglerSettings.read(defaults)
        suite.expect(!moved.mouseEnabled && moved.mouseInterval == 900, "off stays off, the interval is kept")
        suite.expect(defaults.persistentDomain(forName: name)?["featureAvailable.jiggler"] == nil, "an off jiggle does not install the module")
    }

    private static func migrationNewWins(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "keepAwakeMouseJiggleEnabled")
        defaults.set(5, forKey: "keepAwakeMouseJiggleIntervalMinutes")
        defaults.set(false, forKey: "mixer.jiggler.mouse.enabled")
        defaults.set(30, forKey: "mixer.jiggler.mouse.intervalSeconds")
        LuskoJigglerMigration.run(defaults: defaults)
        let kept = LuskoJigglerSettings.read(defaults)
        suite.expect(!kept.mouseEnabled && kept.mouseInterval == 30, "a choice already made in the Jiggler is not overwritten")
        suite.expect(defaults.object(forKey: "keepAwakeMouseJiggleEnabled") == nil, "the old keys are still cleared")
    }

    private static func migrationIdempotent(_ suite: TestSuite) {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(!LuskoJigglerMigration.run(defaults: defaults), "nothing to migrate reports false")
        suite.expect(defaults.persistentDomain(forName: name)?.isEmpty ?? true, "and writes nothing")
        defaults.set(true, forKey: "keepAwakeMouseJiggleEnabled")
        LuskoJigglerMigration.run(defaults: defaults)
        defaults.set(false, forKey: "mixer.jiggler.mouse.enabled")   // the user turns it off afterwards
        suite.expect(!LuskoJigglerMigration.run(defaults: defaults), "a second run migrates nothing")
        suite.expect(!LuskoJigglerSettings.read(defaults).mouseEnabled, "so it cannot switch the jiggle back on")
    }

    // MARK: Geometry, Command Bar, registry

    private static func geometry(_ suite: TestSuite) {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        suite.expect(LuskoJigglerGeometry.target(from: CGPoint(x: 500, y: 400), in: screen) == CGPoint(x: 501, y: 400),
                     "one pixel to the right")
        suite.expect(LuskoJigglerGeometry.target(from: CGPoint(x: 998, y: 400), in: screen) == CGPoint(x: 997, y: 400),
                     "at the right edge it goes left instead")
        suite.expect(LuskoJigglerGeometry.target(from: CGPoint(x: 5000, y: 400), in: screen) == CGPoint(x: 997, y: 400),
                     "a point off the display is pulled back inside before moving")
        suite.expect(LuskoJigglerGeometry.target(from: CGPoint(x: 1, y: 1), in: CGRect(x: 0, y: 0, width: 3, height: 3)) == nil,
                     "a display with no room to move gives no target")
        suite.expect(LuskoJigglerGeometry.target(from: CGPoint(x: 5, y: 5), in: CGRect(x: 0, y: 0, width: 5, height: 5)) == CGPoint(x: 2, y: 3),
                     "a tiny display still moves one point")
    }

    private static func commandBarRows(_ suite: TestSuite) {
        var settings = LuskoJigglerSettings.read(freshDefaults().0)
        suite.expect(LuskoJigglerCommandBarRows.rows(installed: false, settings: settings).isEmpty,
                     "no rows while the module is not installed")
        var rows = LuskoJigglerCommandBarRows.rows(installed: true, settings: settings)
        suite.expect(rows.map(\.id) == ["action.jiggler.mouse", "action.jiggler.key"], "one row per jiggler")
        suite.expect(rows.map(\.title) == ["Turn on mouse jiggle", "Turn on keyboard jiggle"], "both offer to turn on")
        suite.expect(rows.allSatisfy(\.turnsOn), "and running either turns it on")
        settings.mouseEnabled = true
        rows = LuskoJigglerCommandBarRows.rows(installed: true, settings: settings)
        suite.expect(rows.map(\.title) == ["Turn off mouse jiggle", "Turn on keyboard jiggle"],
                     "each row follows its own switch")
        suite.expect(rows.map(\.turnsOn) == [false, true], "the mouse row now turns it off")
        suite.expect(LuskoJigglerCommandBarRows.key(for: .mouse) == "mixer.jiggler.mouse.enabled"
                     && LuskoJigglerCommandBarRows.key(for: .key) == "mixer.jiggler.key.enabled",
                     "each row flips its own key")
    }

    private static func registered(_ suite: TestSuite) {
        let d = LuskoJigglerFeature.descriptor
        suite.expect(d.id == "jiggler" && d.settingsPageID == "jiggler" && d.panelSectionID == "jiggler",
                     "the id, the settings page and the panel section")
        suite.expect(d.enabledKeys == ["mixer.jiggler.mouse.enabled", "mixer.jiggler.key.enabled"],
                     "either switch counts as the module being on")
        suite.expect(d.permissions == [.accessibility] && !d.availableByDefault, "needs Accessibility, ships uninstalled")
        suite.expect(LuskoRegistry.all.contains { $0.descriptor.id == "jiggler" }, "it is in the registry")
        suite.expect(LuskoNavCatalog.item(forID: "jiggler")?.category == .mouseKeyboard, "it is in Mouse & Keyboard")
        suite.expect(AppFeature(rawValue: "jiggler") != nil, "and a feature case")
    }
}
