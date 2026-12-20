// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3, decision 9: larger changes ask first. The offer lifecycle (`LuskoWriterOfferBook`), the offer-first job, the accept key
// plan and the defaults, with fakes for the tap, the writer and the engine and a hand-set clock. Run with
// `./build.sh --test-suite=lusko-writer`. Expected values are HARDCODED. The real pill, the real hot key and the real AX field are
// NOT touched here (solar.io's live proof covers them).

import Foundation

enum LuskoWriterOfferTests {
    static let expectedCases = 16

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterOfferTests"
        suite.run("\(t).testOfferIsStoredNotWritten") { storedNotWritten(suite) }
        suite.run("\(t).testAcceptAppliesExactlyOnceWithOneUndo") { acceptOnce(suite) }
        suite.run("\(t).testStaleOfferIsNotApplied") { staleAtAccept(suite) }
        suite.run("\(t).testTypingDuringTheModelMakesNoOffer") { staleBeforeOffer(suite) }
        suite.run("\(t).testExpiryEndsTheOfferAfterEightSeconds") { expiry(suite) }
        suite.run("\(t).testOfferHoldsForTheNoteSetting") { holdsForSetting(suite) }
        suite.run("\(t).testEveryDismissalKindClearsTheOffer") { dismissalKinds(suite) }
        suite.run("\(t).testDismissedOrExpiredSentenceIsNotReoffered") { noReoffer(suite) }
        suite.run("\(t).testThreeDismissalsOfOneKindSuppressTheApp") { suppression(suite) }
        suite.run("\(t).testOnePendingOfferAtATime") { onePending(suite) }
        suite.run("\(t).testAcceptKeyIsSwallowedOnlyWhilePending") { swallow(suite) }
        suite.run("\(t).testBlockedFieldsGetNoOffer") { blocked(suite) }
        suite.run("\(t).testAutoApplyDefaultsOffForEveryProfile") { defaultsOff(suite) }
        suite.run("\(t).testAutoApplyOnStillLandsWithoutAnOffer") { autoOn(suite) }
        suite.run("\(t).testStatusCountsAndCodes") { statusCounts(suite) }
        suite.run("\(t).testPreviewAndKeyName") { preview(suite) }
        suite.run("\(t).testThreeUndosStillSuppressInOfferMode") { undoSuppression(suite) }
        return expectedCases
    }

    // MARK: fakes

    private final class Clock { var t: TimeInterval = 100 }

    private final class FakeTap: LuskoWriterRewriteTapping {
        var line: String
        var undos: [LuskoWriterUndoRecord] = []
        init(_ line: String) { self.line = line }
        var isHolding: Bool { false }
        var lastKeyAt: TimeInterval { 0 }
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
        var calls = 0
        func writeWordByRange(bundleID: String, pid: Int32, shadowText: String, wordRange: Range<Int>, replacement: String,
                              fixedText: String, budget: TimeInterval) -> LuskoWriterWriteOutcome {
            calls += 1
            return .sent(shadowText: fixedText, verifiedAgainstAX: true)
        }
        func focusedElementID(pid: Int32, budget: TimeInterval) -> Int? { 7 }
    }

    private final class FakeEngine: LuskoWriterCompleting {
        var reply: String
        var calls = 0
        var during: (() -> Void)?
        init(reply: String) { self.reply = reply }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            calls += 1
            during?()
            return .text("<rewrite>" + reply + "</rewrite>")
        }
    }

    private static let improve = LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0)).first { $0.builtIn == "improve" }!
    private static let casual = "Hello there. the the plan works out."
    private static let rewrite = "The plan works out."
    private static let expected = "Hello there. The plan works out."

    private final class Rig {
        let clockRef: Clock
        let tap: FakeTap
        let writer: FakeWriter
        let engine = FakeEngine(reply: LuskoWriterOfferTests.rewrite)
        let book: LuskoWriterOfferBook
        let job: LuskoWriterRewriteJob
        init(line: String = LuskoWriterOfferTests.casual) {
            let clock = Clock()
            let tap = FakeTap(line), writer = FakeWriter()
            let book = LuskoWriterOfferBook(now: { clock.t })
            self.clockRef = clock
            self.tap = tap
            self.writer = writer
            self.book = book
            self.job = LuskoWriterRewriteJob(tap: tap, writer: writer, suppression: LuskoWriterRewriteSuppression(), offers: book,
                                             now: { clock.t })
        }
        func run(_ line: String? = nil, bundle: String = "com.example.notes", autoApply: Bool = false, block: String? = nil)
            -> LuskoWriterRewriteJobResult {
            if let line { tap.line = line }
            return job.run(LuskoWriterRewriteJobInput(line: tap.line, bundleID: bundle, pid: 9, profile: LuskoWriterOfferTests.improve,
                                                       autoApply: autoApply, dictionaryWords: [], offerBlock: block),
                           engine: engine, isCurrent: { true })
        }
    }

    // MARK: cases

    private static func storedNotWritten(_ suite: TestSuite) {
        let rig = Rig()
        let result = rig.run()
        guard case .offered(let offer) = result else { return suite.expect(false, "offer: a gate-passing rewrite is offered, not written (got \(result))") }
        suite.expect(rig.writer.calls == 0 && rig.tap.line == casual && rig.tap.undos.isEmpty, "offer: nothing is written, no shadow change, no undo record")
        suite.expect(offer.range == 13..<36 && offer.original == "the the plan works out." && offer.rewritten == rewrite
                     && offer.profileID == improve.id && offer.line == casual && offer.bundleID == "com.example.notes",
                     "offer: sentence range, original, rewritten text, profile and the line are held")
        suite.expect(offer.expiresAt == 108, "offer: expires 8 s after it is presented (got \(offer.expiresAt))")
        suite.expect(rig.book.pending == offer && rig.book.counters.shown == 1, "offer: it is the book's pending offer and counts as shown")
    }

    private static func acceptOnce(_ suite: TestSuite) {
        let rig = Rig()
        _ = rig.run()
        guard let offer = rig.book.takeForAccept() else { return suite.expect(false, "accept: a pending offer can be taken") }
        suite.expect(rig.book.takeForAccept() == nil && rig.book.pending == nil, "accept: a second accept finds nothing (exactly once)")
        let result = rig.job.apply(offer)
        suite.expect(result == .landed(line: expected, sentence: 13..<(13 + rewrite.utf16.count), before: "the the plan works out.", after: rewrite),
                     "accept: the offer lands through the verified write (got \(result))")
        suite.expect(rig.writer.calls == 1 && rig.tap.line == expected, "accept: exactly one AX range write, shadow follows")
        suite.expect(rig.tap.undos.count == 1 && rig.tap.undos.first?.before == casual && rig.tap.undos.first?.after == expected,
                     "accept: ONE undo record restores the whole sentence")
        suite.expect(rig.book.counters.accepted == 1 && rig.book.counters.dismissed == 0, "accept: counted as accepted")
    }

    private static func staleAtAccept(_ suite: TestSuite) {
        let rig = Rig()
        _ = rig.run()
        rig.tap.line += " and"  // typed after the offer appeared
        guard let offer = rig.book.takeForAccept() else { return suite.expect(false, "stale: offer pending") }
        let result = rig.job.apply(offer)
        suite.expect(result == .skipped("stale") && rig.writer.calls == 0 && rig.tap.undos.isEmpty,
                     "stale: an offer for text that moved on is dropped, nothing written (got \(result))")
    }

    private static func staleBeforeOffer(_ suite: TestSuite) {
        let rig = Rig()
        rig.engine.during = { rig.tap.line += "k" }
        let result = rig.run()
        suite.expect(result == .skipped("stale") && rig.book.pending == nil && rig.book.counters.shown == 0,
                     "stale: typing while the model works makes no offer (got \(result))")
    }

    private static func expiry(_ suite: TestSuite) {
        let rig = Rig()
        _ = rig.run()
        rig.clockRef.t = 107.9
        suite.expect(!rig.book.expireIfDue() && rig.book.isPending, "expiry: still pending at 7.9 s")
        rig.clockRef.t = 108
        suite.expect(rig.book.expireIfDue() && rig.book.pending == nil && rig.book.counters.dismissed == 1, "expiry: gone at 8 s, counted as dismissed")
        let again = Rig()
        _ = again.run()
        again.clockRef.t = 120
        suite.expect(again.book.takeForAccept() == nil, "expiry: an overdue offer cannot be accepted")
    }

    /// The offer stays for the "Note stays for" setting (the same time as a Fixed note), not a fixed 8 s.
    private static func holdsForSetting(_ suite: TestSuite) {
        let name = "LuskoWriterOfferTests.testOfferHoldsForTheNoteSetting"
        var clock: TimeInterval = 100
        let book = LuskoWriterOfferBook(now: { clock })
        let offer = LuskoWriterPendingOffer(bundleID: "com.example.notes", pid: 9, line: "a b c.", range: 0..<6, original: "a b c.",
                                            rewritten: "A b c.", profileID: "improve", key: "k")
        _ = book.present(offer, lifetime: 12)
        clock = 111.9
        suite.expect(!book.expireIfDue() && book.isPending, "\(name): still up at 11.9 s with a 12 s setting")
        clock = 112
        suite.expect(book.expireIfDue() && !book.isPending, "\(name): gone at 12 s")
    }

    private static func dismissalKinds(_ suite: TestSuite) {
        suite.expect(LuskoWriterOfferDismissal.allCases.count == 6, "dismissal: six kinds (typed, caret, click, focus, expired, escape)")
        for kind in LuskoWriterOfferDismissal.allCases {
            let rig = Rig()
            _ = rig.run()
            suite.expect(rig.book.dismiss(kind) != nil && rig.book.pending == nil && rig.book.takeForAccept() == nil,
                         "dismissal: \(kind.rawValue) clears the offer and it cannot then be accepted")
            suite.expect(rig.book.dismiss(kind) == nil, "dismissal: \(kind.rawValue) with nothing pending does nothing")
        }
        suite.expect(LuskoWriterOfferDismissal.forKey(code: 53) == .escape && LuskoWriterOfferDismissal.forKey(code: 123) == .caretMove
                     && LuskoWriterOfferDismissal.forKey(code: 126) == .caretMove && LuskoWriterOfferDismissal.forKey(code: 0) == .typed,
                     "dismissal: Escape is explicit, arrows move the caret, any other key is typing")
    }

    private static func noReoffer(_ suite: TestSuite) {
        // Typing past an offer is not a no (guard audit E4): the sentence may be offered again.
        let typedPast = Rig()
        _ = typedPast.run()
        typedPast.book.dismiss(.typed)
        if case .offered = typedPast.run(casual) {} else { suite.expect(false, "no re-offer: a sentence typed past is not blocked") }
        let rig = Rig()
        _ = rig.run()
        rig.book.dismiss(.escape)
        rig.engine.calls = 0
        let again = rig.run(casual)
        suite.expect(again == .skipped("offer-dismissed") && rig.engine.calls == 0, "no re-offer: a sentence the writer said no to (Escape) is not offered again, no model call (got \(again))")
        let other = rig.run("Hello there. the the cat sat down.")
        if case .offered = other {} else { suite.expect(false, "no re-offer: a different sentence is still offered (got \(other))") }
        rig.clockRef.t = 200
        rig.book.expireIfDue()
        suite.expect(rig.run("Hello there. the the cat sat down.") == .skipped("offer-dismissed"), "no re-offer: an expired sentence is not offered again either")
    }

    private static func suppression(_ suite: TestSuite) {
        let rig = Rig()
        let lines = ["Hello there. the the plan works out.", "Hello there. the the cat sat down.", "Hello there. the the dog ran home.",
                     "Hello there. the the bus came late."]
        for line in lines.prefix(3) {
            let r = rig.run(line)
            guard case .offered = r else { return suite.expect(false, "suppression: offer expected for \(line) (got \(r))") }
            rig.book.dismiss(.escape)
        }
        rig.engine.calls = 0
        let fourth = rig.run(lines[3])
        suite.expect(fourth == .skipped("offer-app-suppressed") && rig.engine.calls == 0, "suppression: three Escapes stop offers in that app (got \(fourth))")
        if case .offered = rig.run(lines[3], bundle: "com.example.mail") {} else { suite.expect(false, "suppression: other apps are unaffected") }
        // mixed kinds never reach the limit
        let mixed = Rig()
        for (line, kind) in zip(lines.prefix(3), [LuskoWriterOfferDismissal.typed, .click, .typed]) {
            _ = mixed.run(line)
            mixed.book.dismiss(kind)
        }
        if case .offered = mixed.run(lines[3]) {} else { suite.expect(false, "suppression: typed, click, typed is not three of a kind") }
        // Guard audit E4: typing past an offer is not a rejection, however often it happens. Only Escape counts.
        let typedPast = Rig()
        let typedLines = ["Hello there. the the plan works out.", "Hello there. the the cat sat down.", "Hello there. the the dog ran home.",
                          "Hello there. the the bus came late.", "Hello there. the the car broke down."]
        for (line, kind) in zip(typedLines.prefix(4), [LuskoWriterOfferDismissal.typed, .typed, .typed, .click]) {
            let r = typedPast.run(line)
            guard case .offered = r else { return suite.expect(false, "suppression: typed past, offer expected for \(line) (got \(r))") }
            typedPast.book.dismiss(kind)
        }
        if case .offered = typedPast.run(typedLines[4]) {} else { suite.expect(false, "suppression: typing past or clicking away four times does not switch offers off") }
    }

    private static func onePending(_ suite: TestSuite) {
        let rig = Rig()
        _ = rig.run()
        rig.engine.calls = 0
        let second = rig.run("Hello there. the the cat sat down.")
        suite.expect(second == .skipped("offer-pending") && rig.engine.calls == 0 && rig.book.counters.shown == 1,
                     "pending: a second offer is refused while one is up (got \(second))")
    }

    private static func swallow(_ suite: TestSuite) {
        let option = LuskoWriterHotkeyBinding.chord(LuskoWriterDefaults.defaultAcceptHotkey)
        suite.expect(LuskoWriterOfferKeyPlan.plan(binding: option, pending: false) == .none, "accept key: nothing registered with no offer pending (passes through)")
        suite.expect(LuskoWriterOfferKeyPlan.plan(binding: option, pending: true).chord == LuskoWriterDefaults.defaultAcceptHotkey,
                     "accept key: the chord is registered while an offer is pending")
        suite.expect(LuskoWriterOfferKeyPlan.plan(binding: .doubleTap(.option), pending: false) == .none
                     && LuskoWriterOfferKeyPlan.plan(binding: .doubleTap(.option), pending: true).doubleTap == .option,
                     "accept key: a double tap is armed only while pending")
        suite.expect(LuskoWriterOfferKeyPlan.plan(binding: .none, pending: true) == .none, "accept key: unbound stays unbound")
        suite.expect(LuskoWriterDefaults.defaultAcceptHotkey == GlobalShortcut(keyCode: 48, modifiers: [.option]), "accept key: default is Option-Tab")
        suite.expect(LuskoWriterHotkeyConflicts.defaults()[.accept] == option, "accept key: the hotkey layer defaults to Option-Tab")
        var clash = LuskoWriterHotkeyConflicts.defaults()
        clash[.rewrite] = option
        suite.expect(LuskoWriterHotkeyConflicts.collisions(clash).contains { $0.0 == .rewrite && $0.1 == .accept },
                     "accept key: the conflict check covers it")
        suite.expect(LuskoWriterHotkeyBinding(storage: LuskoWriterHotkeyBinding.doubleTap(.shift).storageValue) == .doubleTap(.shift),
                     "accept key: a double tap round-trips through storage")
    }

    private static func blocked(_ suite: TestSuite) {
        suite.expect(LuskoWriterOfferGate.block(excluded: true, secureInput: false, composing: false) == "excluded-app", "gate: excluded app")
        suite.expect(LuskoWriterOfferGate.block(excluded: false, secureInput: true, composing: false) == "secure-field", "gate: secure field")
        suite.expect(LuskoWriterOfferGate.block(excluded: false, secureInput: false, composing: true) == "ime-composing", "gate: IME composition")
        suite.expect(LuskoWriterOfferGate.block(excluded: false, secureInput: false, composing: nil) == nil
                     && LuskoWriterOfferGate.block(excluded: false, secureInput: false, composing: false) == nil, "gate: otherwise allowed")
        for code in ["excluded-app", "secure-field", "ime-composing"] {
            let rig = Rig()
            let result = rig.run(block: code)
            suite.expect(result == .skipped(code) && rig.engine.calls == 0 && rig.book.pending == nil && rig.book.counters.lastSkip == code,
                         "gate: \(code) makes no offer and no model call (got \(result))")
        }
    }

    private static func defaultsOff(_ suite: TestSuite) {
        let profiles = LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0))
        suite.expect(!profiles.isEmpty, "defaults: there are built-in profiles to check")
        for profile in profiles {
            suite.expect(!LuskoWriterStrikeSentence.autoApplies(profile, setting: nil), "defaults: \(profile.name) does not apply without a key")
            suite.expect(!profile.autoApply, "defaults: \(profile.name) is stored with autoApply off")
        }
        let suiteName = "vorss.tests.lusko-writer.offer.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suiteName)!
        store.removePersistentDomain(forName: suiteName)
        let loaded = LuskoWriterSettings.load(from: store)
        suite.expect(loaded.rewriteAutoApply.isEmpty && loaded.hotkeyBindings[.accept] == .chord(LuskoWriterDefaults.defaultAcceptHotkey),
                     "defaults: fresh settings have no auto-apply switch on and Option-Tab to accept")
        store.set(LuskoWriterHotkeyBinding.doubleTap(.control).storageValue, forKey: LuskoWriterDefaults.acceptHotkeyKey)
        suite.expect(LuskoWriterSettings.load(from: store).hotkeyBindings[.accept] == .doubleTap(.control), "defaults: the accept key is configurable")
        store.removePersistentDomain(forName: suiteName)
        suite.expect(LuskoWriterStrings.autoApplyDetail.contains("larger changes"), "defaults: the switch caption says larger changes ask first")
    }

    private static func autoOn(_ suite: TestSuite) {
        let rig = Rig()
        let result = rig.run(autoApply: true)
        suite.expect(result == .landed(line: expected, sentence: 13..<(13 + rewrite.utf16.count), before: "the the plan works out.", after: rewrite)
                     && rig.book.counters.shown == 0 && rig.writer.calls == 1,
                     "auto on: the per-profile switch still applies without an offer (got \(result))")
    }

    private static func statusCounts(_ suite: TestSuite) {
        let rig = Rig()
        _ = rig.run()
        _ = rig.book.takeForAccept()
        _ = rig.run("Hello there. the the cat sat down.")
        rig.book.dismiss(.escape)
        _ = rig.run("Hello there. the the cat sat down.")  // dismissed -> skip code
        let c = rig.book.counters
        suite.expect(c.shown == 2 && c.accepted == 1 && c.dismissed == 1 && c.lastSkip == "offer-dismissed",
                     "status: shown 2, accepted 1, dismissed 1, last skip offer-dismissed (got \(c))")
        var status = LuskoWriterScriptReply.Status()
        status.offersShown = 2; status.offersAccepted = 1; status.offersDismissed = 1; status.lastOfferSkip = "offer-dismissed"
        let object = (try? JSONSerialization.jsonObject(with: Data(LuskoWriterScriptReply.statusJSON(status).utf8))) as? [String: Any]
        suite.expect(object?["offersShown"] as? Int == 2 && object?["offersAccepted"] as? Int == 1 && object?["offersDismissed"] as? Int == 1
                     && object?["lastOfferSkip"] as? String == "offer-dismissed", "status: `writer status` reports the offer counts and the skip code")
        let empty = (try? JSONSerialization.jsonObject(with: Data(LuskoWriterScriptReply.statusJSON(LuskoWriterScriptReply.Status()).utf8))) as? [String: Any]
        suite.expect(empty?["lastOfferSkip"] is NSNull && empty?["offersShown"] as? Int == 0, "status: no skip yet reports null")
    }

    private static func preview(_ suite: TestSuite) {
        suite.expect(LuskoWriterOfferPreview.text("Short one.") == "Short one.", "preview: a short sentence is shown whole")
        let long = String(repeating: "word ", count: 40)
        let cut = LuskoWriterOfferPreview.text(long)
        suite.expect(cut.hasSuffix("\u{2026}") && cut.count <= LuskoWriterOfferPreview.limit, "preview: a long sentence is cut with an ellipsis (got \(cut.count) chars)")
        suite.expect(LuskoWriterOfferPreview.text("a\nb") == "a b", "preview: one line")
        suite.expect(LuskoWriterOfferPreview.keyName(.doubleTap(.option)) == "Option Option" && LuskoWriterOfferPreview.keyName(.none) == ""
                     && !LuskoWriterOfferPreview.keyName(.chord(LuskoWriterDefaults.defaultAcceptHotkey)).isEmpty, "preview: the accept key is named")
    }

    private static func undoSuppression(_ suite: TestSuite) {
        let tap = FakeTap(casual), writer = FakeWriter(), engine = FakeEngine(reply: rewrite)
        let suppression = LuskoWriterRewriteSuppression()
        for _ in 0..<3 { suppression.recordUndo(LuskoWriterRewriteSuppression.key(for: "the the plan works out.")) }
        let job = LuskoWriterRewriteJob(tap: tap, writer: writer, suppression: suppression)
        let result = job.run(LuskoWriterRewriteJobInput(line: casual, bundleID: "com.example.notes", pid: 9, profile: improve, autoApply: false,
                                                        dictionaryWords: []), engine: engine, isCurrent: { true })
        suite.expect(result == .skipped("suppressed") && engine.calls == 0, "undo suppression: still wins in offer mode (got \(result))")
    }
}
