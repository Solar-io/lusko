// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions: hotkeys, auto-unpin timers and window matching for scripts.
// Run with `./build.sh --test-suite=lusko-float` (called from LuskoFloatTests).
// Every expectation is a hardcoded value, never derived from the constant it
// pins, and each test names the mutation that must fail it in
// docs/lusko/WPF-FLOAT-V2.md section 11.

import CoreGraphics
import Foundation

enum LuskoFloatControlTests {
    static func run(_ suite: TestSuite) {
        suite.run("AutoUnpinTests.testArmUsesInjectedClock") { testArmUsesInjectedClock(suite) }
        suite.run("AutoUnpinTests.testSanitizeClampsAndTurnsOff") { testSanitize(suite) }
        suite.run("AutoUnpinTests.testExpiryIsInclusiveAtTheDeadline") { testExpiryBoundary(suite) }
        suite.run("AutoUnpinTests.testNextDeadlineAndRemainingRoundUp") { testNextDeadlineAndRemaining(suite) }
        suite.run("AutoUnpinTests.testParseCustom") { testParseCustom(suite) }
        suite.run("AutoUnpinTests.testTimerFieldsRoundTripAndV1LoadsOff") { testTimerFieldsRoundTrip(suite) }
        suite.run("HotkeyTests.testFrontmostIsTopOrdinaryWindowOfFrontApp") { testFrontmost(suite) }
        suite.run("HotkeyTests.testPinPlan") { testPinPlan(suite) }
        suite.run("HotkeyTests.testReleaseTargetPrefersFrontmostFloat") { testReleaseTarget(suite) }
        suite.run("HotkeyTests.testRolesAreWiredAndOffByDefault") { testRoleWiring(suite) }
        suite.run("ScriptTests.testMatchByAppAndTitle") { testMatch(suite) }
        suite.run("ScriptTests.testListReply") { testListReply(suite) }
        suite.run("ScriptTests.testWindowsReply") { testWindowsReply(suite) }
    }

    private static func testWindowsReply(_ suite: TestSuite) {
        let name = "ScriptTests.testWindowsReply"
        suite.expect(LuskoFloatReply.windows([]) == "[]", "\(name): no windows is an empty array")
        let text = LuskoFloatReply.windows([
            .init(windowID: 4123, app: "Safari", bundleID: "com.apple.Safari", title: "Apple", onScreen: true),
            .init(windowID: 77, app: "Notes", bundleID: "com.apple.Notes", title: "", onScreen: false),
        ])
        let expected = "[{\"app\":\"Safari\",\"bundleID\":\"com.apple.Safari\",\"onScreen\":true,"
            + "\"title\":\"Apple\",\"windowID\":4123},"
            + "{\"app\":\"Notes\",\"bundleID\":\"com.apple.Notes\",\"onScreen\":false,\"title\":\"\",\"windowID\":77}]"
        suite.expect(text == expected, "\(name): exact JSON with a numeric window id and real booleans: got \(text)")
    }

    private static func fixedClock(_ seconds: Double) -> () -> Date {
        { Date(timeIntervalSince1970: seconds) }
    }

    private static func record(_ id: String, unpinAt: Double? = nil, minutes: Int? = nil) -> LuskoFloatRecord {
        LuskoFloatRecord(id: id, bundleID: "com.example.chat", windowTitle: "Team", titleIsStable: true,
                         unpinMinutes: minutes, unpinAt: unpinAt)
    }

    // MARK: Auto-unpin

    private static func testArmUsesInjectedClock(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testArmUsesInjectedClock"
        var r = record("f1")
        LuskoFloatAutoUnpin.arm(&r, minutes: 30, clock: fixedClock(1_000_000))
        suite.expect(r.unpinMinutes == 30, "\(name): the setting is kept: got \(String(describing: r.unpinMinutes))")
        suite.expect(r.unpinAt == 1_001_800, "\(name): deadline is clock + 30 min: got \(String(describing: r.unpinAt))")
        LuskoFloatAutoUnpin.arm(&r, minutes: 15, clock: fixedClock(2_000_000))
        suite.expect(r.unpinAt == 2_000_900, "\(name): re-arming counts from the new time: got \(String(describing: r.unpinAt))")
        LuskoFloatAutoUnpin.arm(&r, minutes: nil, clock: fixedClock(2_000_000))
        suite.expect(r.unpinMinutes == nil && r.unpinAt == nil, "\(name): nil turns it off and clears the deadline")
    }

