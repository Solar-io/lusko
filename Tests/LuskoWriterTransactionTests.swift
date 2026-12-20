// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure, STEP 3: the write transaction. The ONE place that decides whether the field and the keys agree
// (`LuskoWriterAX.observe`), write coordinates taken from the field, a read-back that corrects the shadow, and blame only for a write that was
// really made and failed. Expected values are HARDCODED. Tests/LuskoWriterCoreMutations.sh breaks each mechanism and names the case.
//
// What this cannot show: how a real app behaves while it is slow. The simulated host (Tests/LuskoWriterHostSimTests.swift) and the live
// harness do.

import AppKit
import Foundation

enum LuskoWriterTransactionTests {
    static let caseNames = [
        "testObservationVerdicts", "testWriteCoordinatesComeFromTheField", "testAKeyPlanThatDoesNotLandIsTheAppsFault",
        "testShadowIsCorrectedFromTheReadBack", "testALateAnswerIsRetriedOnce", "testAHostRewriteIsReportedNotFought",
    ]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterTransactionTests"
        suite.run("\(t).testObservationVerdicts") { verdicts(suite) }
        suite.run("\(t).testWriteCoordinatesComeFromTheField") { coordinates(suite) }
        suite.run("\(t).testAKeyPlanThatDoesNotLandIsTheAppsFault") { notLanded(suite) }
        suite.run("\(t).testShadowIsCorrectedFromTheReadBack") { shadowCorrected(suite) }
        suite.run("\(t).testALateAnswerIsRetriedOnce") { lateAnswer(suite) }
        suite.run("\(t).testAHostRewriteIsReportedNotFought") { hostRewrite(suite) }
        return caseNames.count
    }

    private typealias Field = LuskoWriterManualTests.FakeField
    private static let app = "com.apple.TextEdit"

    /// Applies a key plan to a fake field the way a host would: backspaces, then the text. `capitalise` makes the host capitalise what it types.
    private final class HostPoster: LuskoWriterKeyPoster {
        let field: Field
        var lands = true
        var capitalise = false
        private(set) var plans = [LuskoWriterKeyPlan]()
        init(_ field: Field) { self.field = field }
        func post(_ plan: LuskoWriterKeyPlan) -> Bool {
            plans.append(plan)
            guard lands else { return true }
            for _ in 0..<plan.deleteCount where field.selection.location > 0 {
                let r = field.text.rangeOfComposedCharacterSequence(at: field.selection.location - 1)
                field.text.replaceCharacters(in: r, with: "")
                field.selection = NSRange(location: r.location, length: 0)
            }
            let typed = capitalise ? plan.insert.prefix(1).uppercased() + plan.insert.dropFirst() : plan.insert
            field.text.replaceCharacters(in: field.selection, with: typed)
            field.selection = NSRange(location: field.selection.location + (typed as NSString).length, length: 0)
            return true
        }
    }

    private final class Time { var now = 0.0 }

    /// A writer on a clock that only moves when the writer sleeps (or a field's request advances it), so a wait always ends.
    private static func writer(_ field: Field, poster: LuskoWriterKeyPoster, book: LuskoWriterCapabilityBook = LuskoWriterCapabilityBook(),
                               time: Time = Time()) -> LuskoWriterWriter {
        let w = LuskoWriterWriter(ax: LuskoWriterAX(backend: field, clock: { time.now }), poster: poster, book: book)
        w.sleep = { time.now += $0 }
        return w
    }

    private static func snapshot(_ before: String, caret: Int? = nil, selection: Int = 0, nilText: Bool = false) -> LuskoWriterAXSnapshot {
        LuskoWriterAXSnapshot(element: NSObject(), selection: NSRange(location: caret ?? before.utf16.count, length: selection),
                              characterCount: before.utf16.count, beforeCaret: nilText ? nil : before)
    }

    // MARK: 1. the one verdict

    private static func verdicts(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testObservationVerdicts"
        func observe(_ shadow: String, at start: Int = 0, word: Range<Int>? = nil, _ snap: LuskoWriterAXSnapshot, line: Bool = false) -> LuskoWriterObservation {
            LuskoWriterAX.observe(shadowText: shadow, regionStart: start, wordRange: word, snapshot: snap, requireLineStart: line)
        }
        if case .aligned(let f) = observe("we saw teh ", at: 7, snapshot("We saw teh ")) {
            suite.expect(f.lag == 0 && f.start == 7 && f.length == 4 && f.text == "teh " && f.caret == 11, "\(name): aligned in the field's own coordinates (\(f))")
        } else { suite.expect(false, "\(name): the host's capital is typography, not disagreement") }
        if case .aligned(let f) = observe("we saw teh d", at: 7, snapshot("We saw teh ")) {
            suite.expect(f.lag == 1 && f.length == 4, "\(name): a field one key behind is aligned with lag 1 (\(f))")
        } else { suite.expect(false, "\(name): lag 1") }
        suite.expect(observe("we saw teh ", at: 7, word: 7..<10, snapshot("We saw the ")) == .hostRewrote("the"),
                     "\(name): the host made another word of it: reported, with what it made")
        suite.expect(observe("we saw teh dog and cat ", at: 7, snapshot("We saw te")) == .lagging, "\(name): the field holds the start of the region, more keys behind than the allowance: lagging")
        suite.expect(observe("we saw teh ", at: 7, snapshot("")) == .lagging, "\(name): an empty field has not been reached yet: waiting is harmless")
        suite.expect(observe("we saw teh ", at: 7, snapshot("Dear Bob, ")) == .foreign, "\(name): other text is foreign")
        suite.expect(observe("we saw teh ", at: 7, snapshot("We saw teh ", selection: 3)) == .selection, "\(name): a selection is not a caret")
        suite.expect(observe("we saw teh ", at: 7, snapshot("", nilText: true)) == .unavailable, "\(name): no text from the app is unavailable")
        suite.expect(observe("so, \u{201C}teh\u{201D} ", at: 3, snapshot("So, \"teh\" ")) != .foreign, "\(name): curly quotes are typography")
        // A capital fix at the start of the line needs a line start behind it.
        suite.expect(observe("what is it", snapshot("ok\nwhat is it", caret: 13), line: true) != .foreign, "\(name): a line break before the line is fine")
        suite.expect(observe("what is it", snapshot("ok what is it", caret: 13), line: true) == .foreign, "\(name): text before the line, no line break: not a line start")
    }

    // MARK: 2. coordinates from the field

    private static func coordinates(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testWriteCoordinatesComeFromTheField"
        // The keys typed three dots; the host holds one ellipsis character. The backspace count is what the FIELD holds over the region.
        let field = Field("so teh\u{2026}")
        let poster = HostPoster(field)
        let outcome = writer(field, poster: poster).writeKeyPlan(bundleID: app, pid: 5, shadowText: "so teh...", fixedText: "so the...")
        suite.expect(poster.plans.count == 1 && poster.plans[0].deleteCount == 3,
                     "\(name): three characters back (the field's \"eh\u{2026}\"), not five (the keys' \"eh...\"): \(poster.plans.map(\.deleteCount))")
        suite.expect(outcome == .sent(shadowText: "so the...", verifiedAgainstAX: true), "\(name): sent (\(outcome))")
    }

    // MARK: 3. a write that did not land is the app's fault

    private static func notLanded(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testAKeyPlanThatDoesNotLandIsTheAppsFault"
        let field = Field("so teh ")
        let poster = HostPoster(field)
        poster.lands = false
        let book = LuskoWriterCapabilityBook()
        let outcome = writer(field, poster: poster, book: book).writeKeyPlan(bundleID: app, pid: 5, shadowText: "so teh ", fixedText: "so the ", readBack: true)
        suite.expect(outcome == .failed(.axReadbackMismatch), "\(name): the host never took the keys: a failed write (\(outcome))")
        suite.expect(book.capability(for: app).failures.last?.reason == .axReadbackMismatch, "\(name): and it counts")
        // Without the read-back (the Return hold has no time for it) the same write is simply sent.
        let blind = writer(Field("so teh "), poster: HostPoster(field), book: LuskoWriterCapabilityBook())
            .writeKeyPlan(bundleID: app, pid: 5, shadowText: "so teh ", fixedText: "so the ")
        suite.expect(blind == .sent(shadowText: "so the ", verifiedAgainstAX: true), "\(name): no read-back asked, none done (\(blind))")
    }

    // MARK: 4. the shadow follows the field

    private static func shadowCorrected(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testShadowIsCorrectedFromTheReadBack"
        let field = Field("Teh")         // the host capitalised the first letter on its own
        let poster = HostPoster(field)
        let outcome = writer(field, poster: poster).writeKeyPlan(bundleID: app, pid: 5, shadowText: "teh", fixedText: "the", readBack: true)
        suite.expect(outcome == .sent(shadowText: "The", verifiedAgainstAX: true) && field.text as String == "The",
                     "\(name): the shadow afterwards is what the field holds, capital and all (\(outcome), \"\(field.text)\")")
    }

    // MARK: 5. a late answer

    private static func lateAnswer(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testALateAnswerIsRetriedOnce"
        let time = Time()
        let field = Field("so teh ")
        var requests = 0
        // The first look is slow (each of its requests takes 120 ms): it times out. The app then answers at once.
        field.onRequest = { requests += 1; if requests <= 2 { time.now += 0.12 } }
        let poster = HostPoster(field)
        let book = LuskoWriterCapabilityBook()
        let w = writer(field, poster: poster, book: book, time: time)
        let outcome = w.writeKeyPlan(bundleID: app, pid: 5, shadowText: "so teh ", fixedText: "so the ", budget: LuskoWriterWriter.patience)
        suite.expect(outcome == .sent(shadowText: "so the ", verifiedAgainstAX: true), "\(name): the fix waits out a slow first answer (\(outcome))")
        suite.expect(book.capability(for: app).failures.isEmpty, "\(name): and a late answer is nobody's failure")
        // An app that never answers in time: stopped without a write and without blame.
        let time2 = Time()
        let dead = Field("so teh ")
        dead.onRequest = { time2.now += 0.3 }
        let book2 = LuskoWriterCapabilityBook()
        let poster2 = HostPoster(dead)
        let w2 = writer(dead, poster: poster2, book: book2, time: time2)
        let gaveUp = w2.writeKeyPlan(bundleID: app, pid: 5, shadowText: "so teh ", fixedText: "so the ", budget: LuskoWriterWriter.patience)
        suite.expect(gaveUp == .abortedTimeout && poster2.plans.isEmpty && book2.capability(for: app).failures.isEmpty,
                     "\(name): a host that never answers gets nothing written and nothing counted (\(gaveUp))")
    }

    // MARK: 6. the host got there first

    private static func hostRewrite(_ suite: TestSuite) {
        let name = "LuskoWriterTransactionTests.testAHostRewriteIsReportedNotFought"
        let field = Field("We saw the dog ")
        let book = LuskoWriterCapabilityBook()
        let w = writer(field, poster: HostPoster(field), book: book)
        let outcome = w.writeWordByRange(bundleID: app, pid: 5, shadowText: "we saw teh dog ", wordRange: 7..<10, replacement: "the", fixedText: "we saw the dog ")
        suite.expect(outcome == .abortedMismatch && w.lastObservation == .hostRewrote("the") && field.text as String == "We saw the dog ",
                     "\(name): the host already made the word: nothing written, and it says so (\(outcome), \(String(describing: w.lastObservation)))")
        suite.expect(book.capability(for: app).failures.isEmpty && !book.isDowngraded(app), "\(name): nothing is counted")
    }
}
