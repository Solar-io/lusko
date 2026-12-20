// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5: Sentence-end mode, the pure parts (docs/lusko/WPW-WRITER.md §5.2, §5.5, §5.6): the Return hold machine
// and its replay ordering, the planner (what a Return turns into), T2/T3, the undo book, the pop-up signal, latency
// bookkeeping, and the hold runner driven end to end against a scripted field and a recording poster. Run with
// `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run). Expected values are HARDCODED.
// Tests/LuskoWriterFlowMutations.sh breaks each mechanism and names the test that must fail.
//
// The live half (the CGEvent tap swallowing a real Return, the HUD, TextEdit) needs an Accessibility grant and a person at the
// keyboard; it is exercised by Tools/lusko-writer-live-check.sh and the human checklist, and reported UNTESTED when not run.

import Foundation

enum LuskoWriterFlowTests {
    static let caseNames = [
        "testHoldReplayOrdering", "testHoldWatchdogNeverMidFix", "testAskFirstWait", "testReturnPlannerEnding",
        "testReturnPlannerWordEdits", "testReturnPlannerPasses", "testReturnPlannerUsesCache", "testTerminatorAndPause",
        "testFixCache", "testUndoBook", "testHoldStats", "testPopupSignal", "testShadowRestoreAndModifiers",
        "testWriterGateAndVerify", "testHoldRunnerEndToEnd", "testReturnLatencyRulesOnly",
        "testHoldWaitsForTapToSeeReplay", "testHoldFailOpenAndWrite", "testSwallowBookCounts", "testKeyPlanLagAndFirstCharacter",
        "testHoldAXPassAndProbe", "testHoldStatsCatchUp", "testKeyDownCount",
    ]
    static let expectedCases = 23

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterFlowTests"
        suite.run("\(t).testHoldReplayOrdering") { holdReplayOrdering(suite) }
        suite.run("\(t).testHoldWatchdogNeverMidFix") { holdWatchdogNeverMidFix(suite) }
        suite.run("\(t).testAskFirstWait") { askFirstWait(suite) }
        suite.run("\(t).testReturnPlannerEnding") { returnPlannerEnding(suite) }
        suite.run("\(t).testReturnPlannerWordEdits") { returnPlannerWordEdits(suite) }
        suite.run("\(t).testReturnPlannerPasses") { returnPlannerPasses(suite) }
        suite.run("\(t).testReturnPlannerUsesCache") { returnPlannerUsesCache(suite) }
        suite.run("\(t).testTerminatorAndPause") { terminatorAndPause(suite) }
        suite.run("\(t).testFixCache") { fixCache(suite) }
        suite.run("\(t).testUndoBook") { undoBook(suite) }
        suite.run("\(t).testHoldStats") { holdStats(suite) }
        suite.run("\(t).testPopupSignal") { popupSignal(suite) }
        suite.run("\(t).testShadowRestoreAndModifiers") { shadowRestoreAndModifiers(suite) }
        suite.run("\(t).testWriterGateAndVerify") { writerGateAndVerify(suite) }
        suite.run("\(t).testHoldRunnerEndToEnd") { holdRunnerEndToEnd(suite) }
        suite.run("\(t).testReturnLatencyRulesOnly") { returnLatencyRulesOnly(suite) }
        suite.run("\(t).testHoldWaitsForTapToSeeReplay") { holdWaitsForTapToSeeReplay(suite) }
        suite.run("\(t).testHoldFailOpenAndWrite") { holdFailOpenAndWrite(suite) }
        suite.run("\(t).testSwallowBookCounts") { swallowBookCounts(suite) }
        suite.run("\(t).testKeyPlanLagAndFirstCharacter") { keyPlanLagAndFirstCharacter(suite) }
        suite.run("\(t).testHoldAXPassAndProbe") { holdAXPassAndProbe(suite) }
        suite.run("\(t).testHoldStatsCatchUp") { holdStatsCatchUp(suite) }
        suite.run("\(t).testKeyDownCount") { keyDownCount(suite) }
        return caseNames.count
    }

    // MARK: helpers

    private static func label(_ step: LuskoWriterReplayStep<String>) -> String {
        switch step {
        case .returnKey: return "RET"
        case .key(let key): return key
        }
    }

    /// Flags a spelling set and counts how often the pipeline consulted it.
    private final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        var table: [String: [String]]
        private(set) var calls = 0
        init(flagged: Set<String> = [], table: [String: [String]] = [:]) { self.flagged = flagged; self.table = table }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            calls += 1
            return LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            calls += 1
            return table[LuskoWriterText.substring(text, range).lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { calls += 1; return !flagged.contains(word.lowercased()) }
    }

    private static func env(_ spell: LuskoWriterSpellChecking, cache: LuskoWriterFixCache? = nil) -> LuskoWriterFlowEnvironment {
        var e = LuskoWriterFlowEnvironment(spell: spell, engine: nil)
        e.cache = cache
        return e
    }

    private static let teh = ["teh": ["the"]]

    // MARK: the hold machine

    private static func holdReplayOrdering(_ suite: TestSuite) {
        let hold = LuskoWriterHoldController<String>()
        guard let id = hold.begin() else { suite.expect(false, "an idle machine starts a hold"); return }
        suite.expect(hold.begin() == nil, "a second Return does not start a second hold")
        suite.expect(hold.offer("a") && hold.offer("b"), "keys typed during the hold are queued, not delivered")

        var posted = [String](), fed = [String]()
        let won = hold.release(id, outcome: .sendReturn, feed: { fed.append($0) }, post: { step in
            posted.append(label(step))
            hold.notePostedSeen()
            // keys that arrive while the replay is in progress join the same queue, in the order they arrive
            if case .returnKey = step { _ = hold.offer("r1") }
            if case .key("b") = step { _ = hold.offer("c") }
        })
        suite.expect(won, "the first release wins")
        suite.expect(posted == ["RET", "a", "b", "r1", "c"], "the Return comes first, then the keys in typed order: \(posted)")
        suite.expect(fed == ["a", "b", "r1", "c"], "each key is fed to the shadow buffer before it is posted: \(fed)")
        suite.expect(hold.phase == .idle, "the machine is idle once the replay drained")
        suite.expect(!hold.offer("d"), "a key after the replay is not queued: the tap passes it through")
        suite.expect(!hold.release(id, outcome: .sendReturn, feed: { _ in }, post: { _ in posted.append("DOUBLE"); hold.notePostedSeen() }) && !posted.contains("DOUBLE"),
                     "a second release of the same hold posts nothing")

        // ids are never reused: a stale release cannot touch the next hold
        guard let next = hold.begin(), next != id else { suite.expect(false, "the next hold has a new id"); return }
        suite.expect(!hold.release(id, outcome: .sendReturn, feed: { _ in }, post: { _ in posted.append("STALE"); hold.notePostedSeen() }) && !posted.contains("STALE"),
                     "a stale id releases nothing")
        _ = hold.release(next, outcome: .sendReturn, feed: { _ in }, post: { _ in hold.notePostedSeen() })
    }

    private static func holdWatchdogNeverMidFix(_ suite: TestSuite) {
        let hold = LuskoWriterHoldController<String>()
        var posted = [String]()
        guard let id = hold.begin() else { suite.expect(false, "an idle machine starts a hold"); return }
        suite.expect(hold.beginWriting(id), "the worker may start writing while the hold is open")
        suite.expect(!hold.release(id, outcome: .sendReturn, watchdog: true, feed: { _ in }, post: { posted.append(label($0)); hold.notePostedSeen() }) && posted.isEmpty,
                     "the watchdog cannot deliver the Return once the fix is being typed")
        suite.expect(hold.phase == .writing, "the hold stays open for the worker")
        suite.expect(hold.release(id, outcome: .sendReturn, feed: { _ in }, post: { posted.append(label($0)); hold.notePostedSeen() }) && posted == ["RET"],
                     "the worker delivers the Return after the fix")

        // the other order: the watchdog wins, so the worker must not write
        guard let id2 = hold.begin() else { suite.expect(false, "the machine is free again after the Return was delivered"); return }
        posted = []
        suite.expect(hold.release(id2, outcome: .waitForSecondReturn, watchdog: true, feed: { _ in }, post: { posted.append(label($0)); hold.notePostedSeen() }) && posted == ["RET"],
                     "the watchdog always delivers the Return, whatever outcome it was asked for")
        suite.expect(!hold.beginWriting(id2), "after the watchdog the worker is refused permission to write")
        suite.expect(hold.phase == .idle, "and the machine is free again")
    }

    private static func askFirstWait(_ suite: TestSuite) {
        let hold = LuskoWriterHoldController<String>()
        guard let id = hold.begin() else { suite.expect(false, "an idle machine starts a hold"); return }
        _ = hold.offer("x")
        var posted = [String]()
        suite.expect(hold.release(id, outcome: .waitForSecondReturn, feed: { _ in }, post: { posted.append(label($0)); hold.notePostedSeen() }),
                     "ask-first releases the hold")
        suite.expect(posted == ["x"], "the Return is NOT replayed, the keys typed meanwhile are: \(posted)")
        suite.expect(hold.phase == .awaitingSecondReturn, "the machine waits for the user's second Return")
        suite.expect(hold.begin() == nil, "a Return while waiting is not held again")
        suite.expect(!hold.offer("y"), "keys while waiting pass through")
        suite.expect(hold.consumeAwaiting() && hold.phase == .idle, "the second Return consumes the wait")
        suite.expect(!hold.consumeAwaiting(), "and only once")

        guard let id2 = hold.begin() else { suite.expect(false, "a consumed wait leaves the machine idle"); return }
        _ = hold.release(id2, outcome: .waitForSecondReturn, feed: { _ in }, post: { _ in hold.notePostedSeen() })
        hold.endAwaiting()
        suite.expect(hold.phase == .idle && hold.begin() != nil, "any other input ends the wait, so the next Return is held again")
    }

    // MARK: the planner

    private static func returnPlannerEnding(_ suite: TestSuite) {
        let spell = FakeSpell()
        var axAsked = 0
        let plan = LuskoWriterReturnPlanner.plan(text: "what does this do.", facts: LuskoWriterReturnPolicy.Facts(), mode: .sentenceEnd,
                                                 settings: LuskoWriterSettings(), env: env(spell), axVerifiesBuffer: { axAsked += 1; return false })
        guard case .fix(let fix) = plan else { suite.expect(false, "the plan example is fixed, got \(plan)"); return }
        suite.expect(fix.fixed == "What does this do?", "what does this do. becomes What does this do?: \(fix.fixed)")
        suite.expect(!fix.hold && !fix.changesWords, "a capital and an end mark are sent at once (solar.io: ending-only fixes send at once)")
        suite.expect(axAsked == 0, "no word edit, so AX was never asked")
        suite.expect(fix.edits.map { $0.kind } == [.capital, .endMark], "the edits are the capital and the end mark: \(fix.edits.map { $0.kind })")

        for ask in LuskoWriterReturnPolicy.AskMode.allCases {
            var s = LuskoWriterSettings()
            s.ask = ask
            guard case .fix(let again) = LuskoWriterReturnPlanner.plan(text: "what does this do.", facts: LuskoWriterReturnPolicy.Facts(), mode: .automatic,
                                                                        settings: s, env: env(FakeSpell()), axVerifiesBuffer: { false }) else {
                suite.expect(false, "fixed under \(ask)"); continue
            }
            suite.expect(again.hold == (ask == .always), "ask=\(ask): only Always ask holds an ending-only fix (hold=\(again.hold))")
        }

        // terminals: the final mark and nothing else (the capital the sentence-end modes would add is NOT added)
        guard case .fix(let terminal) = LuskoWriterReturnPlanner.plan(text: "what is the status.", facts: LuskoWriterReturnPolicy.Facts(), mode: .endingOnly,
                                                                       settings: LuskoWriterSettings(), env: env(FakeSpell()), axVerifiesBuffer: { false }) else {
            suite.expect(false, "a terminal question gets its mark fixed"); return
        }
        suite.expect(terminal.fixed == "what is the status?" && terminal.edits.map { $0.kind } == [.endMark], "terminals only ever get end-mark edits: \(terminal.fixed)")
    }

    private static func returnPlannerWordEdits(_ suite: TestSuite) {
        let text = "what does teh thing do."
        func plan(verified: Bool, ask: LuskoWriterReturnPolicy.AskMode, mode: LuskoWriterMode = .sentenceEnd,
                  asked: inout Int) -> LuskoWriterFlowPlan {
            var s = LuskoWriterSettings()
            s.ask = ask
            var count = 0
            let result = LuskoWriterReturnPlanner.plan(text: text, facts: LuskoWriterReturnPolicy.Facts(), mode: mode, settings: s,
                                                       env: env(FakeSpell(flagged: ["teh"], table: teh)), axVerifiesBuffer: { count += 1; return verified })
            asked = count
            return result
        }
        var asked = 0

        // AX cannot verify: the misspelling stays, the capital and the end mark are still fixed (§5.6)
        guard case .fix(let blind) = plan(verified: false, ask: .whenWordsChange, asked: &asked) else { suite.expect(false, "unverified plan"); return }
        suite.expect(blind.fixed == "What does teh thing do?" && blind.droppedWordEdits && !blind.hold && !blind.changesWords,
                     "unverified: only the capital and the mark change, and the Return is sent: \(blind.fixed)")
        suite.expect(asked == 1, "AX was asked exactly once")

        // AX verifies: the word is fixed and the Return is held
        guard case .fix(let held) = plan(verified: true, ask: .whenWordsChange, asked: &asked) else { suite.expect(false, "verified plan"); return }
        suite.expect(held.fixed == "What does the thing do?" && held.hold && held.changesWords && !held.droppedWordEdits,
                     "verified: the word is fixed and the Return is held for a second press: \(held.fixed)")

        guard case .fix(let never) = plan(verified: true, ask: .never, asked: &asked) else { suite.expect(false, "never plan"); return }
        suite.expect(!never.hold && never.fixed == "What does the thing do?", "Never ask sends the word fix at once")
        guard case .fix(let always) = plan(verified: true, ask: .always, asked: &asked) else { suite.expect(false, "always plan"); return }
        suite.expect(always.hold, "Always ask holds")

        // terminals never touch words, and never even ask AX
        _ = plan(verified: true, ask: .whenWordsChange, mode: .endingOnly, asked: &asked)
        suite.expect(asked == 0, "ending-only never asks AX: the word edit is not even considered")
    }

    private static func returnPlannerPasses(_ suite: TestSuite) {
        func plan(_ text: String, _ facts: LuskoWriterReturnPolicy.Facts = LuskoWriterReturnPolicy.Facts(), spell: FakeSpell = FakeSpell()) -> LuskoWriterFlowPlan {
            LuskoWriterReturnPlanner.plan(text: text, facts: facts, mode: .sentenceEnd, settings: LuskoWriterSettings(), env: env(spell), axVerifiesBuffer: { true })
        }
        var ime = LuskoWriterReturnPolicy.Facts(); ime.imeComposing = true
        var menu = LuskoWriterReturnPolicy.Facts(); menu.completionMenuVisible = true
        var stale = LuskoWriterReturnPolicy.Facts(); stale.shadowValid = false
        let spy = FakeSpell(flagged: ["teh"], table: teh)
        suite.expect(plan("what does teh do.", ime, spell: spy) == .pass(.imeComposing), "an input method composing owns the Return")
        suite.expect(plan("what does teh do.", menu, spell: spy) == .pass(.completionMenu), "an open completion menu owns the Return")
        suite.expect(spy.calls == 0, "and neither ever looked at the text")
        suite.expect(plan("what does this do.", stale) == .pass(.shadowInvalid), "an untrusted buffer is not fixed")
        suite.expect(plan("hey @ali") == .pass(.triggerToken), "a trailing @mention may be an autocomplete")
        suite.expect(plan("hello") == .pass(.singleWord), "a single word is left alone")
        suite.expect(plan("12345 678") == .pass(.noLetters), "no letters, nothing to fix")
        suite.expect(plan("What does this do?") == .pass(.noChange), "an already-correct line is passed on, untouched")
    }

    private static func returnPlannerUsesCache(_ suite: TestSuite) {
        let text = "i think your right."
        // A result the rules alone would never produce: a body-pass confusable fix prepared by T3.
        let prepared = LuskoWriterPipelineResult(
            text: "i think you're right.",
            edits: [LuskoWriterEdit(range: 8..<12, old: "your", new: "you're", kind: .confusable)],
            rejected: [], refusedBy: nil, jobs: [], labelAnswer: nil, rulesOnly: false)
        var cache = LuskoWriterFixCache()
        cache.store(prepared, for: text, dialect: .enUS)
        let spy = FakeSpell()
        guard case .fix(let fix) = LuskoWriterReturnPlanner.plan(text: text, facts: LuskoWriterReturnPolicy.Facts(), mode: .sentenceEnd,
                                                                 settings: LuskoWriterSettings(), env: env(spy, cache: cache), axVerifiesBuffer: { true }) else {
            suite.expect(false, "the cached fix is applied"); return
        }
        suite.expect(fix.fixed == "i think you're right." && fix.hold && fix.changesWords, "the T3 result is applied instantly: \(fix.fixed)")
        suite.expect(spy.calls == 0, "and the pipeline was not run again")
        // a different line is a miss
        _ = LuskoWriterReturnPlanner.plan(text: "i think your wrong.", facts: LuskoWriterReturnPolicy.Facts(), mode: .sentenceEnd,
                                          settings: LuskoWriterSettings(), env: env(spy, cache: cache), axVerifiesBuffer: { true })
        suite.expect(spy.calls > 0, "a line the cache does not hold runs the pipeline")
        // without AX a cached word edit is dropped exactly like a fresh one
        let blind = LuskoWriterReturnPlanner.plan(text: text, facts: LuskoWriterReturnPolicy.Facts(), mode: .sentenceEnd,
                                                  settings: LuskoWriterSettings(), env: env(FakeSpell(), cache: cache), axVerifiesBuffer: { false })
        if case .fix(let f) = blind { suite.expect(false, "no word fix without AX, got \(f.fixed)") } else { suite.expect(blind == .pass(.noChange), "cached word edits need AX too") }
    }

    private static func terminatorAndPause(_ suite: TestSuite) {
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "what is this. ") == "what is this.", "terminator + one space is a finished sentence")
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "Done! ") == "Done!", "! counts")
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "what is this.") == nil, "no space yet")
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "what is this.  ") == nil, "two spaces: already handled or deliberate")
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "what is this ") == nil, "a space without a terminator")
        suite.expect(LuskoWriterTerminatorPlanner.finishedSentence(in: "... ") == nil, "a bare ellipsis is not a sentence")

        let fix = LuskoWriterTerminatorPlanner.plan(shadowText: "what does this do. ", settings: LuskoWriterSettings(), env: env(FakeSpell()))
        suite.expect(fix?.fixed == "What does this do? " && fix?.hold == false, "T2 fixes the finished sentence and keeps the trailing space: \(fix?.fixed ?? "nil")")
        suite.expect(LuskoWriterTerminatorPlanner.plan(shadowText: "Hello there. ", settings: LuskoWriterSettings(), env: env(FakeSpell())) == nil,
                     "nothing to fix, nothing written")
        let spelled = LuskoWriterTerminatorPlanner.plan(shadowText: "this is teh end. ", settings: LuskoWriterSettings(), env: env(FakeSpell(flagged: ["teh"], table: teh)))
        suite.expect(spelled?.fixed == "This is the end. ", "T2 fixes spelling in the finished sentence: \(spelled?.fixed ?? "nil")")

        // a T3 result holding a body-pass edit is never applied by T2: only spelling, capitals and the end mark are
        var bodyCache = LuskoWriterFixCache()
        bodyCache.store(LuskoWriterPipelineResult(
            text: "i think you're right.", edits: [LuskoWriterEdit(range: 8..<12, old: "your", new: "you're", kind: .confusable)],
            rejected: [], refusedBy: nil, jobs: [], labelAnswer: nil, rulesOnly: false), for: "I think your right.", dialect: .enUS)
        suite.expect(LuskoWriterTerminatorPlanner.plan(shadowText: "I think your right. ", settings: LuskoWriterSettings(), env: env(FakeSpell(), cache: bodyCache)) == nil,
                     "T2 never applies a body-pass edit")

        suite.expect(!LuskoWriterPauseTrigger.shouldPrepare(shadowText: "two words"), "T3 needs at least three words")
        suite.expect(LuskoWriterPauseTrigger.shouldPrepare(shadowText: "what does this"), "three words prepare")
        suite.expect(!LuskoWriterPauseTrigger.shouldPrepare(shadowText: ""), "an empty line prepares nothing")
    }

    private static func fixCache(_ suite: TestSuite) {
        let result = LuskoWriterPipelineResult(text: "x", edits: [], rejected: [], refusedBy: nil, jobs: [], labelAnswer: nil, rulesOnly: true)
        var cache = LuskoWriterFixCache()
        for i in 0..<17 { cache.store(result, for: "line \(i)", dialect: .enUS) }
        suite.expect(cache.count == 16, "the cache holds 16 lines: \(cache.count)")
        suite.expect(cache.result(for: "line 0", dialect: .enUS) == nil && cache.result(for: "line 16", dialect: .enUS) != nil, "the oldest line is evicted first")
        suite.expect(cache.result(for: "line 5", dialect: .enGB) == nil, "a line prepared for one dialect is not served for another")
        cache.store(result, for: "line 16", dialect: .enUS)
        suite.expect(cache.count == 16, "storing a line again does not grow the cache")
        cache.removeAll()
        suite.expect(cache.count == 0 && cache.result(for: "line 16", dialect: .enUS) == nil, "removeAll empties it")
    }

    // MARK: undo

    private static func record(at time: TimeInterval = 100, pid: Int32 = 7, words: [String] = []) -> LuskoWriterUndoRecord {
        LuskoWriterUndoRecord(pid: pid, bundleID: "com.example.chat", method: .keyPlan, before: "teh", after: "the", anchor: 3, at: time, changedWords: words)
    }

    private static func undoBook(_ suite: TestSuite) {
        var book = LuskoWriterUndoBook()
        suite.expect(!book.shouldIntercept(now: 100, pid: 7), "no record, Cmd-Z belongs to the app")
        book.store(record())
        suite.expect(book.shouldIntercept(now: 100, pid: 7) && book.shouldIntercept(now: 110, pid: 7), "a fresh record is taken, up to 10 s")
        suite.expect(!book.shouldIntercept(now: 110.5, pid: 7), "after 10 s Cmd-Z is the app's")
        suite.expect(!book.shouldIntercept(now: 101, pid: 8), "another app in front: the app's")
        book.noteKey()
        suite.expect(!book.shouldIntercept(now: 101, pid: 7), "any key typed since makes the record unsafe")
        suite.expect(book.take(now: 101, pid: 7) == nil, "and nothing is taken")

        book.store(record(words: ["teh"]))
        suite.expect(book.take(now: 102, pid: 7)?.after == "the" && book.record == nil, "taking returns the record once and clears it")
        suite.expect(book.take(now: 102, pid: 7) == nil, "a second Cmd-Z is the app's")
        suite.expect(book.ignoredWords.isEmpty, "one revert does not ignore a word")
        book.store(record(words: ["Teh"]))
        _ = book.take(now: 103, pid: 7)
        suite.expect(book.ignoredWords.isEmpty, "two reverts do not ignore a word yet (spec 2.5: three)")
        book.store(record(words: ["teh"]))
        _ = book.take(now: 104, pid: 7)
        suite.expect(book.ignoredWords == ["teh"], "reverting the same word's fix three times puts it on the session ignore list")

        suite.expect(LuskoWriterUndoBook.isUndoShortcut(keyCode: 6, command: true, shift: false, option: false, control: false), "Cmd-Z")
        suite.expect(!LuskoWriterUndoBook.isUndoShortcut(keyCode: 6, command: true, shift: true, option: false, control: false), "Cmd-Shift-Z is redo")
        suite.expect(!LuskoWriterUndoBook.isUndoShortcut(keyCode: 6, command: false, shift: false, option: false, control: false), "plain z")
        suite.expect(!LuskoWriterUndoBook.isUndoShortcut(keyCode: 7, command: true, shift: false, option: false, control: false), "Cmd-X")
    }

    // MARK: latency bookkeeping

    private static func holdStats(_ suite: TestSuite) {
        suite.expect(LuskoWriterHoldStats.p95([]) == nil, "no samples, no p95")
        suite.expect(LuskoWriterHoldStats.p95([42]) == 42, "one sample is its own p95")
        suite.expect(LuskoWriterHoldStats.p95((1...100).map(Double.init)) == 95, "nearest rank: the 95th of 100")
        suite.expect(LuskoWriterHoldStats.p95((1...10).map(Double.init)) == 10, "ten samples: rank 10")
        var stats = LuskoWriterHoldStats()
        for i in 1...20 { stats.record(milliseconds: Double(i), usedEngine: false, result: .fixed) }
        stats.record(milliseconds: 500, usedEngine: true, result: .askHeld)
        stats.record(milliseconds: 250, usedEngine: false, result: .watchdog)
        suite.expect(stats.holds == 22 && stats.fixesWritten == 21 && stats.askHolds == 1 && stats.watchdogReleases == 1, "results are counted")
        suite.expect(stats.engineP95 == 500 && stats.engineMillis.count == 1, "engine timings are kept apart from rules-only ones")
        suite.expect(stats.rulesP95 == 20, "rules p95 over 21 samples is the 20th: \(stats.rulesP95 ?? -1)")
        for _ in 0..<300 { stats.record(milliseconds: 1, usedEngine: false, result: .passed) }
        suite.expect(stats.rulesMillis.count == LuskoWriterHoldStats.capacity && stats.rulesP95 == 1, "old samples age out at the capacity")
    }

    // MARK: completion menus and predictive text

    private static func popupSignal(_ suite: TestSuite) {
        func window(pid: Int32 = 10, bundle: String = "com.example.chat", layer: Int, alpha: Double = 1, w: Double = 200, h: Double = 120) -> LuskoWriterWindowInfo {
            LuskoWriterWindowInfo(ownerPID: pid, ownerBundleID: bundle, layer: layer, alpha: alpha, width: w, height: h)
        }
        func open(_ windows: [LuskoWriterWindowInfo]) -> Bool { LuskoWriterPopupSignal.popupOpen(windows: windows, frontPID: 10, ownPID: 99) }
        suite.expect(open([window(layer: 101)]), "a pop-up-menu-level window of the frontmost app is a menu")
        suite.expect(open([window(layer: 102)]), "an overlay-level one too")
        suite.expect(!open([window(layer: 0)]) && !open([window(layer: 3)]) && !open([window(layer: 25)]), "ordinary, floating and status windows are not")
        suite.expect(!open([window(layer: 200)]), "a tooltip is not")
        suite.expect(!open([window(pid: 11, layer: 101)]), "another app's menu is not ours to defer to")
        suite.expect(!open([window(pid: 99, layer: 101)]), "Strike's own HUD never counts")
        suite.expect(!LuskoWriterPopupSignal.popupOpen(windows: [window(pid: 10, layer: 101)], frontPID: 10, ownPID: 10),
                     "even when Strike itself is the frontmost app its own windows are not a menu to defer to")
        suite.expect(!open([window(layer: 101, alpha: 0)]) && !open([window(layer: 101, w: 1, h: 1)]), "invisible or 1-point windows do not count")
        suite.expect(open([window(pid: 55, bundle: "com.apple.CursorUIViewService", layer: 20)]), "the predictive-text bar is a pop-up")
        suite.expect(open([window(pid: 56, bundle: "com.apple.inputmethod.SCIM", layer: 25)]), "an input method's candidate window is a pop-up")
        suite.expect(!open([window(pid: 57, bundle: "com.apple.Safari", layer: 20)]), "an unrelated app's raised window is not")
        suite.expect(LuskoWriterPopupSignal.isTextInputSystem("com.apple.inputmethod.Kotoeri") && !LuskoWriterPopupSignal.isTextInputSystem("com.example.chat"),
                     "the text input system is recognised by bundle id")
    }

    // MARK: shadow additions

    private static func shadowRestoreAndModifiers(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .keyDown, keyCode: 0, characters: "a"), context: LuskoWriterInputContext(), shadow: &shadow)
        shadow.restore("What does this do?")
        suite.expect(shadow.text == "What does this do?" && shadow.isValid, "restore puts the fixed line back")
        let facts = shadow.returnFacts(inputMethodActive: false)
        suite.expect(facts.shadowValid && !facts.completionMenuVisible, "a restored line is not a menu signal")
        shadow.restore(String(repeating: "x", count: 2500))
        suite.expect(shadow.utf16Count == LuskoWriterShadow.capacity && !shadow.startKnown, "restore honours the cap")

        suite.expect(LuskoWriterKeyEvent(kind: .keyDown, keyCode: 36).isUnmodified, "a plain Return is unmodified")
        suite.expect(!LuskoWriterKeyEvent(kind: .keyDown, keyCode: 36, command: true).isUnmodified, "Cmd-Return is not (Strike leaves the app's send key alone)")
        var shifted = LuskoWriterKeyEvent(kind: .keyDown, keyCode: 36)
        shifted.shift = true
        suite.expect(!shifted.isUnmodified, "Shift-Return (a newline in most chat apps) is not")
        var optioned = LuskoWriterKeyEvent(kind: .keyDown, keyCode: 36)
        optioned.option = true
        suite.expect(!optioned.isUnmodified, "Option-Return is not")
    }

    // MARK: the writer's new gate

    private final class Field: LuskoWriterAXBackend {
        let element = NSObject()
        /// Every attribute asked for, in order (a count of the IPC calls a hold makes).
        private(set) var requested: [String] = []
        /// Runs on every request (a test's way of making each AX call take time on a fake clock).
        var onRequest: (() -> Void)?
        var text: NSMutableString
        var selection: NSRange
        var markedLength: Int?
        var exposeSelection = true
        init(_ text: String) { self.text = NSMutableString(string: text); selection = NSRange(location: self.text.length, length: 0) }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            requested.append(attribute)
            onRequest?()
            switch (attribute, target) {
            case ("AXFocusedUIElement", .application): return .element(element)
            case ("AXSelectedTextRange", .element): return exposeSelection ? .range(location: selection.location, length: selection.length) : nil
            case ("AXNumberOfCharacters", .element): return exposeSelection ? .integer(text.length) : nil
            case ("AXValue", .element): return .string(text as String)
            case ("AXTextInputMarkedRange", .element): return markedLength.map { .range(location: 0, length: $0) }
            default: return nil
            }
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            requested.append(attribute)
            onRequest?()
            guard attribute == "AXStringForRange", NSMaxRange(range) <= text.length else { return nil }
            return .string(text.substring(with: range))
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool { false }
    }

    /// A field whose text arrives in stages, one stage per look at the selection (one look per snapshot): the app catching up
    /// to the keys that were typed (I-K). After the last stage it stays at the last one.
    private final class LaggingField: LuskoWriterAXBackend {
        let element = NSObject()
        let stages: [String]
        private(set) var looks = 0
        init(_ stages: [String]) { self.stages = stages }
        private var current: NSString { stages[min(max(looks - 1, 0), stages.count - 1)] as NSString }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            switch (attribute, target) {
            case ("AXFocusedUIElement", .application): return .element(element)
            case ("AXSelectedTextRange", .element):
                looks += 1
                return .range(location: current.length, length: 0)
            case ("AXNumberOfCharacters", .element): return .integer(current.length)
            case ("AXValue", .element): return .string(current as String)
            default: return nil
            }
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            guard attribute == "AXStringForRange", NSMaxRange(range) <= current.length else { return nil }
            return .string(current.substring(with: range))
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool { false }
    }

    private final class LoggingPoster: LuskoWriterKeyPoster {
        var log: [String] = []
        /// Everything that reaches the app, in arrival order, shared with the replay.
        var sink: ((String) -> Void)?
        func post(_ plan: LuskoWriterKeyPlan) -> Bool {
            let line = "PLAN -\(plan.deleteCount) +\(plan.insert)"
            log.append(line)
            sink?(line)
            return true
        }
    }

    private static func writer(_ field: Field?, poster: LuskoWriterKeyPoster, book: LuskoWriterCapabilityBook = LuskoWriterCapabilityBook(),
                               axClock: @escaping () -> TimeInterval = { 0 }) -> LuskoWriterWriter {
        LuskoWriterWriter(ax: field.map { LuskoWriterAX(backend: $0, clock: axClock) }, poster: poster, book: book)
    }

    private static func writerGateAndVerify(_ suite: TestSuite) {
        let app = "com.example.chat"
        let poster = LoggingPoster()
        let w = writer(Field("hello teh"), poster: poster)
        let refused = w.writeKeyPlan(bundleID: app, pid: 3, shadowText: "hello teh", fixedText: "hello the", beforeSend: { false })
        suite.expect(refused == .abortedTimeout && poster.log.isEmpty, "a closed gate sends not one key: \(refused)")
        var gateCalls = 0
        let sent = w.writeKeyPlan(bundleID: app, pid: 3, shadowText: "hello teh", fixedText: "hello the", beforeSend: { gateCalls += 1; return true })
        suite.expect(sent == .sent(shadowText: "hello the", verifiedAgainstAX: true) && poster.log == ["PLAN -2 +he"] && gateCalls == 1,
                     "an open gate sends the verified plan once: \(sent) \(poster.log)")

        // the gate is consulted AFTER verification: a mismatch never reaches it
        var reached = false
        let mismatch = writer(Field("something else entirely"), poster: poster).writeKeyPlan(
            bundleID: app, pid: 3, shadowText: "hello teh", fixedText: "hello the", beforeSend: { reached = true; return true })
        suite.expect(mismatch == .abortedMismatch && !reached, "verification comes before the gate")

        suite.expect(w.axVerifiesBuffer(bundleID: app, pid: 3, shadowText: "hello teh"), "AX agrees with the buffer")
        suite.expect(!w.axVerifiesBuffer(bundleID: app, pid: 3, shadowText: "goodbye"), "AX disagrees")
        suite.expect(!writer(nil, poster: poster).axVerifiesBuffer(bundleID: app, pid: 3, shadowText: "hello teh"), "no AX layer, no verification")
        let blind = Field("hello teh")
        blind.exposeSelection = false
        suite.expect(!writer(blind, poster: poster).axVerifiesBuffer(bundleID: app, pid: 3, shadowText: "hello teh"), "an app that exposes nothing cannot verify")
        let composing = Field("x")
        composing.markedLength = 3
        suite.expect(writer(composing, poster: poster).isComposing(pid: 3, budget: 0.15) == true, "marked text means composing")
        suite.expect(writer(Field("x"), poster: poster).isComposing(pid: 3, budget: 0.15) == nil, "an app that does not say gives nil")
    }

    // MARK: the hold runner, end to end

    /// Drives `LuskoWriterHoldRunner` with a real controller, the real shadow brain and recording fakes. `log` is the
    /// order in which things reach the app: plan keystrokes, the Return, then the keys typed during the hold.
    private struct Harness {
        var log: [String] = []
        var shadow = LuskoWriterShadow()
        var undo: [LuskoWriterUndoRecord] = []
        var report: LuskoWriterHoldReport?
        var phase: LuskoWriterHoldMachine<LuskoWriterKeyEvent>.Phase = .idle
        var secondReturn = false
    }

    private static func harness(typed line: String, duringHold keys: [String], field: Field?, spell: LuskoWriterSpellChecking,
                                ask: LuskoWriterReturnPolicy.AskMode = .whenWordsChange, watchdogFirst: Bool = false,
                                popupOpen: @escaping () -> Bool = { false }, axClock: @escaping () -> TimeInterval = { 0 }) -> Harness {
        var h = Harness()
        let poster = LoggingPoster()
        let context = LuskoWriterInputContext()
        for character in line {
            LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .keyDown, keyCode: 0, characters: String(character)), context: context, shadow: &h.shadow)
        }
        let outcome = LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .keyDown, keyCode: 36), context: context, shadow: &h.shadow)
        let hold = LuskoWriterHoldController<LuskoWriterKeyEvent>()
        guard let id = hold.begin(), let facts = outcome.returnFacts else { return h }
        for key in keys {
            _ = hold.offer(LuskoWriterKeyEvent(kind: .keyDown, keyCode: 0, characters: key))
        }
        var settings = LuskoWriterSettings()
        settings.ask = ask
        let held = LuskoWriterHeldReturn(id: id, bundleID: "com.example.chat", pid: 3, text: outcome.returnText, facts: facts, mode: .sentenceEnd,
                                         settings: settings, keyCode: 36, flags: 0, started: 0)
        let runner = LuskoWriterHoldRunner(writer: writer(field, poster: poster, axClock: axClock), now: { 0.01 })
        var shadow = h.shadow
        var arrived = [String]()
        poster.sink = { arrived.append($0) }
        func release(_ outcome: LuskoWriterHoldOutcome, _ restore: String?, watchdog: Bool = false) -> Bool {
            hold.release(id, outcome: outcome, watchdog: watchdog, afterRelease: { if let restore { shadow.restore(restore) } },
                         feed: { LuskoWriterInput.handle($0, context: context, shadow: &shadow) },
                         post: { arrived.append(label2($0)); hold.notePostedSeen() })
        }
        if watchdogFirst { _ = release(.sendReturn, nil, watchdog: true) }
        var undo = [LuskoWriterUndoRecord]()
        h.report = runner.run(held, env: env(spell), popupOpen: popupOpen, beginWriting: { hold.beginWriting($0) },
                              release: { release($0, $1) }, storeUndo: { undo.append($0) }, clearUndo: { undo = [] })
        h.log = arrived
        h.shadow = shadow
        h.undo = undo
        h.phase = hold.phase
        h.secondReturn = hold.consumeAwaiting()
        return h
    }

    private static func label2(_ step: LuskoWriterReplayStep<LuskoWriterKeyEvent>) -> String {
        switch step {
        case .returnKey: return "RET"
        case .key(let key): return key.characters
        }
    }

    private static func holdRunnerEndToEnd(_ suite: TestSuite) {
        // (1) the plan example: fixed, then the Return, then the keys typed during the hold, in order
        let sent = harness(typed: "what does this do.", duringHold: ["x", "y"], field: Field("what does this do."), spell: FakeSpell())
        suite.expect(sent.log == ["PLAN -18 +What does this do?", "RET", "x", "y"], "fix, then Return, then the held keys in order: \(sent.log)")
        suite.expect(sent.report?.result == .fixed && sent.report?.note == .fixedAndSent(line: "What does this do?"), "reported as fixed and sent")
        suite.expect(sent.shadow.text == "xy", "the shadow follows what was typed after the Return, not the old line: \(sent.shadow.text)")
        suite.expect(sent.undo.isEmpty, "a sent message has no undo record")
        suite.expect(sent.phase == .idle, "the machine is idle afterwards")

        // (2) words changed and AX verified: fixed, Return held, the keys typed meanwhile still arrive
        let asked = harness(typed: "what does teh thing do.", duringHold: ["x", "y"], field: Field("what does teh thing do."),
                            spell: FakeSpell(flagged: ["teh"], table: teh))
        suite.expect(asked.log == ["PLAN -23 +What does the thing do?", "x", "y"], "ask-first: fixed, Return NOT sent, typed keys arrive: \(asked.log)")
        suite.expect(asked.report?.result == .askHeld, "reported as ask-held")
        suite.expect(asked.phase == .awaitingSecondReturn && asked.secondReturn, "the machine waits for the second Return")
        suite.expect(asked.shadow.text == "What does the thing do?xy", "the shadow is the fixed line plus what was typed since: \(asked.shadow.text)")
        suite.expect(asked.undo.count == 1 && asked.undo[0].before == "what does teh thing do." && asked.undo[0].after == "What does the thing do?"
                        && asked.undo[0].changedWords == ["teh"], "Cmd-Z can restore the original exactly")

        // (3) nothing to fix: the Return goes through and the keys follow
        let clean = harness(typed: "What does this do?", duringHold: ["z"], field: Field("What does this do?"), spell: FakeSpell())
        suite.expect(clean.log == ["RET", "z"] && clean.report?.result == .passed, "nothing to fix: the Return is delivered unchanged: \(clean.log)")

        // (4) AX disagrees with the buffer: no keys, the message goes out as typed
        let drifted = harness(typed: "what does this do.", duringHold: [], field: Field("what does this do?"), spell: FakeSpell())
        suite.expect(drifted.log == ["RET"] && drifted.report?.result == .writeFailed, "a mismatch aborts the fix and still delivers the Return: \(drifted.log)")

        // (5) the watchdog already delivered the Return: the worker writes nothing and reports nothing
        let late = harness(typed: "what does this do.", duringHold: ["x"], field: Field("what does this do."), spell: FakeSpell(), watchdogFirst: true)
        suite.expect(late.log == ["RET", "x"] && late.report == nil, "after the watchdog nothing is typed and nothing is delivered twice: \(late.log)")

        // (5b) an input method composing text (AX marked text): the Return is delivered untouched, nothing is typed
        let marked = Field("what does this do.")
        marked.markedLength = 4
        let composing = harness(typed: "what does this do.", duringHold: [], field: marked, spell: FakeSpell())
        suite.expect(composing.log == ["RET"] && composing.report?.result == .passed, "marked text means the Return is the input method's: \(composing.log)")

        // (6) no AX at all (Chromium): the ending and capital are fixed from the buffer alone and sent
        let blind = harness(typed: "what does teh thing do.", duringHold: [], field: nil, spell: FakeSpell(flagged: ["teh"], table: teh))
        suite.expect(blind.log == ["PLAN -23 +What does teh thing do?", "RET"], "without AX the word is left alone, the ending is fixed: \(blind.log)")
    }

    // MARK: latency (acceptance 3, rules-only half)

    private static func returnLatencyRulesOnly(_ suite: TestSuite) {
        let spell = LuskoWriterSystemSpellChecker()
        let lines = ["what does this do.", "i think its fine", "can you send me the file.", "where is the meeting", "ok thanks"]
        func once(_ line: String) -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            _ = LuskoWriterReturnPlanner.plan(text: line, facts: LuskoWriterReturnPolicy.Facts(), mode: .sentenceEnd, settings: LuskoWriterSettings(),
                                              env: LuskoWriterFlowEnvironment(spell: spell, engine: nil), axVerifiesBuffer: { false })
            return (ProcessInfo.processInfo.systemUptime - start) * 1000
        }
        for line in lines { _ = once(line) }   // warm the spell checker: the first call loads dictionaries
        var samples = [Double]()
        for _ in 0..<8 { for line in lines { samples.append(once(line)) } }
        let p95 = LuskoWriterHoldStats.p95(samples) ?? .infinity
        suite.expect(samples.count == 40, "forty samples were taken")
        suite.expect(p95 <= 30, "rules-only p95 is at most 30 ms (measured \(String(format: "%.2f", p95)) ms)")
    }

    // MARK: I-K: the replay ends when the TAP has seen the posted keys

    /// Runs `body` on a background thread and returns once it finishes (or false after two seconds).
    private struct Job { let join: () -> Bool }

    private static func runOffThread(_ body: @escaping () -> Void) -> Job {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { body(); done.signal() }
        return Job(join: { done.wait(timeout: .now() + 2) == .success })
    }

    private static func waitUntil(_ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(2)
        while !condition() { if Date() > end { return false }; Thread.sleep(forTimeInterval: 0.001) }
        return true
    }

    private final class Log {
        private let lock = NSLock()
        private var items = [String]()
        func add(_ item: String) { lock.withLock { items.append(item) } }
        var all: [String] { lock.withLock { items } }
    }

    private static func holdWaitsForTapToSeeReplay(_ suite: TestSuite) {
        let hold = LuskoWriterHoldController<String>()
        guard let id = hold.begin() else { suite.expect(false, "an idle machine starts a hold"); return }
        let log = Log()
        let job = runOffThread {
            hold.release(id, outcome: .sendReturn, feed: { _ in }, post: { step in
                log.add(label(step))
                // The tap sees a replayed LETTER at once; the Return is the one still on its way to the tap.
                if case .key = step { hold.notePostedSeen() }
            })
        }
        suite.expect(waitUntil { log.all == ["RET"] }, "the Return was posted")
        // Posting has returned but the tap has not seen the Return yet: this is the I-K window (a real key 2 to 13 ms later).
        suite.expect(hold.phase == .replaying, "the machine stays in the replay until the tap has seen the posted Return")
        suite.expect(hold.offer("k"), "a real key offered before the posted Return is observed is queued")
        suite.expect(log.all == ["RET"], "and it is not posted ahead of the Return: \(log.all)")
        hold.notePostedSeen()
        suite.expect(job.join(), "the release finishes once the tap has seen the Return")
        suite.expect(log.all == ["RET", "k"], "the queued key arrives after the Return, in order: \(log.all)")
        suite.expect(hold.phase == .idle && !hold.offer("z"), "and only then do real keys pass through again")
    }

    private static func holdFailOpenAndWrite(_ suite: TestSuite) {
        // A Return the tap never reports must not strand the keyboard: after the fail-open the queue drains.
        let hold = LuskoWriterHoldController<String>(failOpen: 0.03)
        guard let id = hold.begin() else { suite.expect(false, "an idle machine starts a hold"); return }
        _ = hold.offer("a")
        let log = Log()
        let start = ProcessInfo.processInfo.systemUptime
        let job = runOffThread {
            hold.release(id, outcome: .sendReturn, feed: { _ in }, post: { step in
                log.add(label(step))
                if case .key = step { hold.notePostedSeen() }
            })
        }
        suite.expect(job.join(), "the release finishes without the tap's report")
        let waited = ProcessInfo.processInfo.systemUptime - start
        suite.expect(log.all == ["RET", "a"] && hold.phase == .idle, "fail-open: the Return, then the queued key, then idle: \(log.all)")
        suite.expect(waited >= 0.03 && waited < 1, "it waited out the fail-open bound and no longer: \(waited)")

        // A key-plan write with no Return (Automatic, T2) follows the same rule.
        let write = LuskoWriterHoldController<String>()
        guard let wid = write.beginWrite() else { suite.expect(false, "an idle machine opens a write"); return }
        suite.expect(write.beginWrite() == nil && write.begin() == nil, "a second hold or write cannot start while one owns the machine")
        write.noteWillPost(2)
        suite.expect(write.offer("typed"), "a real key typed while the write is posted is queued")
        let wlog = Log()
        let wjob = runOffThread {
            write.finishWrite(wid, feed: { _ in }, post: { step in wlog.add(label(step)); write.notePostedSeen() })
        }
        Thread.sleep(forTimeInterval: 0.02)
        suite.expect(wlog.all.isEmpty && write.phase == .replaying, "nothing is released while the write's keys are still on their way")
        suite.expect(write.offer("more"), "and a later real key is queued too")
        write.notePostedSeen()
        write.notePostedSeen()
        suite.expect(wjob.join(), "the write finishes once the tap has seen both keys")
        suite.expect(wlog.all == ["typed", "more"] && write.phase == .idle, "the queued keys follow the write in typed order: \(wlog.all)")
        write.finishWrite(wid, feed: { _ in }, post: { _ in wlog.add("STALE") })
        suite.expect(!wlog.all.contains("STALE"), "a stale id finishes nothing")
    }

    private static func swallowBookCounts(_ suite: TestSuite) {
        var book = LuskoWriterSwallowBook()
        book.swallow(36)
        book.swallow(36)
        book.swallow(0)
        suite.expect(book.consume(36) && book.consume(36), "two unreleased presses of the same key owe two swallowed key-ups")
        suite.expect(!book.consume(36), "and no third")
        suite.expect(book.sortedPending == [0] && book.consume(0) && book.sortedPending.isEmpty, "other keys are counted on their own")
        suite.expect(!book.consume(99), "a key-up nobody owes passes")
    }

    // MARK: I-K 1b and 1c: lag is not a mismatch; the fix must not reach into text before the line

    private static func keyPlanLagAndFirstCharacter(_ suite: TestSuite) {
        let app = "com.example.chat"
        let line = "what does this do."

        // 1b: the field shows 'w' first and the whole line a moment later: wait, then write
        let lag = LaggingField(["w", line])
        let poster = LoggingPoster()
        var clock = 0.0
        let lagging = LuskoWriterWriter(ax: LuskoWriterAX(backend: lag, clock: { clock }), poster: poster, book: LuskoWriterCapabilityBook())
        var naps = 0
        lagging.sleep = { clock += $0; naps += 1 }
        let sent = lagging.writeKeyPlan(bundleID: app, pid: 3, shadowText: line, fixedText: "What does this do?")
        suite.expect(sent == .sent(shadowText: "What does this do?", verifiedAgainstAX: true) && poster.log == ["PLAN -18 +What does this do?"],
                     "a field that is only a prefix of the line is lag: the write waits, then happens: \(sent)")
        suite.expect(naps == 1 && lag.looks == 2, "one look at the field per poll, polling only while it lags: naps \(naps), looks \(lag.looks)")

        // a field that stays a prefix past the deadline is a mismatch, and nothing is sent
        let stuck = LaggingField(["w"])
        var clock2 = 0.0
        let poster2 = LoggingPoster()
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: stuck, clock: { clock2 }), poster: poster2, book: LuskoWriterCapabilityBook())
        writer2.sleep = { clock2 += $0 }
        let aborted = writer2.writeKeyPlan(bundleID: app, pid: 3, shadowText: line, fixedText: "What does this do?")
        suite.expect(aborted == .abortedMismatch && poster2.log.isEmpty && clock2 >= LuskoWriterDeadline.returnPath,
                     "a field that never catches up aborts at the deadline: \(aborted), waited \(clock2)")

        // a field that disagrees (not a prefix) does not wait at all
        let wrong = LaggingField(["zzz"])
        var clock3 = 0.0
        let writer3 = LuskoWriterWriter(ax: LuskoWriterAX(backend: wrong, clock: { clock3 }), poster: LoggingPoster(), book: LuskoWriterCapabilityBook())
        var naps3 = 0
        writer3.sleep = { clock3 += $0; naps3 += 1 }
        let wrongOutcome = writer3.writeKeyPlan(bundleID: app, pid: 3, shadowText: line, fixedText: "What does this do?")
        suite.expect(wrongOutcome == .abortedMismatch && naps3 == 0, "a field holding none of the line is a mismatch at once: \(wrongOutcome), naps \(naps3)")

        // 1c: a capital fix reaches the first letter, so the text before the line must be empty or end with a line break
        func capitalFix(_ field: String) -> (LuskoWriterWriteOutcome, [String]) {
            let poster = LoggingPoster()
            let w = writer(Field(field), poster: poster)
            return (w.writeKeyPlan(bundleID: app, pid: 3, shadowText: line, fixedText: "What does this do?"), poster.log)
        }
        let glued = capitalFix("ab" + line)
        suite.expect(glued.0 == .abortedMismatch && glued.1.isEmpty, "text glued before the line aborts a fix of its first letter: \(glued.0)")
        let afterBreak = capitalFix("hello\n" + line)
        suite.expect(afterBreak.0 == .sent(shadowText: "What does this do?", verifiedAgainstAX: true), "text ending in a line break before the line is fine: \(afterBreak.0)")
        let alone = capitalFix(line)
        suite.expect(alone.0 == .sent(shadowText: "What does this do?", verifiedAgainstAX: true), "a line that starts the field is fine: \(alone.0)")
        // a fix that stops short of the first letter does not care what precedes the line
        let poster4 = LoggingPoster()
        let late = writer(Field("ab" + line), poster: poster4).writeKeyPlan(bundleID: app, pid: 3, shadowText: line, fixedText: "what does this do?")
        suite.expect(late == .sent(shadowText: "what does this do?", verifiedAgainstAX: true), "an end-mark fix is not held to the first-letter rule: \(late)")
        // the pure verdict, with the caret offset deciding between "field starts here" and "the window ended here"
        let element = NSObject()
        func snap(_ before: String, caret: Int) -> LuskoWriterAXSnapshot {
            LuskoWriterAXSnapshot(element: element, selection: NSRange(location: caret, length: 0), characterCount: caret, beforeCaret: before)
        }
        suite.expect(LuskoWriterAX.verify(shadowText: "abc", snapshot: snap("abc", caret: 3), editsFirstCharacter: true) == .match, "empty before the line, at offset 0: match")
        suite.expect(LuskoWriterAX.verify(shadowText: "abc", snapshot: snap("abc", caret: 5003), editsFirstCharacter: true) == .mismatch(.textDiffers),
                     "empty only because the window ended, far from the field start: not a line start")
        suite.expect(LuskoWriterAX.verify(shadowText: "abc", snapshot: snap("zabc", caret: 4), editsFirstCharacter: false) == .match, "the first-letter rule is off unless asked")
        suite.expect(LuskoWriterAX.isLagging(shadowText: "what", snapshot: snap("hello w", caret: 7)) && !LuskoWriterAX.isLagging(shadowText: "what", snapshot: snap("hello what", caret: 10)),
                     "lag means a proper prefix at the end, not a full match")
        suite.expect(LuskoWriterAX.isLagging(shadowText: "what", snapshot: snap("", caret: 0)) && !LuskoWriterAX.isLagging(shadowText: "what", snapshot: snap("zzz", caret: 3)),
                     "an empty field is a field the keys have not reached yet (waiting is harmless); one that holds other text is not lag")
    }

    // MARK: I-L: one AX pass per hold, the pop-up question on the worker

    private static func holdAXPassAndProbe(_ suite: TestSuite) {
        let field = Field("what does this do.")
        let h = harness(typed: "what does this do.", duringHold: [], field: field, spell: FakeSpell())
        suite.expect(h.log == ["PLAN -18 +What does this do?", "RET"], "the ending fix is typed and the Return follows: \(h.log)")
        suite.expect(field.requested.count <= 4, "a hold makes at most four AX requests: \(field.requested)")
        suite.expect(field.requested.filter { $0 == "AXFocusedUIElement" }.count == 1, "the focused element is asked for once and reused: \(field.requested)")
        suite.expect(field.requested.contains("AXTextInputMarkedRange") && field.requested.contains("AXStringForRange"),
                     "the same pass answers 'composing?' and verifies the line: \(field.requested)")

        // the pop-up question is the worker's: unasked before run(), asked once inside it, and a pop-up passes the Return untouched
        var asked = 0
        let open = Field("what does this do.")
        let blocked = harness(typed: "what does this do.", duringHold: ["x"], field: open, spell: FakeSpell(), popupOpen: { asked += 1; return true })
        suite.expect(asked == 1, "the worker asks about pop-ups exactly once per hold: \(asked)")
        suite.expect(blocked.log == ["RET", "x"] && blocked.report?.result == .passed, "an open pop-up gets the Return unchanged and nothing is typed: \(blocked.log)")
        suite.expect(open.requested.isEmpty, "and AX is not even asked: \(open.requested)")
        // I-L: the time a hold spends waiting on the other app is measured apart from Strike's own work
        var ticks = 0.0
        let slow = Field("what does this do.")
        slow.onRequest = { ticks += 0.01 }
        let slowHold = harness(typed: "what does this do.", duringHold: [], field: slow, spell: FakeSpell(), axClock: { ticks })
        suite.expect(slowHold.report?.result == .fixed && abs((slowHold.report?.appWaitSeconds ?? -1) - 0.04) < 0.0005,
                     "four AX calls of 10 ms each are 40 ms of waiting on the app: \(slowHold.report?.appWaitSeconds ?? -1)")
        let quick = harness(typed: "what does this do.", duringHold: [], field: Field("what does this do."), spell: FakeSpell())
        suite.expect(quick.report?.appWaitSeconds == 0, "an app that answers at once costs no wait")
        // the lag polls count as waiting too
        var lagClock = 0.0
        let lagField = LaggingField(["w", "what does this do."])
        let lagWriter = LuskoWriterWriter(ax: LuskoWriterAX(backend: lagField, clock: { lagClock }), poster: LoggingPoster(), book: LuskoWriterCapabilityBook())
        lagWriter.sleep = { lagClock += $0 }
        LuskoWriterAX.resetAppWait()
        _ = lagWriter.writeKeyPlan(bundleID: "com.example.chat", pid: 3, shadowText: "what does this do.", fixedText: "What does this do?")
        suite.expect(abs(LuskoWriterAX.takeAppWait() - 0.003) < 0.0001, "one 3 ms poll while the field caught up is 3 ms of waiting")

        // the pop-up answer: a probe started early is collected by the worker, and a late one counts as a pop-up (the safe side)
        let early = LuskoWriterPendingAnswer<Bool>()
        DispatchQueue.global().async { Thread.sleep(forTimeInterval: 0.01); early.set(false) }
        suite.expect(early.wait(timeout: 1, fallback: true) == false, "an answer that arrives in time is the answer")
        suite.expect(LuskoWriterPendingAnswer<Bool>().wait(timeout: 0.02, fallback: true) == true, "no answer in time falls back")
        var never = 0
        let clear = harness(typed: "what does this do.", duringHold: [], field: Field("what does this do."), spell: FakeSpell(), popupOpen: { never += 1; return false })
        suite.expect(never == 1 && clear.report?.result == .fixed, "no pop-up: the hold goes on to fix the line")
    }

    // MARK: I-L: Strike's own time and the app's catch-up are kept apart

    private static func holdStatsCatchUp(_ suite: TestSuite) {
        var stats = LuskoWriterHoldStats()
        for i in 1...20 { stats.record(milliseconds: Double(i), usedEngine: false, result: .fixed, catchUpMilliseconds: Double(100 + i)) }
        suite.expect(stats.rulesP95 == 19, "nearest rank over 20 samples is the 19th: \(stats.rulesP95 ?? -1)")
        suite.expect(stats.catchUpP95 == 119 && stats.catchUpMillis.count == 20, "the app's catch-up is its own series: \(stats.catchUpP95 ?? -1)")
        stats.record(milliseconds: 5, usedEngine: false, result: .passed)
        suite.expect(stats.catchUpMillis.count == 21 && stats.rulesMillis.count == 21, "every hold has one sample in each series")
        var totals = LuskoWriterHoldStats()
        for i in 1...20 { totals.record(milliseconds: Double(i), usedEngine: false, result: .fixed, catchUpMilliseconds: 10, totalMilliseconds: Double(i) + 40) }
        suite.expect(totals.totalP95 == 59 && totals.rulesP95 == 19, "the whole hold is reported next to Strike's own time: \(totals.totalP95 ?? -1) vs \(totals.rulesP95 ?? -1)")
    }

    private static func keyDownCount(_ suite: TestSuite) {
        func count(_ before: String, _ after: String) -> Int {
            guard case .success(let plan) = LuskoWriterKeyPlanner.plan(from: before, to: after) else { return -1 }
            return plan.keyDownCount
        }
        suite.expect(count("what does this do.", "What does this do?") == 18 + 1, "18 backspaces and one chunk of 18 units")
        suite.expect(count("a", String(repeating: "b", count: 45)) == 1 + 3, "45 units go out in three chunks of at most 20")
        suite.expect(count("a", "a" + String(repeating: "b", count: 19) + "\u{1F600}") == 2, "a surrogate pair is never split across chunks")
        suite.expect(count("abc", "ab") == 1, "a pure deletion is one backspace")
    }
}