    private static func testSanitize(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testSanitizeClampsAndTurnsOff"
        suite.expect(LuskoFloatAutoUnpin.sanitize(nil) == nil, "\(name): nil stays off")
        suite.expect(LuskoFloatAutoUnpin.sanitize(0) == nil, "\(name): zero is off")
        suite.expect(LuskoFloatAutoUnpin.sanitize(-5) == nil, "\(name): negative is off")
        suite.expect(LuskoFloatAutoUnpin.sanitize(45) == 45, "\(name): 45 is kept")
        suite.expect(LuskoFloatAutoUnpin.sanitize(1440) == 1440, "\(name): a day is kept")
        suite.expect(LuskoFloatAutoUnpin.sanitize(5000) == 1440, "\(name): more than a day is clamped to a day")
        var r = record("f1")
        LuskoFloatAutoUnpin.arm(&r, minutes: 0, clock: fixedClock(10))
        suite.expect(r.unpinAt == nil, "\(name): arming with 0 leaves no deadline")
        LuskoFloatAutoUnpin.arm(&r, minutes: 99_999, clock: fixedClock(0))
        suite.expect(r.unpinAt == 86_400 && r.unpinMinutes == 1440, "\(name): arming clamps: got \(String(describing: r.unpinAt))")
    }

    private static func testExpiryBoundary(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testExpiryIsInclusiveAtTheDeadline"
        let r = record("f1", unpinAt: 5_000)
        suite.expect(!LuskoFloatAutoUnpin.isExpired(r, clock: fixedClock(4_999)), "\(name): one second early is not expired")
        suite.expect(LuskoFloatAutoUnpin.isExpired(r, clock: fixedClock(5_000)), "\(name): exactly at the deadline is expired")
        suite.expect(LuskoFloatAutoUnpin.isExpired(r, clock: fixedClock(9_000)), "\(name): after it is expired")
        suite.expect(!LuskoFloatAutoUnpin.isExpired(record("f2"), clock: fixedClock(9_999_999)),
                     "\(name): no timer never expires")
        let records = [record("a", unpinAt: 100), record("b"), record("c", unpinAt: 900), record("d", unpinAt: 200)]
        suite.expect(LuskoFloatAutoUnpin.expiredIDs(in: records, clock: fixedClock(250)) == ["a", "d"],
                     "\(name): only the ones past due, in record order: got \(LuskoFloatAutoUnpin.expiredIDs(in: records, clock: fixedClock(250)))")
        suite.expect(LuskoFloatAutoUnpin.expiredIDs(in: [], clock: fixedClock(250)).isEmpty, "\(name): nothing to expire")
    }

    private static func testNextDeadlineAndRemaining(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testNextDeadlineAndRemainingRoundUp"
        let records = [record("a", unpinAt: 900), record("b"), record("c", unpinAt: 300)]
        suite.expect(LuskoFloatAutoUnpin.nextDeadline(in: records) == Date(timeIntervalSince1970: 300),
                     "\(name): the earliest deadline wins")
        suite.expect(LuskoFloatAutoUnpin.nextDeadline(in: [record("x")]) == nil, "\(name): none armed means no deadline")
        let r = record("f1", unpinAt: 1_000)
        suite.expect(LuskoFloatAutoUnpin.minutesRemaining(r, clock: fixedClock(940)) == 1, "\(name): 60 s left is 1 min")
        suite.expect(LuskoFloatAutoUnpin.minutesRemaining(r, clock: fixedClock(939)) == 2, "\(name): 61 s left rounds up to 2")
        suite.expect(LuskoFloatAutoUnpin.minutesRemaining(r, clock: fixedClock(999)) == 1, "\(name): 1 s left is still 1, never 0")
        suite.expect(LuskoFloatAutoUnpin.minutesRemaining(r, clock: fixedClock(1_500)) == 0, "\(name): past due is 0, not negative")
        suite.expect(LuskoFloatAutoUnpin.minutesRemaining(record("f2"), clock: fixedClock(0)) == nil, "\(name): no timer is nil")
    }

