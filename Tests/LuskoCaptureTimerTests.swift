// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Capture+ hint-bar chips and the capture timer. Expectations are
// hard-coded, never read from the code under test.

import Foundation

enum LuskoCaptureTimerTests {
    static func run(_ suite: TestSuite) {
        suite.run("CaptureChipTests.testEachChipPerformsExactlyItsOwnAction") { testChipActions(suite) }
        suite.run("CaptureChipTests.testOnlyTheScreenChipCaptures") { testOnlyScreenChipCaptures(suite) }
        suite.run("CaptureChipTests.testNextModeWraps") { testNextMode(suite) }
        suite.run("CaptureTimerTests.testCountsDownThenFires") { testCountdown(suite) }
        suite.run("CaptureTimerTests.testEscapeCancelsAndNothingFiresAfter") { testCancel(suite) }
        suite.run("CaptureTimerTests.testRefusesOddDelaysAndDoubleStart") { testRefusals(suite) }
        suite.run("CaptureTimerTests.testGrabAtZeroExcludesTheCountdownWindow") { testExclusion(suite) }
        suite.run("CaptureTimerTests.testLastDelayIsRemembered") { testRemembered(suite) }
        suite.run("CaptureTimerTests.testNewStringsExistInAllThirteenLanguages") { testStrings(suite) }
    }

    // MARK: Chips

    private final class Recorder: LuskoCaptureChipTarget {
        var calls: [String] = []
        var captures = 0
        func chipSelectNextMode() { calls.append("mode") }
        func chipCaptureScreen() { calls.append("screen"); captures += 1 }
        func chipToggleScrolling() { calls.append("scrolling") }
        func chipToggleZoom() { calls.append("zoom") }
        func chipCopyColor() { calls.append("copyColor") }
        func chipRepeatRegion() { calls.append("repeat") }
    }

    private static func testChipActions(_ suite: TestSuite) {
        let name = "CaptureChipTests.testEachChipPerformsExactlyItsOwnAction"
        let expected: [(LuskoCaptureChip, String)] = [
            (.nextMode, "mode"), (.captureScreen, "screen"), (.scrolling, "scrolling"),
            (.zoom, "zoom"), (.copyColor, "copyColor"), (.repeatRegion, "repeat"),
        ]
        suite.expect(LuskoCaptureChip.allCases.count == expected.count,
                     "\(name): six chips: got \(LuskoCaptureChip.allCases.count)")
        for (chip, call) in expected {
            let target = Recorder()
            chip.perform(on: target)
            suite.expect(target.calls == [call], "\(name): \(chip) -> \(call): got \(target.calls)")
        }
    }

    private static func testOnlyScreenChipCaptures(_ suite: TestSuite) {
        let name = "CaptureChipTests.testOnlyTheScreenChipCaptures"
        for chip in LuskoCaptureChip.allCases {
            let target = Recorder()
            chip.perform(on: target)
            let expectCapture = chip == .captureScreen
            suite.expect((target.captures == 1) == expectCapture,
                         "\(name): \(chip) captured \(target.captures) time(s), expected capture: \(expectCapture)")
            suite.expect(chip.capturesImmediately == expectCapture, "\(name): \(chip) flag")
        }
    }

    private static func testNextMode(_ suite: TestSuite) {
        let name = "CaptureChipTests.testNextModeWraps"
        let tools = ["screenshot", "recording", "text", "color"]
        suite.expect(LuskoCaptureChipModes.next(after: "screenshot", in: tools) == "recording", "\(name): first")
        suite.expect(LuskoCaptureChipModes.next(after: "color", in: tools) == "screenshot", "\(name): wraps")
        suite.expect(LuskoCaptureChipModes.next(after: "screenshot", in: ["screenshot"]) == nil,
                     "\(name): a single mode has nowhere to go")
        suite.expect(LuskoCaptureChipModes.next(after: "missing", in: tools) == nil, "\(name): unknown mode")
    }

    // MARK: Timer

    private static func testCountdown(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testCountsDownThenFires"
        var timer = LuskoCaptureTimer()
        suite.expect(timer.phase == .idle && !timer.isCounting, "\(name): starts idle")
        suite.expect(timer.tick() == .ignored, "\(name): an idle tick means nothing")
        suite.expect(timer.start(seconds: 3), "\(name): 3 s accepted")
        suite.expect(timer.phase == .counting(remaining: 3), "\(name): shows 3")
        suite.expect(timer.tick() == .display(2), "\(name): after 1 s shows 2")
        suite.expect(timer.tick() == .display(1), "\(name): after 2 s shows 1")
        suite.expect(timer.tick() == .fire, "\(name): after 3 s it fires")
        suite.expect(timer.phase == .fired && !timer.isCounting, "\(name): fired is final")
        suite.expect(timer.tick() == .ignored, "\(name): it cannot fire twice")
    }

    private static func testCancel(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testEscapeCancelsAndNothingFiresAfter"
        var timer = LuskoCaptureTimer()
        suite.expect(!timer.cancel(), "\(name): nothing to cancel while idle")
        _ = timer.start(seconds: 5)
        _ = timer.tick()
        suite.expect(timer.cancel(), "\(name): Esc cancels a running countdown")
        suite.expect(timer.phase == .cancelled, "\(name): cancelled")
        suite.expect(timer.tick() == .ignored, "\(name): the pending tick does not fire a capture")
        suite.expect(!timer.cancel(), "\(name): a second Esc has nothing to cancel")
        suite.expect(timer.start(seconds: 5), "\(name): a new countdown can start afterwards")
    }

