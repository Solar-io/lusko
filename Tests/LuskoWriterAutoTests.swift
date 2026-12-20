// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-7: Automatic mode's pure parts (docs/lusko/WPW-WRITER.md §5.4, §5.5, §6): the word boundary, the single-guess
// and forced-correction fixes, the J1 pick through the guards, the 12-newer-character window, the AX range write that never
// backspaces, the undo record of a word fix, the T2 cache for confusables in Automatic, the rules-only budget, and the
// `--writer-eval --mode auto` false-fix count. Run with `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run).
// Expected values are HARDCODED. Tests/LuskoWriterAutoMutations.sh breaks each mechanism and names the test that must fail.
//
// The live half (a real TextEdit word fixed while typing, the 10-minute soak) needs an Accessibility grant and is exercised by
// Tools/lusko-writer-live-check.sh (I-R, I-S). It is reported UNTESTED when it was not run.

import AppKit
import Foundation

enum LuskoWriterAutoTests {
    static let caseNames = [
        "testAutoBoundaries", "testAutoSingleGuessApplies", "testAutoAmbiguousPick", "testAutoAmbiguityWindow",
        "testAutoFieldRange", "testAutoAXRangeWrite", "testAutoWordUndo", "testAutoTerminatorCachedConfusables",
        "testAutoFalseFixEval", "testAutoSingleGuessNeverWaitsForModel", "testAutoRulesOnlyBudget",
    ]
    static let expectedCases = 11

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterAutoTests"
        suite.run("\(t).testAutoBoundaries") { boundaries(suite) }
        suite.run("\(t).testAutoSingleGuessApplies") { singleGuess(suite) }
        suite.run("\(t).testAutoAmbiguousPick") { ambiguousPick(suite) }
        suite.run("\(t).testAutoAmbiguityWindow") { ambiguityWindow(suite) }
        suite.run("\(t).testAutoFieldRange") { fieldRange(suite) }
        suite.run("\(t).testAutoAXRangeWrite") { axRangeWrite(suite) }
        suite.run("\(t).testAutoWordUndo") { wordUndo(suite) }
        suite.run("\(t).testAutoTerminatorCachedConfusables") { terminatorCachedConfusables(suite) }
        suite.run("\(t).testAutoFalseFixEval") { falseFixEval(suite) }
        suite.run("\(t).testAutoSingleGuessNeverWaitsForModel") { singleGuessNeverWaits(suite) }
        suite.run("\(t).testAutoRulesOnlyBudget") { rulesOnlyBudget(suite) }
        return caseNames.count
    }

    // MARK: fakes

    /// Flags a set of words and returns a fixed guess table. Counts how often it was consulted.
    private final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        var table: [String: [String]]
        init(flagged: Set<String> = ["teh"], table: [String: [String]] = ["teh": ["the"]]) {
            self.flagged = flagged
            self.table = table
        }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            table[LuskoWriterText.substring(text, range).lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { !flagged.contains(word.lowercased()) }
    }

    /// An engine that answers one fixed string, or fails, and counts its calls.
    private final class ScriptedEngine: LuskoWriterCompleting {
        var answer: LuskoWriterCompletionResult
        private(set) var calls = 0
        init(_ answer: LuskoWriterCompletionResult) { self.answer = answer }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            calls += 1
            return answer
        }
    }

    /// Records every plan that reaches the app.
    private final class RecordingPoster: LuskoWriterKeyPoster {
        private(set) var plans: [LuskoWriterKeyPlan] = []
        func post(_ plan: LuskoWriterKeyPlan) -> Bool {
            plans.append(plan)
            return true
        }
    }

    private static func options(reverted: Set<String> = []) -> LuskoWriterPipelineOptions {
        var o = LuskoWriterPipelineOptions()
        o.revertedWords = reverted
        o.bodyPass = false
        // WPW-8: these WPW-7 cases are about what the CHECKER's guesses do (one guess applies, several are a question), and
        // `teh` is now in the built-in table. The table is switched off here so they keep pinning the checker path; the
        // table's own behaviour is pinned in LuskoWriterPanelTests.
        o.dictionary.setBuiltInEnabled(false)
        return o
    }

    private static func fix(_ decision: LuskoWriterAutomatic.Decision) -> LuskoWriterAutomatic.Fix? {
        if case .apply(let fix) = decision { return fix }
        return nil
    }

    // MARK: the boundary

    private static func boundaries(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoBoundaries"
        suite.expect(LuskoWriterAutomatic.isBoundary(" ") && LuskoWriterAutomatic.isBoundary("."), "\(name): space and full stop finish a word")
        suite.expect(LuskoWriterAutomatic.isBoundary(",") && LuskoWriterAutomatic.isBoundary("\u{201D}"), "\(name): comma and a closing quote finish a word")
        suite.expect(!LuskoWriterAutomatic.isBoundary("a") && !LuskoWriterAutomatic.isBoundary("'") && !LuskoWriterAutomatic.isBoundary("\u{2019}"),
                     "\(name): a letter and an apostrophe do not")
        suite.expect(!LuskoWriterAutomatic.isBoundary("-") && !LuskoWriterAutomatic.isBoundary("_") && !LuskoWriterAutomatic.isBoundary("\n"),
                     "\(name): a hyphen, an underscore and a newline do not")
        suite.expect(!LuskoWriterAutomatic.isBoundary("  ") && !LuskoWriterAutomatic.isBoundary(""), "\(name): only one key at a time")

        let typed = LuskoWriterAutomatic.finishedWord(in: "I teh ")
        suite.expect(typed?.body == "I teh" && typed?.word.text == "teh" && typed?.word.range == 2..<5 && typed?.boundary == " ",
                     "\(name): the word before the space is the one finished: \(String(describing: typed))")
        suite.expect(LuskoWriterAutomatic.finishedWord(in: "teh")?.word == nil, "\(name): no boundary, no word")
        suite.expect(LuskoWriterAutomatic.finishedWord(in: "hello, ") == nil, "\(name): a comma after nothing is not a word boundary")
        suite.expect(LuskoWriterAutomatic.finishedWord(in: "x teh.")?.word.text == "teh", "\(name): a full stop finishes the word before it")
        suite.expect(LuskoWriterAutomatic.finishedWord(in: "don't ")?.word.text == "don't", "\(name): an apostrophe stays inside the word")
        suite.expect(LuskoWriterAutomatic.finishedWord(in: "don' ") == nil, "\(name): a word that ends in an apostrophe is not finished")
    }

    // MARK: single guesses and the guards

    private static func singleGuess(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoSingleGuessApplies"
        let spell = FakeSpell()
        let applied = fix(LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: options()))
        suite.expect(applied?.fixedLine == "the " && applied?.edit.range == 0..<3 && applied?.edit.kind == .spelling,
                     "\(name): `teh ` becomes `the ` as a spelling edit: \(String(describing: applied))")
        suite.expect(fix(LuskoWriterAutomatic.plan(line: "Teh ", spell: spell, options: options()))?.fixedLine == "The ",
                     "\(name): the guess takes the capital of the word")
        suite.expect(fix(LuskoWriterAutomatic.plan(line: "I went teh.", spell: spell, options: options()))?.fixedLine == "I went the.",
                     "\(name): a full stop keeps its place")
        suite.expect(fix(LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: options()))?.word.range == 0..<3,
                     "\(name): the fix carries the word's range")

        var forcedDictionary = LuskoWriterDictionary()
        forcedDictionary.addForced(from: "recieve", to: "receive")
        var forcedOptions = options()
        forcedOptions.dictionary = forcedDictionary
        let forced = fix(LuskoWriterAutomatic.plan(line: "recieve ", spell: FakeSpell(flagged: [], table: [:]), options: forcedOptions))
        suite.expect(forced?.fixedLine == "receive ", "\(name): a forced correction applies with no guess from the checker: \(String(describing: forced))")

        suite.expect(LuskoWriterAutomatic.plan(line: "the ", spell: spell, options: options()) == .nothing, "\(name): a correct word is left alone")
        suite.expect(LuskoWriterAutomatic.plan(line: "teh", spell: spell, options: options()) == .nothing, "\(name): no boundary, no fix")
        suite.expect(LuskoWriterAutomatic.plan(line: "zq ", spell: FakeSpell(flagged: ["zq"], table: [:]), options: options()) == .nothing,
                     "\(name): a misspelling with no guess is left alone")
        var dictionary = LuskoWriterDictionary()
        _ = dictionary.add("teh")
        var dictOptions = options()
        dictOptions.dictionary = dictionary
        suite.expect(LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: dictOptions) == .nothing,
                     "\(name): a dictionary word is never edited")
        suite.expect(LuskoWriterAutomatic.plan(line: "port-teh ", spell: spell, options: options()) == .nothing,
                     "\(name): a protected token is never edited")
        suite.expect(LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: options(reverted: ["teh"])) == .nothing,
                     "\(name): a word the user reverted this session is not fixed again (G9)")
    }

    // MARK: several guesses: the pick, through the guards

    private static func ambiguousPick(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoAmbiguousPick"
        let spell = FakeSpell(flagged: ["teh"], table: ["teh": ["the", "ten", "tea"]])
        guard case .ask(let ask) = LuskoWriterAutomatic.plan(line: "teh ", spell: spell, options: options()) else {
            suite.expect(false, "\(name): several guesses must be a question"); return
        }
        suite.expect(ask.options == ["the", "ten", "tea"] && ask.body == "teh" && ask.boundary == " ", "\(name): the question carries the guesses")
        suite.expect(LuskoWriterAutomatic.resolve(ask, choice: 0, options: options(), spell: spell)?.fixedLine == "the ",
                     "\(name): choice 0 resolves to the first guess")
        suite.expect(LuskoWriterAutomatic.resolve(ask, choice: 2, options: options(), spell: spell)?.fixedLine == "tea ",
                     "\(name): choice 2 resolves to the third guess")
        suite.expect(LuskoWriterAutomatic.resolve(ask, choice: 3, options: options(), spell: spell) == nil,
                     "\(name): an index past the options resolves to nothing")
        let refused = LuskoWriterAutomatic.Ask(storedLine: "teh ", body: "teh", word: LuskoWriterWord(range: 0..<3, text: "teh"),
                                               boundary: " ", options: ["xyzzy"])
        suite.expect(LuskoWriterAutomatic.resolve(refused, choice: 0, options: options(), spell: spell) == nil,
                     "\(name): a pick that is not one of the checker's guesses is refused by the guards (G1)")

        let answered = ScriptedEngine(.text("2"))
        suite.expect(LuskoWriterAutomatic.pick(ask, engine: answered, options: options(), spell: spell)?.fixedLine == "ten ",
                     "\(name): the model's answer `2` picks the second guess")
        suite.expect(LuskoWriterAutomatic.pick(ask, engine: ScriptedEngine(.text("9")), options: options(), spell: spell) == nil,
                     "\(name): an answer outside the options is ignored")
        suite.expect(LuskoWriterAutomatic.pick(ask, engine: ScriptedEngine(.failed(.timeout)), options: options(), spell: spell) == nil,
                     "\(name): a failed engine call writes nothing")
        suite.expect(LuskoWriterAutomatic.pick(ask, engine: nil, options: options(), spell: spell) == nil,
                     "\(name): no engine, no pick")
        var noModel = options()
        noModel.useModel = false
        let untouched = ScriptedEngine(.text("2"))
        suite.expect(LuskoWriterAutomatic.pick(ask, engine: untouched, options: noModel, spell: spell) == nil && untouched.calls == 0,
                     "\(name): with the model switched off the engine is never asked")
    }

    // MARK: the window

    private static func ambiguityWindow(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoAmbiguityWindow"
        let stored = "I teh "
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: stored) == .keyPlan,
                     "\(name): nothing typed since the word: the key plan may run")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: "I teh cat") == .axRange,
                     "\(name): newer text: AX range only, never a backspace")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: stored + String(repeating: "a", count: 12)) == .axRange,
                     "\(name): exactly 12 newer characters is still inside the window")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: stored + String(repeating: "a", count: 13)) == .skip(.tooManyNewer),
                     "\(name): 13 newer characters is outside the window")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: "I te") == .skip(.bufferChanged),
                     "\(name): a backspace into the word leaves the stored line behind")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: "Oh I teh ") == .skip(.bufferChanged),
                     "\(name): a buffer that does not start with the stored line is never written")
        suite.expect(LuskoWriterAutomatic.verdict(storedLine: stored, current: "I teh é") == .axRange,
                     "\(name): newer characters are counted in UTF-16 units from the stored line")
    }

    private static func fieldRange(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoFieldRange"
        suite.expect(LuskoWriterAutomatic.fieldRange(caret: 9, bufferUTF16Count: 9, word: 2..<5) == NSRange(location: 2, length: 3),
                     "\(name): caret at the end of `I teh cat` puts teh at 2")
        suite.expect(LuskoWriterAutomatic.fieldRange(caret: 12, bufferUTF16Count: 9, word: 2..<5) == NSRange(location: 5, length: 3),
                     "\(name): the field's text before the buffer is counted from the caret")
        suite.expect(LuskoWriterAutomatic.fieldRange(caret: 5, bufferUTF16Count: 9, word: 2..<5) == nil,
                     "\(name): a word that would start before the field is refused")
        suite.expect(LuskoWriterAutomatic.fieldRange(caret: 9, bufferUTF16Count: 9, word: 2..<2) == nil,
                     "\(name): an empty word has no range")
    }

    // MARK: the AX range write (no key is posted)

    private static func axRangeWrite(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoAXRangeWrite"
        let field = LuskoWriterManualTests.FakeField("I teh cat")
        let poster = RecordingPoster()
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field, clock: { 0 }), poster: poster, book: LuskoWriterCapabilityBook())
        let sent = writer.writeWordByRange(bundleID: "com.example.app", pid: 3, shadowText: "I teh cat", wordRange: 2..<5,
                                           replacement: "the", fixedText: "I the cat")
        suite.expect(sent == .sent(shadowText: "I the cat", verifiedAgainstAX: true) && field.text as String == "I the cat",
                     "\(name): the word is replaced where it sits, newer text kept: \(sent), field `\(field.text)`")
        suite.expect(poster.plans.isEmpty, "\(name): no key is posted, so no backspace can reach the newer text")

        let moved = LuskoWriterManualTests.FakeField("I teh cat!")
        let mismatch = LuskoWriterWriter(ax: LuskoWriterAX(backend: moved, clock: { 0 }), poster: poster, book: LuskoWriterCapabilityBook())
            .writeWordByRange(bundleID: "com.example.app", pid: 3, shadowText: "I teh cat", wordRange: 2..<5, replacement: "the", fixedText: "I the cat")
        suite.expect(mismatch == .abortedMismatch && moved.text as String == "I teh cat!" && poster.plans.isEmpty,
                     "\(name): a field that no longer ends with the buffer is left exactly as it was")

        let blind = LuskoWriterWriter(ax: nil, poster: poster, book: LuskoWriterCapabilityBook())
        suite.expect(blind.writeWordByRange(bundleID: "com.example.app", pid: 3, shadowText: "I teh cat", wordRange: 2..<5,
                                            replacement: "the", fixedText: "I the cat") == .failed(.axWriteRejected) && poster.plans.isEmpty,
                     "\(name): without AX there is no range write, and no keys")
    }

    // MARK: undo

    private static func wordUndo(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoWordUndo"
        var book = LuskoWriterUndoBook()
        book.store(LuskoWriterUndoRecord(pid: 7, bundleID: "com.example.app", method: .keyPlan, before: "I teh ", after: "I the ",
                                         anchor: 6, at: 100, changedWords: ["teh"]))
        suite.expect(book.shouldIntercept(now: 101, pid: 7), "\(name): a word fix is reverted by the first Cmd-Z within 10 s")
        suite.expect(!book.shouldIntercept(now: 101, pid: 8), "\(name): not in the same app, not reverted")
        suite.expect(!book.shouldIntercept(now: 111, pid: 7), "\(name): after 10 s the Cmd-Z belongs to the app")
        book.noteKey()
        suite.expect(!book.shouldIntercept(now: 101, pid: 7), "\(name): a key typed after the fix ends the undo")

        var fresh = LuskoWriterUndoBook()
        fresh.store(LuskoWriterUndoRecord(pid: 7, bundleID: "com.example.app", method: .keyPlan, before: "I teh ", after: "I the ",
                                          anchor: 6, at: 100, changedWords: ["teh"]))
        guard let taken = fresh.take(now: 101, pid: 7) else {
            suite.expect(false, "\(name): the record is taken for reverting"); return
        }
        let revert = LuskoWriterKeyPlanner.plan(from: taken.after, to: taken.before)
        if case .success(let plan) = revert {
            suite.expect(plan.applied(to: taken.after) == "I teh ", "\(name): the inverse plan restores the original exactly: \(String(describing: plan.applied(to: taken.after)))")
        } else {
            suite.expect(false, "\(name): the revert must be a key plan")
        }
        suite.expect(taken.changedWords == ["teh"], "\(name): the word is recorded for the session ignore list")
    }

    // MARK: T2 in Automatic: the cached body pass

    private static func terminatorCachedConfusables(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoTerminatorCachedConfusables"
        let settings = LuskoWriterSettings()
        let body = "Its late."
        let cached = LuskoWriterPipelineResult(
            text: "It's late.", edits: [LuskoWriterEdit(range: 0..<3, old: "Its", new: "It's", kind: .confusable)],
            rejected: [], refusedBy: nil, jobs: [], labelAnswer: nil, rulesOnly: false)
        var cache = LuskoWriterFixCache()
        cache.store(cached, for: body, dialect: .enUS)
        var env = LuskoWriterFlowEnvironment(spell: FakeSpell(flagged: [], table: [:]), engine: nil)
        env.cache = cache
        suite.expect(LuskoWriterTerminatorPlanner.plan(shadowText: "Its late. ", settings: settings, env: env, automatic: false) == nil,
                     "\(name): Sentence-end mode does not apply the body pass's confusables")
        let automatic = LuskoWriterTerminatorPlanner.plan(shadowText: "Its late. ", settings: settings, env: env, automatic: true)
        suite.expect(automatic?.fixed == "It's late. " && automatic?.changesWords == true,
                     "\(name): Automatic applies the cached confusable at the sentence end: \(String(describing: automatic?.fixed))")
    }

    // MARK: --writer-eval --mode auto

    private static func falseFixEval(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoFalseFixEval"
        func line(_ id: String, _ text: String) -> LuskoWriterCorpus.Line {
            LuskoWriterCorpus.Line(id: id, category: "correct", text: text, expectEnd: ".", candidate: nil, expectText: nil,
                                   guesses: [:], expectSpans: nil)
        }
        let clean = LuskoWriterAutomatic.evaluate([line("c1", "I went home."), line("c2", "Fine, thanks.")], options: options(),
                                                  spell: FakeSpell(flagged: [], table: [:]), engine: nil)
        suite.expect(clean.lines == 2 && clean.falseFixes == 0 && clean.violations.isEmpty, "\(name): untouched correct text is no false fix")
        suite.expect(clean.boundaries > 0, "\(name): every word boundary was simulated")

        let noisy = LuskoWriterAutomatic.evaluate([line("c1", "I went home."), line("c2", "Fine, thanks.")], options: options(),
                                                  spell: FakeSpell(flagged: ["home"], table: ["home": ["hone"]]), engine: nil)
        suite.expect(noisy.falseFixes == 1 && noisy.falseFixIDs == ["c1"] && noisy.fixesByRules == 1,
                     "\(name): a correct line that Automatic changes is counted: \(noisy)")
        suite.expect(noisy.violations.count == 1, "\(name): 50% is above the 1% threshold and says so")

        let asked = LuskoWriterAutomatic.evaluate([line("c1", "I went home.")], options: options(),
                                                  spell: FakeSpell(flagged: ["home"], table: ["home": ["hone", "hove"]]),
                                                  engine: ScriptedEngine(.text("1")))
        suite.expect(asked.asks == 1 && asked.asksAnswered == 1 && asked.falseFixes == 1 && asked.engineUsed,
                     "\(name): a question answered by the model is counted as a change: \(asked)")
        let rulesOnly = LuskoWriterAutomatic.evaluate([line("c1", "I went home.")], options: options(),
                                                      spell: FakeSpell(flagged: ["home"], table: ["home": ["hone", "hove"]]), engine: nil)
        suite.expect(rulesOnly.asks == 1 && rulesOnly.asksAnswered == 0 && rulesOnly.falseFixes == 0,
                     "\(name): without the model a question changes nothing")
        suite.expect(LuskoWriterAutomatic.evaluate([], options: options(), spell: FakeSpell(), engine: nil).violations
                     == ["no correct lines were scored"], "\(name): an empty set is a failure, not a pass")
    }

    private static func singleGuessNeverWaits(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoSingleGuessNeverWaitsForModel"
        let engine = ScriptedEngine(.text("1"))
        let lines = [LuskoWriterCorpus.Line(id: "f1", category: "correct", text: "teh cat.", expectEnd: ".", candidate: nil,
                                            expectText: nil, guesses: [:], expectSpans: nil)]
        _ = LuskoWriterAutomatic.evaluate(lines, options: options(), spell: FakeSpell(), engine: engine)
        suite.expect(engine.calls == 0, "\(name): a single guess is decided by the rules, the engine is not asked (\(engine.calls) calls)")
    }

    private static func rulesOnlyBudget(_ suite: TestSuite) {
        let name = "LuskoWriterAutoTests.testAutoRulesOnlyBudget"
        let spell = FakeSpell()
        var times = [Double]()
        for _ in 0..<200 {
            let start = ProcessInfo.processInfo.systemUptime
            _ = LuskoWriterAutomatic.plan(line: "I teh ", spell: spell, options: options())
            times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        let p95 = LuskoWriterEval.percentile(times, 0.95)
        // The pure part of the 30 ms budget (§5.4): the spell checker is a fake here, so this measures the planner alone.
        suite.expect(p95 < 30, "\(name): the word decision takes p95 \(String(format: "%.2f", locale: LuskoWriterFormat.posix, p95)) ms, under 30 ms")
    }
}