    private static func testParseCustom(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testParseCustom"
        let cases: [(String, Int?)] = [
            ("45", 45), ("45m", 45), (" 45 min ", 45), ("2h", 120), ("1.5h", 90), ("1 hour", 60),
            ("0", nil), ("-5", nil), ("abc", nil), ("", nil), ("3d", nil), ("12.5.1", nil),
            ("99h", 1440), ("10000", 1440),
        ]
        for (input, expected) in cases {
            let got = LuskoFloatAutoUnpin.parseCustom(input)
            suite.expect(got == expected, "\(name): \"\(input)\" -> got \(String(describing: got)), expected \(String(describing: expected))")
        }
    }

    private static func testTimerFieldsRoundTrip(_ suite: TestSuite) {
        let name = "AutoUnpinTests.testTimerFieldsRoundTripAndV1LoadsOff"
        let with = """
        {"schemaVersion":1,"floats":[{"id":"f1","bundleID":"com.example.chat","windowTitle":"Team","titleIsStable":true,
         "displayID":1,"frame":[320,180,480,300],"scaleMode":"fitWidth","mode":"live","rate":"standard",
         "opacity":0.85,"clickThrough":false,"level":"floating","unpinMinutes":30,"unpinAt":1760000000.5}]}
        """
        guard let document = try? LuskoConfigDocument(serialized: Data(with.utf8)),
              let data = try? document.serialized(),
              let again = try? LuskoConfigDocument(serialized: data) else {
            suite.expect(false, "\(name): a file with timer fields loads and round-trips")
            return
        }
        suite.expect(again.floats.first?.unpinMinutes == 30 && again.floats.first?.unpinAt == 1_760_000_000.5,
                     "\(name): both fields survive a write and reload: got \(String(describing: again.floats.first))")
        suite.expect(String(decoding: data, as: UTF8.self).contains("\"unpinAt\""), "\(name): the deadline is written")
        let v1 = """
        {"schemaVersion":1,"floats":[{"id":"f1","bundleID":"com.example.chat","windowTitle":"Team","titleIsStable":true,
         "displayID":1,"frame":[320,180,480,300],"scaleMode":"fitWidth","mode":"live","rate":"standard",
         "opacity":0.85,"clickThrough":false,"level":"floating"}]}
        """
        let old = try? LuskoConfigDocument(serialized: Data(v1.utf8))
        suite.expect(old?.floats.first?.unpinMinutes == nil && old?.floats.first?.unpinAt == nil,
                     "\(name): an older file loads with the timer off")
        let plain = (try? LuskoConfigDocument(serialized: Data(v1.utf8)).serialized()).map { String(decoding: $0, as: UTF8.self) } ?? ""
        suite.expect(!plain.contains("unpin"), "\(name): a float with no timer writes no timer keys")
    }

    // MARK: Hotkeys

    private static func row(_ id: UInt32, pid: Int32, layer: Int = 0, alpha: Double = 1,
                            w: CGFloat = 800, h: CGFloat = 600) -> LuskoFloatWindowRow {
        LuskoFloatWindowRow(windowID: id, ownerPID: pid, layer: layer, alpha: alpha, size: CGSize(width: w, height: h))
    }

    private static func testFrontmost(_ suite: TestSuite) {
        let name = "HotkeyTests.testFrontmostIsTopOrdinaryWindowOfFrontApp"
        let rows = [
            row(10, pid: 200),                       // another app, in front
            row(11, pid: 100, layer: 25),            // front app's menu-like surface
            row(12, pid: 100, alpha: 0),             // invisible
            row(13, pid: 100, w: 30, h: 600),        // helper sliver
            row(14, pid: 100),                       // the one
            row(15, pid: 100),                       // behind it
        ]
        suite.expect(LuskoFloatControl.frontmostWindowID(rows: rows, frontPID: 100, ownPID: 999) == 14,
                     "\(name): skips other apps, layers, invisible and tiny windows: got \(String(describing: LuskoFloatControl.frontmostWindowID(rows: rows, frontPID: 100, ownPID: 999)))")
        suite.expect(LuskoFloatControl.frontmostWindowID(rows: rows, frontPID: 300, ownPID: 999) == nil,
                     "\(name): an app with no window gives nil")
        suite.expect(LuskoFloatControl.frontmostWindowID(rows: rows, frontPID: 100, ownPID: 100) == nil,
                     "\(name): Lusko itself is never the answer")
        suite.expect(LuskoFloatControl.frontmostWindowID(rows: [row(20, pid: 100, w: 50, h: 50)], frontPID: 100, ownPID: 999) == 20,
                     "\(name): 50 x 50 is large enough")
    }