    private static func testRefusals(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testRefusesOddDelaysAndDoubleStart"
        var timer = LuskoCaptureTimer()
        for odd in [0, 1, 4, 7, 60, -3] {
            suite.expect(!timer.start(seconds: odd), "\(name): \(odd) s refused")
            suite.expect(timer.phase == .idle, "\(name): \(odd) s leaves it idle")
        }
        suite.expect(timer.start(seconds: 10), "\(name): 10 s accepted")
        suite.expect(!timer.start(seconds: 3), "\(name): a running countdown is not restarted")
        suite.expect(timer.phase == .counting(remaining: 10), "\(name): still on 10")
        suite.expect(LuskoCaptureTimer.allowedDelays == [3, 5, 10], "\(name): offered delays")
    }

    private static func testExclusion(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testGrabAtZeroExcludesTheCountdownWindow"
        let session: Set<UInt32> = [11, 12]
        suite.expect(LuskoCaptureTimer.excludedWindows(protected: session, countdownWindow: 99) == [11, 12, 99],
                     "\(name): the countdown window joins the protected ones")
        suite.expect(LuskoCaptureTimer.excludedWindows(protected: session, countdownWindow: nil) == session,
                     "\(name): no countdown window, nothing added")
        suite.expect(LuskoCaptureTimer.excludedWindows(protected: session, countdownWindow: 0) == session,
                     "\(name): window number 0 is not a window")
        suite.expect(LuskoCaptureTimer.excludedWindows(protected: [], countdownWindow: 7) == [7],
                     "\(name): protected set may be empty")
        // The grab only happens on the tick that fires, and that is when the
        // countdown window must be excluded.
        var timer = LuskoCaptureTimer()
        _ = timer.start(seconds: 3)
        var grabs: [Set<UInt32>] = []
        for _ in 0..<5 {
            if timer.tick() == .fire {
                grabs.append(LuskoCaptureTimer.excludedWindows(protected: session, countdownWindow: 99))
            }
        }
        suite.expect(grabs == [[11, 12, 99]], "\(name): exactly one grab, with the countdown excluded: got \(grabs)")
    }

    private static func testRemembered(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testLastDelayIsRemembered"
        let suiteName = "vorss.tests.capturetimer"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            suite.expect(false, "\(name): suite defaults unavailable"); return
        }
        defaults.removePersistentDomain(forName: suiteName)
        suite.expect(LuskoCaptureTimer.lastDelay(defaults: defaults) == 5, "\(name): defaults to 5 s")
        LuskoCaptureTimer.remember(10, defaults: defaults)
        suite.expect(LuskoCaptureTimer.lastDelay(defaults: defaults) == 10, "\(name): remembers 10")
        LuskoCaptureTimer.remember(4, defaults: defaults)
        suite.expect(LuskoCaptureTimer.lastDelay(defaults: defaults) == 10, "\(name): an odd value is not stored")
        defaults.set(99, forKey: "mixer.capturePlus.timerDelay")
        suite.expect(LuskoCaptureTimer.lastDelay(defaults: defaults) == 5, "\(name): a corrupt value falls back")
        suite.expect(LuskoCaptureTimer.nextDelay(after: 3) == 5, "\(name): 3 -> 5")
        suite.expect(LuskoCaptureTimer.nextDelay(after: 5) == 10, "\(name): 5 -> 10")
        suite.expect(LuskoCaptureTimer.nextDelay(after: 10) == 3, "\(name): 10 -> 3")
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Strings

    private static func testStrings(_ suite: TestSuite) {
        let name = "CaptureTimerTests.testNewStringsExistInAllThirteenLanguages"
        let all = AppLanguage.allCases
        suite.expect(all.count == 13, "\(name): thirteen languages: got \(all.count)")
        var english: ScreenshotFeatureStrings?
        for language in all {
            let s = FeatureStrings.screenshot(language)
            if language == .enUS { english = s }
            let fields = [s.chipModeHelp, s.chipScreenHelp, s.chipScrollingHelp, s.chipZoomHelp,
                          s.chipCopyColorHelp, s.chipRepeatHelp, s.timerChipHelpFormat, s.timerStepHelp]
            suite.expect(fields.allSatisfy { !$0.isEmpty }, "\(name): \(language.rawValue) has every string")
            suite.expect(s.timerChipHelpFormat.contains("%d"),
                         "\(name): \(language.rawValue) timer tooltip carries the seconds")
            // The chip faces are words now (solar.io, 2026-12-12), so every language needs them.
            let faces = [s.chipModeLabel, s.chipScreenLabel, s.chipScrollingLabel, s.chipZoomLabel,
                         s.chipCopyColorLabel, s.chipRepeatLabel, s.chipTimerLabel,
                         s.hintDragOrClick, s.hintTextMode, s.hintColorMode]
            suite.expect(faces.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                         "\(name): \(language.rawValue) has every chip label and hint")
            if language != .enUS, let english {
                suite.expect(s.chipScreenHelp != english.chipScreenHelp,
                             "\(name): \(language.rawValue) is translated, not English")
                suite.expect(s.chipScreenLabel != english.chipScreenLabel
                             && s.hintDragOrClick != english.hintDragOrClick,
                             "\(name): \(language.rawValue) chip labels are translated, not English")
            }
        }
    }
}
