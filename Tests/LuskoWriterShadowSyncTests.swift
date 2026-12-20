// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike, 2026-10-26: Strike did nothing in a freshly opened document. The shadow buffer (what the keyboard typed since the last
// reset) still held the previous document's typing, so the field text before the caret did not end with it and the word step
// silently skipped. These cases pin the three repairs: a focus change clears the buffer, a buffer that disagrees with the field is
// re-seeded ONCE from the field's own text (never from a secure or excluded field), and that benign miss never counts toward the
// capability book's downgrade. Run with `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run). Expected values are
// HARDCODED. Tests/LuskoWriterShadowSyncMutations.sh breaks each mechanism and names the test that must fail.
//
// What this file cannot show: that the AX observer really fires for a new document in a real app, and the flow gluing the re-sync
// to the word step. `Tools/lusko-writer-live-check.sh` and the dev-app walkthrough in the commit do.

import AppKit
import Foundation

enum LuskoWriterShadowSyncTests {
    static let caseNames = [
        "testFocusChangeClearsStaleShadow", "testClickAndNewDocumentChordReset",
        "testBuiltInWhaat",
        "testHostCapitalisedFirstLetterStillFixes", "testWordByRangePutsTheCaretBackAfterNewerText", "testWordByRangeWaitsForALaggingField",
        "testSpellingNeverReplacesACorrectWord",
        "testWordAtTheStartOfTheFieldKeepsTheHostsCapital",
    ]
    static let expectedCases = 8

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterShadowSyncTests"
        suite.run("\(t).testFocusChangeClearsStaleShadow") { focusChange(suite) }
        suite.run("\(t).testClickAndNewDocumentChordReset") { clickAndChord(suite) }
        suite.run("\(t).testBuiltInWhaat") { builtInWhaat(suite) }
        suite.run("\(t).testHostCapitalisedFirstLetterStillFixes") { hostCapital(suite) }
        suite.run("\(t).testWordByRangePutsTheCaretBackAfterNewerText") { caretBack(suite) }
        suite.run("\(t).testWordByRangeWaitsForALaggingField") { laggingField(suite) }
        suite.run("\(t).testSpellingNeverReplacesACorrectWord") { correctWordKept(suite) }
        suite.run("\(t).testWordAtTheStartOfTheFieldKeepsTheHostsCapital") { startOfField(suite) }
        return caseNames.count
    }

    // MARK: fakes

    private final class Poster: LuskoWriterKeyPoster {
        private(set) var plans: [LuskoWriterKeyPlan] = []
        func post(_ plan: LuskoWriterKeyPlan) -> Bool { plans.append(plan); return true }
    }

    private static let app = "com.apple.TextEdit"

    private static func type(_ text: String, into shadow: inout LuskoWriterShadow) {
        for character in text {
            var key = LuskoWriterKeyEvent()
            key.characters = String(character)
            key.keyCode = 0
            LuskoWriterInput.handle(key, context: LuskoWriterInputContext(), shadow: &shadow)
        }
    }

    // MARK: 1. a focus change clears the buffer

    private static func focusChange(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testFocusChangeClearsStaleShadow"
        var shadow = LuskoWriterShadow()
        type("we saw teh and recieve ", into: &shadow)
        suite.expect(shadow.text == "we saw teh and recieve ", "\(name): precondition: the first document's typing is buffered")

        // A new document appears with no key and no click: the focus event is the only signal there is.
        LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .focusChanged), context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(shadow.isEmpty && shadow.lastReset == .focusChanged, "\(name): a focus change clears the buffer (lastReset \(String(describing: shadow.lastReset)))")

        // The same typing in the new, empty document is now verified and fixed. Without the reset the buffer starts with the old
        // document's text and the field does not end with it.
        type("teh ", into: &shadow)
        suite.expect(shadow.text == "teh ", "\(name): typing in the new document starts a clean buffer (\"\(shadow.text)\")")
        let field = LuskoWriterManualTests.FakeField("teh ")
        let poster = Poster()
        let book = LuskoWriterCapabilityBook()
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: poster, book: book)
        let outcome = writer.writeKeyPlan(bundleID: app, pid: 5, shadowText: shadow.text, fixedText: "the ")
        suite.expect(outcome == .sent(shadowText: "the ", verifiedAgainstAX: true) && poster.plans.count == 1, "\(name): the fix goes through (\(outcome))")

        // The same moment WITHOUT the reset: the stale buffer is not a suffix of the new document.
        var stale = LuskoWriterShadow()
        type("we saw yes ", into: &stale)
        type("teh ", into: &stale)
        let poster2 = Poster()
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: LuskoWriterManualTests.FakeField("teh ")), poster: poster2, book: LuskoWriterCapabilityBook())
        let skipped = writer2.writeKeyPlan(bundleID: app, pid: 5, shadowText: stale.text, fixedText: "we saw yes the ")
        // STEP 3: only the region the write touches has to agree with the field, and the coordinates come from the FIELD. The stale head of
        // the buffer (another document's typing) is not what is written to, so the fix lands where the word really is.
        suite.expect(skipped == .sent(shadowText: "we saw yes the ", verifiedAgainstAX: true) && poster2.plans.count == 1 && poster2.plans[0].deleteCount == 3,
                     "\(name): the write is made on the field's own text, three characters back (the plan is the minimal suffix edit) (\(skipped), \(poster2.plans.map(\.deleteCount)))")
    }

    // MARK: 2. click and the new-document chord

    private static func clickAndChord(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testClickAndNewDocumentChordReset"
        var shadow = LuskoWriterShadow()
        type("some words ", into: &shadow)
        LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .mouseDown), context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(shadow.isEmpty && shadow.lastReset == .click, "\(name): a click clears the buffer")

        for (label, code) in [("Cmd-N", 45), ("Cmd-O", 31), ("Cmd-T", 17), ("Cmd-W", 13), ("Cmd-Tab", 48)] {
            type("some words ", into: &shadow)
            var chord = LuskoWriterKeyEvent()
            chord.keyCode = code
            chord.command = true
            chord.characters = "x"
            LuskoWriterInput.handle(chord, context: LuskoWriterInputContext(), shadow: &shadow)
            suite.expect(shadow.isEmpty && shadow.lastReset == .commandChord, "\(name): \(label) clears the buffer (\(String(describing: shadow.lastReset)))")
        }
        // Cmd-Z/C/V keep resetting too (the buffer cannot follow an undo or a paste).
        type("abc ", into: &shadow)
        var paste = LuskoWriterKeyEvent()
        paste.keyCode = 9
        paste.command = true
        paste.characters = "v"
        LuskoWriterInput.handle(paste, context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(shadow.isEmpty, "\(name): Cmd-V clears the buffer")
        // A focus event with Strike off or paused remembers nothing either way.
        type("abc ", into: &shadow)
        LuskoWriterInput.handle(LuskoWriterKeyEvent(kind: .focusChanged), context: LuskoWriterInputContext(active: false), shadow: &shadow)
        suite.expect(shadow.isEmpty && shadow.lastReset == .disabled, "\(name): Strike off clears the buffer on any event")
    }

    // MARK: 7. 'Whaat'

    private final class AcceptsEverything: LuskoWriterSpellChecking {
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] { [] }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] { [] }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { true }
    }

    private static func builtInWhaat(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testBuiltInWhaat"
        // The macOS word list ACCEPTS "Whaat" (the checker flags nothing, so no model and no guess is ever asked for): only a
        // forced entry can fix it.
        suite.expect(LuskoWriterDictionary().forcedCorrection(for: "Whaat") == "What" && LuskoWriterDictionary().forcedCorrection(for: "whaat") == "what",
                     "\(name): the built-in table carries whaat with the typed case")
        let plan = LuskoWriterAutomatic.plan(line: "Whaat ", spell: AcceptsEverything(), options: LuskoWriterPipelineOptions())
        if case .apply(let fix) = plan {
            suite.expect(fix.fixedLine == "What ", "\(name): typing \"Whaat \" is fixed to \"What \" with no model (\(fix.fixedLine))")
        } else {
            suite.expect(false, "\(name): typing \"Whaat \" is planned as a rule fix (\(plan))")
        }
        // The same with the REAL macOS checker (it accepts the word, so the fix can only come from the table).
        let real = LuskoWriterAutomatic.plan(line: "Whaat ", spell: LuskoWriterSystemSpellChecker(), options: LuskoWriterPipelineOptions())
        if case .apply(let fix) = real {
            suite.expect(fix.fixedLine == "What ", "\(name): the same with the real checker (\(fix.fixedLine))")
        } else {
            suite.expect(false, "\(name): typing \"Whaat \" with the real checker is planned as a rule fix (\(real))")
        }
        suite.expect(LuskoWriterDictionary().forcedCorrection(for: "what") == nil && LuskoWriterDictionary().forcedCorrection(for: "wheat") == nil,
                     "\(name): real words stay out")
    }

    // MARK: 8. the host capitalises the first word itself

    private static func hostCapital(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testHostCapitalisedFirstLetterStillFixes"
        // The keyboard typed `this`; the macOS text system capitalised it to `This` while the person kept typing. The part the fix
        // touches (`teh `) is identical, so the fix must go through with no re-sync and no failure on the record.
        let poster = Poster()
        let book = LuskoWriterCapabilityBook()
        let field = LuskoWriterManualTests.FakeField("This is a test of teh ")
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: poster, book: book)
        let outcome = writer.writeKeyPlan(bundleID: app, pid: 5, shadowText: "this is a test of teh ", fixedText: "this is a test of the ")
        suite.expect(outcome == .sent(shadowText: "this is a test of the ", verifiedAgainstAX: true) && poster.plans.count == 1,
                     "\(name): the key-plan fix goes through when only the first letter's case differs (\(outcome))")
        suite.expect(book.capability(for: app).failures.isEmpty, "\(name): nothing counts against the app")

        // Curly quote and dash typography added by the host are forgiven the same way.
        let poster2 = Poster()
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: LuskoWriterManualTests.FakeField("It\u{2019}s fine \u{2014} we saw teh ")),
                                        poster: poster2, book: LuskoWriterCapabilityBook())
        let typography = writer2.writeKeyPlan(bundleID: app, pid: 5, shadowText: "it's fine - we saw teh ", fixedText: "it's fine - we saw the ")
        suite.expect(typography == .sent(shadowText: "it's fine - we saw the ", verifiedAgainstAX: true), "\(name): curly quote and dash are forgiven (\(typography))")

        // NOT forgiven: a difference in the touched tail, a difference that is not typography.
        for (label, fieldText) in [("a different letter in the tail", "This is a test of teb "),
                                   ("a different letter inside the touched tail", "This is a test of tex ")] {
            let poster3 = Poster()
            let writer3 = LuskoWriterWriter(ax: LuskoWriterAX(backend: LuskoWriterManualTests.FakeField(fieldText)), poster: poster3, book: LuskoWriterCapabilityBook())
            let refused = writer3.writeKeyPlan(bundleID: app, pid: 5, shadowText: "this is a test of teh ", fixedText: "this is a test of the ")
            suite.expect(refused == .abortedMismatch && poster3.plans.isEmpty, "\(name): still refused for \(label) (\(refused))")
        }

        // Different words BEFORE the touched region are not the write's business (STEP 3): the region agrees, so the fix is made.
        let poster5 = Poster()
        let writer5 = LuskoWriterWriter(ax: LuskoWriterAX(backend: LuskoWriterManualTests.FakeField("That was a test of teh ")), poster: poster5, book: LuskoWriterCapabilityBook())
        let before = writer5.writeKeyPlan(bundleID: app, pid: 5, shadowText: "this is a test of teh ", fixedText: "this is a test of the ")
        suite.expect(before == .sent(shadowText: "this is a test of the ", verifiedAgainstAX: true), "\(name): different words before the touched tail do not stop the fix (\(before))")

        // The by-range write (newer text typed after the word) accepts the same difference.
        let rangeField = LuskoWriterManualTests.FakeField("This is a teh sh")
        let writer4 = LuskoWriterWriter(ax: LuskoWriterAX(backend: rangeField), poster: Poster(), book: LuskoWriterCapabilityBook())
        let ranged = writer4.writeWordByRange(bundleID: app, pid: 5, shadowText: "this is a teh sh", wordRange: 10..<13, replacement: "the", fixedText: "this is a the sh")
        suite.expect(ranged == .sent(shadowText: "this is a the sh", verifiedAgainstAX: true) && rangeField.text as String == "This is a the sh",
                     "\(name): the by-range fix goes through too (\(ranged), \"\(rangeField.text)\")")
    }

    // MARK: 9. the caret goes back after the newer text

    private static func caretBack(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testWordByRangePutsTheCaretBackAfterNewerText"
        // `teh` was fixed while ` sh` had already been typed after it. The replacement leaves the caret behind `the`; the next key
        // would then land in the middle of the sentence (measured: `the` + the rest of the typing + a stray ` s` at the end).
        let field = LuskoWriterManualTests.FakeField("this is a teh sh")
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: Poster(), book: LuskoWriterCapabilityBook())
        let outcome = writer.writeWordByRange(bundleID: app, pid: 5, shadowText: "this is a teh sh", wordRange: 10..<13, replacement: "the", fixedText: "this is a the sh")
        suite.expect(outcome == .sent(shadowText: "this is a the sh", verifiedAgainstAX: true), "\(name): the fix is written (\(outcome))")
        suite.expect(field.text as String == "this is a the sh", "\(name): the field reads the fixed line (\"\(field.text)\")")
        suite.expect(field.selection == NSRange(location: 16, length: 0), "\(name): the caret is back at the end of the typing (\(field.selection))")

        // A longer replacement moves the caret by the difference; a word fixed with nothing after it keeps the caret behind it.
        let field2 = LuskoWriterManualTests.FakeField("we definately agree")
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: field2), poster: Poster(), book: LuskoWriterCapabilityBook())
        _ = writer2.writeWordByRange(bundleID: app, pid: 5, shadowText: "we definately agree", wordRange: 3..<13, replacement: "definitely", fixedText: "we definitely agree")
        suite.expect(field2.selection == NSRange(location: 19, length: 0), "\(name): same length replacement keeps the caret at 19 (\(field2.selection))")
        let field3 = LuskoWriterManualTests.FakeField("so recieve")
        let writer3 = LuskoWriterWriter(ax: LuskoWriterAX(backend: field3), poster: Poster(), book: LuskoWriterCapabilityBook())
        _ = writer3.writeWordByRange(bundleID: app, pid: 5, shadowText: "so recieve", wordRange: 3..<10, replacement: "receive", fixedText: "so receive")
        suite.expect(field3.selection == NSRange(location: 10, length: 0) && field3.text as String == "so receive", "\(name): nothing after the word: caret behind it (\(field3.selection))")
        let field4 = LuskoWriterManualTests.FakeField("teh cat sat")
        let writer4 = LuskoWriterWriter(ax: LuskoWriterAX(backend: field4), poster: Poster(), book: LuskoWriterCapabilityBook())
        _ = writer4.writeWordByRange(bundleID: app, pid: 5, shadowText: "teh cat sat", wordRange: 0..<3, replacement: "the", fixedText: "the cat sat")
        suite.expect(field4.selection == NSRange(location: 11, length: 0), "\(name): a fix at the start keeps the caret at the end (\(field4.selection))")
        // A longer replacement: the caret moves right by the difference.
        let field5 = LuskoWriterManualTests.FakeField("so wat now")
        let writer5 = LuskoWriterWriter(ax: LuskoWriterAX(backend: field5), poster: Poster(), book: LuskoWriterCapabilityBook())
        _ = writer5.writeWordByRange(bundleID: app, pid: 5, shadowText: "so wat now", wordRange: 3..<6, replacement: "what", fixedText: "so what now")
        suite.expect(field5.selection == NSRange(location: 11, length: 0) && field5.text as String == "so what now", "\(name): a longer replacement moves the caret by one (\(field5.selection))")
    }

    // MARK: 10. a field a few keys behind the shadow

    private static func laggingField(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testWordByRangeWaitsForALaggingField"
        // The tap has seen `s` but the app has not taken it in yet (a document that just opened). That is not a disagreement: the
        // write looks again until the field has caught up.
        let field = LuskoWriterManualTests.FakeField("this is a teh ")
        let book = LuskoWriterCapabilityBook()
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: Poster(), book: book)
        var naps = 0
        writer.sleep = { _ in
            naps += 1
            if naps == 2 {
                field.text.append("s")
                field.selection = NSRange(location: field.text.length, length: 0)
            }
        }
        let outcome = writer.writeWordByRange(bundleID: app, pid: 5, shadowText: "this is a teh s", wordRange: 10..<13, replacement: "the", fixedText: "this is a the s")
        suite.expect(outcome == .sent(shadowText: "this is a the s", verifiedAgainstAX: true), "\(name): written once the field caught up (\(outcome), naps \(naps))")
        suite.expect(naps >= 2 && field.text as String == "this is a the s" && book.capability(for: app).failures.isEmpty,
                     "\(name): it waited (\(naps) looks), the line reads fixed and nothing is on the record (\"\(field.text)\")")

        // A field that never catches up is a mismatch in the end, with nothing written.
        let stuck = LuskoWriterManualTests.FakeField("this is a teh ")
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: stuck), poster: Poster(), book: LuskoWriterCapabilityBook())
        writer2.sleep = { _ in Thread.sleep(forTimeInterval: 0.01) }
        let never = writer2.writeWordByRange(bundleID: app, pid: 5, shadowText: "this is a teh s", wordRange: 10..<13, replacement: "the",
                                             fixedText: "this is a the s", budget: 0.05)
        suite.expect(never == .abortedMismatch && stuck.text as String == "this is a teh ", "\(name): never caught up: refused, field untouched (\(never))")
    }

    // MARK: 12. a correct word is never replaced by another word

    private final class FlagsEverythingFlagged: LuskoWriterSpellChecking {
        /// Flags `is` in a context (a stray flag) although the word alone is a correct word, and offers `as`.
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            LuskoWriterText.words(in: text).filter { ["is", "teh"].contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            LuskoWriterText.substring(text, range).lowercased() == "is" ? ["as"] : ["the"]
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { word.lowercased() != "teh" }
    }

    private static func correctWordKept(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testSpellingNeverReplacesACorrectWord"
        let spell = FlagsEverythingFlagged()
        let candidates = LuskoWriterSpelling.candidates(in: "What is teh", checker: spell, dialect: .enUS, dictionary: LuskoWriterDictionary())
        suite.expect(candidates.map(\.word) == ["teh"], "\(name): a flagged word that is correct on its own gets no candidate (\(candidates.map(\.word)))")
        let plan = LuskoWriterAutomatic.plan(line: "What is ", spell: spell, options: LuskoWriterPipelineOptions())
        suite.expect(plan == .nothing, "\(name): typing `What is ` plans nothing (\(plan))")
        let fixed = LuskoWriterAutomatic.plan(line: "What is teh ", spell: spell, options: LuskoWriterPipelineOptions())
        if case .apply(let fix) = fixed { suite.expect(fix.fixedLine == "What is the ", "\(name): the real typo is still fixed (\(fix.fixedLine))") } else {
            suite.expect(false, "\(name): the real typo is still fixed (\(fixed))")
        }
    }

    // MARK: 13. the first word of the field, capitalised by the host

    private static func startOfField(_ suite: TestSuite) {
        let name = "LuskoWriterShadowSyncTests.testWordAtTheStartOfTheFieldKeepsTheHostsCapital"
        // `wat` was typed lower case; the host made it `Wat` before the fix (a model pick arrives long after the word). The word is
        // found by reading it back, and the replacement keeps the host's capital.
        let field = LuskoWriterManualTests.FakeField("Wat is your name")
        let book = LuskoWriterCapabilityBook()
        let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field), poster: Poster(), book: book)
        let outcome = writer.writeWordByRange(bundleID: app, pid: 5, shadowText: "wat is your name", wordRange: 0..<3, replacement: "what", fixedText: "what is your name")
        // I5: the shadow afterwards is what the field holds, so the host's capital is in it.
        suite.expect(outcome == .sent(shadowText: "What is your name", verifiedAgainstAX: true), "\(name): written (\(outcome))")
        suite.expect(field.text as String == "What is your name" && field.selection == NSRange(location: 17, length: 0),
                     "\(name): the host's capital is kept and the caret stays at the end (\"\(field.text)\", \(field.selection))")
        suite.expect(book.capability(for: app).failures.isEmpty, "\(name): nothing on the record")

        // A field whose word at that place is another word is refused, nothing written.
        let other = LuskoWriterManualTests.FakeField("Bat is your name")
        let writer2 = LuskoWriterWriter(ax: LuskoWriterAX(backend: other), poster: Poster(), book: LuskoWriterCapabilityBook())
        let refused = writer2.writeWordByRange(bundleID: app, pid: 5, shadowText: "wat is your name", wordRange: 0..<3, replacement: "what", fixedText: "what is your name")
        suite.expect(refused == .abortedMismatch && other.text as String == "Bat is your name", "\(name): a different word at that place is refused (\(refused))")

        // The word is not at the start: a lower-case word stays lower case.
        let mid = LuskoWriterManualTests.FakeField("Hello wat is")
        let writer3 = LuskoWriterWriter(ax: LuskoWriterAX(backend: mid), poster: Poster(), book: LuskoWriterCapabilityBook())
        _ = writer3.writeWordByRange(bundleID: app, pid: 5, shadowText: "hello wat is", wordRange: 6..<9, replacement: "what", fixedText: "hello what is")
        suite.expect(mid.text as String == "Hello what is", "\(name): a word in the middle keeps its own case (\"\(mid.text)\")")
    }
}