    private static func testPinPlan(_ suite: TestSuite) {
        let name = "HotkeyTests.testPinPlan"
        let floats = [LuskoFloatRef(id: "f1", boundWindowID: 14), LuskoFloatRef(id: "f2", boundWindowID: nil)]
        suite.expect(LuskoFloatControl.pinPlan(frontWindowID: nil, floats: floats) == .nothingToPin, "\(name): no window, nothing to pin")
        suite.expect(LuskoFloatControl.pinPlan(frontWindowID: 14, floats: floats) == .alreadyPinned(floatID: "f1"),
                     "\(name): a window that has a float comes forward instead")
        suite.expect(LuskoFloatControl.pinPlan(frontWindowID: 15, floats: floats) == .pin(windowID: 15),
                     "\(name): a new window is pinned")
        suite.expect(LuskoFloatControl.pinPlan(frontWindowID: 15, floats: []) == .pin(windowID: 15), "\(name): with no floats too")
    }

    private static func testReleaseTarget(_ suite: TestSuite) {
        let name = "HotkeyTests.testReleaseTargetPrefersFrontmostFloat"
        let floats = [LuskoFloatRef(id: "f1", boundWindowID: 14), LuskoFloatRef(id: "f2", boundWindowID: 20),
                      LuskoFloatRef(id: "f3", boundWindowID: nil)]
        suite.expect(LuskoFloatControl.releaseTarget(frontWindowID: 14, floats: floats) == "f1",
                     "\(name): the frontmost window's own float, even when it is not the newest")
        suite.expect(LuskoFloatControl.releaseTarget(frontWindowID: 99, floats: floats) == "f3",
                     "\(name): otherwise the newest")
        suite.expect(LuskoFloatControl.releaseTarget(frontWindowID: nil, floats: floats) == "f3", "\(name): no front window, the newest")
        suite.expect(LuskoFloatControl.releaseTarget(frontWindowID: 14, floats: []) == nil, "\(name): nothing floated, nothing to release")
    }

    private static func testRoleWiring(_ suite: TestSuite) {
        let name = "HotkeyTests.testRolesAreWiredAndOffByDefault"
        let pin = GlobalShortcutRole.floatPin
        let release = GlobalShortcutRole.floatRelease
        let all = GlobalShortcutRole.floatReleaseAll
        suite.expect(pin.storageKey == "mixer.float.hotkey.pin" && release.storageKey == "mixer.float.hotkey.release"
                        && all.storageKey == "mixer.float.hotkey.releaseAll",
                     "\(name): storage keys are the Float namespace: \(pin.storageKey), \(release.storageKey), \(all.storageKey)")
        suite.expect(pin.defaultShortcut.storageValue == "control+option+command:3"
                        && release.defaultShortcut.storageValue == "control+option+command:7"
                        && all.defaultShortcut.storageValue == "control+option+shift+command:7",
                     "\(name): default combinations: \(pin.defaultShortcut.storageValue), \(release.defaultShortcut.storageValue), \(all.defaultShortcut.storageValue)")
        for role in [pin, release, all] {
            suite.expect(role.feature == .float, "\(name): \(role.storageKey) belongs to the Float feature")
            suite.expect(role.requiredEnableKeys == ["mixer.float.hotkeysEnabled", "mixer.float.enabled"],
                         "\(name): \(role.storageKey) needs the hotkey switch AND the feature switch: got \(role.requiredEnableKeys)")
        }
        let registered = Defaults.registeredDefaults
        suite.expect(registered["mixer.float.hotkeysEnabled"] as? Bool == false, "\(name): the hotkey switch ships OFF")
        suite.expect(registered["mixer.float.defaultUnpinMinutes"] as? Int == 0, "\(name): the default timer ships off")
        suite.expect(registered[pin.storageKey] as? String == "control+option+command:3", "\(name): the pin default is registered")
        suite.expect(registered[all.storageKey] as? String == "control+option+shift+command:7", "\(name): the release-all default is registered")
        // Off by default means: with the switch off none of the three is active.
        let off = GlobalShortcutRole.activeRoles(isOn: { $0 == "mixer.float.enabled" })
        suite.expect(![pin, release, all].contains(where: off.contains), "\(name): switch off, no Float role is active")
        let on = GlobalShortcutRole.activeRoles(isOn: { _ in true })
        suite.expect([pin, release, all].allSatisfy(on.contains), "\(name): switches on, all three are active")
        // The new defaults must not take a combination another role already owns.
        let others = GlobalShortcutRole.allCases.filter { ![pin, release, all].contains($0) }
        suite.expect(![pin, release, all].contains { role in others.contains { $0.defaultShortcut == role.defaultShortcut } },
                     "\(name): no default collides with another role's")
    }

