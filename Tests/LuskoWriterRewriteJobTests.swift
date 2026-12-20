// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3: the automatic sentence rewrite job (`LuskoWriterRewriteJob`) with fakes for the tap, the writer and the engine. Run with
// `./build.sh --test-suite=lusko-writer`. Expected values are HARDCODED. Tests/LuskoWriterRewriteJobMutations.sh breaks each rule and
// names the test that must fail. The real AX field is not touched here (the writer's own tests cover the verified write).

import Foundation

enum LuskoWriterRewriteJobTests {
    static let caseNames = [
        "testLandsWithOneUndoForTheSentence", "testStaleWhenTypedDuringTheModel", "testSupersededJobWritesNothing",
        "testVerificationMismatchWritesNothing", "testWriteFailureCountedNotRetried", "testNeverInsideAnUnfinishedSentence",
        "testKeyboardBusyDefers", "testProfileNotAutoSkips", "testNoEngineIsSilent", "testDictionaryWordProtected",
        "testThreeUndosSuppressTheSentence", "testSuppressionIsPerSentence",
    ]
    static let expectedCases = 12

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterRewriteJobTests"
        suite.run("\(t).testLandsWithOneUndoForTheSentence") { landsWithOneUndo(suite) }
        suite.run("\(t).testStaleWhenTypedDuringTheModel") { staleDuringModel(suite) }
        suite.run("\(t).testSupersededJobWritesNothing") { superseded(suite) }
        suite.run("\(t).testVerificationMismatchWritesNothing") { mismatch(suite) }
        suite.run("\(t).testWriteFailureCountedNotRetried") { writeFailed(suite) }
        suite.run("\(t).testNeverInsideAnUnfinishedSentence") { unfinished(suite) }
        suite.run("\(t).testKeyboardBusyDefers") { busy(suite) }
        suite.run("\(t).testProfileNotAutoSkips") { notAuto(suite) }
        suite.run("\(t).testNoEngineIsSilent") { noEngine(suite) }
        suite.run("\(t).testDictionaryWordProtected") { dictionary(suite) }
        suite.run("\(t).testThreeUndosSuppressTheSentence") { suppressThree(suite) }
        suite.run("\(t).testSuppressionIsPerSentence") { suppressPerSentence(suite) }
        return expectedCases
    }

    // MARK: fakes

    private final class FakeTap: LuskoWriterRewriteTapping {
        var line: String
        var holding = false
        var lastKeyAt: TimeInterval = 0
        var undos: [LuskoWriterUndoRecord] = []
        init(_ line: String) { self.line = line }
        var isHolding: Bool { holding }
        func currentLine() -> String { line }
        func shadowEquals(_ text: String) -> Bool { line == text }
        func replaceShadow(expected: String, with new: String) -> Bool {
            guard line == expected else { return false }
            line = new
            return true
        }
        func storeUndo(_ record: LuskoWriterUndoRecord) { undos.append(record) }
    }

    private final class FakeWriter: LuskoWriterRewriteWriting {
        var lastMismatch: LuskoWriterAXVerification.Reason?
    var lastObservation: LuskoWriterObservation?
        var outcome: LuskoWriterWriteOutcome = .sent(shadowText: "", verifiedAgainstAX: true)
        var calls: [(replacement: String, range: Range<Int>)] = []
        func writeWordByRange(bundleID: String, pid: Int32, shadowText: String, wordRange: Range<Int>, replacement: String,
                              fixedText: String, budget: TimeInterval) -> LuskoWriterWriteOutcome {
            calls.append((replacement, wordRange))
            if case .sent = outcome { return .sent(shadowText: fixedText, verifiedAgainstAX: true) }
            return outcome
        }
        func focusedElementID(pid: Int32, budget: TimeInterval) -> Int? { 7 }
    }

    private final class FakeEngine: LuskoWriterCompleting {
        var reply: String
        var calls = 0
        var users: [String] = []
        /// Runs during the model call, before the answer returns (to simulate typing while the model works).
        var during: (() -> Void)?
        init(reply: String) { self.reply = reply }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            calls += 1
            users.append(request.user)
            during?()
            return .text("<rewrite>" + reply + "</rewrite>")
        }
    }

    private static let improve: LuskoWriterProfile = LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0))
        .first { $0.builtIn == "improve" }!

    private static func input(_ line: String, profile: LuskoWriterProfile? = improve, autoApply: Bool = true,
                              words: Set<String> = []) -> LuskoWriterRewriteJobInput {
        LuskoWriterRewriteJobInput(line: line, bundleID: "com.example.notes", pid: 9, profile: profile, autoApply: autoApply,
                                   dictionaryWords: words)
    }

    private static func job(_ tap: FakeTap, _ writer: FakeWriter, _ suppression: LuskoWriterRewriteSuppression = LuskoWriterRewriteSuppression())
        -> LuskoWriterRewriteJob {
        LuskoWriterRewriteJob(tap: tap, writer: writer, suppression: suppression, now: { 100 })
    }

    /// A stutter: Improve's pre-gate lets it through to the model.
    private static let casual = "Hello there. the the plan works out."
    private static let casualRewrite = "The plan works out."

    // MARK: cases

    private static func landsWithOneUndo(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { true })
        let expected = "Hello there. The plan works out."
        suite.expect(result == .landed(line: expected, sentence: 13..<(13 + casualRewrite.utf16.count), before: "the the plan works out.",
                                       after: casualRewrite),
                     "job: a casual sentence lands as one rewrite (got \(result))")
        suite.expect(writer.calls.count == 1 && writer.calls.first?.range == 13..<36, "job: one AX range write over the sentence only")
        suite.expect(tap.line == expected, "job: the shadow follows the landed text")
        suite.expect(tap.undos.count == 1, "job: exactly one undo record for the whole sentence (got \(tap.undos.count))")
        if let undo = tap.undos.first {
            suite.expect(undo.before == casual && undo.after == expected, "job: one Cmd-Z restores the whole line as typed")
            suite.expect(undo.sentenceKey == LuskoWriterRewriteSuppression.key(for: "the the plan works out."), "job: the undo carries the sentence key")
        }
    }

    private static func staleDuringModel(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        engine.during = { tap.line += "k" }  // a key typed while the model works
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("stale"), "stale: a key typed during the model drops the answer (got \(result))")
        suite.expect(writer.calls.isEmpty && tap.undos.isEmpty, "stale: nothing is written and no undo is stored")
    }

    private static func superseded(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { false })
        suite.expect(result == .skipped("stale") && writer.calls.isEmpty, "superseded: a job whose token is stale writes nothing (got \(result))")
    }

    private static func mismatch(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        writer.outcome = .abortedMismatch
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("field-mismatch"), "verification: a field that is not the buffer is a counted skip (got \(result))")
        suite.expect(tap.line == casual && tap.undos.isEmpty, "verification: the shadow and the undo book are untouched")
    }

    private static func writeFailed(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        writer.outcome = .failed(.axWriteRejected)
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("write-failed") && writer.calls.count == 1, "write: a rejected write is counted once, never retried (got \(result))")
        suite.expect(tap.line == casual && tap.undos.isEmpty, "write: nothing is recorded as landed")
    }

    private static func unfinished(_ suite: TestSuite) {
        let line = "Hello there. hey whats"
        let tap = FakeTap(line), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        let result = job(tap, writer).run(input(line), engine: engine, isCurrent: { true })
        suite.expect(result == .silent && engine.calls == 0, "unfinished: a sentence still being typed is never rewritten (got \(result))")
    }

    private static func busy(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        tap.holding = true
        let result = job(tap, writer).run(input(casual), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("keyboard-busy") && engine.calls == 0, "busy: a held key defers the rewrite (got \(result))")
    }

    private static func notAuto(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        let result = job(tap, writer).run(input(casual, autoApply: false), engine: engine, isCurrent: { true })
        // Decision 9: without auto-apply the rewrite is an OFFER (stored, not written); see LuskoWriterOfferTests.
        if case .offered = result {} else { suite.expect(false, "profile: a profile without auto-apply gets an offer (got \(result))") }
        suite.expect(writer.calls.isEmpty && tap.undos.isEmpty && tap.line == casual, "profile: a profile without auto-apply never writes")
    }

    private static func noEngine(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter()
        let result = job(tap, writer).run(input(casual), engine: nil, isCurrent: { true })
        suite.expect(result == .silent && writer.calls.isEmpty, "engine: no ready engine is silent, rules only carry on (got \(result))")
    }

    private static func dictionary(_ suite: TestSuite) {
        // A lowercase invented word: masking does not protect it by shape, only by the dictionary.
        let line = "Hello there. the the zyxgrok plan works out."
        let tap = FakeTap(line), writer = FakeWriter(), engine = FakeEngine(reply: "The zyxgrok plan works out.")
        _ = job(tap, writer).run(input(line, words: ["zyxgrok"]), engine: engine, isCurrent: { true })
        suite.expect(engine.users.count == 1 && !(engine.users.first ?? "").contains("zyxgrok"),
                     "dictionary: a dictionary word is masked before the model sees it (G9)")
    }

    private static func suppressThree(_ suite: TestSuite) {
        let suppression = LuskoWriterRewriteSuppression()
        let key = LuskoWriterRewriteSuppression.key(for: "the the plan works out.")
        suppression.recordUndo(key)
        suppression.recordUndo(key)
        suite.expect(!suppression.isSuppressed(key), "suppression: two undos do not suppress")
        let third = suppression.recordUndo(key)
        suite.expect(third && suppression.isSuppressed(key), "suppression: the third undo suppresses the sentence")
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: casualRewrite)
        let result = job(tap, writer, suppression).run(input(casual), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("suppressed") && engine.calls == 0, "suppression: a suppressed sentence is never sent to the model (got \(result))")
    }

    private static func suppressPerSentence(_ suite: TestSuite) {
        let suppression = LuskoWriterRewriteSuppression()
        let key = LuskoWriterRewriteSuppression.key(for: "the the plan works out.")
        for _ in 0..<3 { suppression.recordUndo(key) }
        let other = LuskoWriterRewriteSuppression.key(for: "something else entirely.")
        suite.expect(!suppression.isSuppressed(other), "suppression: other sentences are unaffected")
        suite.expect(LuskoWriterRewriteSuppression.key(for: "a") != LuskoWriterRewriteSuppression.key(for: "b"), "suppression: keys differ for different sentences")
    }
}
