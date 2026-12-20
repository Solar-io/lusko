// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3: the pure parts of the live rewrite path (internal plan, section 7). Run with
// `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run). Expected values are HARDCODED. The double-tap recogniser
// is driven with an injected clock (plain times). The sentence line uses a fake glyph source, never AX.
// Tests/LuskoWriterRW3Mutations.sh breaks each rule and names the test that must fail.

import CoreGraphics
import Foundation

enum LuskoWriterRW3Tests {
    static let caseNames = [
        "testDoubleTapFiresOnSecondTap", "testDoubleTapWindowBoundary", "testDoubleTapWindowExpires", "testDoubleTapKeySpoilsTap",
        "testDoubleTapHeldNeverFires", "testDoubleTapThreeTapsFireOnce", "testDoubleTapChordStartingWithModifier",
        "testDoubleTapOtherModifierBetween", "testDoubleTapOptionAndWindowClamp",
        "testLastSentenceRange", "testSentenceSegmentsWrap", "testSentenceSegmentsMissingGlyph",
        "testSentenceSegmentsNeighboursExcluded", "testSentenceSweepSeconds", "testAutoRewritePolicy",
        "testStatusRewriteFields",
    ]
    static let expectedCases = 16

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterRW3Tests"
        suite.run("\(t).testDoubleTapFiresOnSecondTap") { doubleTapFires(suite) }
        suite.run("\(t).testDoubleTapWindowBoundary") { doubleTapBoundary(suite) }
        suite.run("\(t).testDoubleTapWindowExpires") { doubleTapExpires(suite) }
        suite.run("\(t).testDoubleTapKeySpoilsTap") { doubleTapKeySpoils(suite) }
        suite.run("\(t).testDoubleTapHeldNeverFires") { doubleTapHeld(suite) }
        suite.run("\(t).testDoubleTapThreeTapsFireOnce") { doubleTapThree(suite) }
        suite.run("\(t).testDoubleTapChordStartingWithModifier") { doubleTapChord(suite) }
        suite.run("\(t).testDoubleTapOtherModifierBetween") { doubleTapOtherModifierBetween(suite) }
        suite.run("\(t).testDoubleTapOptionAndWindowClamp") { doubleTapOptionClamp(suite) }
        suite.run("\(t).testLastSentenceRange") { lastSentence(suite) }
        suite.run("\(t).testSentenceSegmentsWrap") { segmentsWrap(suite) }
        suite.run("\(t).testSentenceSegmentsMissingGlyph") { segmentsMissing(suite) }
        suite.run("\(t).testSentenceSegmentsNeighboursExcluded") { segmentsNeighbours(suite) }
        suite.run("\(t).testSentenceSweepSeconds") { sweep(suite) }
        suite.run("\(t).testAutoRewritePolicy") { autoPolicy(suite) }
        suite.run("\(t).testStatusRewriteFields") { statusFields(suite) }
        return expectedCases
    }

    // MARK: double tap (injected clock: the times below are seconds since the start of the test)

    private typealias Shift = LuskoWriterDoubleTapModifier

    private static func tap(_ r: inout LuskoWriterDoubleTapRecogniser, _ m: Shift, pressAt: TimeInterval, releaseAt: TimeInterval) -> Shift? {
        let first = r.flagsChanged(down: [m], at: pressAt)
        let second = r.flagsChanged(down: [], at: releaseAt)
        return second ?? first
    }

    private static func doubleTapFires(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        let a = tap(&r, .shift, pressAt: 0.00, releaseAt: 0.05)
        let b = tap(&r, .shift, pressAt: 0.15, releaseAt: 0.20)
        suite.expect(a == nil, "double tap: a single tap does not fire")
        suite.expect(b == .shift, "double tap: Shift then Shift inside the window fires Shift (got \(String(describing: b)))")
    }

    private static func doubleTapBoundary(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = tap(&r, .shift, pressAt: 0.00, releaseAt: 0.05)
        // The second press starts 290 ms after the first release, inside the default 300 ms window.
        let fired = tap(&r, .shift, pressAt: 0.34, releaseAt: 0.39)
        suite.expect(fired == .shift, "double tap: a second press 290 ms after the first release fires")
    }

    private static func doubleTapExpires(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = tap(&r, .shift, pressAt: 0.00, releaseAt: 0.05)
        let late = tap(&r, .shift, pressAt: 0.50, releaseAt: 0.55)
        suite.expect(late == nil, "double tap: a second tap 450 ms after the first does not fire")
        // The late tap is itself a fresh first tap, so one more tap inside its window does fire.
        let next = tap(&r, .shift, pressAt: 0.60, releaseAt: 0.65)
        suite.expect(next == .shift, "double tap: the late tap became a fresh first tap")
    }

    private static func doubleTapKeySpoils(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = r.flagsChanged(down: [.shift], at: 0.00)
        r.keyDown()  // Shift+A: typing a capital
        let released = r.flagsChanged(down: [], at: 0.05)
        suite.expect(released == nil, "double tap: Shift held while a key was typed is not a tap")
        // A key between two taps also breaks the pair.
        _ = tap(&r, .shift, pressAt: 0.10, releaseAt: 0.12)
        r.keyDown()
        let after = tap(&r, .shift, pressAt: 0.20, releaseAt: 0.25)
        suite.expect(after == nil, "double tap: a key typed between two taps breaks the double tap")
    }

    private static func doubleTapHeld(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        let held = tap(&r, .shift, pressAt: 0.00, releaseAt: 1.00)
        let again = tap(&r, .shift, pressAt: 1.10, releaseAt: 1.20)
        suite.expect(held == nil && again == nil, "double tap: a held Shift (over 250 ms) never counts, twice over")
    }

    private static func doubleTapThree(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        var fires = 0
        for start in [0.00, 0.15, 0.30] {
            if tap(&r, .shift, pressAt: start, releaseAt: start + 0.05) != nil { fires += 1 }
        }
        suite.expect(fires == 1, "double tap: three quick taps fire exactly once (got \(fires))")
    }

    private static func doubleTapChord(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = r.flagsChanged(down: [.shift], at: 0.00)
        _ = r.flagsChanged(down: [.shift, .control], at: 0.05)  // Shift+Control chord
        _ = r.flagsChanged(down: [.shift], at: 0.10)
        _ = r.flagsChanged(down: [], at: 0.12)
        let chordThenTap = tap(&r, .shift, pressAt: 0.20, releaseAt: 0.25)
        suite.expect(chordThenTap == nil, "double tap: a Shift chord does not count toward a Shift double tap")
    }

    private static func doubleTapOtherModifierBetween(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = tap(&r, .shift, pressAt: 0.00, releaseAt: 0.05)
        _ = tap(&r, .control, pressAt: 0.10, releaseAt: 0.13)
        let shiftAgain = tap(&r, .shift, pressAt: 0.18, releaseAt: 0.22)
        suite.expect(shiftAgain == nil, "double tap: a Control tap between two Shift taps breaks the Shift pair")
        _ = tap(&r, .control, pressAt: 0.24, releaseAt: 0.27)
        let controlPair = tap(&r, .control, pressAt: 0.30, releaseAt: 0.33)
        suite.expect(controlPair == .control, "double tap: Control+Control still fires after the Shift taps")
    }

    private static func doubleTapOptionClamp(_ suite: TestSuite) {
        var r = LuskoWriterDoubleTapRecogniser()
        _ = tap(&r, .option, pressAt: 0.00, releaseAt: 0.04)
        let fired = tap(&r, .option, pressAt: 0.10, releaseAt: 0.14)
        suite.expect(fired == .option, "double tap: Option+Option fires Option")
        suite.expect(LuskoWriterDoubleTapRecogniser(window: 5).window == 0.60, "double tap: a window above the range is clamped to 600 ms")
        suite.expect(LuskoWriterDoubleTapRecogniser(window: 0).window == 0.15, "double tap: a window below the range is clamped to 150 ms")
    }

    // MARK: sentence line

    private static func lastSentence(_ suite: TestSuite) {
        suite.expect(LuskoWriterStrikeSentence.lastSentence(in: "Hello there. How are you?  ") == 13..<25,
                     "sentence: the last finished sentence, leading spaces and trailing spaces left out")
        suite.expect(LuskoWriterStrikeSentence.lastSentence(in: "Hello there.") == 0..<12, "sentence: a single sentence")
        suite.expect(LuskoWriterStrikeSentence.lastSentence(in: "Hello there") == nil, "sentence: no end mark, no sentence")
        suite.expect(LuskoWriterStrikeSentence.lastSentence(in: "...") == nil, "sentence: end marks without letters are not a sentence")
    }

    /// Glyphs laid out 10 pt per UTF-16 unit, 20 units per visual line, 20 pt per line. Index 3 can be made to fail.
    private struct GridGlyphs: LuskoWriterSentenceGlyphSource {
        var missing: Set<Int> = []
        func glyphRect(atUTF16 index: Int) -> CGRect? {
            if missing.contains(index) { return nil }
            return CGRect(x: CGFloat(index % 20) * 10, y: CGFloat(index / 20) * 20, width: 10, height: 16)
        }
    }

    private static func segmentsWrap(_ suite: TestSuite) {
        let text = "Hi there everyone in the room."
        let segments = LuskoWriterStrikeSentence.segments(text: text, range: 0..<text.utf16.count, glyphs: GridGlyphs())
        suite.expect(segments?.count == 2, "sentence line: a sentence wrapped over two lines gives two segments (got \(segments?.count ?? -1))")
        suite.expect(segments?[0].minX == 0 && segments?[0].maxX == 200, "sentence line: first segment runs from the first letter to the line's last letter")
        suite.expect(segments?[1].minX == 10 && segments?[1].maxX == 90, "sentence line: second segment starts at the second line's first letter, ends at the last letter, not the full stop")
    }

    private static func segmentsMissing(_ suite: TestSuite) {
        let text = "Hi there everyone in the room."
        let glyphs = GridGlyphs(missing: [3])
        suite.expect(LuskoWriterStrikeSentence.segments(text: text, range: 0..<text.utf16.count, glyphs: glyphs) == nil,
                     "sentence line: one unreadable letter means NO line, never a guessed one")
    }

    private static func segmentsNeighbours(_ suite: TestSuite) {
        let text = "Done. Hi there."
        // Only "Hi there." (from the H at index 6 to the full stop) is the sentence; "Done." is a neighbour.
        let segments = LuskoWriterStrikeSentence.segments(text: text, range: 6..<text.utf16.count, glyphs: GridGlyphs())
        suite.expect(segments == [LuskoWriterStrikeSentence.Segment(minX: 60, maxX: 140, rect: CGRect(x: 60, y: 0, width: 10, height: 16))],
                     "sentence line: the line covers the sentence alone, not the neighbouring \"Done.\" (got \(String(describing: segments)))")
    }

    private static func autoPolicy(_ suite: TestSuite) {
        let profiles = LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0))
        let improve = profiles.first { $0.builtIn == "improve" }!
        let professional = profiles.first { $0.builtIn == "professional" }!
        suite.expect(!LuskoWriterStrikeSentence.autoApplies(improve), "auto rewrite: Improve asks first too (decision 9: apply without a key defaults OFF)")
        suite.expect(!LuskoWriterStrikeSentence.autoApplies(professional), "auto rewrite: Professional asks first")
        suite.expect(LuskoWriterStrikeSentence.autoApplies(improve, setting: true) && !LuskoWriterStrikeSentence.autoApplies(improve, setting: nil),
                     "auto rewrite: only the person's own switch turns apply-without-a-key on")
        suite.expect(LuskoWriterStrikeSentence.skipCode(.rewritten(text: "x", summary: LuskoWriterRewriteGate.summarise(original: "a", rewritten: "b", profile: improve, settings: LuskoWriterRewriteGateSettings()), warnings: [])) == nil,
                     "auto rewrite: a landed rewrite is not a skip")
        suite.expect(LuskoWriterStrikeSentence.skipCode(.unchanged(.alreadyFits)) == "already-fits", "auto rewrite: already-fits skip code")
        suite.expect(LuskoWriterStrikeSentence.skipCode(.rejected(.stale)) == "stale", "auto rewrite: stale skip code")
    }

    private static func statusFields(_ suite: TestSuite) {
        var status = LuskoWriterScriptReply.Status()
        status.rewrites = 2
        status.rewriteSkips = ["stale": 1, "already-fits": 3]
        status.lastRewriteSkip = "stale"
        let data = LuskoWriterScriptReply.statusJSON(status).data(using: .utf8) ?? Data()
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        suite.expect(object?["rewrites"] as? Int == 2, "writer status: rewrites count is reported")
        suite.expect(object?["rewriteSkips"] as? [String: Int] == ["stale": 1, "already-fits": 3], "writer status: skip counts by code")
        suite.expect(object?["lastRewriteSkip"] as? String == "stale", "writer status: last skip code is reported")
        var none = LuskoWriterScriptReply.Status()
        none.rewrites = 0
        let empty = (try? JSONSerialization.jsonObject(with: LuskoWriterScriptReply.statusJSON(none).data(using: .utf8) ?? Data())) as? [String: Any]
        suite.expect(empty?["lastRewriteSkip"] is NSNull, "writer status: no skip yet reports null, not a stale code")
    }

    private static func approx(_ a: TimeInterval, _ b: TimeInterval) -> Bool { abs(a - b) < 1e-9 }

    private static func sweep(_ suite: TestSuite) {
        suite.expect(approx(LuskoWriterStrikeSentence.sweepSeconds(words: 6), 0.180), "sentence sweep: short sentences keep the 180 ms floor")
        suite.expect(approx(LuskoWriterStrikeSentence.sweepSeconds(words: 12), 0.180), "sentence sweep: 12 words is 180 ms")
        suite.expect(approx(LuskoWriterStrikeSentence.sweepSeconds(words: 24), 0.360), "sentence sweep: 24 words is 360 ms")
        suite.expect(approx(LuskoWriterStrikeSentence.sweepSeconds(words: 40), 0.360), "sentence sweep: long sentences are capped at 360 ms")
    }
}