    // MARK: Scripts

    private static func win(_ id: UInt32, _ app: String, _ bundle: String, _ title: String,
                            onScreen: Bool = true) -> LuskoFloatNameable {
        LuskoFloatNameable(windowID: id, appName: app, bundleID: bundle, title: title, isOnScreen: onScreen)
    }

    private static func testMatch(_ suite: TestSuite) {
        let name = "ScriptTests.testMatchByAppAndTitle"
        let list = [
            win(1, "Safari", "com.apple.Safari", "Apple", onScreen: false),
            win(2, "Safari", "com.apple.Safari", "Apple Developer"),
            win(3, "Safari", "com.apple.Safari", "Developer Docs"),
            win(4, "Café", "com.example.cafe", "Menu"),
            win(5, "Notes", "com.apple.Notes", ""),
        ]
        func m(_ app: String, _ title: String?) -> UInt32? { LuskoFloatControl.match(app: app, title: title, in: list) }
        suite.expect(m("Safari", "Apple") == 1, "\(name): an exact title beats a partial one even off-screen: got \(String(describing: m("Safari", "Apple")))")
        suite.expect(m("safari", "developer docs") == 3, "\(name): case-insensitive exact title")
        suite.expect(m("Safari", "Developer") == 2, "\(name): a partial title takes the first on-screen match: got \(String(describing: m("Safari", "Developer")))")
        suite.expect(m("com.apple.Safari", "Docs") == 3, "\(name): a bundle id names the app")
        suite.expect(m("Safari", nil) == 2, "\(name): no title takes the first on-screen window: got \(String(describing: m("Safari", nil)))")
        suite.expect(m("Safari", "") == 2, "\(name): an empty title is no title")
        suite.expect(m("cafe", "menu") == 4, "\(name): accents do not matter")
        suite.expect(m("Safari", "Nothing like it") == nil, "\(name): an unmatched title is nil, not the first window")
        suite.expect(m("Mail", nil) == nil, "\(name): an app with no window is nil")
        suite.expect(m("", "Apple") == nil, "\(name): an empty app is nil")
        suite.expect(m("Notes", nil) == 5, "\(name): an untitled window is matched by app alone")
    }

    private static func testListReply(_ suite: TestSuite) {
        let name = "ScriptTests.testListReply"
        suite.expect(LuskoFloatReply.list([]) == "[]", "\(name): no floats is an empty array")
        let text = LuskoFloatReply.list([
            .init(id: "f1", app: "Safari", bundleID: "com.apple.Safari", title: "A/B \"q\"", state: "live",
                  autoUnpinMinutes: 30, minutesLeft: 12),
            .init(id: "f2", app: "Notes", bundleID: "com.apple.Notes", title: "", state: "resolving",
                  autoUnpinMinutes: nil, minutesLeft: nil),
        ])
        let expected = "[{\"app\":\"Safari\",\"autoUnpinMinutes\":30,\"bundleID\":\"com.apple.Safari\",\"id\":\"f1\","
            + "\"minutesLeft\":12,\"state\":\"live\",\"title\":\"A/B \\\"q\\\"\"},"
            + "{\"app\":\"Notes\",\"autoUnpinMinutes\":0,\"bundleID\":\"com.apple.Notes\",\"id\":\"f2\","
            + "\"state\":\"resolving\",\"title\":\"\"}]"
        suite.expect(text == expected, "\(name): exact JSON, keys sorted, no minutesLeft without a timer: got \(text)")
    }
}
