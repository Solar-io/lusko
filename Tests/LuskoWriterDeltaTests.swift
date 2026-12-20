// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W: the WPW-7 delta and the WPW-8 additions from the internal writer spec (v2.1) that are not the
// dictionary or the panel: Automatic's timing, skip reasons, staleness guard, model policy and counters; the typed-ahead key plan; the
// red line's geometry and timing; the comma kind; the model choice; the persisted undo suppression; the consecutive-failure
// auto-switch; the Manual safety net; and the flow's options. Run with `./build.sh --test-suite=lusko-writer` (called from
// LuskoWriterTests.run). Expected values are HARDCODED. Tests/LuskoWriterDeltaMutations.sh breaks each mechanism and names the test
// that must fail.
//
// What this file cannot show, because it needs a person at a granted seat and a real app: boundary-to-fix p50/p95 (A1), typed-ahead
// letters through a real key plan and a real field (A2 live), a model running at all, the overlay window itself, and a real address
// bar. Tools/lusko-writer-live-check.sh reports those UNTESTED.

import AppKit
import Foundation

enum LuskoWriterDeltaTests {
    static let caseNames = [
        "testAutoTiming", "testBoundaryLatency", "testAutoSkipFixtures", "testStaleGuardG11", "testModelPolicy", "testTypedAheadPlan",
        "testStrikeLine", "testCommaKind", "testModelChoice", "testUndoSuppression", "testAutoSwitchConsecutive", "testManualSafety",
        "testFlowOptions", "testStrikeLineSpan", "testStrikeLineSweepDirection", "testStrikeLineConfiguration", "testShortSentenceSpelling",
        "testHUDLayout", "testHUDGlyphs", "testHUDManualHonesty", "testHUDBubbleToggle",
    ]
    static let expectedCases = 21

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterDeltaTests"
        suite.run("\(t).testAutoTiming") { autoTiming(suite) }
        suite.run("\(t).testBoundaryLatency") { boundaryLatency(suite) }
        suite.run("\(t).testAutoSkipFixtures") { autoSkipFixtures(suite) }
        suite.run("\(t).testStaleGuardG11") { staleGuard(suite) }
        suite.run("\(t).testModelPolicy") { modelPolicy(suite) }
        suite.run("\(t).testTypedAheadPlan") { typedAheadPlan(suite) }
        suite.run("\(t).testStrikeLine") { strikeLine(suite) }
        suite.run("\(t).testCommaKind") { commaKind(suite) }
        suite.run("\(t).testModelChoice") { modelChoice(suite) }
        suite.run("\(t).testUndoSuppression") { undoSuppression(suite) }
        suite.run("\(t).testAutoSwitchConsecutive") { autoSwitchConsecutive(suite) }
        suite.run("\(t).testManualSafety") { manualSafety(suite) }
        suite.run("\(t).testFlowOptions") { flowOptions(suite) }
        suite.run("\(t).testStrikeLineSpan") { strikeLineSpan(suite) }
        suite.run("\(t).testStrikeLineSweepDirection") { strikeLineSweepDirection(suite) }
        suite.run("\(t).testStrikeLineConfiguration") { strikeLineConfiguration(suite) }
        suite.run("\(t).testShortSentenceSpelling") { shortSentenceSpelling(suite) }
        suite.run("\(t).testHUDLayout") { hudLayout(suite) }
        suite.run("\(t).testHUDGlyphs") { hudGlyphs(suite) }
        suite.run("\(t).testHUDManualHonesty") { hudManualHonesty(suite) }
        suite.run("\(t).testHUDBubbleToggle") { hudBubbleToggle(suite) }
        return caseNames.count
    }

    // MARK: the Strike HUD (docs/design/STRIKE_UPDATE_VISUALS.md section 3; the shipped build reused Quit Protection's centred
    // 300 x 48 pt pill at the bottom of the screen, which is not the approved design)

    private static func hudLayout(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testHUDLayout"
        let s = LuskoWriterHUDSpec.self
        suite.expect(s.fillWhite == 0.09 && s.fillAlpha == 0.95 && s.strokeAlpha == 0.16 && s.strokeAlphaIncreaseContrast == 0.35,
                     "\(name): the dark pill's fill and hairline")
        suite.expect(s.titleSize == 13 && s.detailSize == 10.5 && s.detailAlpha == 0.68, "\(name): 13 pt semibold title, 10.5 pt detail at 0.68")
        suite.expect(s.enterSeconds == 0.14 && s.enterRise == 4 && s.exitSeconds == 0.18, "\(name): 140 ms in with a 4 pt rise, 180 ms out")
        // Size: 14 pt padding, a 16 pt glyph slot and an 8 pt gap; 44 pt with a detail, 30 pt title only, +8 for the track; 360 pt cap.
        suite.expect(s.size(titleWidth: 100, detailWidth: 60, detailLines: 1, glyph: true, progress: false) == CGSize(width: 152, height: 44),
                     "\(name): a fixed note is 14 + 16 + 8 + 100 + 14 wide and 44 tall")
        suite.expect(s.size(titleWidth: 100, detailWidth: 0, detailLines: 0, glyph: false, progress: false) == CGSize(width: 128, height: 30),
                     "\(name): a title-only note without a glyph is 30 tall")
        suite.expect(s.size(titleWidth: 80, detailWidth: 60, detailLines: 1, glyph: false, progress: true) == CGSize(width: 108, height: 52),
                     "\(name): Working adds 8 pt for its track")
        suite.expect(s.size(titleWidth: 900, detailWidth: 900, detailLines: 2, glyph: true, progress: false) == CGSize(width: 360, height: 58),
                     "\(name): never wider than 360; a two-line detail adds 14")
        suite.expect(s.size(titleWidth: 10, detailWidth: 10, detailLines: 5, glyph: true, progress: false).height == 58,
                     "\(name): the detail stops at two lines")
        suite.expect(s.textWidthLimit(glyph: true) == 308 && s.textWidthLimit(glyph: false) == 332, "\(name): the text width inside 360")
        // Place: a speech bubble ABOVE the line (its tail tip 4 pt over the line's top), left edge at the word, clamped with 8 pt margins;
        // below (tail up) only when there is no room above; bottom-centre without a rect. The panel is the body plus a 7 pt tail strip.
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let body = CGSize(width: 200, height: 44)
        let panel = CGSize(width: 200, height: 51)
        func place(_ line: CGRect?, _ v: CGRect = visible) -> LuskoWriterHUDSpec.Placement { s.placement(body: body, line: line, visible: v) }
        suite.expect(place(CGRect(x: 300, y: 500, width: 60, height: 18))
                        == .init(origin: CGPoint(x: 300, y: 522), size: panel, tail: .down, tailX: 24),
                     "\(name): above the line (500 + 18 + 4), tail down at 24 pt in, starting at the word")
        suite.expect(place(CGRect(x: 300, y: 860, width: 60, height: 18))
                        == .init(origin: CGPoint(x: 300, y: 805), size: panel, tail: .up, tailX: 24),
                     "\(name): below (860 - 4 - 51) with the tail up when there is no room above, and not over the line")
        suite.expect(place(CGRect(x: 1400, y: 500, width: 30, height: 18))
                        == .init(origin: CGPoint(x: 1232, y: 522), size: panel, tail: .down, tailX: 178),
                     "\(name): clamped 8 pt inside the right edge, the tail kept 22 pt from the corner")
        suite.expect(place(CGRect(x: -50, y: 500, width: 30, height: 18))
                        == .init(origin: CGPoint(x: 8, y: 522), size: panel, tail: .down, tailX: 22),
                     "\(name): clamped 8 pt inside the left edge, the tail kept 22 pt from the corner")
        suite.expect(place(CGRect(x: 1500, y: 500, width: 400, height: 18), CGRect(x: 1440, y: 0, width: 1920, height: 1080))
                        == .init(origin: CGPoint(x: 1500, y: 522), size: panel, tail: .down, tailX: 24),
                     "\(name): on a second display, a long line is pointed at near its start")
        suite.expect(place(nil, CGRect(x: 0, y: 80, width: 1440, height: 800))
                        == .init(origin: CGPoint(x: 620, y: 98), size: body, tail: .none, tailX: 0),
                     "\(name): no rect at all, bottom-centre 18 pt above the visible frame, no tail")
        // With no rect of its own a note uses the fresh line, then the caret's line, then the last rect known, then the bottom.
        let fresh = CGRect(x: 1, y: 2, width: 3, height: 4), caret = CGRect(x: 5, y: 6, width: 7, height: 8), known = CGRect(x: 9, y: 10, width: 11, height: 12)
        let a = LuskoWriterHUDAnchor.self
        suite.expect(a.choose(fresh: fresh, caret: caret, lastKnown: known) == fresh, "\(name): the fresh line first")
        suite.expect(a.choose(fresh: nil, caret: caret, lastKnown: known) == caret, "\(name): then the caret's line")
        suite.expect(a.choose(fresh: nil, caret: nil, lastKnown: known) == known, "\(name): then the last rect known")
        suite.expect(a.choose(fresh: nil, caret: nil, lastKnown: nil) == nil, "\(name): only then the bottom of the screen")
        MainActor.assumeIsolated {
            a.clear()
            a.record(axRect: known, now: 100)
            suite.expect(a.recent(now: 100.5) == known && a.recent(now: 101.5) == nil, "\(name): a rect is fresh for one second")
            suite.expect(a.lastKnown(now: 101.5) == known && a.lastKnown(now: 221) == nil, "\(name): and known for 120 seconds")
            a.clear()
        }
        // The offer starts under the sentence's first letter, on its last line.
        suite.expect(s.offerAnchor(first: CGRect(x: 100, y: 200, width: 20, height: 18), last: CGRect(x: 400, y: 200, width: 30, height: 18))
                        == CGRect(x: 100, y: 200, width: 330, height: 18), "\(name): the offer spans the sentence")
        suite.expect(s.offerAnchor(first: CGRect(x: 100, y: 200, width: 20, height: 18), last: CGRect(x: 60, y: 220, width: 30, height: 18))
                        == CGRect(x: 100, y: 200, width: 20, height: 18), "\(name): a wrapped sentence is anchored on its first line, so the bubble never covers it")
        suite.expect(s.offerAnchor(first: nil, last: nil) == nil && s.offerAnchor(first: nil, last: CGRect(x: 1, y: 2, width: 3, height: 4))
                        == CGRect(x: 1, y: 2, width: 3, height: 4), "\(name): missing rects")
    }

    private static func hudBubbleToggle(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testHUDBubbleToggle"
        let s = LuskoWriterHUDSpec.self
        let all: [LuskoWriterHUDGlyph] = [.none, .fix, .offer, .asked, .clean, .undone, .paused, .blocked, .problem]
        suite.expect(all.allSatisfy { s.shows(glyph: $0, bubbleOn: true) }, "\(name): on, every note shows")
        let hidden: [LuskoWriterHUDGlyph] = [.none, .fix, .offer, .clean, .undone, .paused, .blocked]
        suite.expect(hidden.allSatisfy { !s.shows(glyph: $0, bubbleOn: false) }, "\(name): off, Fixed, Working, Nothing to fix, offers and the rest are hidden")
        suite.expect(s.shows(glyph: .problem, bubbleOn: false) && s.shows(glyph: .asked, bubbleOn: false),
                     "\(name): off, a problem and the held-Return note still show")
        // The setting is read live from the defaults: default on, and the next read sees a flip with no restart.
        let suiteName = "vorss.tests.lusko-writer.bubble.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return suite.expect(false, "\(name): a scratch defaults suite") }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        suite.expect(s.bubbleEnabled(defaults), "\(name): default on")
        defaults.set(false, forKey: "mixer.writer.hud")
        suite.expect(!s.bubbleEnabled(defaults), "\(name): off the moment the key is false")
        defaults.set(true, forKey: "mixer.writer.hud")
        suite.expect(s.bubbleEnabled(defaults), "\(name): and on again the moment it is true")
    }

    private static func hudGlyphs(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testHUDGlyphs"
        let c = LuskoWriterHUDContent.self
        suite.expect(c.glyph(title: "Fixed: Did you receive", detail: "\u{2318}Z to revert") == .fix, "\(name): Fixed leads with the red dash")
        suite.expect(c.glyph(title: "Fixed: Did you receive", detail: "Return to send \u{00B7} \u{2318}Z to revert") == .asked,
                     "\(name): a held Return leads with the return arrow")
        suite.expect(c.glyph(title: "Restored what you typed", detail: "Strike reverted its fix") == .undone, "\(name): Undone")
        suite.expect(c.glyph(title: "Nothing to fix", detail: "Strike found nothing to change") == .clean, "\(name): Nothing to fix")
        suite.expect(c.glyph(title: "Strike did not change anything", detail: "x") == .problem, "\(name): a problem is the orange triangle")
        suite.expect(c.glyph(title: "Strike is fixing\u{2026}", detail: "Esc to cancel") == .none, "\(name): Working has no glyph")
        suite.expect(c.glyph(title: "Something new", detail: "") == .none, "\(name): an unknown note has no glyph rather than a wrong one")
        suite.expect(LuskoWriterHUDGlyph.fix.tint.hex == "#FF6961" && LuskoWriterHUDGlyph.offer.tint.hex == "#FF6961"
                        && LuskoWriterHUDGlyph.problem.tint.hex == "#FF9F0A" && LuskoWriterHUDGlyph.asked.tint.alpha == 0.9
                        && LuskoWriterHUDGlyph.clean.tint.alpha == 0.68, "\(name): red for a fix, orange for a problem, white otherwise")
        suite.expect(LuskoWriterHUDGlyph.clean.symbolName == "checkmark" && LuskoWriterHUDGlyph.undone.symbolName == "arrow.uturn.backward"
                        && LuskoWriterHUDGlyph.paused.symbolName == "pause.fill" && LuskoWriterHUDGlyph.asked.symbolName == "arrow.turn.down.left"
                        && LuskoWriterHUDGlyph.problem.symbolName == "exclamationmark.triangle.fill" && LuskoWriterHUDGlyph.fix.symbolName == nil,
                     "\(name): the design's symbols")
        suite.expect(LuskoWriterStrings.hudAskDetail == "Return to send \u{00B7} \u{2318}Z to revert",
                     "\(name): the ask detail is the design's single-spaced line")
        suite.expect(LuskoWriterStrings.hudOfferDetail(key: "\u{2325}\u{21E5}") == "\u{2325}\u{21E5} to accept \u{00B7} keep typing to dismiss",
                     "\(name): the offer names its accept key")
    }

    private static func hudManualHonesty(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testHUDManualHonesty"
        let m = LuskoWriterHUDContent.manual
        suite.expect(m(.unchanged(scope: .wholeField), true)?.glyph == .clean && m(.unchanged(scope: .wholeField), true)?.title == "Nothing to fix"
                        && m(.unchanged(scope: .wholeField), true)?.seconds == 1.4, "\(name): only a clean pass says Nothing to fix (1.4 s)")
        suite.expect(m(.fixed(method: .ax, scope: .selection, edits: 2), false) == nil,
                     "\(name): a successful fix follows the note setting")
        // An explicit press with notes off still answers "Nothing to fix": a silent hotkey looks like one that never fired.
        let quiet = m(.unchanged(scope: .selection), false)
        suite.expect(quiet?.glyph == .clean && quiet?.title == "Nothing to fix" && quiet?.detail == "Strike found nothing to change",
                     "\(name): a clean pass shows even with notes off (got \(String(describing: quiet)))")
        let fixed = m(.fixed(method: .ax, scope: .selection, edits: 4), true)
        suite.expect(fixed?.glyph == .fix && fixed?.title == "Fixed 4 things" && fixed?.seconds == 6.0, "\(name): Manual done stays the note time, 6 s by default")
        let noteSuite = "vorss.tests.lusko-writer.note.\(UUID().uuidString)"
        if let nd = UserDefaults(suiteName: noteSuite) {
            defer { nd.removePersistentDomain(forName: noteSuite) }
            let spec = LuskoWriterHUDSpec.self
            suite.expect(spec.noteSecondsRange == 1...30 && spec.noteSeconds(nd) == 6, "\(name): nothing stored: the note stays 6 s")
            nd.set(12.0, forKey: "mixer.writer.noteSeconds")
            suite.expect(spec.noteSeconds(nd) == 12, "\(name): the note time is read from the setting")
            nd.set(1.0, forKey: "mixer.writer.noteSeconds"); suite.expect(spec.noteSeconds(nd) == 1, "\(name): the note can be as short as 1 s")
            nd.set(0.2, forKey: "mixer.writer.noteSeconds"); suite.expect(spec.noteSeconds(nd) == 1, "\(name): below 1 s is raised to 1")
            var quick = LuskoWriterSettings(); quick.noteSeconds = 1
            suite.expect(quick.waitingSeconds == 6, "\(name): a note that waits for an answer keeps 6 s when the note is set to 1 s")
            quick.noteSeconds = 12
            suite.expect(quick.waitingSeconds == 12, "\(name): above the floor, a note that waits follows the setting")
            nd.set(99.0, forKey: "mixer.writer.noteSeconds"); suite.expect(spec.noteSeconds(nd) == 30, "\(name): above 30 s is cut to 30")
            nd.set("long", forKey: "mixer.writer.noteSeconds"); suite.expect(spec.noteSeconds(nd) == 6, "\(name): a wrong type is the default")
        } else { suite.expect(false, "\(name): no defaults suite") }
        suite.expect(LuskoWriterDefaults.registered()["mixer.writer.noteSeconds"] as? Double == 6 && LuskoWriterDefaults.allKeys.contains("mixer.writer.noteSeconds"),
                     "\(name): the note time is registered at 6 s")
        UserDefaults.standard.set(9.0, forKey: "mixer.writer.noteSeconds")
        suite.expect(m(.fixed(method: .ax, scope: .selection, edits: 4), true)?.seconds == 9.0, "\(name): the Manual Fixed note uses the setting")
        UserDefaults.standard.removeObject(forKey: "mixer.writer.noteSeconds")
        let failures: [LuskoWriterManualOutcome] = [.failed(.axRejected), .failed(.noAccess), .timedOut, .fieldChanged, .nothingToFix,
                                                   .tooLong(30_000), .busy, .refused(.appOff), .failed(.unsafeResult)]
        for outcome in failures {
            let c = m(outcome, false)
            suite.expect(c?.glyph == .problem && c?.title == "Strike did not change anything" && c?.detail == outcome.errorMessage
                            && c?.detail.contains("nothing to change") == false && c?.seconds == 3.0,
                         "\(name): \(outcome) says what happened, in orange, even with the note off")
        }
        let paused = m(.refused(.paused), false)
        suite.expect(paused?.glyph == .paused && paused?.title == "Strike is paused" && paused?.seconds == 1.6, "\(name): Paused")
        suite.expect(m(.refused(.secureInput), false)?.glyph == .blocked, "\(name): a password field is a lock, not an error")
    }

    // MARK: short sentences (a typo in "I like beees?" is fixed; Max 2026-10-26)

    private static func shortSentenceSpelling(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testShortSentenceSpelling"
        func pick(_ word: String, _ guesses: [String]) -> String? { LuskoWriterSpelling.confidentGuess(for: word, among: guesses) }
        // The checker's real lists, trimmed to five: the winner must beat EVERY guess, and the first guess is not trusted.
        suite.expect(pick("beees", ["beers", "beets", "bees", "beeps", "beefs"]) == "bees", "\(name): a letter typed three times: bees, though beers is listed first")
        suite.expect(pick("Whaat", ["What", "Wheat", "Chaat"]) == "What", "\(name): Whaat -> What")
        suite.expect(pick("teh", ["the", "tbh", "ten", "tea", "feh"]) == "the", "\(name): two letters swapped: the")
        suite.expect(pick("definately", ["definitely", "defiantly"]) == "definitely", "\(name): one edit beats two")
        suite.expect(pick("helo", ["help", "hello", "halo", "heel", "held"]) == "hello", "\(name): a double letter typed once: hello")
        suite.expect(pick("wich", ["with", "wish", "which", "rich", "wick"]) == nil, "\(name): several guesses one edit away: nil")
        suite.expect(pick("Thx", ["The", "Tax", "Tho", "Tux", "Thy"]) == nil, "\(name): an abbreviation with five rivals: nil")
        suite.expect(pick("hte", ["the", "ate", "hate", "het", "ute"]) == nil, "\(name): the true answer starts with another letter and ties het: nil, never het")
        suite.expect(pick("Qwen", ["Wen", "Owen", "Ewen", "Gwen"]) == nil, "\(name): a name: no guess shares its first letter")
        suite.expect(pick("beees", ["bee's", "beer's"]) == nil, "\(name): apostrophe guesses are other words")
        suite.expect(pick("ab", ["abc", "abd"]) == nil && pick("tomorow", []) == nil, "\(name): too short, or no guesses: nil")
        suite.expect(pick("xqzvw", ["xqzvwabc"]) == nil, "\(name): three edits away: nil")

        let p = LuskoWriterModelPolicy.self
        suite.expect(p.wordCountWithContext(in: "Whaat is your name. I like beees") == 7 && p.wordCountOfLastSentence(in: "Whaat is your name. I like beees") == 3,
                     "\(name): the sentence before counts as context: 3 words alone, 7 with it")
        let long = String(repeating: "ab ", count: 100) + "end. I like beees"
        suite.expect(p.wordCountWithContext(in: long) == 56, "\(name): only the 160 characters before the sentence count (got \(p.wordCountWithContext(in: long)))")
        suite.expect(p.wordCountWithContext(in: "") == 0 && p.wordCountWithContext(in: "I like bees") == 3, "\(name): no context, no extra words")

        // The pipeline: a three-word sentence, no model reached, the settled guess is written.
        let spell = FakeSpell(flagged: ["beees", "wich"], table: ["beees": ["beers", "beets", "bees", "beeps", "beefs"], "wich": ["with", "wish", "which", "rich", "wick"]])
        var options = LuskoWriterPipelineOptions()
        options.bodyPass = false
        options.dictionary.setBuiltInEnabled(false)
        options.minModelWords = 4        // the gate as a mechanism: three words stay rules only
        let engine = ScriptedEngine()
        engine.pick = "1"        // would choose beers
        let alone = LuskoWriterPipeline.run("I like beees?", options: options, spell: spell, engine: engine)
        suite.expect(alone.text == "I like bees?" && engine.calls == 0, "\(name): 'I like beees?' -> 'I like bees?' with no model call (\(alone.text), \(engine.calls) calls)")
        let tie = LuskoWriterPipeline.run("I like wich?", options: options, spell: spell, engine: engine)
        suite.expect(tie.text == "I like wich?" && engine.calls == 0, "\(name): a tie on a short sentence is left alone (\(tie.text))")
        var live = options
        live.minModelWords = LuskoWriterModelPolicy.minSentenceWords
        let modelRuns = ScriptedEngine()
        modelRuns.pick = "3"
        let asked = LuskoWriterPipeline.run("I like beees?", options: live, spell: spell, engine: modelRuns)
        suite.expect(modelRuns.calls == 1 && asked.text == "I like bees?", "\(name): with the live minimum the model is asked about a 3-word sentence and its #3 is written (\(asked.text), \(modelRuns.calls) calls)")
        let modelWrong = ScriptedEngine()
        modelWrong.pick = "1"
        let wrong = LuskoWriterPipeline.run("I like beees?", options: live, spell: spell, engine: modelWrong)
        suite.expect(wrong.text == "I like beers?", "\(name): the model's answer wins over the settled guess when it answers (\(wrong.text))")
        let rulesOnly = LuskoWriterPipeline.run("I like beees?", options: options, spell: spell, engine: nil)
        suite.expect(rulesOnly.text == "I like bees?", "\(name): no engine at all gives the same fix (\(rulesOnly.text))")

        // With the sentence before it the model is allowed, and it is SHOWN that sentence as data; its answer is an index only.
        var final = options
        final.finalSentenceOnly = true
        let withContext = ScriptedEngine()
        withContext.pick = "2"
        let spoken = LuskoWriterPipeline.run("What is your name. I like wich?", options: final, spell: spell, engine: withContext)
        suite.expect(withContext.calls == 1 && withContext.users.first?.contains("What is your name.") == true && spoken.text == "What is your name. I like wish?",
                     "\(name): 3 words + a sentence before: the model picks #2 (\(spoken.text), \(withContext.calls) calls)")
        let beforeText = LuskoWriterPipeline.run("What is your name. I like beees?", options: final, spell: spell, engine: withContext)
        suite.expect(beforeText.text.hasPrefix("What is your name. I like "), "\(name): the context sentence is never edited (\(beforeText.text))")

        // Automatic: the same settled guess without a model; a tie still writes nothing.
        let auto = LuskoWriterAutomatic.plan(line: "I like beees ", spell: spell, options: options)
        if case .ask(let ask) = auto {
            suite.expect(LuskoWriterAutomatic.confidentFix(ask, options: options, spell: spell)?.fixedLine == "I like bees ", "\(name): automatic: bees written without the model")
        } else { suite.expect(false, "\(name): five guesses must be a question") }
        if case .ask(let ask) = LuskoWriterAutomatic.plan(line: "I like wich ", spell: spell, options: options) {
            suite.expect(LuskoWriterAutomatic.confidentFix(ask, options: options, spell: spell) == nil, "\(name): automatic: a tie writes nothing")
        } else { suite.expect(false, "\(name): wich must be a question") }

        // A capitalised word inside a sentence is a name: never replaced. At a sentence start it is still judged.
        let names = FakeSpell(flagged: ["ornith"], table: ["ornith": ["Ornate"]])
        suite.expect(LuskoWriterAutomatic.plan(line: "Ask Ornith ", spell: names, options: options) == .nothing, "\(name): 'Ask Ornith' keeps the name")
        if case .apply(let fix) = LuskoWriterAutomatic.plan(line: "Ornith ", spell: names, options: options) {
            suite.expect(fix.fixedLine == "Ornate ", "\(name): at a sentence start the word is still judged")
        } else { suite.expect(false, "\(name): a sentence-start word with one guess is still fixed") }
        suite.expect(LuskoWriterSpelling.looksLikeName("Ornith") && !LuskoWriterSpelling.looksLikeName("NASA") && !LuskoWriterSpelling.looksLikeName("iPhone")
                        && !LuskoWriterSpelling.looksLikeName("I") && !LuskoWriterSpelling.looksLikeName("teh"), "\(name): what looks like a name")
    }

    // MARK: fakes

    private static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    private static func waits(_ step: LuskoWriterAutoTiming.Step, about seconds: Double) -> Bool {
        if case .wait(let s) = step { return close(s, seconds) }
        return false
    }

    /// Flags a set of words, answers from a table, and can advance an injected clock on every call (a slow checker).
    private final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        var table: [String: [String]]
        var onCall: (() -> Void)?
        init(flagged: Set<String> = [], table: [String: [String]] = [:]) { self.flagged = flagged; self.table = table }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            onCall?()
            return LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            onCall?()
            return table[LuskoWriterText.substring(text, range).lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { onCall?(); return !flagged.contains(word.lowercased()) }
    }

    private static func severalGuessesSpell() -> FakeSpell {
        FakeSpell(flagged: ["teh"], table: ["teh": ["the", "ten", "tea"]])
    }

    /// An engine that answers from a script and counts every call.
    private final class ScriptedEngine: LuskoWriterCompleting {
        /// Reply for a J1 pick (a digit), and for J3 a map from the input body to the output body (copied back when absent).
        var pick = "1"
        var rewrite: [String: String] = [:]
        var onCall: (() -> Void)?
        private(set) var calls = 0
        private(set) var substituteCalls = 0
        private(set) var users = [String]()
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            calls += 1
            users.append(request.user)
            onCall?()
            if request.system.contains("You label typed messages") { return .text("S") }
            if request.system.contains("filter") {
                substituteCalls += 1
                let body = request.user.replacingOccurrences(of: "<text>", with: "").replacingOccurrences(of: "</text>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return .text("<text>\(rewrite[body] ?? body)</text>")
            }
            return .text(pick)
        }
    }

    private final class NullPoster: LuskoWriterKeyPoster {
        func post(_ plan: LuskoWriterKeyPlan) -> Bool { true }
    }

    private static func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-writer-delta-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func plainOptions() -> LuskoWriterPipelineOptions {
        var o = LuskoWriterPipelineOptions()
        o.bodyPass = false
        o.dictionary.setBuiltInEnabled(false)
        return o
    }

    // MARK: timing (spec 2.1, 2.4)

    private static func autoTiming(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testAutoTiming"
        let t = LuskoWriterAutoTiming.self
        suite.expect(t.debounce >= 0.040 && t.debounce <= 0.070, "\(name): the debounce is inside the spec's 40-70 ms (\(t.debounce))")
        suite.expect(close(t.minKeyGap, 0.035) && close(t.maxWait, 0.300) && close(t.modelIdle, 0.400), "\(name): 35 ms key gap, 300 ms hold, 400 ms model idle")
        suite.expect(close(t.p50Target, 0.090) && close(t.p95Target, 0.120), "\(name): the acceptance is p50 90 ms and p95 120 ms (not 30 ms)")
        suite.expect(close(t.spellSkipAfter, 0.020) && close(t.spellLookupBudget, 0.005), "\(name): lookup budget 5 ms, skip after 20 ms")

        suite.expect(waits(t.step(now: 100.020, boundaryAt: 100, lastKeyAt: 100), about: 0.035), "\(name): 20 ms after the boundary it waits out the debounce")
        suite.expect(t.step(now: 100.060, boundaryAt: 100, lastKeyAt: 100) == .go, "\(name): past the debounce with nothing typed since: go")
        suite.expect(waits(t.step(now: 100.060, boundaryAt: 100, lastKeyAt: 100.050), about: 0.025),
                     "\(name): a key 10 ms ago: wait until it is 35 ms old")
        suite.expect(t.step(now: 100.090, boundaryAt: 100, lastKeyAt: 100.050) == .go, "\(name): a key 40 ms ago: go (typed ahead, applied by AX range)")
        suite.expect(t.step(now: 100.310, boundaryAt: 100, lastKeyAt: 100.300) == .abandon, "\(name): 310 ms and still typing: the hold ran out")

        // Keys every 30 ms never leave a 35 ms gap: nothing is applied until the hold runs out.
        var now = 100.0, applied = false, abandoned = false
        let keys = stride(from: 100.030, through: 101.0, by: 0.030).map { $0 }
        for _ in 0..<500 {
            let lastKey = keys.last(where: { $0 <= now }) ?? 100
            switch t.step(now: now, boundaryAt: 100, lastKeyAt: lastKey) {
            case .go: applied = true
            case .abandon: abandoned = true
            case .wait(let s): now += max(s, 0.001)
            }
            if applied || abandoned { break }
        }
        suite.expect(!applied && abandoned, "\(name): while keys arrive faster than 35 ms nothing is written (applied \(applied), abandoned \(abandoned))")

        suite.expect(waits(t.modelStep(now: 100.100, boundaryAt: 100, lastKeyAt: 100), about: 0.300), "\(name): the model waits for 400 ms of idle")
        suite.expect(t.modelStep(now: 100.400, boundaryAt: 100, lastKeyAt: 100) == .go, "\(name): 400 ms after the boundary: the model may start")
        suite.expect(waits(t.modelStep(now: 100.500, boundaryAt: 100, lastKeyAt: 100.300), about: 0.200), "\(name): a later key restarts the idle clock")
        suite.expect(t.modelStep(now: 101.600, boundaryAt: 100, lastKeyAt: 101.599) == .abandon, "\(name): a model job is not waited for forever")

        // The lookup budget: a checker that needs 30 ms (the injected clock moves 30 ms per call) skips the word, a fast one does not.
        var clock = 0.0
        let slow = severalGuessesSpell()
        slow.onCall = { clock += 0.030 }
        let single = FakeSpell(flagged: ["teh"], table: ["teh": ["the"]])
        single.onCall = { clock += 0.030 }
        // Input-layer restructure (10-26 load findings): a slow checker no longer drops the word. The lookup is finished by the time
        // its speed is known, so its answer is used; the checker is a hint source, never a gate on the word.
        if case .apply(let fix) = LuskoWriterAutomatic.plan(line: "we saw teh ", spell: single, options: plainOptions(), now: { clock }) {
            suite.expect(fix.fixedLine == "we saw the ", "\(name): a lookup slower than 20 ms is still acted on (\(fix.fixedLine))")
        } else {
            suite.expect(false, "\(name): a slow lookup dropped the word")
        }
        var fast = 0.0
        let quick = FakeSpell(flagged: ["teh"], table: ["teh": ["the"]])
        quick.onCall = { fast += 0.001 }
        if case .apply(let fix) = LuskoWriterAutomatic.plan(line: "we saw teh ", spell: quick, options: plainOptions(), now: { fast }) {
            suite.expect(fix.fixedLine == "we saw the ", "\(name): a fast lookup is acted on (\(fix.fixedLine))")
        } else {
            suite.expect(false, "\(name): a fast lookup was skipped")
        }
    }

    // MARK: latency (A1)

    private static func boundaryLatency(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testBoundaryLatency"
        var l = LuskoWriterBoundaryLatency()
        for i in 1...40 { l.record(seconds: 0.050 + Double(i) * 0.001) }
        suite.expect(l.count == 40 && close(l.p50, 0.070) && close(l.p95, 0.088), "\(name): 40 samples of 51-90 ms: p50 70 ms, p95 88 ms (\(l.p50), \(l.p95))")
        suite.expect(l.meetsTargets, "\(name): p50 70 ms and p95 88 ms meet 90 and 120 ms")
        for _ in 0..<5 { l.record(seconds: 0.200) }
        suite.expect(close(l.p95, 0.200) && !l.meetsTargets, "\(name): five slow fixes push p95 to 200 ms and the targets are missed")
        var few = LuskoWriterBoundaryLatency()
        for _ in 0..<29 { few.record(seconds: 0.050) }
        suite.expect(!few.meetsTargets, "\(name): 29 samples are not enough to claim the targets (30 needed)")
        few.record(seconds: 0.050)
        suite.expect(few.meetsTargets, "\(name): 30 fast samples are")
        var slowMedian = LuskoWriterBoundaryLatency()
        for _ in 0..<40 { slowMedian.record(seconds: 0.100) }
        suite.expect(close(slowMedian.p95, 0.100) && !slowMedian.meetsTargets, "\(name): a p95 under 120 ms is not enough when the median is over 90 ms")
        var junk = LuskoWriterBoundaryLatency()
        junk.record(seconds: .nan); junk.record(seconds: -1); junk.record(seconds: .infinity)
        suite.expect(junk.count == 0, "\(name): NaN, negative and infinite samples are ignored")
        var many = LuskoWriterBoundaryLatency()
        for i in 0..<250 { many.record(seconds: Double(i) / 1000) }
        suite.expect(many.count == 200, "\(name): only the last 200 samples are kept (\(many.count))")
    }

    // MARK: skip reasons (A7)

    private static func autoSkipFixtures(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testAutoSkipFixtures"
        let gate = LuskoWriterAutoGate.self
        suite.expect(gate.skipReason(LuskoWriterAutoFacts()) == nil, "\(name): a clean field has no reason to skip")

        // Charm's own retype-skip reasons (spec 2.2), one fixture each.
        var f = LuskoWriterAutoFacts(); f.previousFixReadBack = false
        suite.expect(gate.skipReason(f) == .fieldDidNotReadBack, "\(name): the field did not read back after an earlier fix")
        f = LuskoWriterAutoFacts(); f.keyboardBusy = true
        suite.expect(gate.skipReason(f) == .anotherFixOwnsKeyboard, "\(name): another fix still owns the keyboard")
        f = LuskoWriterAutoFacts(); f.cursorSteppedAsExpected = false
        suite.expect(gate.skipReason(f) == .cursorDidNotStep, "\(name): the cursor did not step where expected")
        f = LuskoWriterAutoFacts(); f.fieldWordMatchesKeys = false
        suite.expect(gate.skipReason(f) == .fieldWordMismatch, "\(name): the field's word does not end with the letters the keyboard saw")
        f = LuskoWriterAutoFacts(); f.typingSinceKnown = false
        suite.expect(gate.skipReason(f) == .typingUnknown, "\(name): typing since the word is unknown")
        f = LuskoWriterAutoFacts(); f.holdExpired = true
        suite.expect(gate.skipReason(f) == .holdRanOut, "\(name): the hold ran out before typing")
        f = LuskoWriterAutoFacts(); f.cursorSteppedAsExpected = true; f.fieldWordMatchesKeys = true
        suite.expect(gate.skipReason(f) == nil, "\(name): AX saying yes skips nothing; AX saying nothing (nil) skips nothing either")

        // Field-type skips (spec 1), one fixture each.
        let kinds: [(LuskoWriterFieldKind, LuskoWriterAutoSkip)] = [
            (.passwordField, .passwordField), (.secureInput, .secureInput), (.launcherApp, .launcherApp), (.addressBar, .addressBar),
            (.formAutocomplete, .formAutocomplete), (.singleLineWebField, .singleLineWebField), (.terminal, .terminal),
        ]
        for (kind, reason) in kinds {
            var facts = LuskoWriterAutoFacts(); facts.field = kind
            suite.expect(gate.skipReason(facts) == reason, "\(name): field kind \(kind.rawValue) skips as \(reason.rawValue)")
        }
        suite.expect(gate.fieldSkip(.normal) == nil, "\(name): a normal field is not skipped")
        // Order: what the field IS comes first, then who owns the keyboard, then whether the field can be trusted.
        f = LuskoWriterAutoFacts(); f.field = .passwordField; f.keyboardBusy = true; f.previousFixReadBack = false
        suite.expect(gate.skipReason(f) == .passwordField, "\(name): a password field beats everything else")
        f = LuskoWriterAutoFacts(); f.keyboardBusy = true; f.previousFixReadBack = false; f.typingSinceKnown = false
        suite.expect(gate.skipReason(f) == .anotherFixOwnsKeyboard, "\(name): the keyboard's owner beats the field's trustworthiness")

        // What the bundle id and the window list can tell.
        suite.expect(gate.fieldKind(bundleID: "com.1password.1password", popupOpen: false, secureInput: false) == .passwordField, "\(name): a password manager")
        suite.expect(gate.fieldKind(bundleID: "com.apple.Terminal", popupOpen: false, secureInput: false) == .terminal, "\(name): a terminal")
        suite.expect(gate.fieldKind(bundleID: "com.raycast.macos", popupOpen: false, secureInput: false) == .launcherApp
                        && gate.fieldKind(bundleID: "com.apple.Spotlight", popupOpen: false, secureInput: false) == .launcherApp, "\(name): launcher and search apps")
        suite.expect(gate.fieldKind(bundleID: "com.apple.Notes", popupOpen: true, secureInput: false) == .formAutocomplete, "\(name): an open completion menu is form autocomplete")
        suite.expect(gate.fieldKind(bundleID: "com.apple.Notes", popupOpen: true, secureInput: true) == .secureInput, "\(name): secure input beats the menu")
        suite.expect(gate.fieldKind(bundleID: "com.apple.Notes", popupOpen: false, secureInput: false) == .normal, "\(name): Notes is a normal field")
        suite.expect(LuskoWriterAppRules.shippedMode(for: "com.raycast.macos", ownBundleID: "cloud.noet.lusko") == .off
                        && LuskoWriterAppRules.shippedMode(for: "at.obdev.LaunchBar", ownBundleID: "cloud.noet.lusko") == .off,
                     "\(name): launcher apps are Off by default")

        // The mappings from what the writer and the planner say to the reason that is logged.
        suite.expect(gate.reason(forMismatch: .selectionNotCollapsed) == .cursorDidNotStep && gate.reason(forMismatch: .textDiffers) == .fieldWordMismatch,
                     "\(name): AX verification refusals map to the cursor and word reasons")
        suite.expect(gate.reason(forVerdict: .bufferChanged) == .typingUnknown && gate.reason(forVerdict: .tooManyNewer) == .tooManyNewer,
                     "\(name): the ambiguity window's refusals map to reasons")

        // The REAL writer produces those two reasons: a field whose text differs, and a selection instead of a caret.
        let book = LuskoWriterCapabilityBook()
        let differs = LuskoWriterManualTests.FakeField("Tha xx")
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: differs), poster: NullPoster(), book: book)
        let first = writer.writeWordByRange(bundleID: "com.apple.Notes", pid: 7, shadowText: "Tha sh", wordRange: 0..<3, replacement: "That", fixedText: "That sh")
        suite.expect(first == .abortedMismatch && writer.lastMismatch == .textDiffers, "\(name): a field that disagrees is a word mismatch (\(first), \(String(describing: writer.lastMismatch)))")
        let selected = LuskoWriterManualTests.FakeField("Tha sh", selection: NSRange(location: 2, length: 2))
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: selected), poster: NullPoster(), book: LuskoWriterCapabilityBook())
        let second = writer2.writeWordByRange(bundleID: "com.apple.Notes", pid: 7, shadowText: "Tha sh", wordRange: 0..<3, replacement: "That", fixedText: "That sh")
        suite.expect(second == .abortedMismatch && writer2.lastMismatch == .selectionNotCollapsed, "\(name): a selection instead of a caret is a cursor that did not step (\(String(describing: writer2.lastMismatch)))")
        suite.expect(differs.text as String == "Tha xx" && selected.text as String == "Tha sh", "\(name): nothing was written in either case")
    }

    // MARK: G11 (A3)

    private final class Box { var keys = 0; var line = "we saw teh " }

    private static func staleGuard(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testStaleGuardG11"
        let g = LuskoWriterStaleGuard.self
        suite.expect(g.verdict(started: .init(keyCount: 5, line: "a"), finished: .init(keyCount: 5, line: "a")) == nil, "\(name): nothing moved: fresh")
        suite.expect(g.verdict(started: .init(keyCount: 5, line: "a"), finished: .init(keyCount: 6, line: "a")) == .staleKey,
                     "\(name): a key arrived (even if the text is the same again): dropped")
        suite.expect(g.verdict(started: .init(keyCount: 5, line: "a"), finished: .init(keyCount: 5, line: "b")) == .staleText, "\(name): the text changed with no key: dropped")
        suite.expect(g.verdict(started: .init(keyCount: 5, line: "a"), finished: .init(keyCount: 7, line: "abc")) == .staleKey, "\(name): both: the key is reported")
        suite.expect(LuskoWriterGuardID.g11.rawValue == "G11" && LuskoWriterGuardID.g12.rawValue == "G12", "\(name): the guards are named G11 and G12")

        let spell = severalGuessesSpell()
        let options = plainOptions()
        guard case .ask(let ask) = LuskoWriterAutomatic.plan(line: "we saw teh ", spell: spell, options: options) else {
            suite.expect(false, "\(name): three guesses must be a question"); return
        }
        // The engine takes "time": while it runs the box moves, standing for typing that carries on.
        func run(_ move: @escaping (Box) -> Void) -> (LuskoWriterAutomatic.PickOutcome, Int) {
            let box = Box()
            let engine = ScriptedEngine()
            engine.onCall = { move(box) }
            let outcome = LuskoWriterAutomatic.pickGuarded(ask, engine: engine, options: options, spell: spell,
                                                           snapshot: { LuskoWriterStaleSnapshot(keyCount: box.keys, line: box.line) })
            return (outcome, engine.calls)
        }
        let fresh = run { _ in }
        suite.expect(fresh.0.fix?.fixedLine == "we saw the " && fresh.0.skip == nil && fresh.0.modelCalled && fresh.1 == 1, "\(name): untouched during the call: the pick is applied")
        let typed = run { $0.keys += 1; $0.line += "a" }
        suite.expect(typed.0.fix == nil && typed.0.skip == .staleKey && typed.0.modelCalled, "\(name): a key arrived during the call: dropped (A3)")
        let changed = run { $0.line = "we saw " }
        suite.expect(changed.0.fix == nil && changed.0.skip == .staleText, "\(name): the text changed during the call: dropped (A3)")
        let none = LuskoWriterAutomatic.pickGuarded(ask, engine: nil, options: options, spell: spell, snapshot: { LuskoWriterStaleSnapshot(keyCount: 0, line: "") })
        suite.expect(none == LuskoWriterAutomatic.PickOutcome() && !none.modelCalled, "\(name): no engine: nothing asked, nothing dropped")
        var off = options; off.useModel = false
        let engine = ScriptedEngine()
        let disabled = LuskoWriterAutomatic.pickGuarded(ask, engine: engine, options: off, spell: spell, snapshot: { LuskoWriterStaleSnapshot(keyCount: 0, line: "") })
        suite.expect(!disabled.modelCalled && engine.calls == 0, "\(name): the model off: the engine is never asked")
    }

    // MARK: model policy (spec 2.4, A4)

    private static func modelPolicy(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testModelPolicy"
        let p = LuskoWriterModelPolicy.self
        suite.expect(p.minSentenceWords == 1, "\(name): the model may see any sentence with a word in it (measured: 78/86 vs 69/86 fixed, 0 false fixes either way)")
        suite.expect(!p.allowsModel(sentenceWords: 3, minimum: 4) && p.allowsModel(sentenceWords: 4, minimum: 4) && p.allowsModel(sentenceWords: 1, minimum: 0),
                     "\(name): 3 words no, 4 words yes, no limit set yes")
        suite.expect(p.wordCountOfLastSentence(in: "Hello there. one two three") == 3 && p.wordCountOfLastSentence(in: "one two three four") == 4
                        && p.wordCountOfLastSentence(in: "") == 0 && p.wordCountOfLastSentence(in: "Done. ") == 0
                        && p.wordCountOfLastSentence(in: "Really? yes it is") == 3 && p.wordCountOfLastSentence(in: "Wow! one two") == 2,
                     "\(name): words in the sentence being typed (a ., ? or ! ends the one before)")

        // Through the real pipeline: a three-word sentence never reaches the engine, a five-word one does.
        let short = ScriptedEngine()
        var options = LuskoWriterPipelineOptions()
        options.minModelWords = 4
        let a = LuskoWriterPipeline.run("its fine now", options: options, spell: FakeSpell(), engine: short)
        suite.expect(short.calls == 0 && !a.jobs.isEmpty && a.jobs.allSatisfy { $0.outcome == .skipped },
                     "\(name): three words: the engine was never asked, the job was skipped (calls \(short.calls), jobs \(a.jobs))")
        let long = ScriptedEngine()
        _ = LuskoWriterPipeline.run("we think its fine now", options: options, spell: FakeSpell(), engine: long)
        suite.expect(long.substituteCalls == 1, "\(name): five words: the body pass ran (\(long.substituteCalls))")
        let noLimit = ScriptedEngine()
        _ = LuskoWriterPipeline.run("its fine now", options: LuskoWriterPipelineOptions(), spell: FakeSpell(), engine: noLimit)
        suite.expect(noLimit.substituteCalls == 1, "\(name): with no limit set (the engine tests' default) three words still reach the engine")
        // The final sentence is what counts on the Return path.
        let tail = ScriptedEngine()
        var finalOnly = options
        finalOnly.finalSentenceOnly = true
        _ = LuskoWriterPipeline.run("yes. ok thanks", options: finalOnly, spell: FakeSpell(), engine: tail)
        suite.expect(tail.calls == 0, "\(name): a two-word last sentence after a one-word one (3 words with context) is still rules only (calls \(tail.calls))")
        let withContext = ScriptedEngine()
        _ = LuskoWriterPipeline.run("we think it works fine now. ok thanks", options: finalOnly, spell: FakeSpell(), engine: withContext)
        suite.expect(withContext.calls >= 1, "\(name): a two-word last sentence after a long one has enough context for the model (calls \(withContext.calls))")

        // A4: the model-call counter.
        var stats = LuskoWriterAutoStats()
        for _ in 0..<38 { stats.recordWord() }
        for _ in 0..<6 { stats.recordAsk(); stats.recordModelCall() }
        suite.expect(close(stats.modelCallRate, 6.0 / 38.0) && stats.meetsModelBudget, "\(name): 6 model calls over 38 words is 15.8%, under the 25% budget")
        for _ in 0..<4 { stats.recordModelCall() }
        suite.expect(!stats.meetsModelBudget, "\(name): 10 calls over 38 words is 26%: over budget")
        stats.recordSkip(.staleKey); stats.recordSkip(.staleText); stats.recordSkip(.holdRanOut)
        suite.expect(stats.staleDrops == 2 && stats.skips["holdRanOut"] == 1 && stats.skips["staleKey"] == 1, "\(name): skips are counted by code, stale ones apart")
        suite.expect(LuskoWriterAutoStats().modelCallRate == 0 && LuskoWriterAutoStats().meetsModelBudget, "\(name): no words, no rate")
        // A word with a single guess never asks the model.
        let engine = ScriptedEngine()
        let single = FakeSpell(flagged: ["teh"], table: ["teh": ["the"]])
        if case .apply = LuskoWriterAutomatic.plan(line: "we saw teh ", spell: single, options: plainOptions()) { _ = engine } else { suite.expect(false, "\(name): a single guess applies") }
        suite.expect(engine.calls == 0, "\(name): and never asks the model")
    }

    // MARK: key plan: delete, type, keep, typed-ahead (A2)

    private static func typedAheadPlan(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testTypedAheadPlan"
        guard case .success(let plan) = LuskoWriterKeyPlanner.planCarryingTypedAhead(from: "Tha ", to: "That ", keep: 1, typedAhead: "sh") else {
            suite.expect(false, "\(name): a plan was expected"); return
        }
        suite.expect(plan.deleteCount == 3 && plan.removed == " sh" && plan.insert == "t sh" && plan.typeCount == 4 && plan.keep == 1 && plan.typedAhead == 2,
                     "\(name): delete 3, type 4, keep 1, typedAhead 2 (\(plan.deleteCount), \(plan.typeCount), \(plan.keep), \(plan.typedAhead))")
        suite.expect(plan.applied(to: "Tha sh") == "That sh", "\(name): `Tha sh` becomes `That sh`: the typed-ahead letters survive")
        suite.expect(plan.inverse.applied(to: "That sh") == "Tha sh", "\(name): and the inverse restores what was typed")
        for (before, after, ahead) in [("teh ", "the ", "c"), ("recieve ", "receive ", "mes"), ("definately ", "definitely ", "ye")] {
            if case .success(let p) = LuskoWriterKeyPlanner.planCarryingTypedAhead(from: before, to: after, keep: 1, typedAhead: ahead) {
                suite.expect(p.applied(to: before + ahead) == after + ahead && p.typedAhead == ahead.count, "\(name): `\(before + ahead)` keeps its typed-ahead `\(ahead)`")
            } else { suite.expect(false, "\(name): no plan for \(before)") }
        }
        if case .success(let plain) = LuskoWriterKeyPlanner.plan(from: "Tha ", to: "That ") {
            suite.expect(plain.keep == 0 && plain.typedAhead == 0 && plain.typeCount == plain.insert.count, "\(name): a plain suffix edit carries no typed-ahead")
        } else { suite.expect(false, "\(name): no plain plan") }
        suite.expect(LuskoWriterKeyPlanner.planCarryingTypedAhead(from: "ok ", to: "ok ", keep: 1, typedAhead: "x") == .failure(.noChange), "\(name): no change is no plan")

        // The live path never touches typed-ahead letters at all: the word is replaced by AX range.
        let field = LuskoWriterManualTests.FakeField("Tha sh")
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: NullPoster(), book: LuskoWriterCapabilityBook())
        let outcome = writer.writeWordByRange(bundleID: "com.apple.Notes", pid: 7, shadowText: "Tha sh", wordRange: 0..<3, replacement: "That", fixedText: "That sh")
        suite.expect({ if case .sent = outcome { return true } else { return false } }() && field.text as String == "That sh",
                     "\(name): by AX range `Tha sh` becomes `That sh` and no key is posted (\(field.text))")
    }

    // MARK: the red line (spec 9)

    private final class BoundsBackend: LuskoWriterAXBackend {
        let field: LuskoWriterManualTests.FakeField
        var rect: CGRect?
        /// The first character's rect, asked with a one-unit range (nil = the app does not answer for it).
        var firstRect: CGRect? = CGRect(x: 100, y: 200, width: 8, height: 16)
        private(set) var boundsRequests = 0
        init(_ field: LuskoWriterManualTests.FakeField, rect: CGRect?) { self.field = field; self.rect = rect }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            field.copy(attribute: attribute, of: target, timeout: timeout)
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            if attribute == "AXBoundsForRange" {
                boundsRequests += 1
                return (range.length == 1 ? firstRect : rect).map { .rect($0) }
            }
            return field.copy(parameterized: attribute, range: range, of: target, timeout: timeout)
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
            field.set(attribute: attribute, to: value, of: target, timeout: timeout)
        }
    }

    private static func strikeLine(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testStrikeLine"
        let s = LuskoWriterStrikeLine.self

        // The designer's tokens, spelled out (docs/design/STRIKE_UPDATE_VISUALS.md section 1.1).
        suite.expect(s.colorHex(kind: .fix, appearance: .light) == "#D70015" && s.colorHex(kind: .fix, appearance: .dark) == "#FF6961"
                        && s.colorHex(kind: .tone, appearance: .light) == "#D70015" && s.colorHex(kind: .tone, appearance: .dark) == "#FF6961",
                     "\(name): red is #D70015 in light and #FF6961 in dark, for a fix and for tone")
        suite.expect(s.colorHex(kind: .undo, appearance: .light) == "#8E8E93" && s.colorHex(kind: .undo, appearance: .dark) == "#98989D", "\(name): the undo line is grey")
        suite.expect(close(s.opacity(kind: .fix, appearance: .light, increaseContrast: false), 0.60) && close(s.opacity(kind: .fix, appearance: .dark, increaseContrast: false), 0.65)
                        && close(s.opacity(kind: .tone, appearance: .dark, increaseContrast: false), 0.65), "\(name): opacity 0.60 light, 0.65 dark")
        suite.expect(close(s.opacity(kind: .fix, appearance: .light, increaseContrast: true), 0.90) && close(s.opacity(kind: .undo, appearance: .dark, increaseContrast: true), 0.90)
                        && close(s.opacity(kind: .undo, appearance: .light, increaseContrast: false), 0.55), "\(name): Increase Contrast 0.90; the undo line 0.55")
        // solar.io's numbers (2026-10-25 18:50) over the spec's: a fixed 2 pt line, 180 ms sweep, 300 ms hold, 230 ms fade, ease-out.
        suite.expect(s.thickness(tuning: .standard, increaseContrast: false) == 2 && s.thickness(tuning: .standard, increaseContrast: true) == 2.5
                        && s.thickness(tuning: LuskoWriterStrikeLine.Tuning(thickness: 3.5), increaseContrast: false) == 3.5,
                     "\(name): the default thickness is 2 pt whatever the word's height; Increase Contrast adds half a point; a tuned thickness is used")
        suite.expect(LuskoWriterStrikeLine.Tuning.standard == LuskoWriterStrikeLine.Tuning(thickness: 2, sweep: 0.600, hold: 1.0, fade: 0.800, easeOut: true)
                        && close(LuskoWriterStrikeLine.Tuning.standard.total, 2.4), "\(name): the defaults are 2 pt, 600 ms, 1 s, 800 ms, ease-out (2.4 s in all)")
        suite.expect(close(Double(s.yFractionFromTop), 0.58) && close(Double(s.overhang), 0), "\(name): 58% down the rect, no overhang past the glyphs")
        suite.expect(close(s.defaultSweepSeconds, 0.600) && close(s.defaultHoldSeconds, 1.0) && close(s.defaultFadeSeconds, 0.800) && s.defaultThickness == 2 && s.defaultEaseOut,
                     "\(name): the named defaults: 600 ms sweep, 1 s hold, 800 ms fade, 2 pt, ease-out")
        suite.expect(close(s.reducedMotionHoldSeconds, 0.200) && close(s.reducedMotionFadeSeconds, 0.150) && close(s.reducedMotionTotalSeconds, 0.350),
                     "\(name): Reduce Motion holds 200 ms and fades 150 ms")
        suite.expect(close(s.endMarkSweepSeconds, 0.090) && close(s.endMarkDelayAfterWordSeconds, 0.040) && close(s.undoRetractSeconds, 0.125)
                        && close(s.undoReducedShowSeconds, 0.150) && close(s.undoReducedFadeSeconds, 0.120) && close(s.startBudgetSeconds, 0.050)
                        && close(s.cancelFadeSeconds, 0.060) && s.maxLines == 2, "\(name): end mark 90 ms and 40 ms later, undo 125 ms, start budget 50 ms, cancel fade 60 ms, two lines")
        suite.expect(s.Curve.easeOut == s.Curve(x1: 0.25, y1: 0, x2: 0, y2: 1) && s.Curve.easeIn == s.Curve(x1: 0.4, y1: 0, x2: 1, y2: 1), "\(name): the two curves")

        // The line has its own switch, whatever the note is set to; capital letters alone get no line.
        var lineSettings = LuskoWriterSettings()
        lineSettings.hud = false; lineSettings.line = true
        suite.expect(s.isEnabled(lineSettings), "\(name): the note off leaves the line on")
        lineSettings.hud = true; lineSettings.line = false
        suite.expect(!s.isEnabled(lineSettings), "\(name): the line off is off with the note on")
        suite.expect(!s.showsLine(for: .capital) && s.showsLine(for: .spelling) && s.showsLine(for: .endMark) && s.showsLine(for: .comma) && s.showsLine(for: .confusable),
                     "\(name): a capital alone gets no line; words, end marks and commas do")

        // No rect, no line.
        suite.expect(s.geometry(wordRect: nil) == nil, "\(name): no rect, no line")
        suite.expect(s.geometry(wordRect: CGRect(x: 10, y: 20, width: 0, height: 16)) == nil && s.geometry(wordRect: CGRect(x: 10, y: 20, width: 30, height: 0)) == nil,
                     "\(name): an empty rect, no line")
        suite.expect(s.geometry(wordRect: CGRect(x: CGFloat.nan, y: 0, width: 30, height: 16)) == nil && s.geometry(wordRect: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 16)) == nil,
                     "\(name): a rect with NaN or infinity, no line")
        suite.expect(s.geometry(wordRect: CGRect(x: 0, y: 0, width: 601, height: 16)) == nil && s.geometry(wordRect: CGRect(x: 0, y: 0, width: 40, height: 81)) == nil,
                     "\(name): a rect too wide or too tall to be one word, no line")
        // 16 pt tall: the line is 1.5 pt, 58% down, half a point past each end.
        let g = s.geometry(wordRect: CGRect(x: 100, y: 40, width: 50, height: 16))
        suite.expect(g == LuskoWriterStrikeLine.Geometry(startX: 100, endX: 150, y: 40 + 16 * 0.58, thickness: 2), "\(name): the line's place (\(String(describing: g)))")
        let rtl = s.geometry(wordRect: CGRect(x: 100, y: 40, width: 50, height: 16), rightToLeft: true)
        suite.expect(rtl?.startX == 150 && rtl?.endX == 100 && rtl?.minX == 100 && rtl?.maxX == 150 && close(Double(rtl?.width ?? 0), 50), "\(name): right-to-left starts at the right")
        suite.expect(g?.flipped(primaryScreenHeight: 900) == LuskoWriterStrikeLine.Geometry(startX: 100, endX: 150, y: 900 - (40 + 16 * 0.58), thickness: 2),
                     "\(name): flipped into AppKit's space")
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        suite.expect(s.rect(CGRect(x: 100, y: 100, width: 40, height: 16), isOnAny: screens) && !s.rect(CGRect(x: 5000, y: 100, width: 40, height: 16), isOnAny: screens)
                        && !s.rect(CGRect(x: 100, y: 100, width: 0, height: 16), isOnAny: screens), "\(name): a rect off every screen is in the wrong space: no line")
        suite.expect(s.isRightToLeft("\u{05E9}\u{05DC}\u{05D5}\u{05DD}") && s.isRightToLeft("\u{0645}\u{0631}\u{062D}\u{0628}\u{0627}") && !s.isRightToLeft("hello")
                        && !s.isRightToLeft("") && !s.isRightToLeft("123 hello") && s.isRightToLeft("12 \u{05E9}"), "\(name): direction from the first strong character")

        // The frame over time, at the original 180/300/230 ms tuning (the shipped defaults are now longer).
        let old = LuskoWriterStrikeLine.Tuning(thickness: 2, sweep: 0.180, hold: 0.300, fade: 0.230, easeOut: true)
        suite.expect(s.frame(at: -0.01) == nil && s.frame(at: TimeInterval.nan) == nil, "\(name): nothing before the replacement")
        suite.expect(s.frame(at: 0) == LuskoWriterStrikeLine.Frame(progress: 0, alpha: 0.60), "\(name): the sweep starts at zero width, fully drawn")
        if let early = s.frame(at: 0.090, tuning: old) {
            // ease-out: the pen is past halfway at half the time, not exactly at it (a linear sweep would be a progress bar)
            suite.expect(early.progress > 0.55 && early.progress < 0.95 && close(early.alpha, 0.60), "\(name): halfway through the time the sweep is well past halfway (\(early.progress))")
        } else { suite.expect(false, "\(name): no frame mid-sweep") }
        suite.expect(s.frame(at: 0.180, tuning: old) == LuskoWriterStrikeLine.Frame(progress: 1, alpha: 0.60), "\(name): the sweep ends with the whole word covered")
        suite.expect(s.frame(at: 0.180 + 0.150, tuning: old) == LuskoWriterStrikeLine.Frame(progress: 1, alpha: 0.60), "\(name): then it holds at full opacity")
        if let fade = s.frame(at: 0.180 + 0.300 + 0.115, tuning: old) {
            suite.expect(close(fade.progress, 1) && fade.alpha > 0.30 && fade.alpha < 0.60, "\(name): halfway through the fade it is still more than half opaque (ease-in lags: \(fade.alpha))")
        } else { suite.expect(false, "\(name): no frame mid-fade") }
        suite.expect(s.frame(at: 0.709, tuning: old) != nil && s.frame(at: 0.710, tuning: old) == nil && s.frame(at: 5, tuning: old) == nil, "\(name): after 710 ms there is nothing")
        suite.expect(s.frame(at: 0, opacity: 0.65)?.alpha == 0.65, "\(name): the opacity given is the one drawn")
        suite.expect(s.frame(at: 0, reduceMotion: true) == LuskoWriterStrikeLine.Frame(progress: 1, alpha: 0.60) && s.frame(at: 0.199, reduceMotion: true)?.alpha == 0.60
                        && s.frame(at: 0.349, reduceMotion: true) != nil && s.frame(at: 0.350, reduceMotion: true) == nil,
                     "\(name): Reduce Motion: the whole line at once, held 200 ms, gone at 350 ms")
        suite.expect(s.frame(at: 0.10, sweepSeconds: 0.200)?.progress ?? 1 < 1 && s.frame(at: 0.30, sweepSeconds: 0.200)?.progress == 1, "\(name): a longer sweep (tone) takes its own time")
        // The curves.
        suite.expect(close(s.Curve.easeOut.value(at: 0), 0) && close(s.Curve.easeOut.value(at: 1), 1) && s.Curve.easeOut.value(at: 0.5) > 0.5
                        && s.Curve.easeIn.value(at: 0.5) < 0.5 && s.Curve.easeIn.value(at: 0.25) < s.Curve.easeIn.value(at: 0.75), "\(name): ease-out runs ahead, ease-in lags")

        // Tuning: what the person can change, the limits, and how it reaches the frame.
        let t = LuskoWriterStrikeLine.Tuning.self
        suite.expect(t.thicknessRange == 1...4 && t.sweepRange == 0.6...3.0 && t.holdRange == 1.0...8.0 && t.fadeRange == 0.8...4.0, "\(name): the slider limits (the old maximums are the new minimums)")
        suite.expect(LuskoWriterStrikeLine.Tuning(thickness: 9, sweep: 5, hold: -1, fade: 0).clamped() == LuskoWriterStrikeLine.Tuning(thickness: 4, sweep: 3.0, hold: 1.0, fade: 0.8, easeOut: true),
                     "\(name): out-of-range values are brought inside the limits")
        suite.expect(LuskoWriterStrikeLine.Tuning(thickness: CGFloat.nan, sweep: .nan, hold: .nan, fade: .nan).clamped() == .standard,
                     "\(name): a value that is not a number becomes the default")
        let quick = LuskoWriterStrikeLine.Tuning(thickness: 3, sweep: 0.100, hold: 0, fade: 0.100, easeOut: false)
        suite.expect(s.frame(at: 0.199, tuning: quick) != nil && s.frame(at: 0.200, tuning: quick) == nil, "\(name): a tuned line lasts sweep plus hold plus fade")
        suite.expect(close(s.frame(at: 0.050, tuning: quick)?.progress ?? 0, 0.5) && (s.frame(at: 0.090, tuning: old)?.progress ?? 0) > 0.55,
                     "\(name): with ease-out off the sweep is linear; with it on the pen runs ahead")
        suite.expect(s.frame(at: 0.250, tuning: LuskoWriterStrikeLine.Tuning(thickness: 2, sweep: 0.100, hold: 0.400, fade: 0.230, easeOut: true))?.alpha == 0.60,
                     "\(name): a longer hold keeps the line at full opacity")
        suite.expect(s.geometry(wordRect: CGRect(x: 0, y: 0, width: 40, height: 16), tuning: quick)?.thickness == 3, "\(name): the tuned thickness reaches the geometry")
        suite.expect(close(s.markSweepSeconds(tuning: .standard), 0.090) && close(s.markSweepSeconds(tuning: LuskoWriterStrikeLine.Tuning(sweep: 0.06)), 0.06),
                     "\(name): an end mark sweeps in 90 ms, or faster when the sweep is tuned faster")
        let suiteName = "vorss.tests.lusko-writer.strike.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suiteName) {
            defer { defaults.removePersistentDomain(forName: suiteName) }
            suite.expect(t.load(from: defaults) == .standard && LuskoWriterSettings.load(from: defaults).lineTuning == .standard, "\(name): nothing stored is the default")
            defaults.set(3.0, forKey: "mixer.writer.line.thickness"); defaults.set(1.5, forKey: "mixer.writer.line.sweep")
            defaults.set(2.0, forKey: "mixer.writer.line.hold"); defaults.set(1.0, forKey: "mixer.writer.line.fade"); defaults.set(false, forKey: "mixer.writer.line.easeOut")
            suite.expect(LuskoWriterSettings.load(from: defaults).lineTuning == LuskoWriterStrikeLine.Tuning(thickness: 3, sweep: 1.5, hold: 2.0, fade: 1.0, easeOut: false),
                         "\(name): stored values are read")
            defaults.set(99.0, forKey: "mixer.writer.line.sweep"); defaults.set("fast", forKey: "mixer.writer.line.hold")
            let loaded = t.load(from: defaults)
            suite.expect(loaded.sweep == 3.0 && loaded.hold == 1.0, "\(name): an out-of-range number is clamped and a wrong type is the default")
            defaults.set(0.18, forKey: "mixer.writer.line.sweep"); defaults.set(0.3, forKey: "mixer.writer.line.hold"); defaults.set(0.23, forKey: "mixer.writer.line.fade")
            let raised = t.load(from: defaults)
            suite.expect(raised.sweep == 0.6 && raised.hold == 1.0 && raised.fade == 0.8, "\(name): an old stored 180/300/230 ms is raised to the new minimums")
        } else { suite.expect(false, "\(name): no defaults suite") }
        let registered = LuskoWriterDefaults.registered()
        suite.expect(registered["mixer.writer.line.thickness"] as? Double == 2 && registered["mixer.writer.line.sweep"] as? Double == 0.6
                        && registered["mixer.writer.line.hold"] as? Double == 1.0 && registered["mixer.writer.line.fade"] as? Double == 0.8
                        && registered["mixer.writer.line.easeOut"] as? Bool == true, "\(name): the registered defaults are solar.io's numbers")

        // Undo: a grey line that retracts.
        suite.expect(s.undoFrame(at: 0)?.progress == 1 && s.undoFrame(at: 0)?.alpha == 0.55, "\(name): undo starts at full length")
        if let late = s.undoFrame(at: 0.120) { suite.expect(late.progress < 0.1 && late.alpha == 0.55, "\(name): and is nearly gone at 120 ms, with no fade") }
        else { suite.expect(false, "\(name): no undo frame at 120 ms") }
        suite.expect(s.undoFrame(at: 0.125) == nil && s.undoFrame(at: -1) == nil, "\(name): and gone at 125 ms")
        suite.expect(s.undoFrame(at: 0.149, reduceMotion: true)?.alpha == 0.55 && s.undoFrame(at: 0.209, reduceMotion: true) != nil && s.undoFrame(at: 0.270, reduceMotion: true) == nil
                        && s.undoFrame(at: 0.0, reduceMotion: true)?.progress == 1, "\(name): undo with Reduce Motion: shown 150 ms, faded over 120 ms")

        // Tone, end marks, commas.
        suite.expect(s.toneDashLength == 4 && s.toneGapLength == 3, "\(name): the tone line is dashed 4 on, 3 off")
        suite.expect(close(s.toneSweepSeconds(totalWidth: 20), 0.125) && close(s.toneSweepSeconds(totalWidth: 60), 0.125) && close(s.toneSweepSeconds(totalWidth: 260), 0.175)
                        && close(s.toneSweepSeconds(totalWidth: 2000), 0.300), "\(name): tone sweeps 125 ms to 300 ms by width")
        let mark = s.endMarkSegment(markRect: CGRect(x: 200, y: 40, width: 4, height: 16))
        suite.expect(close(Double(mark.startX), 194) && close(Double(mark.endX), 205), "\(name): the end mark's line is 10 pt long to the left, a point past the mark")
        let wide = s.endMarkSegment(markRect: CGRect(x: 200, y: 40, width: 14, height: 16))
        suite.expect(close(Double(wide.startX), 200) && close(Double(wide.endX), 215), "\(name): a mark wider than 10 pt keeps its own width")
        let comma = s.commaSegment(commaRect: CGRect(x: 300, y: 40, width: 3, height: 16))
        suite.expect(close(Double(comma.startX), 296.5) && close(Double(comma.endX), 306.5), "\(name): a comma's line is 10 pt centred on it")

        // A word that wraps.
        let first = CGRect(x: 700, y: 40, width: 8, height: 16), last = CGRect(x: 50, y: 60, width: 8, height: 16)
        suite.expect(!s.mayWrap(wordRect: CGRect(x: 100, y: 40, width: 50, height: 16), firstCharacterRect: first) && s.mayWrap(wordRect: CGRect(x: 50, y: 40, width: 700, height: 40), firstCharacterRect: first),
                     "\(name): only a rect over 1.5 times its first character's height is asked about")
        let two = s.wrappedSegments(first: first, last: last, union: CGRect(x: 50, y: 40, width: 700, height: 36))
        suite.expect(two?.count == 2 && two?[0].startX == 700 && two?[0].endX == 750 && two?[1].startX == 50 && two?[1].endX == 58, "\(name): two lines make two segments (\(String(describing: two)))")
        suite.expect(s.wrappedSegments(first: first, last: CGRect(x: 90, y: 40, width: 8, height: 16), union: CGRect(x: 700, y: 40, width: 20, height: 16))?.count == 1, "\(name): one line, one segment")
        suite.expect(s.wrappedSegments(first: first, last: CGRect(x: 50, y: 120, width: 8, height: 16), union: CGRect(x: 50, y: 40, width: 700, height: 96)) == nil, "\(name): more than two lines, no line")
        let shares = s.sweepShares(widths: [300, 100], total: 0.180)
        suite.expect(close(shares[0], 0.135) && close(shares[1], 0.045) && close(shares.reduce(0, +), 0.180) && s.sweepShares(widths: [0, 0]) == [0, 0], "\(name): the sweep is shared by width")

        // A batch (Manual).
        suite.expect(s.stagger(forSpans: 1) == 0 && close(s.stagger(forSpans: 2), 0.030) && close(s.stagger(forSpans: 11), 0.030) && close(s.stagger(forSpans: 21), 0.015),
                     "\(name): the stagger is min(30, 300 / (n - 1)) ms")
        suite.expect(s.maxBatchSpans == 20 && s.batchAllowed(spans: 20, rectReadSeconds: 0.060, viaPaste: false) && !s.batchAllowed(spans: 21, rectReadSeconds: 0.01, viaPaste: false)
                        && !s.batchAllowed(spans: 3, rectReadSeconds: 0.061, viaPaste: false) && !s.batchAllowed(spans: 3, rectReadSeconds: 0.01, viaPaste: true)
                        && !s.batchAllowed(spans: 0, rectReadSeconds: 0, viaPaste: false), "\(name): no batch lines over 20 spans, over 60 ms of reads, by paste, or for nothing")

        // What clears the lines, and the two-line cap.
        suite.expect(!s.cancelsLines(.plainLetter) && !s.cancelsLines(.deleteAfterWord) && s.cancelsLines(.returnKey) && s.cancelsLines(.arrowKey) && s.cancelsLines(.homeEndPageKey)
                        && s.cancelsLines(.mouseDown) && s.cancelsLines(.scrollWheel) && s.cancelsLines(.appSwitch) && s.cancelsLines(.focusChange) && s.cancelsLines(.deleteIntoWord),
                     "\(name): typed-ahead letters leave a line alone; Return, arrows, clicks, scrolls, app and focus changes and a Delete into the word clear it")
        suite.expect(s.event(forKeyCode: 36) == .returnKey && s.event(forKeyCode: 76) == .returnKey && s.event(forKeyCode: 123) == .arrowKey && s.event(forKeyCode: 126) == .arrowKey
                        && s.event(forKeyCode: 115) == .homeEndPageKey && s.event(forKeyCode: 121) == .homeEndPageKey && s.event(forKeyCode: 0) == nil && s.event(forKeyCode: 51) == nil,
                     "\(name): key codes for Return, the arrows, Home, End and the Page keys; a letter and Delete are not mapped")
        var book = LuskoWriterStrikeLine.Book()
        suite.expect(book.begin(1).isEmpty && book.begin(2).isEmpty && book.begin(3) == [1] && book.active == [2, 3], "\(name): a third line sends the oldest away")
        book.finish(2)
        suite.expect(book.active == [3] && book.begin(4).isEmpty && book.cancelAll() == [3, 4] && book.active.isEmpty, "\(name): finishing frees a place; a cancel clears them all")

        // Where the edits land after all of them are applied (T2 draws lines over several).
        let edits = [LuskoWriterEdit(range: 3..<6, old: "teh", new: "the", kind: .spelling), LuskoWriterEdit(range: 10..<17, old: "recieve", new: "receive", kind: .spelling),
                     LuskoWriterEdit(range: 20..<21, old: ".", new: "?", kind: .endMark)]
        suite.expect(s.newRange(of: edits[0], among: edits) == 3..<6 && s.newRange(of: edits[1], among: edits) == 10..<17 && s.newRange(of: edits[2], among: edits) == 20..<21,
                     "\(name): same-length edits do not move each other")
        let moved = [LuskoWriterEdit(range: 0..<4, old: "dont", new: "don't", kind: .contraction), LuskoWriterEdit(range: 10..<13, old: "teh", new: "the", kind: .spelling)]
        suite.expect(s.newRange(of: moved[1], among: moved) == 11..<14 && s.newRange(of: moved[0], among: moved) == 0..<5, "\(name): an earlier edit that grew the text moves a later one by its length")

        // The AX seam: the bounds come from AXBoundsForRange for the word's field range; an app that gives none gets no line.
        let rect = CGRect(x: 100, y: 200, width: 30, height: 16)
        let field = LuskoWriterManualTests.FakeField("hello that sh")
        let backend = BoundsBackend(field, rect: rect)
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: backend), poster: NullPoster(), book: LuskoWriterCapabilityBook())
        suite.expect(writer.wordBounds(pid: 7, bufferUTF16Count: 13, wordStart: 6, newWord: "that") == rect && backend.boundsRequests == 2,
                     "\(name): the writer asks AX for the word's bounds (and its first character's) and returns them")
        backend.firstRect = nil
        suite.expect(writer.wordBounds(pid: 7, bufferUTF16Count: 13, wordStart: 6, newWord: "that") == rect, "\(name): an app that does not answer for the first character still gets the line")
        backend.firstRect = CGRect(x: 100, y: 200, width: 8, height: 16)
        backend.rect = CGRect(x: 40, y: 200, width: 400, height: 36)
        suite.expect(writer.wordBounds(pid: 7, bufferUTF16Count: 13, wordStart: 6, newWord: "that") == nil, "\(name): a word wrapped over two lines (a rect over 1.5 times its first character's height) gets no line")
        backend.rect = rect
        suite.expect(s.replacedWordFieldRange(caret: 20, bufferUTF16Count: 11, wordStart: 7, newWordUTF16Count: 3) == NSRange(location: 16, length: 3)
                        && s.replacedWordFieldRange(caret: 2, bufferUTF16Count: 11, wordStart: 0, newWordUTF16Count: 3) == nil,
                     "\(name): the replaced word's place in the field comes from the caret; before the field is no place")
        backend.rect = nil
        suite.expect(writer.wordBounds(pid: 7, bufferUTF16Count: 13, wordStart: 6, newWord: "that") == nil, "\(name): an app with no bounds gets none (no line)")
        suite.expect(field.roleRequests == 0 && LuskoWriterAXPolicy.parameterizedReadable.contains("AXBoundsForRange") && !LuskoWriterAXPolicy.isForbidden("AXBoundsForRange"),
                     "\(name): the bounds question is on the allow-list and is not a role query")
        suite.expect(s.appKitRect(fromAX: CGRect(x: 10, y: 100, width: 40, height: 20), primaryScreenHeight: 900) == CGRect(x: 10, y: 780, width: 40, height: 20),
                     "\(name): Accessibility's top-left origin becomes AppKit's bottom-left")
    }

    // MARK: the red line's span, direction and configuration (solar.io, 2026-10-26, on the first real recording)

    /// A text field where every UTF-16 unit is 7 pt wide from x = 100, and AXBoundsForRange answers the exact range asked. It can
    /// LAG like TextEdit did: the first `lagReads` caret reads see the text without its last `lagTail` (the boundary space not yet in).
    private final class GlyphField: LuskoWriterAXBackend {
        let field: LuskoWriterManualTests.FakeField
        let full: String
        var lagReads: Int
        let lagTail: String
        private(set) var caretReads = 0
        static let advance: CGFloat = 7
        init(_ text: String, lagReads: Int = 0, lagTail: String = " ") {
            full = text
            self.lagReads = lagReads
            self.lagTail = lagTail
            let shown = lagReads > 0 && text.hasSuffix(lagTail) ? String(text.dropLast(lagTail.count)) : text
            field = LuskoWriterManualTests.FakeField(shown)
        }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            if attribute == "AXSelectedTextRange" {
                caretReads += 1
                if caretReads > lagReads, field.text as String != full {
                    field.text = NSMutableString(string: full)
                    field.selection = NSRange(location: (full as NSString).length, length: 0)
                }
            }
            return field.copy(attribute: attribute, of: target, timeout: timeout)
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            if attribute == "AXBoundsForRange" {
                return .rect(CGRect(x: 100 + Self.advance * CGFloat(range.location), y: 200, width: Self.advance * CGFloat(range.length), height: 16))
            }
            return field.copy(parameterized: attribute, range: range, of: target, timeout: timeout)
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
            field.set(attribute: attribute, to: value, of: target, timeout: timeout)
        }
        /// Where the glyphs of `units` UTF-16 units starting at `start` are: the x span the ink must cover, no more.
        static func span(start: Int, units: Int) -> ClosedRange<CGFloat> {
            (100 + advance * CGFloat(start))...(100 + advance * CGFloat(start + units))
        }
    }

    /// A Chromium-like field: bounds-for-range answers a placeholder, so a word is measured by selecting it; the renderer applies the
    /// selection `lag` polls later. Each poll is one `wait`, which the test's clock turns into 0.1 s.
    private final class SelectingField: LuskoWriterAXBackend {
        let element = NSObject()
        var selection = NSRange(location: 90, length: 0)
        let text: String
        let lag: Int
        private var polls = 0
        init(text: String, lag: Int) { self.text = text; self.lag = lag }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            switch attribute {
            case "AXFocusedUIElement": return .element(element)
            case "AXSelectedTextRange": return .range(location: selection.location, length: selection.length)
            case "AXPosition": return .point(CGPoint(x: 0, y: 0))
            case "AXSize": return .size(CGSize(width: 800, height: 100))
            default: return nil
            }
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            attribute == "AXBoundsForRange" ? .rect(.zero) : nil
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
            guard attribute == "AXSelectedTextRange", case .range(let location, let length) = value else { return false }
            selection = NSRange(location: location, length: length)
            polls = 0
            return true
        }
        func copyMarker(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> AnyObject? { NSObject() }
        func copy(parameterized attribute: String, marker: AnyObject, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            if attribute == "AXStringForTextMarkerRange" {
                polls += 1
                guard polls > lag, selection.length > 0 else { return .string("") }
                return .string((text as NSString).substring(with: selection))
            }
            return .rect(CGRect(x: 10 + CGFloat(selection.location) * 7, y: 20, width: CGFloat(selection.length) * 7, height: 16))
        }
    }

    /// Every replaced word in a sentence gets its line (solar.io, 2026-10-28: only the first word of two fixes was marked).
    private static func everyReplacedWordGetsALine(_ suite: TestSuite, _ name: String) {
        let s = LuskoWriterStrikeLine.self
        typealias E = LuskoWriterEdit
        // The lines T2 asks for: each word at its place in the FINAL text; the second moves by the first one's length change.
        let two = [E(range: 0..<4, old: "alot", new: "a lot", kind: .spelling), E(range: 11..<18, old: "recieve", new: "receive", kind: .spelling),
                   E(range: 21..<22, old: ".", new: "?", kind: .endMark)]
        let requests = s.terminatorLineRequests(for: two)
        suite.expect(requests.map(\.range) == [0..<5, 12..<19, 22..<23] && requests.map(\.text) == ["a lot", "receive", "?"],
                     "\(name): two replaced words and the end mark are three requests, each at its final-text place (\(requests))")
        suite.expect(requests.map(\.delay) == [0, 0, s.endMarkDelayAfterWordSeconds], "\(name): the end mark follows the words")
        let three = [E(range: 0..<3, old: "teh", new: "the", kind: .spelling), E(range: 4..<7, old: "adn", new: "and", kind: .spelling),
                     E(range: 8..<12, old: "wiht", new: "with", kind: .spelling)]
        suite.expect(s.terminatorLineRequests(for: three).count == 3, "\(name): three replaced words are three requests")
        suite.expect(s.terminatorLineRequests(for: [E(range: 0..<1, old: "i", new: "I", kind: .capital)]).isEmpty, "\(name): a capital alone gets none")
        suite.expect(s.terminatorLineRequests(for: [three[0]]).map(\.range) == [0..<3], "\(name): one edit is one request, unchanged")

        // The overlay may hold as many lines as one review asked for.
        var book = LuskoWriterStrikeLine.Book()
        suite.expect(book.begin(1, limit: 3).isEmpty && book.begin(2, limit: 3).isEmpty && book.begin(3, limit: 3).isEmpty && book.active == [1, 2, 3],
                     "\(name): three lines of one review stay up together")

        // Chromium: each word is measured by selecting it, and a slow one must not starve the next (the shared 0.6 s budget did).
        let field = SelectingField(text: String(repeating: "x", count: 10) + "teh dog and recieve it wiht more", lag: 3)
        var now = 0.0
        let ax = LuskoWriterAX(backend: field, clock: { now })
        let got = ax.validatedWordRects(pid: 1, spans: [(range: NSRange(location: 10, length: 3), text: "teh"),
                                                        (range: NSRange(location: 22, length: 7), text: "recieve"),
                                                        (range: NSRange(location: 33, length: 4), text: "wiht")],
                                        selectToMeasure: true, budget: 0.6, wait: { now += 0.1 })
        suite.expect(got.rects.count == 3 && got.rects.allSatisfy { $0 != nil } && got.selectionRestored,
                     "\(name): three slow-to-measure words all get a rect (\(got.rects))")
        suite.expect(got.rects[1] == CGRect(x: 164, y: 20, width: 49, height: 16), "\(name): and each rect is its own word's (\(got.rects[1] as Any))")
    }

    private static func strikeLineSpan(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testStrikeLineSpan"
        let s = LuskoWriterStrikeLine.self
        everyReplacedWordGetsALine(suite, name)
        /// The ink the person sees once the sweep is done, for the word the writer located in `after` (the buffer that ends at the caret).
        func ink(_ after: String, word: String, lagReads: Int) -> ClosedRange<CGFloat>? {
            let start = (after as NSString).range(of: word, options: .backwards).location
            let backend = GlyphField(after, lagReads: lagReads)
            let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: backend), poster: NullPoster(), book: LuskoWriterCapabilityBook())
            writer.sleep = { _ in }
            guard let rect = writer.wordBounds(pid: 7, bufferUTF16Count: after.utf16.count, wordStart: start, newWord: word),
                  let g = s.geometry(wordRect: rect) else { return nil }
            return g.inkSpan(progress: 1, roundCaps: true)
        }
        func expectSpan(_ after: String, _ word: String, lagReads: Int = 0, _ what: String) {
            let start = (after as NSString).range(of: word, options: .backwards).location
            let want = GlyphField.span(start: start, units: word.utf16.count)
            let got = ink(after, word: word, lagReads: lagReads)
            suite.expect(got.map { abs($0.lowerBound - want.lowerBound) < 0.001 && abs($0.upperBound - want.upperBound) < 0.001 } ?? false,
                         "\(name): \(what): the ink spans exactly the first glyph's left edge to the last glyph's right edge (\(String(describing: got)) vs \(want))")
        }
        expectSpan("the ", "the", "a word at the start of the field (teh -> the)")
        expectSpan("we saw the ", "the", "a word after a space, never the previous word's last letter (teh -> the)")
        expectSpan("we saw the ", "the", lagReads: 2, "the app still taking the boundary space in when the caret is read (the 2026-10-26 recording)")
        expectSpan("and receive ", "receive", lagReads: 1, "recieve -> receive, lagging")
        expectSpan("I will receive.", "receive", "a word before punctuation, never the full stop")
        expectSpan("definitely ", "definitely", "definately -> definitely")
        expectSpan("we saw the and receive definitely separate ", "separate", lagReads: 1, "seperate -> separate, at the end of a long line, lagging")
        expectSpan("I don't know", "don't", "a word that GREW (dont -> don't), with letters after it")
        expectSpan("wait until ", "until", lagReads: 1, "a word that SHRANK (untill -> until)")
        // A field that never shows the word where it should be gets no line, not a line somewhere else.
        let stuck = GlyphField("we saw the ", lagReads: Int.max)
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: stuck), poster: NullPoster(), book: LuskoWriterCapabilityBook())
        writer.sleep = { _ in Thread.sleep(forTimeInterval: 0.002) }
        suite.expect(writer.wordBounds(pid: 7, bufferUTF16Count: 11, wordStart: 7, newWord: "the", budget: 0.02) == nil && stuck.caretReads > 1,
                     "\(name): a field that never holds the word at its place gets no line, after asking again (\(stuck.caretReads) reads)")
        // The round caps are pulled inside the word: the stroke itself is shorter by the thickness, the ink is not longer than the word.
        if let g = s.geometry(wordRect: CGRect(x: 100, y: 40, width: 21, height: 16)) {
            let ends = g.strokeEnds(roundCaps: true), butt = g.strokeEnds(roundCaps: false)
            suite.expect(close(Double(ends.start), 101) && close(Double(ends.end), 120) && butt.start == 100 && butt.end == 121,
                         "\(name): a 2 pt round-capped stroke runs 101...120 so its caps end at 100 and 121; a butt-capped one runs the full width")
        } else { suite.expect(false, "\(name): no geometry") }
        if let dot = s.geometry(wordRect: CGRect(x: 100, y: 40, width: 1, height: 16)) {
            let ends = dot.strokeEnds(roundCaps: true)
            suite.expect(close(Double(ends.start), 100.5) && close(Double(ends.end), 100.5), "\(name): a word narrower than the line is a dot in its middle")
        } else { suite.expect(false, "\(name): no geometry for a narrow word") }
    }

    private static func strikeLineSweepDirection(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testStrikeLineSweepDirection"
        let s = LuskoWriterStrikeLine.self
        let rect = CGRect(x: 238, y: 40, width: 25, height: 16)
        // Every 60 fps frame of the sweep, as the overlay animates it (strokeEnd = the frame's progress).
        func spans(rightToLeft: Bool, easeOut: Bool) -> [ClosedRange<CGFloat>] {
            guard let g = s.geometry(wordRect: rect, rightToLeft: rightToLeft) else { return [] }
            let tuning = LuskoWriterStrikeLine.Tuning(easeOut: easeOut)
            return stride(from: 1.0 / 60, through: tuning.sweep + 1.0 / 60, by: 1.0 / 60).compactMap { t in
                s.frame(at: t, tuning: tuning).flatMap { g.inkSpan(progress: $0.progress, roundCaps: true) }
            }
        }
        for ease in [true, false] {
            let ltr = spans(rightToLeft: false, easeOut: ease)
            let anchored = ltr.allSatisfy { abs($0.lowerBound - rect.minX) < 0.001 }
            let growing = zip(ltr, ltr.dropFirst()).allSatisfy { $1.upperBound >= $0.upperBound } && (ltr.last.map { abs($0.upperBound - rect.maxX) < 0.001 } ?? false)
            let moving = Set(ltr.map(\.upperBound)).count >= 5
            suite.expect(ltr.count >= 11 && anchored && growing && moving,
                         "\(name): left to right (ease-out \(ease)): every frame starts at the first glyph and only the right end moves, rightward, to the last glyph (\(ltr.count) frames)")
        }
        let rtl = spans(rightToLeft: true, easeOut: true)
        suite.expect(!rtl.isEmpty && rtl.allSatisfy { abs($0.upperBound - rect.maxX) < 0.001 }
                        && zip(rtl, rtl.dropFirst()).allSatisfy { $1.lowerBound <= $0.lowerBound } && abs((rtl.last?.lowerBound ?? 0) - rect.minX) < 0.001,
                     "\(name): right-to-left text (Hebrew, Arabic) keeps its own direction: anchored at the right, growing leftward")
        // The panel the line is drawn in never plays a window animation: an NSPanel's default zoom-in moved the whole line in from the
        // lower right over ~120 ms, which read as a sweep from right to left.
        _ = NSApplication.shared
        MainActor.assumeIsolated {
            let panel = LuskoWriterStrikePanel.make()
            suite.expect(panel.animationBehavior == .none && panel.ignoresMouseEvents && !panel.hasShadow && panel.backgroundColor == .clear,
                         "\(name): the line's panel has no window animation, takes no clicks, has no shadow and is clear")
        }
        if let g = s.geometry(wordRect: rect) {
            let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
            let layer = LuskoWriterStrikePanel.lineLayer(geometry: g, dashed: false, color: red, opacity: 0.6)
            let box = layer.path?.boundingBoxOfPath ?? .null
            suite.expect(close(Double(box.minX), 239) && close(Double(box.maxX), 262) && layer.lineCap == .round && layer.lineWidth == 2
                            && layer.action(forKey: "position") == nil && layer.action(forKey: "path") == nil && layer.action(forKey: "opacity") == nil,
                         "\(name): the layer's stroke runs 239...262 (caps to 238...263) and has no implicit animation (\(box))")
            let dashed = LuskoWriterStrikePanel.lineLayer(geometry: g, dashed: true, color: red, opacity: 0.6)
            suite.expect(dashed.lineCap == .butt && dashed.lineDashPattern == [4, 3] && close(Double(dashed.path?.boundingBoxOfPath.minX ?? 0), 238),
                         "\(name): the tone line is dashed with butt caps, drawn to the word's edges")
        } else { suite.expect(false, "\(name): no geometry") }
    }

    private static func strikeLineConfiguration(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testStrikeLineConfiguration"
        let s = LuskoWriterStrikeLine.self
        // The prototype's controls: sweep, hold, fade, thickness, opacity light, opacity dark, ease-out, slow motion x8 (Preview).
        suite.expect(LuskoWriterStrikeLine.Tuning.standard.opacityLight == 0.60 && LuskoWriterStrikeLine.Tuning.standard.opacityDark == 0.65
                        && s.opacityRange == 0.30...1.0, "\(name): opacity defaults 0.60 light and 0.65 dark, adjustable 0.30 to 1.00 as in the prototype")
        let tuned = LuskoWriterStrikeLine.Tuning(opacityLight: 0.8, opacityDark: 0.4)
        suite.expect(close(s.opacity(kind: .fix, appearance: .light, increaseContrast: false, tuning: tuned), 0.8)
                        && close(s.opacity(kind: .tone, appearance: .dark, increaseContrast: false, tuning: tuned), 0.4)
                        && close(s.opacity(kind: .undo, appearance: .dark, increaseContrast: false, tuning: tuned), 0.55)
                        && close(s.opacity(kind: .fix, appearance: .dark, increaseContrast: true, tuning: tuned), 0.90),
                     "\(name): the tuned opacities reach the line; undo stays 0.55; Increase Contrast never goes below 0.90")
        let wild = LuskoWriterStrikeLine.Tuning(opacityLight: 5, opacityDark: 0.1).clamped()
        suite.expect(wild.opacityLight == 1.0 && wild.opacityDark == 0.30 && LuskoWriterStrikeLine.Tuning(opacityLight: .nan).clamped().opacityLight == 0.60,
                     "\(name): opacities are clamped; NaN is the default")
        let suiteName = "vorss.tests.lusko-writer.strike-config.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suiteName) {
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(0.75, forKey: "mixer.writer.line.opacityLight"); defaults.set(0.5, forKey: "mixer.writer.line.opacityDark")
            let loaded = LuskoWriterSettings.load(from: defaults).lineTuning
            suite.expect(loaded.opacityLight == 0.75 && loaded.opacityDark == 0.5, "\(name): the stored opacities are read")
        } else { suite.expect(false, "\(name): no defaults suite") }
        let registered = LuskoWriterDefaults.registered()
        suite.expect(registered["mixer.writer.line.opacityLight"] as? Double == 0.60 && registered["mixer.writer.line.opacityDark"] as? Double == 0.65
                        && LuskoWriterDefaults.allKeys.contains("mixer.writer.line.opacityLight") && LuskoWriterDefaults.allKeys.contains("mixer.writer.line.opacityDark"),
                     "\(name): the opacity keys are registered with solar.io's defaults")
        let slow = s.previewTuning(.standard, slowMotion: true)
        suite.expect(close(slow.sweep, 4.8) && close(slow.hold, 8) && close(slow.fade, 6.4) && s.previewTuning(.standard, slowMotion: false) == .standard,
                     "\(name): Preview's slow motion is eight times every time; off, the line is the live one")
        // Timing: the line is drawn for the configured total and no less, at every tuning.
        for t in [LuskoWriterStrikeLine.Tuning.standard, LuskoWriterStrikeLine.Tuning(sweep: 0.3, hold: 0.0, fade: 0.4)] {
            let lastFrame = t.total - 1.0 / 60
            suite.expect((s.frame(at: lastFrame, tuning: t)?.alpha ?? 0) > 0 && s.frame(at: t.total, tuning: t) == nil,
                         "\(name): a line tuned to \(Int((t.total * 1000).rounded())) ms is still drawn on the last 60 fps frame before it and gone at it")
        }
    }

    // MARK: commas (spec 4, A8)

    private static func commaContext(_ on: Bool = true) -> LuskoWriterGuardContext {
        var c = LuskoWriterGuardContext()
        c.commasEnabled = on
        return c
    }

    private static func commaResult(_ original: String, _ candidate: String, on: Bool = true) -> LuskoWriterGuards.Review {
        LuskoWriterGuards.review(original: original, candidate: candidate, context: commaContext(on))
    }

    private static func commaKind(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testCommaKind"
        let edits = LuskoWriterAlignment.edits(from: "However we will meet", to: "However, we will meet") ?? []
        suite.expect(edits.count == 1 && edits[0].kind == .comma && edits[0].old.isEmpty && edits[0].new == "," && edits[0].range == 7..<7,
                     "\(name): one comma inserted after `However` is a comma edit at 7 (\(edits))")
        suite.expect(LuskoWriterEdit.Kind.comma.editsMidLine && !LuskoWriterEdit.Kind.comma.changesWords && !LuskoWriterEdit.Kind.endMark.editsMidLine
                        && !LuskoWriterEdit.Kind.capital.editsMidLine && LuskoWriterEdit.Kind.spelling.editsMidLine, "\(name): a comma needs a verified buffer, like a word fix")

        // Accepted: the clear cases.
        for (before, after) in [("However we will meet", "However, we will meet"), ("Hi John thanks for that", "Hi John, thanks for that"),
                                ("We met October 5 2026 in Chicago", "We met October 5, 2026 in Chicago")] {
            suite.expect(commaResult(before, after).result == after, "\(name): `\(after)` is accepted")
        }
        // Refused: off, ending, doubles, other punctuation.
        let off = commaResult("However we will meet", "However, we will meet", on: false)
        suite.expect(off.result == "However we will meet" && off.rejected.first?.guardID == .g1, "\(name): with commas off the guard refuses (G1)")
        suite.expect(commaResult("We left early", "We left early,").result == "We left early", "\(name): never at the end: that is how the sentence ends")
        suite.expect(commaResult("However, we will meet", "However,, we will meet").result == "However, we will meet", "\(name): never a second comma")
        suite.expect(commaResult("Note this down", "Note: this down").result == "Note this down" && commaResult("Note this down", "Note; this down").result == "Note this down",
                     "\(name): never a colon or a semicolon")
        suite.expect(commaResult("We left\nearly today", "We left,\nearly today").result == "We left\nearly today", "\(name): never before a line break")
        suite.expect(commaResult("We left \u{1F600} early", "We left, \u{1F600} early").result == "We left \u{1F600} early", "\(name): never before something that is not a word, a number or an opening quote")
        suite.expect(commaResult("mail bob@example.com now", "mail bob@example.com, now").result == "mail bob@example.com now", "\(name): never at the end of a protected span (an email)")
        suite.expect(commaResult("run `npm test` now", "run `npm test`, now").result == "run `npm test` now", "\(name): never after a code span")

        // G12: a sentence's comma budget is a quarter of its words, at least two.
        let eight = "alpha beta gamma delta epsilon zeta eta theta"
        suite.expect(LuskoWriterGuards.commaLimit(eight) == 2 && LuskoWriterGuards.commaLimit("a b") == 2 && LuskoWriterGuards.commaLimit(String(repeating: "word ", count: 20)) == 5,
                     "\(name): the comma limit is max(2, a quarter of the words)")
        let two = commaResult(eight, "alpha, beta, gamma delta epsilon zeta eta theta")
        suite.expect(two.result == "alpha, beta, gamma delta epsilon zeta eta theta", "\(name): two commas in eight words are within the budget")
        let three = commaResult(eight, "alpha, beta, gamma, delta epsilon zeta eta theta")
        suite.expect(three.result == eight && three.rejected.allSatisfy { $0.guardID == .g12 } && three.rejected.count == 3, "\(name): three are over the budget: all refused by G12")
        // Commas do not eat the word-edit budget (G2), and a refused comma does not condemn the other fixes.
        let mixed = commaResult("However we recieve teh news today", "However, we receive the news today")
        suite.expect(mixed.result == "However, we receive the news today" && mixed.accepted.count == 3, "\(name): two spelling fixes and a comma in six words are all accepted (\(mixed.result))")
        let partial = commaResult("However we recieve teh news today", "However,, we receive the news today")
        suite.expect(partial.result == "However we receive the news today" || partial.result == "However, we receive the news today" || partial.result == "However we recieve teh news today",
                     "\(name): a hostile comma beside fixes never produces anything but one of the safe results (\(partial.result))")

        // The corpus: guard side. Ten reference lines accepted exactly, four hostile punctuated lines refused.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/writer-corpus.jsonl")
        let lines = (try? Data(contentsOf: url)).map { LuskoWriterCorpus.parse($0).lines } ?? []
        let report = LuskoWriterCorpus.evaluate(lines)
        suite.expect(report.commaTotal == 10 && report.commaExact == 10 && report.commaMisses.isEmpty, "\(name): corpus `comma`: \(report.commaExact)/\(report.commaTotal) exact (\(report.commaMisses))")
        suite.expect(report.commaCleanTotal == 4 && report.commaCleanChanged == 0, "\(name): corpus `comma-clean`: \(report.commaCleanChanged)/\(report.commaCleanTotal) changed")

        // `--writer-eval`: through the shipped pipeline with a scripted model that proposes the reference comma text.
        let reference = ScriptedEngine()
        for line in lines where line.category == "comma" { if let expected = line.expectText { reference.rewrite[line.text] = expected } }
        let good = LuskoWriterEval.evaluate(lines, options: LuskoWriterEval.Options(), spell: FakeSpell(), engine: reference)
        suite.expect(good.commaTotal == 10 && good.commaExact == 10 && good.commaCleanChanged == 0 && good.modelUsed && !good.violations.contains { $0.contains("comma") },
                     "\(name): eval with a model that proposes the reference: \(good.commaExact)/\(good.commaTotal), clean changed \(good.commaCleanChanged), \(good.violations)")
        let silent = ScriptedEngine()   // copies every text back: no commas
        let bad = LuskoWriterEval.evaluate(lines, options: LuskoWriterEval.Options(), spell: FakeSpell(), engine: silent)
        suite.expect(bad.commaExact == 0 && bad.violations.contains { $0.contains("A8") }, "\(name): a model that adds no commas is below 9/10: a violation")
        var overeager = LuskoWriterEval.Options()
        overeager.limit = nil
        let eager = ScriptedEngine()
        eager.rewrite = ["However, we will meet the deadline": "However, we, will meet the deadline",
                         "We met on Monday, October 5, 2026, in Chicago": "We met, on Monday, October 5, 2026, in Chicago",
                         "The meeting is at 3 pm tomorrow": "The meeting, is at 3 pm tomorrow",
                         "If you need anything, let me know": "If you, need anything, let me know"]
        let over = LuskoWriterEval.evaluate(lines, options: overeager, spell: FakeSpell(), engine: eager)
        suite.expect(over.commaCleanChanged > 0 && over.violations.contains { $0.contains("already-punctuated") }, "\(name): a model that adds commas to punctuated lines is a violation (\(over.commaCleanChanged))")
        let none = LuskoWriterEval.evaluate(lines, options: LuskoWriterEval.Options(), spell: FakeSpell(), engine: nil)
        suite.expect(none.commaCleanChanged == 0 && !none.modelUsed && !none.violations.contains { $0.contains("A8") } && LuskoWriterEval.render(none).contains("UNTESTED"),
                     "\(name): with no model the comma kind is reported UNTESTED, and rules never add a comma to a punctuated line")

        // T2 in Automatic applies a cached comma only where commas are on; Sentence-end never does.
        let body = "However we will meet the deadline"
        var settings = LuskoWriterSettings()
        settings.commas = true
        var speculative = LuskoWriterFlowEnvironment(spell: FakeSpell(), engine: reference, engineReady: true)
        let result = LuskoWriterPipeline.run(body, options: LuskoWriterFlowOptions.speculative(settings: settings, env: speculative), spell: FakeSpell(), engine: reference)
        suite.expect(result.text == "However, we will meet the deadline", "\(name): the cached body pass proposes the comma (\(result.text))")
        var cache = LuskoWriterFixCache()
        cache.store(result, for: body + ".", dialect: .enUS)
        speculative.cache = cache
        let shadow = body + ". "
        let withCommas = LuskoWriterTerminatorPlanner.plan(shadowText: shadow, settings: settings, env: speculative, automatic: true)
        suite.expect(withCommas?.fixed == "However, we will meet the deadline. ", "\(name): T2 in Automatic with commas on writes the comma (\(String(describing: withCommas?.fixed)))")
        var offSettings = settings
        offSettings.commas = false
        suite.expect(LuskoWriterTerminatorPlanner.plan(shadowText: shadow, settings: offSettings, env: speculative, automatic: true) == nil, "\(name): with commas off T2 writes nothing")
        suite.expect(LuskoWriterTerminatorPlanner.plan(shadowText: shadow, settings: settings, env: speculative, automatic: false) == nil, "\(name): Sentence-end mode never writes a comma")
        suite.expect(LuskoWriterReturnPolicy.decide(text: "However, we will meet", facts: .init(), edits: [LuskoWriterEdit(range: 7..<7, old: "", new: ",", kind: .comma)], ask: .whenWordsChange) == .applyAndHold,
                     "\(name): a comma makes a Return wait for a second press when words changing asks first")
        suite.expect(LuskoWriterPrompt.substituteRequest(body: "However we will", commas: true)?.system.contains("missing commas") == true
                        && LuskoWriterPrompt.substituteRequest(body: "However we will")?.system.contains("commas") == false, "\(name): the comma prompt is used only when commas are on")
    }

    // MARK: the model choice (spec 4)

    private static func modelChoice(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testModelChoice"
        let all = LuskoWriterModelManifest.all
        suite.expect(all.map(\.id) == ["qwen3-4b-instruct-2507-q4_k_m", "qwen3.5-4b-q4_k_m", "ornith-1.5-9b-q4_k_m"]
                        && LuskoWriterModelManifest.defaultID == "qwen3-4b-instruct-2507-q4_k_m",
                     "\(name): three models, Qwen3 4B first and the default")
        suite.expect(all.map(\.acceptsImages) == [false, true, true] && !LuskoWriterModelManifest.qwen3_4bInstruct.acceptsImages,
                     "\(name): Qwen3 4B stays text-only; Qwen3.5 and Ornith have a vision projector")
        suite.expect(LuskoWriterModelManifest.with(id: "ornith-1.5-9b-q4_k_m").tier == "Best" && LuskoWriterModelManifest.with(id: "qwen3-4b-instruct-2507-q4_k_m").tier == "Fast",
                     "\(name): Qwen3 is Fast, Ornith is Best")
        suite.expect(LuskoWriterModelManifest.with(id: "gone").id == LuskoWriterModelManifest.defaultID && LuskoWriterModelManifest.with(id: nil).id == LuskoWriterModelManifest.defaultID,
                     "\(name): an id this build does not know is the default")
        suite.expect(all.map(\.shortName) == ["Qwen3 4B", "Qwen3.5 4B", "Ornith 1.5 9B"], "\(name): the cards' names (\(all.map(\.shortName)))")

        // Ornith's pinned facts, repeated in Vendor/llama/MODEL-ORNITH, must agree with the manifest.
        let ornith = LuskoWriterModelManifest.ornith15_9b
        let pin = (try? String(contentsOfFile: "Vendor/llama/MODEL-ORNITH", encoding: .utf8)) ?? ""
        var values = [String: String]()
        for line in pin.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        suite.expect(values["MODEL_ID"] == ornith.id && values["MODEL_URL"] == ornith.url.absoluteString && values["MODEL_SIZE"] == "5780090816"
                        && values["MODEL_SHA256"] == ornith.sha256 && values["MODEL_LICENSE"] == ornith.license && values["MODEL_CONTEXT"] == "4096",
                     "\(name): Vendor/llama/MODEL-ORNITH matches the manifest")
        // The same for the projector: a pinned file, its size and hash, in the same pin file.
        let ornithProjector = ornith.projector
        suite.expect(ornithProjector != nil && values["MODEL_PROJECTOR_FILE"] == ornithProjector?.fileName
                        && values["MODEL_PROJECTOR_URL"] == ornithProjector?.url.absoluteString && values["MODEL_PROJECTOR_SIZE"] == "921704672"
                        && values["MODEL_PROJECTOR_SHA256"] == ornithProjector?.sha256,
                     "\(name): Vendor/llama/MODEL-ORNITH's projector matches the manifest")

        // Qwen3.5's pinned facts, repeated in Vendor/llama/MODEL-QWEN35, must agree with the manifest.
        let qwen35 = LuskoWriterModelManifest.qwen35_4b
        let qwenPin = (try? String(contentsOfFile: "Vendor/llama/MODEL-QWEN35", encoding: .utf8)) ?? ""
        var qwenValues = [String: String]()
        for line in qwenPin.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { qwenValues[String(parts[0])] = String(parts[1]) }
        }
        suite.expect(qwenValues["MODEL_ID"] == qwen35.id && qwenValues["MODEL_URL"] == qwen35.url.absoluteString
                        && qwenValues["MODEL_SIZE"] == "2740937888" && qwenValues["MODEL_SHA256"] == qwen35.sha256
                        && qwenValues["MODEL_LICENSE"] == qwen35.license && qwenValues["MODEL_CONTEXT"] == "4096"
                        && qwenValues["MODEL_PROJECTOR_FILE"] == qwen35.projector?.fileName
                        && qwenValues["MODEL_PROJECTOR_URL"] == qwen35.projector?.url.absoluteString
                        && qwenValues["MODEL_PROJECTOR_SIZE"] == "672423616" && qwenValues["MODEL_PROJECTOR_SHA256"] == qwen35.projector?.sha256,
                     "\(name): Vendor/llama/MODEL-QWEN35 matches the manifest, projector included")
        suite.expect(qwen35.url.absoluteString.contains("/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/") && qwen35.license == "Apache-2.0"
                        && !qwen35.url.absoluteString.contains("/main/"),
                     "\(name): Qwen3.5 is pinned to a repository revision, Apache-2.0")
        suite.expect(ornith.sizeBytes == 5_780_090_816 && ornith.license == "MIT" && ornith.url.host == "huggingface.co"
                        && ornith.url.absoluteString.contains("/resolve/abdd624b12ebf020b767fff532ff44fe552b28c3/") && !ornith.url.absoluteString.contains("/main/"),
                     "\(name): Ornith is pinned to a repository revision, MIT, 5.78 GB")
        suite.expect(all[0].fileName != all[1].fileName, "\(name): each model has its own file")

        // The context given to the helper: 4-8k.
        func context(_ tokens: Int) -> String? {
            let args = LuskoWriterEngineArguments.arguments(modelPath: "/m.gguf", socketPath: "/s", apiKey: "k", contextTokens: tokens)
            return args.firstIndex(of: "-c").map { args[$0 + 1] }
        }
        suite.expect(context(4096) == "4096" && context(8192) == "8192" && context(100) == "4096" && context(262_144) == "8192",
                     "\(name): the context is clamped to 4096-8192 (Ornith's own default of 262144 would hold 13-15 GB)")
        suite.expect(all.allSatisfy { $0.contextTokens >= 4096 && $0.contextTokens <= 8192 }, "\(name): both models ask for 4-8k")
        let args = LuskoWriterEngineArguments.arguments(modelPath: "/m.gguf", socketPath: "/s", apiKey: "k", contextTokens: 4096)
        suite.expect(args.contains("--offline") && args.contains("--no-webui") && args.contains("--log-disable") && args.first == "-m" && args.contains("/m.gguf"),
                     "\(name): the helper still starts offline, without a web UI and without logs")
        // A projector is passed with --mmproj; a text-only model launches with no projector argument at all.
        let withProjector = LuskoWriterEngineArguments.arguments(modelPath: "/m.gguf", socketPath: "/s", apiKey: "k", contextTokens: 4096,
                                                                 projectorPath: "/p.gguf")
        suite.expect(withProjector.suffix(2) == ["--mmproj", "/p.gguf"] && !args.contains("--mmproj"),
                     "\(name): --mmproj is given only when a projector is")
        let projectorPaths = LuskoWriterModelPaths(container: URL(fileURLWithPath: "/tmp/lusko-test-container"))
        suite.expect(projectorPaths.projectorFile(.qwen3_4bInstruct) == nil
                        && projectorPaths.projectorFile(.qwen35_4b)?.lastPathComponent == "qwen3.5-4b-q4_k_m-mmproj.gguf",
                     "\(name): a projector path exists only for a model that has one")
        suite.expect(LuskoWriterModelManifest.qwen35_4b.totalBytes == 2_740_937_888 + 672_423_616
                        && LuskoWriterModelManifest.qwen3_4bInstruct.totalBytes == LuskoWriterModelManifest.qwen3_4bInstruct.sizeBytes,
                     "\(name): the size shown is the weights plus the projector")

        // Two files, checked on disk with a tiny manifest: weights alone is partial (so an existing install only needs the projector),
        // both is ready, and a wrong-size projector is reported as such.
        let tiny = LuskoWriterModelManifest(id: "tiny", displayName: "tiny", url: URL(string: "https://huggingface.co/x/y/resolve/r/w.gguf")!,
                                            sizeBytes: 4, sha256: "", license: "MIT",
                                            projector: LuskoWriterModelFile(fileName: "tiny-mmproj.gguf",
                                                                            url: URL(string: "https://huggingface.co/x/y/resolve/r/p.gguf")!,
                                                                            sizeBytes: 3, sha256: ""))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-writer-two-file-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tinyPaths = LuskoWriterModelPaths(container: root)
        try? LuskoWriterModelStore.prepareDirectories(paths: tinyPaths)
        func put(_ url: URL, bytes: Int) { try? Data(repeating: 1, count: bytes).write(to: url) }
        suite.expect(LuskoWriterModelStore.state(for: tiny, paths: tinyPaths) == .absent, "\(name): nothing on disk is absent")
        put(tinyPaths.modelFile(tiny), bytes: 4)
        suite.expect(LuskoWriterModelStore.state(for: tiny, paths: tinyPaths) == .partial(bytes: 4)
                        && LuskoWriterModelStore.state(of: tiny.weights, paths: tinyPaths) == .ready,
                     "\(name): weights alone is partial, so only the projector is still to fetch")
        put(tinyPaths.modelFile(tiny.projector!), bytes: 3)
        suite.expect(LuskoWriterModelStore.state(for: tiny, paths: tinyPaths) == .ready, "\(name): weights and projector together are ready")
        put(tinyPaths.modelFile(tiny.projector!), bytes: 2)
        suite.expect(LuskoWriterModelStore.state(for: tiny, paths: tinyPaths) == .wrongSize(bytes: 2), "\(name): a wrong-size projector is reported")
        suite.expect(LuskoWriterModelStore.remove(tiny, paths: tinyPaths)
                        && LuskoWriterModelStore.state(for: tiny, paths: tinyPaths) == .absent,
                     "\(name): remove deletes both files")

        // The settings.
        let suiteName = "vorss.tests.lusko-writer.delta.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { suite.expect(false, "\(name): no defaults suite"); return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        suite.expect(LuskoWriterSettings.load(from: defaults).modelID == "qwen3-4b-instruct-2507-q4_k_m" && LuskoWriterSettings.load(from: defaults).line
                        && !LuskoWriterSettings.load(from: defaults).commas, "\(name): defaults: Qwen3, the line on, commas off")
        defaults.set("ornith-1.5-9b-q4_k_m", forKey: "mixer.writer.modelID")
        defaults.set(false, forKey: "mixer.writer.line")
        defaults.set(true, forKey: "mixer.writer.commas")
        let loaded = LuskoWriterSettings.load(from: defaults)
        suite.expect(loaded.modelID == "ornith-1.5-9b-q4_k_m" && !loaded.line && loaded.commas, "\(name): stored choices are read")
        defaults.set("nonsense", forKey: "mixer.writer.modelID")
        suite.expect(LuskoWriterSettings.load(from: defaults).modelID == LuskoWriterModelManifest.defaultID, "\(name): a stored id that is not a model falls back to the default")
    }

    // MARK: persisted undo suppression (A6)

    private static func undoSuppression(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testUndoSuppression"
        suite.expect(LuskoWriterUndoBook.revertsToSuppress == 3, "\(name): three reverts suppress a fix")
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = LuskoWriterDictionaryStore.fileURL(container: dir)
        let store = LuskoWriterDictionaryStore(url: url)
        suite.expect(store.suppress("Teh") && !store.suppress("teh") && !store.suppress("two words"), "\(name): a word is suppressed once, invalid ones are refused")
        suite.expect(store.snapshot.revertedWords(session: ["ham"]) == ["teh", "ham"], "\(name): the guards' list is the session's plus the persisted one")

        // "After restart": a new store reads the file.
        let restarted = LuskoWriterDictionaryStore(url: url)
        suite.expect(restarted.snapshot.suppressed == ["teh"] && restarted.snapshot.revertedWords(session: []) == ["teh"], "\(name): the suppression survives a restart")

        // And Automatic then leaves that word alone while still fixing others.
        var options = LuskoWriterPipelineOptions()
        options.bodyPass = false
        options.revertedWords = restarted.snapshot.revertedWords(session: [])
        let spell = FakeSpell(flagged: ["teh", "seperate"], table: ["teh": ["the"], "seperate": ["separate"]])
        suite.expect(LuskoWriterAutomatic.plan(line: "we saw teh ", spell: spell, options: options) == .nothing, "\(name): after the restart `teh` is not fixed")
        if case .apply(let fix) = LuskoWriterAutomatic.plan(line: "we saw seperate ", spell: spell, options: options) {
            suite.expect(fix.fixedLine == "we saw separate ", "\(name): other words still are (\(fix.fixedLine))")
        } else { suite.expect(false, "\(name): `seperate` should still be fixed") }
        let result = LuskoWriterPipeline.run("We saw teh plan", options: options, spell: spell, engine: nil)
        suite.expect(result.text == "We saw teh plan", "\(name): the pipeline (Manual, Return, T2) honours it too (\(result.text))")
        suite.expect(restarted.unsuppress("TEH") && LuskoWriterDictionaryStore(url: url).snapshot.suppressed.isEmpty, "\(name): it can be taken back, and that persists")

        // A damaged file cannot smuggle in a bad word.
        let hostile = Data("{\"words\":[],\"forced\":{},\"suppressed\":[\"ok\",\"two words\",\"\"]}".utf8)
        suite.expect(LuskoWriterDictionary.decode(hostile).suppressed == ["ok"], "\(name): the loader validates suppressed words")
        // The offer after the third revert: only the word that just joined the list is offered and suppressed.
        suite.expect(LuskoWriterDictionaryOffer.word(changedWords: ["Teh"], ignoredBefore: [], ignoredAfter: ["teh"], dictionary: LuskoWriterDictionary()) == "Teh",
                     "\(name): the word that just reached three reverts is offered")
    }

    // MARK: consecutive failures, once per session (spec 1)

    private final class Clock { var now: TimeInterval = 1000 }

    private static func autoSwitchConsecutive(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testAutoSwitchConsecutive"
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        let app = "com.example.Flaky"
        book.recordFailure(app, .axTimeout); book.recordFailure(app, .axTimeout)
        book.recordSuccess(app)
        book.recordFailure(app, .axTimeout)
        suite.expect(!book.isDowngraded(app), "\(name): two failures, a success, one failure: not consecutive, not switched")
        book.recordFailure(app, .axTimeout)
        suite.expect(!book.isDowngraded(app), "\(name): two in a row after a success is still not three")
        let switched = book.recordFailure(app, .axTimeout)
        suite.expect(switched && book.isDowngraded(app), "\(name): the third consecutive failure switches the app to Manual")

        book.reset(app)
        suite.expect(!book.isDowngraded(app) && book.wasResetThisSession(app), "\(name): Reset lifts it and remembers that it was reset")
        for _ in 0..<5 { book.recordFailure(app, .axReadbackMismatch) }
        suite.expect(!book.isDowngraded(app), "\(name): it is not switched again in this session, however many failures follow")
        let other = "com.example.Other"
        for _ in 0..<3 { book.recordFailure(other, .axTimeout) }
        suite.expect(book.isDowngraded(other) && !book.wasResetThisSession(other), "\(name): another app still switches")

        // The ten-minute window still applies: failures older than that are not part of the run.
        let slow = "com.example.Slow"
        book.recordFailure(slow, .axTimeout); book.recordFailure(slow, .axTimeout)
        clock.now += 601
        book.recordFailure(slow, .axTimeout)
        suite.expect(!book.isDowngraded(slow), "\(name): two failures more than ten minutes old do not count")
    }

    // MARK: Manual's safety net (spec 1)

    private static func manualSafety(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testManualSafety"
        let s = LuskoWriterManualSafety.self
        suite.expect(close(s.maxShrink, 0.15), "\(name): the text may not shrink by more than 15%")
        let original = "We think the plan works and we will ship it on Friday afternoon"
        suite.expect(!s.isUnsafe(original: original, fixed: original), "\(name): unchanged text is safe")
        suite.expect(!s.isUnsafe(original: original, fixed: original.replacingOccurrences(of: "think", with: "thought")), "\(name): a same-word-count edit is safe")
        let shrunk = String(original.prefix(40))
        suite.expect(s.isUnsafe(original: original, fixed: shrunk), "\(name): losing a third of the text is unsafe")
        let clipped = "We th th pl wo an we wi sh it on Fr af"
        suite.expect(LuskoWriterText.words(in: clipped).count == LuskoWriterText.words(in: original).count && s.isUnsafe(original: original, fixed: clipped),
                     "\(name): the same words cut short is unsafe by length alone")
        suite.expect(s.isUnsafe(original: original, fixed: original.replacingOccurrences(of: "and we will ", with: "and ")), "\(name): dropped words are unsafe even when the text barely shrinks")
        suite.expect(!s.isUnsafe(original: "abcdefghijklmnopq", fixed: "abcde"), "\(name): the shrink test starts above 20 characters (the word count is what guards short text)")
        suite.expect(s.isUnsafe(original: "two words", fixed: "two"), "\(name): a dropped word in short text is unsafe")
        suite.expect(!s.isUnsafe(original: "its fine", fixed: "It's fine."), "\(name): a capital, an apostrophe and a mark are safe")

        // The fixer applies it: an unsafe result is thrown away whole and says so.
        struct Shrinker: LuskoWriterSpellChecking {
            func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] { [] }
            func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] { [] }
            func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { true }
        }
        let safe = LuskoWriterManualFixer.fix("we think its fine now", base: LuskoWriterPipelineOptions(), spell: Shrinker(), engine: nil,
                                              started: 0, now: { 0 }, isCancelled: { false })
        suite.expect(!safe.unsafe && safe.text == "We think its fine now" && safe.edits == 1, "\(name): an ordinary fix (a capital) is not flagged (\(safe.text))")
        let flagged = LuskoWriterManualFixer.finish(original: original, joined: original, edits: 0, lines: 1, rulesOnly: 1, unsafeUnits: 1)
        suite.expect(flagged.unsafe && flagged.text == original && flagged.edits == 0, "\(name): when every unsafe sentence was kept as typed and nothing else changed, it is flagged")
        let partial = LuskoWriterManualFixer.finish(original: original, joined: original + "!", edits: 1, lines: 1, rulesOnly: 1, unsafeUnits: 1)
        suite.expect(!partial.unsafe && partial.text == original + "!", "\(name): an unsafe sentence does not void the sentences that did change")
        // Guard audit G2: the model's own deletions of a doubled or split word are expected, not a loss.
        suite.expect(!s.isUnsafe(original: "We saw the the dog at the park today", fixed: "We saw the dog at the park today"), "\(name): a collapsed doubled word is safe")
        suite.expect(!s.isUnsafe(original: "The meeting is on week day mornings only", fixed: "The meeting is on weekday mornings only"), "\(name): a joined word is safe")
        suite.expect(s.isUnsafe(original: "The meeting is on week day mornings only", fixed: "The meeting is mornings only"), "\(name): real word loss next to them is still unsafe")
        let fine = LuskoWriterManualFixer.finish(original: original, joined: original + "!", edits: 1, lines: 1, rulesOnly: 1)
        suite.expect(!fine.unsafe && fine.text == original + "!" && fine.edits == 1, "\(name): a safe one passes through")
        suite.expect(LuskoWriterManualFailure.unsafeResult.message == "Strike's fix would have removed text, so it changed nothing.", "\(name): the sentence the person reads")
    }

    // MARK: flow options

    private static func flowOptions(_ suite: TestSuite) {
        let name = "LuskoWriterDeltaTests.testFlowOptions"
        var settings = LuskoWriterSettings()
        settings.commas = true
        var env = LuskoWriterFlowEnvironment(spell: FakeSpell(), engine: nil, engineReady: false)
        env.dictionary.add("Zorbnick")
        env.dictionary.setBuiltInEnabled(false)
        env.revertedWords = ["teh"]
        let builders: [(String, LuskoWriterPipelineOptions)] = [
            ("returnPath", LuskoWriterFlowOptions.returnPath(settings: settings, env: env)),
            ("automaticWord", LuskoWriterFlowOptions.automaticWord(settings: settings, env: env)),
            ("speculative", LuskoWriterFlowOptions.speculative(settings: settings, env: env)),
        ]
        for (label, o) in builders {
            suite.expect(o.commas && o.minModelWords == 1 && o.dictionary.contains("zorbnick") && !o.dictionary.builtInEnabled && o.revertedWords == ["teh"],
                         "\(name): \(label) carries commas, the four-word rule, the dictionary and the reverted words")
        }
        settings.commas = false
        suite.expect(!LuskoWriterFlowOptions.returnPath(settings: settings, env: env).commas && !LuskoWriterFlowOptions.automaticWord(settings: settings, env: env).commas,
                     "\(name): commas off in the settings is off in the options")
        suite.expect(LuskoWriterPipelineOptions().minModelWords == 0 && !LuskoWriterPipelineOptions().commas, "\(name): the pipeline's own defaults are unchanged")
    }
}
