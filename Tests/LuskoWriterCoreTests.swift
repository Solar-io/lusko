// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure (an internal design note). STEP 0: the checker is only a hint source.
// A table word needs no checker and a slow checker never drops it; a word the checker accepts alone may still be changed by the
// MODEL (`form` -> `from`), never by the checker's own guess; rare correct words (names, tool names) stay. Expected values are
// HARDCODED. Tests/LuskoWriterCoreMutations.sh breaks each mechanism and names the test that must fail.

import AppKit
import Foundation

enum LuskoWriterCoreTests {
    static let caseNames = [
        "testTableWordSurvivesASlowChecker", "testModelFixesWhatTheCheckerMisses", "testModelCorrectionOfAnAcceptedWord",
        "testRareCorrectWordsStay", "testSessionKeepsOnlyWhatTheFieldAgreesWith", "testSessionFollowsTheFieldNotTheApp",
    ]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterCoreTests"
        suite.run("\(t).testTableWordSurvivesASlowChecker") { tableWordSlowChecker(suite) }
        suite.run("\(t).testModelFixesWhatTheCheckerMisses") { beees(suite) }
        suite.run("\(t).testModelCorrectionOfAnAcceptedWord") { formFrom(suite) }
        suite.run("\(t).testRareCorrectWordsStay") { rareWords(suite) }
        suite.run("\(t).testSessionKeepsOnlyWhatTheFieldAgreesWith") { sessionKept(suite) }
        suite.run("\(t).testSessionFollowsTheFieldNotTheApp") { sessionIdentity(suite) }
        return caseNames.count
    }

    // MARK: fakes

    /// Flags a set of words (in whatever context), accepts the rest, and counts the checker's time on an injected clock.
    final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        /// Words the checker flags in context although each is correct alone.
        var contextFlagged: Set<String>
        var table: [String: [String]]
        var onCall: (() -> Void)?
        private(set) var lookups = 0
        init(flagged: Set<String> = [], contextFlagged: Set<String> = [], table: [String: [String]] = [:]) {
            self.flagged = flagged; self.contextFlagged = contextFlagged; self.table = table
        }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            lookups += 1
            onCall?()
            return LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) || contextFlagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            onCall?()
            return table[LuskoWriterText.substring(text, range).lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { onCall?(); return !flagged.contains(word.lowercased()) }
    }

    final class Engine: LuskoWriterCompleting {
        var answer: String
        private(set) var users = [String]()
        private(set) var systems = [String]()
        init(_ answer: String) { self.answer = answer }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            users.append(request.user); systems.append(request.system)
            return .text(answer)
        }
    }

    static func options(table: Bool) -> LuskoWriterPipelineOptions {
        var o = LuskoWriterPipelineOptions()
        o.bodyPass = false
        o.dictionary.setBuiltInEnabled(table)
        return o
    }

    private static func snapshot() -> LuskoWriterStaleSnapshot { LuskoWriterStaleSnapshot(keyCount: 0, line: "") }

    // MARK: 1. a table word needs no checker, and a slow checker never drops anything

    private static func tableWordSlowChecker(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testTableWordSurvivesASlowChecker"
        var clock = 0.0
        let slow = FakeSpell(flagged: ["beees"], table: ["beees": ["bees", "beers", "beefs"]])
        slow.onCall = { clock += 0.100 }       // every checker call takes 100 ms: five times the old 20 ms skip
        let plan = LuskoWriterAutomatic.plan(line: "Whaat ", spell: slow, options: options(table: true), now: { clock })
        if case .apply(let fix) = plan { suite.expect(fix.fixedLine == "What ", "\(name): Whaat -> What (\(fix.fixedLine))") }
        else { suite.expect(false, "\(name): a table word is fixed whatever the checker's speed (\(plan))") }
        suite.expect(slow.lookups == 0, "\(name): a table word is settled before the checker is asked (\(slow.lookups) lookups)")

        // A word the checker does flag is still acted on when the checker was slow: it becomes the model's question.
        let asked = LuskoWriterAutomatic.plan(line: "I like beees ", spell: slow, options: options(table: false), now: { clock })
        if case .ask(let ask) = asked { suite.expect(ask.options == ["bees", "beers", "beefs"], "\(name): a slow checker still yields the model's question (\(ask.options))") }
        else { suite.expect(false, "\(name): a slow checker no longer drops the word (\(asked))") }
    }

    // MARK: 2. the model fixes what the checker only guesses at

    private static func beees(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testModelFixesWhatTheCheckerMisses"
        let spell = FakeSpell(flagged: ["beees"], table: ["beees": ["beers", "bees", "beefs"]])
        guard case .ask(let ask) = LuskoWriterAutomatic.plan(line: "Whaat is your name. I like beees ", spell: spell, options: options(table: false)) else {
            return suite.expect(false, "\(name): beees is a model question")
        }
        suite.expect(!ask.contextual && ask.options.count == 3, "\(name): three guesses, not contextual")
        let engine = Engine("2")
        let outcome = LuskoWriterAutomatic.pickGuarded(ask, engine: engine, options: options(table: false), spell: spell, snapshot: snapshot)
        suite.expect(outcome.fix?.fixedLine == "Whaat is your name. I like bees ", "\(name): the model's pick is written (\(String(describing: outcome.fix?.fixedLine)))")
        suite.expect(engine.users.count == 1, "\(name): the model was consulted once")
    }

    // MARK: 3. an accepted word the model changes

    private static func formFrom(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testModelCorrectionOfAnAcceptedWord"
        // `form` is a word on its own; in this sentence the checker doubts it and offers `from`.
        let spell = FakeSpell(contextFlagged: ["form"], table: ["form": ["from"]])
        let line = "I got a letter form "
        guard case .ask(let ask) = LuskoWriterAutomatic.plan(line: line, spell: spell, options: options(table: false)) else {
            return suite.expect(false, "\(name): an accepted word the checker doubts goes to the model")
        }
        suite.expect(ask.contextual && ask.options == ["from", "form"], "\(name): the guess and keep (\(ask.options))")
        let engine = Engine("1")
        let fix = LuskoWriterAutomatic.pickGuarded(ask, engine: engine, options: options(table: false), spell: spell, snapshot: snapshot).fix
        suite.expect(fix?.fixedLine == "I got a letter from ", "\(name): form -> from when the model says so (\(String(describing: fix?.fixedLine)))")
        suite.expect(engine.systems.first?.contains("last one is the marked word itself") == true, "\(name): the model is told the last option keeps the word")
        let keep = LuskoWriterAutomatic.pickGuarded(ask, engine: Engine("2"), options: options(table: false), spell: spell, snapshot: snapshot)
        suite.expect(keep.fix == nil && keep.modelCalled, "\(name): the model keeping the word writes nothing")
        suite.expect(LuskoWriterAutomatic.confidentFix(ask, options: options(table: false), spell: spell) == nil,
                     "\(name): without the model the checker's own guess never replaces an accepted word")
        // The checker's own `is` -> `as` (not one hand slip away) is not even a question.
        let stray = FakeSpell(contextFlagged: ["is"], table: ["is": ["as"]])
        suite.expect(LuskoWriterAutomatic.plan(line: "What is ", spell: stray, options: options(table: false)) == .nothing,
                     "\(name): is -> as never reaches the model")
    }

    // MARK: 4. rare correct words stay

    private static func rareWords(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testRareCorrectWordsStay"
        let spell = FakeSpell(flagged: ["ornith", "kubectl", "beatrix"],
                              table: ["ornith": ["ornate", "orchid"], "beatrix": ["bearish", "beatnik"]])
        for line in ["Try Ornith ", "Run kubectl ", "Ask Beatrix ", "I met Beatrix "] {
            let plan = LuskoWriterAutomatic.plan(line: line, spell: spell, options: options(table: true))
            switch plan {
            case .nothing, .skip:
                suite.expect(true, "\(name): \(line) is left alone")
            case .ask(let ask):
                suite.expect(false, "\(name): \(line) became a model question about \(ask.word.text)")
            case .apply(let fix):
                suite.expect(false, "\(name): \(line) was changed to \(fix.fixedLine)")
            }
        }
    }

    // MARK: 5. STEP 2: which keys belong to the field

    private static func sessionKept(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testSessionKeepsOnlyWhatTheFieldAgreesWith"
        typealias R = LuskoWriterSessionReconcile
        suite.expect(R.kept(segment: "then te", fieldTail: "Then ") == "then te",
                     "\(name): a field that trails the keys by two characters keeps them (and the host's capital is folded)")
        suite.expect(R.kept(segment: "old text then ", fieldTail: "Then ") == "then ",
                     "\(name): what was typed before the new field is dropped")
        suite.expect(R.kept(segment: "we saw teh ", fieldTail: "Dear Bob, ") == "",
                     "\(name): keys the field does not hold are foreign: nothing is kept")
        suite.expect(R.kept(segment: "teh ", fieldTail: "") == "teh ",
                     "\(name): an empty field the keys have not reached yet keeps them")
        suite.expect(R.kept(segment: "teh ", fieldTail: nil) == "teh ", "\(name): no text from AX: the keys stand")
        suite.expect(R.kept(segment: "so teh ", fieldTail: "x so teh ") == "so teh ", "\(name): a field that holds all of it keeps all of it")
        suite.expect(R.kept(segment: "teh dog", fieldTail: "Dear Bob, sing") == "", "\(name): one letter in common is not agreement")
        suite.expect(R.kept(segment: "abcdefghijkl", fieldTail: "Z", maxLag: 8) == "", "\(name): more lag than the cap is foreign")
    }

    private static func sessionIdentity(_ suite: TestSuite) {
        let name = "LuskoWriterCoreTests.testSessionFollowsTheFieldNotTheApp"
        let tap = LuskoWriterTapCore(book: LuskoWriterCapabilityBook(), replayer: Mute())
        tap.secureInputProbe = { false }
        var settings = LuskoWriterSettings()
        settings.defaultMode = .automatic
        tap.configure(LuskoWriterTapCore.Config(settings: settings, paused: false, ownBundleID: "x"))
        tap.setFrontmost(bundleID: "com.apple.TextEdit", pid: 10)
        func type(_ text: String) {
            for ch in text {
                var key = LuskoWriterKeyEvent()
                key.keyCode = 200
                key.characters = String(ch)
                _ = tap.process(LuskoWriterRawInput(kind: .keyDown, key: key), secure: false)
            }
        }
        let a = LuskoWriterFieldIdentity(pid: 10, element: 1), b = LuskoWriterFieldIdentity(pid: 10, element: 2)
        type("we saw teh ")
        suite.expect(tap.reconcileSession(identity: a, fieldTail: "We saw teh ") == .newField(kept: "we saw teh "), "\(name): the first look starts a session and keeps the agreeing keys")
        type("dog and ")
        suite.expect(tap.reconcileSession(identity: a, fieldTail: "We saw teh dog and ") == .same, "\(name): the same element is the same session")
        type("then ")
        // A new document appeared with no event: its element differs, and only what was typed since the last look can belong to it.
        suite.expect(tap.reconcileSession(identity: b, fieldTail: "Then ") == .newField(kept: "then "),
                     "\(name): another element drops everything typed before the last look")
        suite.expect(tap.currentLine() == "then ", "\(name): the shadow is what the new field holds (\"\(tap.currentLine())\")")
        // A backspace into the observed part pulls the observed point back: the next change cannot keep text that was deleted.
        type("ab")
        _ = tap.reconcileSession(identity: b, fieldTail: "Then ab")
        var bs = LuskoWriterKeyEvent()
        bs.keyCode = LuskoWriterKeyCode.delete
        _ = tap.process(LuskoWriterRawInput(kind: .keyDown, key: bs), secure: false)
        _ = tap.process(LuskoWriterRawInput(kind: .keyDown, key: bs), secure: false)
        _ = tap.process(LuskoWriterRawInput(kind: .keyDown, key: bs), secure: false)
        type("xy")
        let c = LuskoWriterFieldIdentity(pid: 10, element: 3)
        suite.expect(tap.reconcileSession(identity: c, fieldTail: "Thexy") == .newField(kept: "xy") || tap.currentLine() == "xy",
                     "\(name): text deleted since the last look is not carried into the next field (\"\(tap.currentLine())\")")
        let other = LuskoWriterFieldIdentity(pid: 11, element: 3)
        suite.expect(tap.reconcileSession(identity: other, fieldTail: nil) != .same, "\(name): the same element hash in another app is another field")
    }

    private final class Mute: LuskoWriterKeyReplaying { func post(keyCode: Int, flags: UInt64, characters: String?) {} }
}

/// Test-side readings of `LuskoWriterAX.observe` in the vocabulary the older cases use. A match is an alignment with no key in flight;
/// "lagging" is a field that trails the keys, however far.
extension LuskoWriterAX {
    static func verify(shadowText: String, snapshot: LuskoWriterAXSnapshot, editsFirstCharacter: Bool = false) -> LuskoWriterAXVerification {
        switch observe(shadowText: shadowText, regionStart: 0, snapshot: snapshot, requireLineStart: editsFirstCharacter) {
        case .aligned(let field) where field.lag == 0: return .match
        case .selection: return .mismatch(.selectionNotCollapsed)
        case .unavailable: return .unavailable
        default: return .mismatch(.textDiffers)
        }
    }

    static func isLagging(shadowText: String, snapshot: LuskoWriterAXSnapshot) -> Bool {
        switch observe(shadowText: shadowText, regionStart: 0, snapshot: snapshot) {
        case .aligned(let field): return field.lag > 0
        case .lagging: return true
        default: return false
        }
    }
}
