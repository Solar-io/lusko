// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Plan item 11: the per-app accessibility opt-in for Chromium and Electron apps (`LuskoWriterAXOptIn`), the key-based write those apps get,
// and the guard that keeps the one named attribute in one place. Expected values are HARDCODED.
//
// What this cannot show: that a real browser or Electron app builds its tree (measured by hand: docs/lusko/WPW-WRITER.md, "Chromium AX").

import Foundation

enum LuskoWriterAXOptInTests {
    static let caseNames = ["testHiddenLineBreaksArePutBackAndOffsetsMapped", "testAReviewReadsAndFixesGluedLines",
                            "testAFixAcrossGluedLinesSkipsWhenThePlaceIsNotCertain", "testATimeOutSwitchToManualLapses", "testAXOptInPlan", "testAXOptInOutcomesAndFlags", "testWriteRouteForChromiumApps", "testKeyWriteVerifiesLikeAnAXWrite",
                            "testKeysNeverGoToTheWrongPlace", "testChromiumWritesWithKeysByDefault", "testChromiumIsWokenByOneRoleRead",
                            "testAChromiumAppThatWasNotReadableIsAskedAgain", "testAReviewAsksAgainWhenTheFirstLookIsEmpty", "testChromiumRedLineGeometry",
                            "testPlausibleWordRect", "testTheAccessibilityAttributeIsNamedInOnePlace",
                            "testACaretBeforeOnlyBlankTextIsTheEnd", "testStrikePastesWhereTheAppIgnoresTheAXWrite",
                            "testAPasteNeverGoesWithoutItsProof", "testWhatHappensWhenAPasteDoesNotLand", "testPasteLearningAndRoutes",
                            "testThePersonsNextKeysLandAfterAPastedFix",
                            "testASkippedWriteNamesItsCause"]
    static var expectedCases: Int { caseNames.count }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterAXOptInTests"
        suite.run("\(t).testAXOptInPlan") { plan(suite) }
        suite.run("\(t).testAXOptInOutcomesAndFlags") { outcomesAndFlags(suite) }
        suite.run("\(t).testWriteRouteForChromiumApps") { routes(suite) }
        suite.run("\(t).testKeyWriteVerifiesLikeAnAXWrite") { keyWrite(suite) }
        suite.run("\(t).testATextareaWhoseValueIsCutIsStillFixed") { cutValue(suite) }
        suite.run("\(t).testCaretIsParkedEvenWhenTheWriteDeadlineRanOut") { caretParkedAfterSlowKeys(suite) }
        suite.run("\(t).testAXWriteReturnsOnlyOnceTheCaretIsBack") { axWriteWaitsForCaret(suite) }
        suite.run("\(t).testCaretIsParkedWhenTheDeadlineEndsWhileTyping") { caretParkedWhenDeadlineEndsDuringKeys(suite) }
        suite.run("\(t).testCaretKeyQueuesBehindSlowKeys") { caretKeyBehindSlowKeys(suite) }
        suite.run("\(t).testARemovalIsWrittenByOneBackspace") { removalByBackspace(suite) }
        suite.run("\(t).testKeysThatLandAfterTheWriteBudgetAreNotATimeout") { slowPageTakesTheKeysLate(suite) }
        suite.run("\(t).testCaretKeyQueuesBehindPartialKeys") { caretKeyBehindPartialKeys(suite) }
        suite.run("\(t).testCaretKeyAfterATimedOutLook") { caretKeyAfterTimedOutLook(suite) }
        suite.run("\(t).testCaretKeyExitsOfTheKeyWrite") { caretKeyExits(suite) }
        suite.run("\(t).testCaretKeyIsCheckedRightBeforeItIsPosted") { caretKeyNeedsTheSameField(suite) }
        suite.run("\(t).testKeysNeverGoToTheWrongPlace") { keysGoWhereAimed(suite) }
        suite.run("\(t).testChromiumWritesWithKeysByDefault") { chromiumByDefault(suite) }
        suite.run("\(t).testChromiumIsWokenByOneRoleRead") { wakePlan(suite) }
        suite.run("\(t).testAChromiumAppThatWasNotReadableIsAskedAgain") { askedAgain(suite) }
        suite.run("\(t).testAReviewAsksAgainWhenTheFirstLookIsEmpty") { firstContactRetry(suite) }
        suite.run("\(t).testChromiumRedLineGeometry") { redLineGeometry(suite) }
        suite.run("\(t).testPlausibleWordRect") { plausible(suite) }
        suite.run("\(t).testTheAccessibilityAttributeIsNamedInOnePlace") { namedOnce(suite) }
        suite.run("\(t).testACaretBeforeOnlyBlankTextIsTheEnd") { caretBeforeBlankTail(suite) }
        suite.run("\(t).testStrikePastesWhereTheAppIgnoresTheAXWrite") { pasteFallbackLands(suite) }
        suite.run("\(t).testAPasteNeverGoesWithoutItsProof") { pasteNeedsItsProof(suite) }
        suite.run("\(t).testWhatHappensWhenAPasteDoesNotLand") { pasteThatDoesNotLand(suite) }
        suite.run("\(t).testPasteLearningAndRoutes") { pasteLearningAndRoutes(suite) }
        suite.run("\(t).testThePersonsNextKeysLandAfterAPastedFix") { caretAfterPastedFix(suite) }
        suite.run("\(t).testASkippedWriteNamesItsCause") { skipDetail(suite) }
        suite.run("\(t).testTheCaretReturnsEvenWhereCmdDownMeansNothing") { caretReturnsWithoutCmdDown(suite) }
        suite.run("\(t).testASentenceAboveASignatureIsFixedAndTheCaretStays") { midTextSignature(suite) }
        suite.run("\(t).testASpanEndingAtALineBreakIsNotWrittenByKeys") { spanEndsAtLineBreak(suite) }
        suite.run("\(t).testAFieldThatHidesLineBreaksIsNotWrittenByKeys") { fieldHidesLineBreaks(suite) }
        suite.run("\(t).testHiddenLineBreaksArePutBackAndOffsetsMapped") { hiddenBreaksMapped(suite) }
        suite.run("\(t).testAReviewReadsAndFixesGluedLines") { gluedLinesAreFixed(suite) }
        suite.run("\(t).testAFixAcrossGluedLinesSkipsWhenThePlaceIsNotCertain") { gluedLinesSkip(suite) }
        suite.run("\(t).testATimeOutSwitchToManualLapses") { timeOutSwitchLapses(suite) }
        suite.run("\(t).testASpanAcrossAHiddenLineBreakIsNotWrittenByKeys") { spanCrossesHiddenLine(suite) }
        suite.run("\(t).testTheCaretKeysHaveLandedWhenTheWriteReturns") { caretKeysLandedAtReturn(suite) }
        suite.run("\(t).testTheRightArrowCountIsCharactersNotUnits") { rightPressesCountCharacters(suite) }
        suite.run("\(t).testACaretTooFarFromTheFixIsSkipped") { tooFarToWalkBack(suite) }
        return caseNames.count
    }

    private typealias O = LuskoWriterAXOptIn

    private static func front(_ pid: Int32, _ bundle: String, name: String? = nil, path: String? = nil, excluded: Bool = false) -> O.Frontmost {
        O.Frontmost(pid: pid, bundleID: bundle, appName: name, executablePath: path, excluded: excluded)
    }

    private static func plan(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAXOptInPlan"
        func P(_ front: O.Frontmost?, family: Bool = true, on: Bool = true, optIns: [String: Bool] = [:], excluded: Set<String> = [],
               unsupported: Set<String> = [], flagged: [Int32: String] = [:]) -> O.Plan {
            O.plan(front: front, frontIsChromiumFamily: family, strikeOn: on, optIns: optIns, excluded: excluded, unsupported: unsupported, flagged: flagged)
        }
        let brave = front(200, "com.brave.Browser", name: "Brave Browser")
        let chat = front(100, "com.brave.Browser.app.abcdef", name: "Chat")
        suite.expect(P(brave) == O.Plan(revert: [], enable: 200), "\(name): a Chromium browser is ON by default (solar.io: the red line must work in Brave)")
        suite.expect(P(chat).enable == 100, "\(name): the chat web app too")
        suite.expect(P(front(9, "com.apple.TextEdit"), family: false).enable == nil, "\(name): never a native app")
        suite.expect(P(brave, optIns: ["com.brave.Browser": false]).enable == nil, "\(name): the person's OFF beats the default")
        let agent = front(300, "com.brave.Browser", name: "Brave Browser", path: "/Users/x/.claude/agent-brave.app/Contents/MacOS/Brave Browser")
        suite.expect(P(agent, optIns: ["com.brave.Browser": true]).enable == nil, "\(name): never Agent Brave, even switched on")
        suite.expect(P(brave, unsupported: ["com.brave.Browser"]).enable == nil, "\(name): an app that does not have the attribute is not retried")
        suite.expect(P(brave, on: false).enable == nil && P(front(200, "com.brave.Browser", excluded: true)).enable == nil,
                     "\(name): never while Strike is off or for an excluded app")
        suite.expect(P(brave, flagged: [200: "com.brave.Browser"]) == O.Plan(revert: [], enable: nil), "\(name): already on: nothing to do")
        // STAYS on when another app comes forward (turning it off tears the geometry down for 1.4-4.4 s)
        let textEdit = front(9, "com.apple.TextEdit")
        suite.expect(P(textEdit, family: false, flagged: [200: "com.brave.Browser"]) == O.Plan(revert: [], enable: nil),
                     "\(name): switching to another app keeps Brave on")
        suite.expect(P(nil, flagged: [200: "com.brave.Browser"]).revert.isEmpty, "\(name): no frontmost app keeps it on")
        // reverted: Strike off, the app excluded, its toggle switched off
        suite.expect(P(textEdit, family: false, on: false, flagged: [200: "com.brave.Browser", 100: "com.brave.Browser.app.abcdef"]).revert == [100, 200],
                     "\(name): Strike off reverts every app Strike switched on")
        suite.expect(P(textEdit, family: false, excluded: ["com.brave.Browser"], flagged: [200: "com.brave.Browser"]).revert == [200],
                     "\(name): excluding the app reverts it, even in the background")
        suite.expect(P(textEdit, family: false, optIns: ["com.brave.Browser": false], flagged: [200: "com.brave.Browser"]).revert == [200],
                     "\(name): switching its toggle off reverts it")
        suite.expect(O.isOn(bundleID: "com.microsoft.edgemac", optIns: [:]) && !O.isOn(bundleID: "x", optIns: ["x": false]),
                     "\(name): the toggle is on unless switched off")
    }

    private static func outcomesAndFlags(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAXOptInOutcomesAndFlags"
        suite.expect(O.outcome(forAXError: 0) == .accepted, "\(name): 0 is accepted")
        suite.expect(O.outcome(forAXError: -25205) == .unsupported, "\(name): -25205 (attribute unsupported) is unsupported")
        suite.expect(O.outcome(forAXError: -25208) == .accepted, "\(name): not implemented is what Chromium answers when it DOES take the set")
        suite.expect(O.outcome(forAXError: -25204) == .failed, "\(name): cannot complete is a failure, retried later")
        suite.expect(O.decodeFlags(O.encodeFlags([42, 7])) == [7, 42], "\(name): the crash flag file round-trips, sorted")
        suite.expect(O.decodeFlags(Data("garbage".utf8)).isEmpty && O.decodeFlags(nil).isEmpty, "\(name): a damaged or missing file is empty")
    }

    private static func routes(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testWriteRouteForChromiumApps"
        typealias R = LuskoWriterWriteRoute
        suite.expect(R.route(chromiumOptedIn: true, axWriteEarned: false) == .keys, "\(name): an opted-in Chromium app is written with keys")
        suite.expect(R.route(chromiumOptedIn: true, axWriteEarned: true) == .ax, "\(name): until it has earned AX writes")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false) == .ax, "\(name): a native app keeps AX writes")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false, axWriteKnownBad: true) == .paste, "\(name): a non-Chromium app whose AX write is known bad is written by paste")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false, axWriteKnownBad: false) == .ax, "\(name): an unknown app keeps AX writes")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: true, axWriteKnownBad: false) == .ax, "\(name): an app that earned AX writes keeps them")
        suite.expect(R.route(chromiumOptedIn: true, axWriteEarned: false, axWriteKnownBad: true) == .keys, "\(name): Chromium stays on keys when AX is known bad")
        suite.expect(R.route(chromiumOptedIn: true, axWriteEarned: true, axWriteKnownBad: false) == .ax, "\(name): Chromium that earned AX keeps it")
    }

    // MARK: the key-typed replacement, on a fake field

    private final class Field: LuskoWriterAXBackend {
        var text: NSMutableString
        var selection: NSRange
        var element = NSObject()
        /// Runs after the selection is set (a click, Cmd-Tab, a notification, or an editor that reconciles the selection can all happen here).
        var afterSelect: ((Field) -> Void)?
        /// The restore after a mismatch is the one place a text write is used.
        var allowTextWrite = false
        /// A Chromium renderer applies a selection set through accessibility, and typed keys, a moment LATER: with `delayed` each such effect
        /// waits for a tick. The two travel by DIFFERENT routes (an AX write goes to the renderer by the accessibility service, a key through
        /// the window server), so each has its own queue, ticked independently: an AX write can land before keys posted earlier, and keys
        /// stay in order among themselves. `tick()` lets one of each land (the writer's pause between looks).
        var delayed = false
        var axQueue = [() -> Void]()
        var keyQueue = [() -> Void]()
        var queue: [() -> Void] { axQueue + keyQueue }
        func tickAX() { if !axQueue.isEmpty { axQueue.removeFirst()() } }
        func tickKeys() { if !keyQueue.isEmpty { keyQueue.removeFirst()() } }
        func tick() { tickAX(); tickKeys() }
        /// The next reads of the focused element are not answered (a slow editor: the look after the keys timed out).
        var failFocusReads = 0
        /// Counts down on each read of the focused element; at zero another element takes the focus (a swap at an exact moment).
        var swapFocusAtRead: Int?
        /// How many AX text writes (AXSelectedText) were tried.
        var textWrites = 0
        /// A break the AX text does not show (a contenteditable with `<div>` lines reads as one glued string): units from here on are on
        /// the next line. `answersLine` models AXLineForIndex, `answersBounds` AXBoundsForRange (`boundsAreZero`: the placeholder rect).
        var hiddenBreak: Int?
        var answersLine = false
        var answersBounds = false
        var boundsAreZero = false
        /// Characters the field counts (AXNumberOfCharacters) but its text reads do not give: Chromium's glued `<div>` line breaks (R2: count
        /// 150, reads 147). `clipsRanges`: a range read past the end of the text answers what is there, not nothing.
        var hiddenCount = 0
        /// What AXValue answers when it is not the same as the ranged reads and the selection offsets (Noet: AXValue holds the "\n" between
        /// `<div>` lines, the ranged read and the offsets are glued). `valueUnreadable`: AXValue is not answered.
        var valueOverride: String?
        var valueUnreadable = false
        var clipsRanges = false
        /// Chromium's <textarea>: AXValue and the count stop at this many units; the offsets and ranged reads do not.
        var valueCap: Int?
        /// The app gives no answer to a ranged read that starts at the cut (it is busy): not the same as "nothing there".
        var silentPastCap = false
        func answer(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget,
                    timeout: TimeInterval) -> LuskoWriterAXRangeAnswer {
            if silentPastCap, range.location == valueCap { return .unanswered }
            if case .string(let text)? = copy(parameterized: attribute, range: range, of: target, timeout: timeout) { return .text(text) }
            return .refused
        }
        /// Chromium's `<div>` lines, kept live: glued offsets of the breaks AXValue and the count hold and `text` does not.
        var blockBreaks = [Int]()
        var blockValue: String {
            let out = NSMutableString(string: text)
            for (k, at) in blockBreaks.enumerated() { out.insert("\n", at: at + k) }
            return out as String
        }
        /// Text typed over a selection. A break inside it, or at its END (Chromium resolves that end to the next line), is deleted.
        func replaceSelection(_ s: String) {
            let gone = selection
            let delta = (s as NSString).length - gone.length
            blockBreaks = blockBreaks.compactMap { b in
                if b > NSMaxRange(gone) || (b == NSMaxRange(gone) && gone.length == 0 && b > gone.location) { return b + delta }
                return gone.length > 0 && b > gone.location ? nil : b
            }
            text.replaceCharacters(in: gone, with: s)
            selection = NSRange(location: gone.location + (s as NSString).length, length: 0)
        }
        init(_ text: String) { self.text = NSMutableString(string: text); selection = NSRange(location: (text as NSString).length, length: 0) }
        func lineOf(_ index: Int) -> Int { if let b = hiddenBreak, index >= b { return 1 } else { return 0 } }
        func copy(parameterized attribute: String, index: Int, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            guard attribute == "AXLineForIndex", answersLine else { return nil }
            return .integer(lineOf(index))
        }
        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            switch (attribute, target) {
            case ("AXFocusedUIElement", .application):
                if failFocusReads > 0 { failFocusReads -= 1; return nil }
                if let n = swapFocusAtRead { if n <= 1 { element = NSObject(); swapFocusAtRead = nil } else { swapFocusAtRead = n - 1 } }
                return .element(element)
            case ("AXSelectedTextRange", .element): return .range(location: selection.location, length: selection.length)
            case ("AXNumberOfCharacters", .element):
                let count = text.length + hiddenCount + blockBreaks.count
                return .integer(min(count, valueCap ?? count))
            case ("AXValue", .element):
                if valueUnreadable { return nil }
                let value = (valueOverride ?? blockValue) as NSString
                return .string(value.substring(to: min(value.length, valueCap ?? value.length)))
            default: return nil
            }
        }
        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            if attribute == "AXStringForRange", clipsRanges, range.location <= text.length {
                return .string(text.substring(with: NSRange(location: range.location, length: min(range.length, text.length - range.location))))
            }
            if attribute == "AXBoundsForRange", answersBounds {
                if boundsAreZero { return .rect(.zero) }
                return .rect(CGRect(x: 100 + 7 * range.location % 300, y: 200 + 20 * lineOf(range.location), width: 7, height: 16))
            }
            guard attribute == "AXStringForRange", NSMaxRange(range) <= text.length else { return nil }
            return .string(text.substring(with: range))
        }
        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
            if attribute == "AXSelectedTextRange", case .range(let location, let length) = value {
                let apply = { [self] in
                    // An editor clamps a selection to its text.
                    let place = min(location, text.length)
                    selection = NSRange(location: place, length: min(length, text.length - place))
                    afterSelect?(self)
                }
                if delayed { axQueue.append(apply) } else { apply() }
                return true
            }
            if attribute == "AXSelectedText" { textWrites += 1 }
            if attribute == "AXSelectedText", case .string(let replacement) = value, allowTextWrite {
                let apply = { [self] in
                    text.replaceCharacters(in: selection, with: replacement)
                    selection = NSRange(location: selection.location + (replacement as NSString).length, length: 0)
                }
                // In the same accessibility queue as the selection writes, in the order they were made.
                if delayed { axQueue.append(apply) } else { apply() }
                return true
            }
            return false     // a text write is NEVER used to make the fix: the keys type it
        }
        /// What the app does with typed keys: replace the selection.
        func typeKeys(_ s: String) {
            let apply = { [self] in replaceSelection(s) }
            if delayed { keyQueue.append(apply) } else { apply() }
        }
        /// Backspace: deletes the selection, or the character before the caret when nothing is selected.
        func backspace() {
            let apply = { [self] in
                let gone = selection.length > 0 ? selection
                    : (selection.location > 0 ? text.rangeOfComposedCharacterSequence(at: selection.location - 1) : NSRange(location: 0, length: 0))
                text.replaceCharacters(in: gone, with: "")
                selection = NSRange(location: gone.location, length: 0)
            }
            if delayed { keyQueue.append(apply) } else { apply() }
        }
        /// Cmd+Down: the caret goes to the end of the text, in the order of the keys.
        func cmdDown() {
            let apply = { [self] in if !cmdDownIgnored { selection = NSRange(location: cmdDownGoesTo ?? text.length, length: 0) } }
            if delayed { keyQueue.append(apply) } else { apply() }
        }
        /// An app where Cmd+Down is not "end of the text": it does nothing (true), or goes to a fixed place (`cmdDownGoesTo`).
        var cmdDownIgnored = false
        var cmdDownGoesTo: Int?
        /// `n` Right arrows: the caret moves over `n` grapheme clusters, in the order of the keys.
        func right(_ n: Int) {
            let apply = { [self] in
                var at = selection.location + selection.length
                for _ in 0..<n where at < text.length { at = NSMaxRange(text.rangeOfComposedCharacterSequence(at: at)) }
                selection = NSRange(location: at, length: 0)
            }
            if delayed { keyQueue.append(apply) } else { apply() }
        }
    }

    private static func keyWrite(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testKeyWriteVerifiesLikeAnAXWrite"
        func run(_ field: Field, typed: (Field) -> Bool) -> LuskoWriterAXWriteResult {
            var now = 0.0
            let ax = LuskoWriterAX(backend: field, clock: { now += 0.01; return now })      // time passes at every look, so a deadline can expire
            guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { return .rejected }
            return ax.replaceByKeys(pid: 1, range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 1, restoreCaret: nil,
                                    preflight: { true }, type: { typed(field) }, wait: {})
        }
        let a = Field("We saw teh dog")
        let ok = run(a) { f in f.typeKeys("the"); return true }
        suite.expect(ok == .verified && a.text as String == "We saw the dog", "\(name): selecting the span and typing over it is verified (\(ok), \"\(a.text)\")")
        let b = Field("We saw teh dog")
        let typedFalse = run(b) { _ in false }
        suite.expect(typedFalse == .rejected && b.selection == NSRange(location: 14, length: 0), "\(name): keys that could not be sent are a rejection and the caret is put back")
        let c = Field("We saw teh dog")
        let lost = run(c) { _ in true }          // the keys never reach the field
        suite.expect(lost == .timedOut && c.text as String == "We saw teh dog", "\(name): keys the field never took time out (they may still land: reported, never retried), nothing else touched (\(lost))")
    }

    /// Chromium cuts a <textarea>'s AXValue and character count at 10,000 units (Brave, VM 2026-12-23).
    private static func cutValue(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testATextareaWhoseValueIsCutIsStillFixed"
        let sentence = "We saw teh dog and ran"
        func filler(_ units: Int) -> String { String(String(repeating: "word and ", count: units / 9 + 1).prefix(units - 2)) + ". " }
        func textarea(_ before: Int, after: Int = 0, caretBack: Int = 0) -> Field {
            let field = Field(filler(before) + sentence + (after > 0 ? " " + filler(after) : ""))
            field.valueCap = 10_000
            field.selection = NSRange(location: before + (sentence as NSString).length - caretBack, length: 0)
            return field
        }
        // (units before the sentence, units after the caret, a replacement that changes the length)
        for (before, after, replacement, what) in [(15_000, 0, "the", "the caret past the cut"),
                                                   (15_000, 0, "these", "a longer word past the cut"),
                                                   (100, 15_000, "these", "the caret before the cut, the text going past it"),
                                                   (9_990, 0, "these", "a sentence that straddles the cut")] {
            let field = textarea(before, after: after)
            let r = raceFix(field, keyTicks: 0, continuation: "", start: before, replacement: replacement)
            if case .landed = r.outcome {} else { suite.expect(false, "\(name): \(what): \(r.outcome) \(String(describing: r.detail))") }
            let fixed = "We saw \(replacement) dog and ran"
            suite.expect((field.text as String).contains(fixed),
                         "\(name): \(what): the word is replaced")
            suite.expect(field.selection == NSRange(location: before + (fixed as NSString).length, length: 0),
                         "\(name): \(what): the caret is where it was (\(field.selection))")
        }

        var now = 0.0
        func ax(_ field: Field) -> LuskoWriterAX { LuskoWriterAX(backend: field, clock: { now += 0.01; return now }) }
        // Manual does not take the cut value for the whole field.
        for field in [textarea(15_000), textarea(100, after: 15_000)] {
            if case .unavailable = ax(field).readField(pid: 1, budget: 1) {} else { suite.expect(false, "\(name): Manual read a cut value as the field") }
        }
        // A field that really holds 10,000 units is not cut.
        let exact = Field(filler(10_000))
        exact.valueCap = 10_000
        if case .ok(let read) = ax(exact).readField(pid: 1, budget: 1) {
            suite.expect((read.value as NSString).length == 10_000, "\(name): all of it is read")
        } else { suite.expect(false, "\(name): a 10,000 unit field is read") }
        // No answer to the read past the cut: not known, so never the whole field.
        for field in [textarea(100, after: 15_000), Field(filler(10_000))] {
            field.valueCap = 10_000
            field.silentPastCap = true
            if case .timedOut = ax(field).readField(pid: 1, budget: 1) {} else { suite.expect(false, "\(name): Manual trusted a length nobody confirmed") }
            if case .ok(let snap) = ax(field).snapshot(pid: 1, budget: 1) {
                suite.expect(snap.countCut && snap.characterCount == -1, "\(name): the unconfirmed length is not relied on (\(snap.characterCount))")
            } else { suite.expect(false, "\(name): the field is still read at the caret") }
        }
        // A count that is simply wrong is still refused.
        let wrong = Field("We saw teh dog")
        wrong.valueCap = 5
        if case .unavailable = ax(wrong).snapshot(pid: 1, budget: 1) {} else { suite.expect(false, "\(name): a selection past a short count is refused") }
    }

    /// A slow editor (Safari / WebKit) spends the whole write deadline before the typed text lands. The caret must still go back to where the
    /// person was typing (the end), not stay right behind the replaced span.
    private static func caretParkedAfterSlowKeys(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretIsParkedEvenWhenTheWriteDeadlineRanOut"
        let field = Field("We saw teh dog and ran")
        field.delayed = true            // selection and keys land one pause later, and that pause is longer than the whole deadline
        var now = 0.0
        var typed = false
        let ax = LuskoWriterAX(backend: field, clock: { now += 0.01; return now })
        guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { suite.expect(false, "\(name): snapshot"); return }
        let result = ax.replaceByKeys(pid: 1, range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 1, restoreCaret: 22,
                                      preflight: { true }, type: { field.typeKeys("the"); typed = true; return true }, wait: { field.tick(); if typed { now += 5 } })
        suite.expect(field.text as String == "We saw the dog and ran", "\(name): the text landed (\"\(field.text)\")")
        suite.expect(result == .timedOut, "\(name): the spent deadline is still reported as it was (\(result))")
        suite.expect(field.selection == NSRange(location: 22, length: 0), "\(name): the caret is back at the end (\(field.selection))")
    }

    /// The AX route (a native app that applies accessibility writes a moment after they return). The person's keys are released the moment
    /// `replace` returns, so it must not return until the text is in and the caret is back at the end (solar.io: typing landed mid-text).
    private static func axWriteWaitsForCaret(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAXWriteReturnsOnlyOnceTheCaretIsBack"
        let field = Field("We saw teh dog and ran")
        field.delayed = true
        field.allowTextWrite = true
        var now = 0.0
        let ax = LuskoWriterAX(backend: field, clock: { now += 0.01; return now })
        guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { suite.expect(false, "\(name): snapshot"); return }
        let result = ax.replace(range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 1, restoreCaret: 22, wait: { field.tick() })
        suite.expect(result == .verified, "\(name): verified once every write has landed (\(result))")
        suite.expect(field.text as String == "We saw the dog and ran", "\(name): the text is in (\"\(field.text)\")")
        suite.expect(field.selection == NSRange(location: 22, length: 0) && field.axQueue.isEmpty,
                     "\(name): at return the caret is already at the end and nothing is still on its way (\(field.selection), \(field.axQueue.count) queued)")
        // The person's held keys are typed now: they must land after "ran".
        field.typeKeys("XY")
        field.tickKeys()
        suite.expect(field.text as String == "We saw the dog and ranXY", "\(name): the held keys land at the end (\"\(field.text)\")")
    }

    // MARK: the caret goes back by a KEY, so it cannot overtake Strike's own keys (solar.io: typing lands in the wrong place)

    /// Posts like the real poster: the plan's text as key events into the field's key queue, then Cmd+Down in the same queue.
    private final class FieldPoster: LuskoWriterKeyPoster {
        let field: Field
        let perChar: Bool
        var caretKeys = 0
        var posted = false
        var onPost: ((Field) -> Void)?
        init(_ field: Field, perChar: Bool = false) { self.field = field; self.perChar = perChar }
        func post(_ plan: LuskoWriterKeyPlan) -> Bool {
            for _ in 0..<plan.deleteCount { field.backspace() }
            if perChar { for ch in plan.insert { field.typeKeys(String(ch)) } } else if !plan.insert.isEmpty { field.typeKeys(plan.insert) }
            posted = true
            onPost?(field)
            return true
        }
        /// One park (a call), whichever way it was made; `rightKeys` is how many Right arrows it was, `cmdDowns` how many Cmd+Down.
        var rightKeys = 0
        var cmdDowns = 0
        func postCaretToEnd() -> Bool { caretKeys += 1; cmdDowns += 1; field.cmdDown(); return true }
        func postCaretRight(count: Int) -> Bool { caretKeys += 1; rightKeys += count; field.right(count); return true }
    }

    private final class Clock { var now = 0.0 }

    /// One automatic fix of "teh" in a key-written app through the REAL writer. While the write runs, the AX queue lands one write per pause
    /// and `keyTicks` key events land in all; the rest are on their way when `writeSpan` returns. Then the person's held keys are replayed
    /// (`continuation`, typed after everything Strike posted) and everything still in flight lands, AX writes first (the worst order).
    private static func raceFix(_ field: Field, perChar: Bool = false, keyTicks: Int, automatic: Bool = true, continuation: String = "XY",
                                onPost: ((Field) -> Void)? = nil, afterPost: ((Field) -> Void)? = nil, atReturn: ((Field) -> Void)? = nil, frontmost: FrontBox = FrontBox(), text: String = "We saw teh dog and ran",
                                budget: TimeInterval = 2, keysApp: Bool = true, start: Int = 0,
                                span: Range<Int> = 7..<10, replacement: String = "the")
        -> (outcome: LuskoWriterWriter.SpanOutcome, poster: FieldPoster, detail: String?) {
        let clock = Clock()
        let ax = LuskoWriterAX(backend: field, clock: { clock.now += 0.01; return clock.now })
        let poster = FieldPoster(field, perChar: perChar)
        poster.onPost = onPost
        let writer = LuskoWriterWriter(ax: ax, poster: poster, book: LuskoWriterCapabilityBook(clock: { clock.now }))
        writer.keyWriteApp = { _ in keysApp }
        writer.frontmostPID = { frontmost.pid }
        writer.secureInputActive = { false }
        writer.appExcluded = { _ in false }
        var keysLeft = keyTicks
        var afterPostDone = false
        writer.sleep = { _ in
            // the first pause after the replacement keys went out: something happens to the focus before the caret key
            if poster.posted, !afterPostDone { afterPostDone = true; afterPost?(field) }
            clock.now += 0.3
            field.tickAX()
            if keysLeft > 0 { keysLeft -= 1; field.tickKeys() }
        }
        let outcome = writer.writeSpan(bundleID: "com.brave.Browser", pid: 1, sentence: text, span: span, replacement: replacement, probe: "",
                                       expectedStart: start, budget: budget, automatic: automatic)
        let detail = writer.lastSkipDetail
        atReturn?(field)
        // Strike's part is over: the hold releases and the person's keys follow Strike's.
        if !continuation.isEmpty { field.typeKeys(continuation) }
        while !field.axQueue.isEmpty { field.tickAX() }
        while !field.keyQueue.isEmpty { field.tickKeys() }
        return (outcome, poster, detail)
    }

    /// A fix that only removes text (a comma, a doubled word) has an empty replacement. Typing "" posted nothing, the span stayed selected and
    /// the read-back ran out (`holdRanOut` readbackLook.selectionRange in a web app composer and Brave, 12/07-12/08). One Backspace
    /// over the selected span is the write; it verifies like any other.
    private static func removalByBackspace(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testARemovalIsWrittenByOneBackspace"
        for delayed in [false, true] {
            let field = Field("We saw, the dog and ran")
            field.delayed = delayed
            let r = raceFix(field, keyTicks: delayed ? 10 : 0, text: "We saw, the dog and ran", span: 6..<7, replacement: "")
            if case .landed = r.outcome {} else { suite.expect(false, "\(name) delayed=\(delayed): landed (\(r.outcome), \(r.detail ?? "-"))") }
            suite.expect(field.text as String == "We saw the dog and ranXY", "\(name) delayed=\(delayed): comma gone, typing after (\"\(field.text)\")")
        }
        // A doubled word.
        let field = Field("We saw the the dog and ran")
        let r = raceFix(field, keyTicks: 0, text: "We saw the the dog and ran", span: 7..<11, replacement: "")
        if case .landed = r.outcome {} else { suite.expect(false, "\(name) doubled: landed (\(r.outcome), \(r.detail ?? "-"))") }
        suite.expect(field.text as String == "We saw the dog and ranXY", "\(name) doubled: one 'the' left (\"\(field.text)\")")
    }

    /// The replacement keys take longer than the write's whole deadline. Nothing is parked ahead of them through AX: the Cmd+Down queues
    /// behind them, so what the person typed meanwhile lands at the end, after the fixed sentence.
    private static func caretKeyBehindSlowKeys(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretKeyQueuesBehindSlowKeys"
        let field = Field("We saw teh dog and ran")
        field.delayed = true
        let r = raceFix(field, keyTicks: 0)
        suite.expect(r.outcome != .focusMoved, "\(name): the same field, not a focus move (\(r.outcome))")
        suite.expect(r.poster.caretKeys == 1, "\(name): one Cmd+Down was posted (\(r.poster.caretKeys))")
        suite.expect(field.text as String == "We saw the dog and ranXY", "\(name): fixed sentence, then what was typed meanwhile, contiguous (\"\(field.text)\")")
        suite.expect(field.selection == NSRange(location: 24, length: 0), "\(name): the caret is at the end (\(field.selection))")
    }

    /// Only the first key of the replacement has landed when the write gives up: the text no longer reads as unchanged, so an AX park would
    /// have gone ahead of the rest of the keys. The caret key waits behind them.
    private static func caretKeyBehindPartialKeys(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretKeyQueuesBehindPartialKeys"
        let field = Field("We saw teh dog and ran")
        field.delayed = true
        let r = raceFix(field, perChar: true, keyTicks: 1)
        suite.expect(r.poster.caretKeys == 1, "\(name): one Cmd+Down was posted (\(r.poster.caretKeys), \(r.outcome))")
        suite.expect(field.text as String == "We saw the dog and ranXY", "\(name): the rest of the keys landed in the span, the person's keys at the end (\"\(field.text)\")")
        suite.expect(field.selection == NSRange(location: 24, length: 0), "\(name): the caret is at the end (\(field.selection))")
    }

    /// The look after the keys got no answer (a slow editor): the keys went into this field, so the caret key still goes.
    private static func caretKeyAfterTimedOutLook(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretKeyAfterATimedOutLook"
        let field = Field("We saw teh dog and ran")
        field.delayed = true
        let r = raceFix(field, keyTicks: 0, onPost: { $0.failFocusReads = 1 })
        suite.expect(r.outcome == .focusMoved, "\(name): reported as it was (\(r.outcome))")
        suite.expect(r.poster.caretKeys == 1, "\(name): the caret key was posted anyway (\(r.poster.caretKeys))")
        suite.expect(field.text as String == "We saw the dog and ranXY" && field.selection == NSRange(location: 24, length: 0),
                     "\(name): the person's keys land after the fixed sentence (\"\(field.text)\", \(field.selection))")
    }

    /// Keys go to whatever has focus at that instant: right before the caret key the app and the element are checked again, and an element
    /// that cannot be positively identified as the same one gets no key.
    private static func caretKeyNeedsTheSameField(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretKeyIsCheckedRightBeforeItIsPosted"
        let moved = Field("We saw teh dog and ran")
        moved.delayed = true
        let a = raceFix(moved, keyTicks: 0, afterPost: { $0.element = NSObject() })
        suite.expect(a.poster.caretKeys == 0, "\(name): the focus moved to another element after the keys: no Cmd+Down (\(a.poster.caretKeys), \(a.outcome))")
        let silent = Field("We saw teh dog and ran")
        silent.delayed = true
        let b = raceFix(silent, keyTicks: 0, afterPost: { $0.failFocusReads = 50 })
        suite.expect(b.poster.caretKeys == 0, "\(name): the editor does not answer which element is focused: no Cmd+Down (\(b.poster.caretKeys), \(b.outcome))")
        let blip = Field("We saw teh dog and ran")
        blip.delayed = true
        let c = raceFix(blip, keyTicks: 0, afterPost: { $0.failFocusReads = 1 })
        suite.expect(c.poster.caretKeys == 1, "\(name): one missed answer, then the same element is positively seen: the key goes (\(c.poster.caretKeys))")
        // the app is no longer in front when the park comes
        let away = Field("We saw teh dog and ran")
        away.delayed = true
        let front = FrontBox()
        let d = raceFix(away, keyTicks: 0, afterPost: { _ in front.pid = 7 }, frontmost: front)
        suite.expect(d.poster.caretKeys == 0, "\(name): another app in front just before the park: no Cmd+Down (\(d.poster.caretKeys))")
    }

    private final class FrontBox { var pid: Int32 = 1 }

    // MARK: the caret after a PASTED fix (solar.io, 2026-12-05: the cursor jumps back into the last sentence and does not return)

    /// One automatic fix of "teh" by the paste route (an app whose AX text write is learned bad), through the real writer. The person's held
    /// keys (`continuation`) are typed after everything Strike posted, and what is still in flight lands after them in the worst order (AX
    /// writes first).
    private static func pasteRace(_ field: Field, keyTicks: Int, text: String = "We saw teh dog and ran", continuation: String = "XY",
                                  afterPaste: ((Field) -> Void)? = nil) -> (outcome: LuskoWriterWriter.SpanOutcome, poster: FieldPoster) {
        let clock = Clock()
        let ax = LuskoWriterAX(backend: field, clock: { clock.now += 0.01; return clock.now })
        let poster = FieldPoster(field)
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        book.recordAXWrite("com.apple.Safari", works: false)
        let writer = LuskoWriterWriter(ax: ax, poster: poster, book: book)
        writer.keyWriteApp = { _ in false }
        writer.frontmostPID = { 1 }
        writer.secureInputActive = { false }
        writer.appExcluded = { _ in false }
        writer.pasteInsert = { replacement in field.typeKeys(replacement); afterPaste?(field); return true }
        var keysLeft = keyTicks
        writer.sleep = { _ in
            clock.now += 0.3
            field.tickAX()
            if keysLeft > 0 { keysLeft -= 1; field.tickKeys() }
        }
        let outcome = writer.writeSpan(bundleID: "com.apple.Safari", pid: 1, sentence: text, span: 7..<10, replacement: "the", probe: "",
                                       expectedStart: 0, budget: 2, automatic: true)
        if !continuation.isEmpty { field.typeKeys(continuation) }
        while !field.axQueue.isEmpty { field.tickAX() }
        while !field.keyQueue.isEmpty { field.tickKeys() }
        return (outcome, poster)
    }

    private static func caretAfterPastedFix(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testThePersonsNextKeysLandAfterAPastedFix"
        // 1. The editor applies the paste late (a web view, Messages), after the write's whole deadline. An AX selection write goes to the
        // editor by another route and lands ahead of the paste: the caret key queues behind the paste instead.
        let slow = Field("We saw teh dog and ran")
        slow.delayed = true
        let a = pasteRace(slow, keyTicks: 0)
        suite.expect(slow.text as String == "We saw the dog and ranXY", "\(name): late paste: the fixed sentence, then what was typed meanwhile (\"\(slow.text)\", \(a.outcome))")
        suite.expect(slow.selection == NSRange(location: 24, length: 0) && a.poster.caretKeys == 1,
                     "\(name): late paste: the caret is at the end by one posted Cmd+Down (\(slow.selection), keys \(a.poster.caretKeys))")
        // 2. The paste lands at once but the editor puts the caret back behind the pasted word and ignores every AX selection write after it:
        // the read-back never shows the caret at the end, and nothing AX can do moves it.
        let stubborn = Field("We saw teh dog and ran")
        var pastedAlready = false
        stubborn.afterSelect = { f in if pastedAlready { f.selection = NSRange(location: 10, length: 0) } }
        let b = pasteRace(stubborn, keyTicks: 0, afterPaste: { _ in pastedAlready = true })
        suite.expect(stubborn.text as String == "We saw the dog and ranXY", "\(name): AX selection ignored after the paste: the person's keys still land at the end (\"\(stubborn.text)\", \(b.outcome))")
        suite.expect(stubborn.selection == NSRange(location: 24, length: 0) && b.poster.caretKeys == 1,
                     "\(name): AX selection ignored after the paste: the caret key put it back (\(stubborn.selection), keys \(b.poster.caretKeys))")
        // 3. A3 stays as it was: a trailing newline after the caret is not passed by a Cmd+Down, so the caret is parked through AX.
        let tail = Field("We saw teh dog and ran\n")
        tail.selection = NSRange(location: 22, length: 0)
        let c = pasteRace(tail, keyTicks: 0, continuation: "")
        suite.expect(tail.text as String == "We saw the dog and ran\n" && tail.selection == NSRange(location: 22, length: 0) && c.poster.cmdDowns == 0,
                     "\(name): a trailing newline: fixed by paste, caret parked by Right arrows, no Cmd+Down (\"\(tail.text.debugDescription)\", \(tail.selection), keys \(c.poster.caretKeys), \(c.outcome))")
    }

    // MARK: B2, select by AX and paste, for an app that reads but ignores the AX write (Safari, Messages, Word)

    private struct PasteRig {
        let field: Field
        let writer: LuskoWriterWriter
        let book: LuskoWriterCapabilityBook
        let poster: FieldPoster
        let front: FrontBox
        let pastes: PasteLog
    }
    private final class PasteLog { var texts = [String]() }

    /// A native app (no key route) whose field reads and takes AX selections but refuses the AX text write. `paste` is what Cmd-V does.
    private static func pasteRig(_ field: Field, book: LuskoWriterCapabilityBook? = nil, secure: Bool = false,
                                 paste: ((Field, String) -> Bool)? = nil) -> PasteRig {
        let clock = Clock()
        let ax = LuskoWriterAX(backend: field, clock: { clock.now += 0.01; return clock.now })
        let poster = FieldPoster(field)
        let book = book ?? LuskoWriterCapabilityBook(clock: { clock.now })
        let writer = LuskoWriterWriter(ax: ax, poster: poster, book: book)
        let front = FrontBox()
        let log = PasteLog()
        writer.keyWriteApp = { _ in false }
        writer.frontmostPID = { front.pid }
        writer.secureInputActive = { secure }
        writer.appExcluded = { _ in false }
        writer.sleep = { _ in clock.now += 0.3 }
        writer.pasteInsert = { text in
            log.texts.append(text)
            if let paste { return paste(field, text) }
            field.typeKeys(text)
            return true
        }
        return PasteRig(field: field, writer: writer, book: book, poster: poster, front: front, pastes: log)
    }

    private static func fix(_ r: PasteRig, bundle: String = "com.apple.Safari", text: String = "We saw teh dog and ran", span: Range<Int> = 7..<10,
                            replacement: String = "the") -> LuskoWriterWriter.SpanOutcome {
        r.writer.writeSpan(bundleID: bundle, pid: 1, sentence: text, span: span, replacement: replacement, probe: "", expectedStart: 0, budget: 2, automatic: true)
    }

    private static func isLanded(_ o: LuskoWriterWriter.SpanOutcome) -> Bool { if case .landed = o { return true } else { return false } }

    private static func pasteFallbackLands(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testStrikePastesWhereTheAppIgnoresTheAXWrite"
        // First fix in an app nobody has learned: the AX write is refused, and the very same call selects and pastes.
        let field = Field("We saw teh dog and ran")
        let r = pasteRig(field)
        let first = fix(r)
        suite.expect(isLanded(first) && field.text as String == "We saw the dog and ran", "\(name): the fix landed by paste in the same call (\(first), \"\(field.text)\")")
        suite.expect(r.pastes.texts == ["the"] && !r.poster.posted, "\(name): the replacement was pasted once and nothing was typed (\(r.pastes.texts))")
        suite.expect(field.selection == NSRange(location: 22, length: 0), "\(name): the caret ends at the end of the text (\(field.selection))")
        let cap = r.book.capability(for: "com.apple.Safari")
        suite.expect(cap.axWrite == .no && cap.pasteWrite == .yes && cap.failures.isEmpty,
                     "\(name): learned axWrite no, pasteWrite yes, and nothing counted against the app (\(cap.axWrite), \(cap.pasteWrite), \(cap.failures.count))")
        // The next fix skips the AX write altogether.
        let tries = field.textWrites
        field.typeKeys(" and teh cat")
        let next = fix(r, text: "We saw the dog and ran and teh cat", span: 27..<30)
        suite.expect(isLanded(next) && field.text as String == "We saw the dog and ran and the cat" && field.textWrites == tries,
                     "\(name): a learned app is pasted at once, no AX text write (\(next), writes \(field.textWrites - tries), \"\(field.text)\")")
        // Gecko is pasted first: its AX write lands in the wrong place, so it is never tried.
        let gecko = Field("We saw teh dog and ran")
        let g = pasteRig(gecko)
        let landed = fix(g, bundle: "org.mozilla.firefox")
        suite.expect(isLanded(landed) && gecko.textWrites == 0 && g.pastes.texts == ["the"], "\(name): Firefox is pasted first, no AX text write (\(landed), writes \(gecko.textWrites))")
        // The replacement with a blank end is typed, not pasted (an editor may trim a paste).
        let blank = Field("We saw teh dog and ran")
        let learnedBad = LuskoWriterCapabilityBook(clock: { 0 })
        learnedBad.recordAXWrite("com.apple.Safari", works: false)
        let b = pasteRig(blank, book: learnedBad)
        let typed = fix(b, replacement: "the ")
        suite.expect(isLanded(typed) && b.pastes.texts.isEmpty && b.poster.posted, "\(name): a replacement with a blank end is typed (\(typed), pastes \(b.pastes.texts))")
        // An editor that curls the quotes as it takes the paste still verifies (folded compare).
        let quotes = Field("We saw dont dog and ran")
        let q = pasteRig(quotes) { f, _ in f.typeKeys("don\u{2019}t"); return true }
        let curled = fix(q, text: "We saw dont dog and ran", span: 7..<11, replacement: "don't")
        suite.expect(isLanded(curled), "\(name): a curled apostrophe reads back as the replacement (\(curled), \"\(quotes.text)\")")
    }

    private static func pasteNeedsItsProof(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAPasteNeverGoesWithoutItsProof"
        func learned() -> LuskoWriterCapabilityBook {
            let book = LuskoWriterCapabilityBook(clock: { 0 })
            book.recordAXWrite("com.apple.Safari", works: false)
            book.recordPasteWrite("com.apple.Safari", works: true)
            return book
        }
        // the span stops reading as the sentence's own text after it was selected (the editor rewrote it): no paste, nothing counted
        let changed = Field("We saw teh dog and ran")
        changed.afterSelect = { f in f.text = NSMutableString(string: "We saw xyz dog and ran") }
        let c = pasteRig(changed, book: learned())
        let stale = fix(c)
        suite.expect(stale == .stale && c.pastes.texts.isEmpty && changed.text as String == "We saw xyz dog and ran" && c.book.capability(for: "com.apple.Safari").failures.isEmpty,
                     "\(name): the span changed after the selection: no paste, a benign skip (\(stale), pastes \(c.pastes.texts))")
        // another field took the focus after the selection
        let swapped = Field("We saw teh dog and ran")
        swapped.afterSelect = { f in f.element = NSObject() }
        let s = pasteRig(swapped, book: learned())
        let moved = fix(s)
        suite.expect(moved == .focusMoved && s.pastes.texts.isEmpty, "\(name): the focus moved to another field: no paste (\(moved), pastes \(s.pastes.texts))")
        // another field takes the focus AFTER the selection was proven, right before Cmd-V: the last look names the element, so no paste
        let late = Field("We saw teh dog and ran")
        late.afterSelect = { f in if f.swapFocusAtRead == nil, f.selection.length > 0 { f.swapFocusAtRead = 2 } }
        let l = pasteRig(late, book: learned())
        let lateMove = fix(l)
        suite.expect(l.pastes.texts.isEmpty && late.text as String == "We saw teh dog and ran",
                     "\(name): the focus moved between the proof and Cmd-V: no paste (\(lateMove), pastes \(l.pastes.texts))")
        // the editor moved the selection off the span
        let off = Field("We saw teh dog and ran")
        off.afterSelect = { f in f.selection = NSRange(location: 0, length: 0) }
        let o = pasteRig(off, book: learned())
        let notSelected = fix(o)
        suite.expect(notSelected == .focusMoved && o.pastes.texts.isEmpty, "\(name): the selection is not the span: no paste (\(notSelected), pastes \(o.pastes.texts))")
        // another app in front
        let away = Field("We saw teh dog and ran")
        let a = pasteRig(away, book: learned())
        a.front.pid = 9
        let notFront = fix(a)
        suite.expect(notFront == .focusMoved && a.pastes.texts.isEmpty && away.text as String == "We saw teh dog and ran",
                     "\(name): the app is not frontmost: no paste, text untouched (\(notFront), pastes \(a.pastes.texts))")
        // secure input
        let secureField = Field("We saw teh dog and ran")
        let sec = pasteRig(secureField, book: learned(), secure: true)
        let blocked = fix(sec)
        suite.expect(blocked == .focusMoved && sec.pastes.texts.isEmpty, "\(name): secure input is on: no paste (\(blocked), pastes \(sec.pastes.texts))")
        // NEVER BLIND: a field AX cannot read gets no paste, whatever the book has learned
        let unreadable = Field("We saw teh dog and ran")
        unreadable.failFocusReads = 100
        let u = pasteRig(unreadable, book: learned())
        let blind = fix(u)
        suite.expect(blind == .unavailable && u.pastes.texts.isEmpty, "\(name): an unreadable field is never pasted into (\(blind), pastes \(u.pastes.texts))")
        // the sentence is not where the review saw it
        let moved2 = Field("Hi. We saw teh dog and ran")
        let m = pasteRig(moved2, book: learned())
        let notThere = fix(m)
        suite.expect(notThere == .stale && m.pastes.texts.isEmpty, "\(name): the sentence is not at its place: no paste (\(notThere))")
    }

    private static func pasteThatDoesNotLand(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testWhatHappensWhenAPasteDoesNotLand"
        // the editor mangles what it is pasted: reported as it is, text left alone, no second attempt in the same call (a paste that does not
        // read back by the deadline is a timeout, which is not learned as "paste does not work": a slow app is not a broken one)
        let mangled = Field("We saw teh dog and ran")
        let r = pasteRig(mangled) { f, _ in f.typeKeys("thx"); return true }
        let bad = fix(r)
        suite.expect((bad == .failed(.axReadbackMismatch) || bad == .timedOut) && mangled.text as String == "We saw thx dog and ran" && r.pastes.texts == ["the"],
                     "\(name): a mangled paste is reported, text left as it is, pasted once (\(bad), \"\(mangled.text)\", pastes \(r.pastes.texts))")
        suite.expect(r.book.capability(for: "com.apple.Safari").pasteWrite != .yes, "\(name): a paste that did not read back is never learned as working")
        // a paste learned not to work is typed instead
        let known = LuskoWriterCapabilityBook(clock: { 0 })
        known.recordAXWrite("com.apple.Safari", works: false)
        known.recordPasteWrite("com.apple.Safari", works: false)
        let again = Field("We saw teh dog and ran")
        let typed = pasteRig(again, book: known)
        let outcome = fix(typed)
        suite.expect(isLanded(outcome) && typed.pastes.texts.isEmpty && typed.poster.posted && again.text as String == "We saw the dog and ran",
                     "\(name): where the paste is learned not to work the replacement is typed (\(outcome), pastes \(typed.pastes.texts))")
        // Cmd-V could not be sent
        let refused = Field("We saw teh dog and ran")
        let n = pasteRig(refused) { _, _ in false }
        let notSent = fix(n)
        suite.expect(!isLanded(notSent) && refused.text as String == "We saw teh dog and ran" && refused.selection == NSRange(location: 22, length: 0),
                     "\(name): a paste that could not be sent leaves the text and puts the caret back (\(notSent), \(refused.selection))")
    }

    private static func pasteLearningAndRoutes(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testPasteLearningAndRoutes"
        typealias R = LuskoWriterWriteRoute
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false, pasteWrite: .yes) == .paste, "\(name): an app that learned paste is pasted first")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false, axWriteKnownBad: true, pasteWrite: .no) == .keys, "\(name): a paste that failed falls back to typed keys")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: false, pastesFirst: true) == .paste, "\(name): a pastes-first app is pasted")
        suite.expect(R.route(chromiumOptedIn: false, axWriteEarned: true, axWriteKnownBad: true, pasteWrite: .yes) == .ax, "\(name): an earned AX write wins")
        suite.expect(R.route(chromiumOptedIn: true, axWriteEarned: false, pasteWrite: .yes) == .keys, "\(name): Chromium keeps its own route")
        suite.expect(R.pastesFirst("org.mozilla.firefox") && !R.pastesFirst("com.apple.Safari"), "\(name): only Gecko pastes first")
        // a capability file written before pasteWrite existed still loads, and the new field survives a round trip
        let old = Data(#"{"com.apple.Safari":{"axRead":"yes","axWrite":"no","keysVerified":2,"failures":[]}}"#.utf8)
        let book = LuskoWriterCapabilityBook(clock: { 0 })
        book.load(old)
        let cap = book.capability(for: "com.apple.Safari")
        suite.expect(cap.axRead == .yes && cap.axWrite == .no && cap.pasteWrite == .unknown && cap.keysVerified == 2, "\(name): an older capability file loads (\(cap))")
        book.recordPasteWrite("com.apple.Safari", works: true)
        let copy = LuskoWriterCapabilityBook(clock: { 0 })
        copy.load(book.encoded() ?? Data())
        suite.expect(copy.capability(for: "com.apple.Safari").pasteWrite == .yes && copy.capability(for: "com.apple.Safari").axWrite == .no, "\(name): pasteWrite persists")
        suite.expect(LuskoWriterAX.quoteFolded("It\u{2019}s \u{201C}ok\u{201D}") == "It's \"ok\"", "\(name): quotes fold, nothing else")
    }

    /// Every other way out of the key write.
    private static func caretKeyExits(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretKeyExitsOfTheKeyWrite"
        // verified: the replacement landed and the caret key still goes (the sentence may not be the last thing in the field)
        let ok = Field("We saw teh dog and ran")
        let verified = raceFix(ok, keyTicks: 0)
        suite.expect({ if case .landed = verified.outcome { return true } else { return false } }() && verified.poster.caretKeys == 1
                     && ok.text as String == "We saw the dog and ranXY", "\(name): verified: \(verified.outcome), keys \(verified.poster.caretKeys), \"\(ok.text)\"")
        // a genuinely different element in focus after the keys: no key goes to it
        let other = Field("We saw teh dog and ran")
        let moved = raceFix(other, keyTicks: 0, continuation: "", onPost: { $0.element = NSObject() })
        suite.expect(moved.outcome == .focusMoved && moved.poster.caretKeys == 0, "\(name): another element in focus: no caret key (\(moved.outcome), keys \(moved.poster.caretKeys))")
        // the editor mangled the replacement: left alone (never an AX text write), caret key posted
        let mangled = Field("We saw teh dog and ran")
        mangled.allowTextWrite = true
        let bad = raceFix(mangled, keyTicks: 0, continuation: "") { f in f.text = NSMutableString(string: "We saw thx dog and ran"); f.selection = NSRange(location: 10, length: 0) }
        suite.expect(bad.outcome != .focusMoved && !({ if case .landed = bad.outcome { return true } else { return false } }()) && mangled.text as String == "We saw thx dog and ran"
                     && bad.poster.caretKeys == 1, "\(name): mangled: left as it is, caret key posted (\(bad.outcome), \"\(mangled.text)\", keys \(bad.poster.caretKeys))")
        // an automatic fix with the caret NOT at the end is made, and the caret goes back by Right arrows to exactly where it was
        let mid = Field("We saw teh dog and ran tail")
        mid.selection = NSRange(location: 22, length: 0)
        let made = raceFix(mid, keyTicks: 0, continuation: "")
        suite.expect({ if case .landed = made.outcome { return true } else { return false } }() && mid.text as String == "We saw the dog and ran tail"
                     && made.poster.rightKeys == 12 && made.poster.cmdDowns == 0 && mid.selection == NSRange(location: 22, length: 0),
                     "\(name): automatic, caret mid-text: fixed, 12 Right arrows, caret where it was (\(made.outcome), \"\(mid.text)\", \(mid.selection), right \(made.poster.rightKeys))")
        let selected = Field("We saw teh dog and ran")
        selected.selection = NSRange(location: 18, length: 4)
        let skippedSel = raceFix(selected, keyTicks: 0, continuation: "")
        suite.expect(skippedSel.outcome == .selection && selected.text as String == "We saw teh dog and ran", "\(name): automatic, something selected: skipped (\(skippedSel.outcome))")
        // a MANUAL fix with the caret mid-text lands too, and the caret goes back by Right arrows as well
        let manual = Field("We saw teh dog and ran tail")
        manual.selection = NSRange(location: 22, length: 0)
        let hand = raceFix(manual, keyTicks: 0, automatic: false, continuation: "")
        suite.expect(hand.poster.rightKeys == 12 && manual.text as String == "We saw the dog and ran tail" && manual.selection == NSRange(location: 22, length: 0),
                     "\(name): manual, caret mid-text: fixed, caret put back by keys (\(hand.outcome), \"\(manual.text)\", \(manual.selection))")
    }

    /// Max 2026-12-07: "It leaves my cursor in the middle of sentences instead of returning it to the end." Cmd+Down is not "end of the text" in
    /// every key-written app, so the caret goes back by k Right arrows even when it was at the end. A host that ignores Cmd+Down, or sends it to
    /// the start, still ends with the caret where the person was.
    private static func caretReturnsWithoutCmdDown(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testTheCaretReturnsEvenWhereCmdDownMeansNothing"
        let ignoring = Field("We saw teh dog and ran")
        ignoring.cmdDownIgnored = true
        let a = raceFix(ignoring, keyTicks: 0)
        suite.expect(ignoring.text as String == "We saw the dog and ranXY" && a.poster.cmdDowns == 0 && a.poster.rightKeys == 12,
                     "\(name): Cmd+Down ignored by the host: the person's keys land at the end (\"\(ignoring.text)\", cmdDowns \(a.poster.cmdDowns), right \(a.poster.rightKeys))")
        let wrong = Field("We saw teh dog and ran")
        wrong.cmdDownGoesTo = 0
        _ = raceFix(wrong, keyTicks: 0)
        suite.expect(wrong.text as String == "We saw the dog and ranXY", "\(name): Cmd+Down goes to the start: the person's keys still land at the end (\"\(wrong.text)\")")
        let slow = Field("We saw teh dog and ran")
        slow.delayed = true
        slow.cmdDownIgnored = true
        _ = raceFix(slow, keyTicks: 0)
        suite.expect(slow.text as String == "We saw the dog and ranXY" && slow.selection == NSRange(location: 24, length: 0), "\(name): slow host: \"\(slow.text)\", \(slow.selection)")
    }

    /// Text after the caret (a signature under the line being written): the fix is made, the signature is untouched, the caret is where it was,
    /// and the person's held keys land at the caret, not inside the sentence.
    private static func midTextSignature(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testASentenceAboveASignatureIsFixedAndTheCaretStays"
        let signature = "\n\nBest,\nSam\n"
        let field = Field("We saw teh dog and ran" + signature)
        field.selection = NSRange(location: 22, length: 0)
        field.delayed = true
        let r = raceFix(field, keyTicks: 0)
        suite.expect(r.outcome != .caretNotAtEnd && r.outcome != .focusMoved, "\(name): not skipped (\(r.outcome))")
        suite.expect(field.text as String == "We saw the dog and ranXY" + signature, "\(name): held keys land right after the sentence, the signature is untouched (\"\(field.text)\")")
        suite.expect(field.selection == NSRange(location: 24, length: 0), "\(name): the caret is after what the person typed (\(field.selection))")
        let quiet = Field("We saw teh dog and ran" + signature)
        quiet.selection = NSRange(location: 22, length: 0)
        let q = raceFix(quiet, keyTicks: 0, continuation: "")
        suite.expect(quiet.selection == NSRange(location: 22, length: 0) && q.poster.rightKeys == 12, "\(name): no keys typed: the caret is where it was (\(quiet.selection))")
        // the sentence is longer after the span: the caret keeps its distance
        let inner = Field("We saw teh dog and ran far" + signature)
        inner.selection = NSRange(location: 26, length: 0)
        let i = raceFix(inner, keyTicks: 0, continuation: "", text: "We saw teh dog and ran far")
        suite.expect(inner.selection == NSRange(location: 26, length: 0) && i.poster.rightKeys == 16, "\(name): caret after \"far\": \(inner.selection), keys \(i.poster.rightKeys)")
    }

    /// k counts Characters, not UTF-16 units: an emoji, a ZWJ family and an accented letter written as two scalars each take ONE Right arrow.
    private static func rightPressesCountCharacters(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testTheRightArrowCountIsCharactersNotUnits"
        let between = " \u{1F600} cafe\u{301} \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let head = "We saw teh" + between
        let field = Field(head + "\nSig")
        field.selection = NSRange(location: (head as NSString).length, length: 0)
        let r = raceFix(field, keyTicks: 0, continuation: "", text: head)
        suite.expect(between.count == 9 && (between as NSString).length > 9, "\(name): the case is real: \(between.count) Characters in \((between as NSString).length) units")
        suite.expect(r.poster.rightKeys == 9, "\(name): nine Right arrows, not the unit count (\(r.poster.rightKeys))")
        suite.expect(field.text as String == "We saw the" + between + "\nSig" && field.selection == NSRange(location: (head as NSString).length, length: 0),
                     "\(name): the caret is back after the family emoji (\(field.selection))")
    }

    /// Chromium resolves a selection that ends at a line end to the start of the next line, so typing over it would also delete the line
    /// break (real Brave contenteditable, 2026-12-07). A span ending at a line break is skipped with a note and the newline stays; a span
    /// ending mid-line still writes.
    private static func spanEndsAtLineBreak(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testASpanEndingAtALineBreakIsNotWrittenByKeys"
        for lb in ["\n", "\r", "\u{2028}", "\u{2029}"] {
            let field = Field("We saw teh" + lb + "next line")
            field.selection = NSRange(location: 10, length: 0)
            let r = raceFix(field, keyTicks: 0, continuation: "", text: "We saw teh")
            suite.expect(r.outcome == .caretNotAtEnd && r.detail == "spanEndsAtLineBreak",
                         "\(name): break U+\(lb.unicodeScalars.first!.value): skipped with the note (\(r.outcome), \(String(describing: r.detail)))")
            suite.expect(field.text as String == "We saw teh" + lb + "next line" && r.poster.rightKeys == 0,
                         "\(name): nothing written, the line break stays (\"\(field.text)\")")
        }
        let mid = Field("We saw teh dog\nnext line")
        mid.selection = NSRange(location: 14, length: 0)
        let m = raceFix(mid, keyTicks: 0, continuation: "", text: "We saw teh dog")
        suite.expect({ if case .landed = m.outcome { return true } else { return false } }() && mid.text as String == "We saw the dog\nnext line",
                     "\(name): a span ending mid-line still writes (\(m.outcome), \"\(mid.text)\")")
    }

    /// Noet (Chromium contenteditable, `line<div>line</div>`): the AX text has no newline, so the span "teh dog" below reads as one
    /// sentence, yet the field's own line geometry puts its two ends on two lines; typing over it would delete the break. The field says
    /// so through AXLineForIndex, or (when it does not answer that) through AXBoundsForRange of the span's first and last unit.
    private static func spanCrossesHiddenLine(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testASpanAcrossAHiddenLineBreakIsNotWrittenByKeys"
        let glued = "We saw teh dog and ran"
        for (label, line, bounds) in [("AXLineForIndex", true, false), ("AXBoundsForRange", false, true), ("both", true, true)] {
            let field = Field(glued)
            field.selection = NSRange(location: 22, length: 0)
            field.hiddenBreak = 9   // the span 7..<10 starts on line 1 and ends on line 2
            field.answersLine = line; field.answersBounds = bounds
            let r = raceFix(field, keyTicks: 0, continuation: "")
            suite.expect(r.outcome == .caretNotAtEnd && r.detail == "spanCrossesLine", "\(name): \(label): skipped with the note (\(r.outcome), \(String(describing: r.detail)))")
            suite.expect(field.text as String == glued && r.poster.rightKeys == 0, "\(name): \(label): nothing written (\"\(field.text)\")")
        }
        // Same break, but the span is wholly on one line: written.
        for (label, line, bounds) in [("AXLineForIndex", true, false), ("AXBoundsForRange", false, true)] {
            let field = Field(glued)
            field.selection = NSRange(location: 22, length: 0)
            field.hiddenBreak = 15
            field.answersLine = line; field.answersBounds = bounds
            let r = raceFix(field, keyTicks: 0, continuation: "")
            suite.expect({ if case .landed = r.outcome { return true } else { return false } }() && field.text as String == "We saw the dog and ran",
                         "\(name): \(label): a span on one line still writes (\(r.outcome), \"\(field.text)\")")
        }
        // The field says nothing usable (no line answer, no bounds, or the zero placeholder rect): behaviour is as before, the write goes on.
        for (label, bounds, zero) in [("no answer", false, false), ("zero rect", true, true)] {
            let field = Field(glued)
            field.selection = NSRange(location: 22, length: 0)
            field.hiddenBreak = 9
            field.answersBounds = bounds; field.boundsAreZero = zero
            let r = raceFix(field, keyTicks: 0, continuation: "")
            suite.expect({ if case .landed = r.outcome { return true } else { return false } }() && field.text as String == "We saw the dog and ran",
                         "\(name): \(label): not readable, not failed closed (\(r.outcome), \"\(field.text)\")")
        }
    }

    private static func hiddenBreaksMapped(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testHiddenLineBreaksArePutBackAndOffsetsMapped"
        // "one two" / "teh end" / "last", the caret after "last".
        guard let map = LuskoWriterLineMap.align(glued: "one twoteh endlast", value: "one two\nteh end\nlast") else {
            suite.expect(false, "\(name): aligned"); return
        }
        suite.expect(map.before == "one two\nteh end\nlast" && map.hidden == [7, 14] && map.logicalCaret == 20 && map.after == "",
                     "\(name): \(map)")
        suite.expect(map.axRange(NSRange(location: 8, length: 3)) == NSRange(location: 7, length: 3), "\(name): the first word of line 2")
        suite.expect(map.axRange(NSRange(location: 12, length: 2)) == NSRange(location: 11, length: 2), "\(name): mid line 2")
        suite.expect(map.axRange(NSRange(location: 16, length: 4)) == NSRange(location: 14, length: 4), "\(name): line 3")
        suite.expect(map.axRange(NSRange(location: 4, length: 3)) == nil, "\(name): a range ending at a break")
        suite.expect(map.axRange(NSRange(location: 4, length: 7)) == nil, "\(name): a range holding a break")
        suite.expect(map.axRange(NSRange(location: 16, length: 9)) == nil, "\(name): a range past the caret")
        let empty = LuskoWriterLineMap.align(glued: "oneteh", value: "one\n\nteh")
        suite.expect(empty?.hidden == [3, 3] && empty?.axRange(NSRange(location: 5, length: 3)) == nil, "\(name): after an empty line: \(String(describing: empty))")
        let atCaret = LuskoWriterLineMap.align(glued: "oneteh", value: "one\nteh\nmore")
        suite.expect(atCaret?.after == "\nmore" && atCaret?.axRange(NSRange(location: 4, length: 3)) == nil, "\(name): a range ending at the break after the caret")
        suite.expect(LuskoWriterLineMap.align(glued: "onetwo", value: "one\nthree") == nil, "\(name): other text")
        suite.expect(LuskoWriterLineMap.align(glued: "onetwo", value: "one\n") == nil, "\(name): a short value")
        suite.expect(LuskoWriterLineMap.align(glued: "one\ntwo", value: "one\n\ntwo") == nil, "\(name): a shown break beside a hidden one")
        suite.expect(LuskoWriterLineMap.align(glued: "one", value: "one\ntwo") == nil, "\(name): nothing hidden before the caret")
    }

    /// The caret at the glued offset `caret` (nil: the end) in a contenteditable of these lines.
    private static func blocks(_ lines: [String], caret: Int? = nil) -> Field {
        let field = Field(lines.joined())
        var at = 0
        for line in lines.dropLast() { at += (line as NSString).length; field.blockBreaks.append(at) }
        field.selection = NSRange(location: caret ?? field.text.length, length: 0)
        return field
    }

    private static func gluedLinesAreFixed(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAReviewReadsAndFixesGluedLines"
        // The review's read has the lines apart, so the sentence on line 2 is not glued to line 1's last word.
        let read = blocks(["The budget passed", "teh dog ran."])
        var now = 0.0
        let ax = LuskoWriterAX(backend: read, clock: { now += 0.01; return now })
        let writer = LuskoWriterWriter(ax: ax, poster: FieldPoster(read), book: LuskoWriterCapabilityBook(clock: { now }))
        writer.keyWriteApp = { _ in true }
        writer.bundleIDForReads = "com.brave.Browser"
        if case .read(let got) = writer.readForReview(pid: 1) {
            suite.expect(got.before == "The budget passed\nteh dog ran." && got.caret == 30, "\(name): read \(got.before.debugDescription) caret \(got.caret)")
        } else { suite.expect(false, "\(name): read") }

        // First word of line 2, the caret at the end of the text on the same line: Right arrows walk it back.
        let first = blocks(["The budget passed", "teh dog ran."])
        let r1 = raceFix(first, keyTicks: 0, text: "teh dog ran.", start: 18, span: 0..<3)
        if case .landed(let landed) = r1.outcome {
            suite.expect(landed.fieldBefore == "The budget passed\nthe dog ran." && landed.sentenceStart == 18, "\(name): landed \(landed)")
        } else { suite.expect(false, "\(name): first word: \(r1.outcome) \(String(describing: r1.detail))") }
        suite.expect(first.blockValue == "The budget passed\nthe dog ran.XY" && r1.poster.rightKeys == 9, "\(name): \(first.blockValue.debugDescription) keys \(r1.poster.rightKeys)")

        // A line between the sentence and the caret: the caret goes to the end of the text, where it was.
        let above = blocks(["We saw teh dog.", "more"])
        let r2 = raceFix(above, keyTicks: 0, text: "We saw teh dog.", start: 0)
        suite.expect(above.blockValue == "We saw the dog.\nmoreXY" && r2.poster.caretKeys == 1 && r2.poster.rightKeys == 0,
                     "\(name): \(r2.outcome) \(above.blockValue.debugDescription) keys \(r2.poster.caretKeys)/\(r2.poster.rightKeys)")

        // The caret mid-line with a later line: the Right arrows stay on the line.
        let middle = blocks(["Header", "We saw teh dog and ran", "tail"], caret: 6 + 14)
        let r3 = raceFix(middle, keyTicks: 0, text: "We saw teh dog", start: 7)
        suite.expect(middle.blockValue == "Header\nWe saw the dogXY and ran\ntail" && r3.poster.rightKeys == 4,
                     "\(name): \(r3.outcome) \(middle.blockValue.debugDescription) keys \(r3.poster.rightKeys)")

        // A field longer than the read window: the offsets still count from the start of the field.
        let filler = String(repeating: "word ", count: 500)
        let long = blocks([filler, "teh end."])
        let r4 = raceFix(long, keyTicks: 0, continuation: "", text: "teh end.", start: 2501, span: 0..<3)
        suite.expect(long.blockValue == filler + "\nthe end.", "\(name): long field: \(r4.outcome) \(String(describing: r4.detail))")
    }

    private static func gluedLinesSkip(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAFixAcrossGluedLinesSkipsWhenThePlaceIsNotCertain"
        func skips(_ label: String, _ field: Field, sentence: String, start: Int, span: Range<Int>) {
            let value = field.blockValue
            let r = raceFix(field, keyTicks: 0, continuation: "", text: sentence, start: start, span: span)
            suite.expect(r.outcome == .caretNotAtEnd && r.detail == "hiddenLineBreaks", "\(name): \(label): \(r.outcome) \(String(describing: r.detail))")
            suite.expect(field.blockValue == value && r.poster.caretKeys == 0 && r.poster.rightKeys == 0, "\(name): \(label): nothing written (\(field.blockValue.debugDescription))")
        }
        skips("the span ends at a break", blocks(["We saw teh", "more"]), sentence: "We saw teh", start: 0, span: 7..<10)
        // Return just pressed: AXValue has a break after everything, and the offsets cannot say which side the caret is on.
        let returned = blocks(["Header", "We saw teh dog", ""])
        skips("a break at the caret", returned, sentence: "We saw teh dog", start: 7, span: 7..<10)
        skips("the caret mid-document with a line between", blocks(["We saw teh dog.", "more", "tail"], caret: 19), sentence: "We saw teh dog.", start: 0, span: 7..<10)
        skips("an empty line before the word", blocks(["Header", "", "teh dog."]), sentence: "teh dog.", start: 8, span: 0..<3)
    }

    private static func timeOutSwitchLapses(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testATimeOutSwitchToManualLapses"
        let app = "com.brave.Browser"
        var now = 1000.0
        let book = LuskoWriterCapabilityBook(clock: { now })
        for _ in 0..<3 { book.recordFailure(app, .axTimeout) }
        suite.expect(book.isDowngraded(app), "\(name): three time-outs switch the app")
        now = 1119
        suite.expect(book.isDowngraded(app), "\(name): still Manual at 119 s")
        now = 1120
        suite.expect(!book.isDowngraded(app) && book.downgradedBundleIDs.isEmpty && book.downgradeReason(for: app) == nil, "\(name): back at 120 s")
        suite.expect(book.recordFailure(app, .axTimeout), "\(name): one more time-out switches it again")
        now = 1359
        suite.expect(book.isDowngraded(app), "\(name): the second wait is 240 s")
        now = 1360
        suite.expect(!book.isDowngraded(app), "\(name): back after 240 s")
        book.recordSuccess(app)
        suite.expect(!book.recordFailure(app, .axTimeout), "\(name): after a fix that worked it takes three again")

        // A refusal or a bad read-back is not a slow app: those switches stay.
        let refused = LuskoWriterCapabilityBook(clock: { now })
        refused.recordFailure(app, .axTimeout)
        refused.recordFailure(app, .axTimeout)
        refused.recordFailure(app, .axReadbackMismatch)
        now += 100_000
        suite.expect(refused.isDowngraded(app), "\(name): a switch with a bad read-back in it stays")
        let later = LuskoWriterCapabilityBook(clock: { now })
        for _ in 0..<3 { later.recordFailure(app, .axTimeout) }
        later.recordFailure(app, .axWriteRejected)
        now += 100_000
        suite.expect(later.isDowngraded(app), "\(name): a refusal while switched makes it stay")
    }

    /// Noet in Brave (VM 2026-12-07): AXLineForIndex answers 0 for every index and AXBoundsForRange a zero rect, and the ranged read of the
    /// text before the caret is glued (no "\n" between `<div>` lines) while AXValue holds the breaks (the tail range is refused, so count
    /// equals the value's length and a length check cannot see it). The glued text no longer sits in AXValue at the caret's offsets: the
    /// span is skipped, on the keys route and on the AX route, and nothing is written. Where everything agrees the write goes on; where
    /// agreement cannot be proven (AXValue over the cap or unreadable) only the posted-keys apps skip.
    private static func fieldHidesLineBreaks(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAFieldThatHidesLineBreaksIsNotWrittenByKeys"
        let glued = "We saw teh dog and ran"
        for (label, keys) in [("keys route", true), ("AX route", false)] {
            let field = Field(glued)
            field.selection = NSRange(location: 22, length: 0)
            field.valueOverride = "We saw te\nh dog and ran"
            field.answersLine = true; field.answersBounds = true; field.boundsAreZero = true
            let r = raceFix(field, keyTicks: 0, continuation: "", keysApp: keys)
            if keys {
                suite.expect(r.outcome == .stale, "\(name): \(label): the glued sentence is not in the field's lines (\(r.outcome), \(String(describing: r.detail)))")
            } else {
                suite.expect(r.outcome == .caretNotAtEnd && r.detail == "hiddenLineBreaks", "\(name): \(label): skipped with the note (\(r.outcome), \(String(describing: r.detail)))")
            }
            suite.expect(field.text as String == glued && r.poster.rightKeys == 0 && r.poster.caretKeys == 0 && field.textWrites == 0,
                         "\(name): \(label): nothing written, no keys (\"\(field.text)\", keys \(r.poster.caretKeys)/\(r.poster.rightKeys), writes \(field.textWrites))")
        }
        // A single-block field where AXValue and the ranged read agree: written, whichever route.
        for (label, keys) in [("keys route", true), ("AX route", false)] {
            let single = Field(glued)
            single.selection = NSRange(location: 22, length: 0)
            single.allowTextWrite = true
            let one = raceFix(single, keyTicks: 0, continuation: "", keysApp: keys)
            suite.expect({ if case .landed = one.outcome { return true } else { return false } }() && single.text as String == "We saw the dog and ran",
                         "\(name): \(label): agreement: still writes (\(one.outcome), \"\(single.text)\")")
        }
        // The breaks readable (AXValue and the ranged read both hold the "\n"): agreement, writes.
        let readable = Field("We saw teh dog\nand ran")
        readable.selection = NSRange(location: 14, length: 0)
        readable.clipsRanges = true
        let ok = raceFix(readable, keyTicks: 0, continuation: "", text: "We saw teh dog")
        suite.expect({ if case .landed = ok.outcome { return true } else { return false } }() && readable.text as String == "We saw the dog\nand ran",
                     "\(name): breaks readable: still writes (\(ok.outcome), \"\(readable.text)\")")
        // AXValue over the cap, or not answered: agreement cannot be proven. Posted keys skip; an app that is not written by keys writes.
        let long = String(repeating: "x", count: LuskoWriterAX.agreementValueCap + 100) + " We saw teh dog and ran"
        for (label, unreadable, text) in [("over the cap", false, long), ("AXValue unreadable", true, glued)] {
            for (route, keys) in [("keys route", true), ("AX route", false)] {
                let field = Field(text)
                field.selection = NSRange(location: text.utf16.count, length: 0)
                field.valueUnreadable = unreadable
                field.allowTextWrite = true
                let r = raceFix(field, keyTicks: 0, continuation: "", text: String(text.suffix(22)), keysApp: keys,
                                 start: text.utf16.count - 22)
                if keys {
                    suite.expect(r.outcome == .caretNotAtEnd && r.detail == "hiddenLineBreaks" && field.text as String == text,
                                 "\(name): \(label), \(route): skipped (\(r.outcome), \(String(describing: r.detail)))")
                } else {
                    suite.expect({ if case .landed = r.outcome { return true } else { return false } }() && field.text.hasSuffix("We saw the dog and ran"),
                                 "\(name): \(label), \(route): written (\(r.outcome), \(String(describing: r.detail)))")
                }
            }
        }
        // The manual path: readField answers unavailable when the ranged read and AXValue disagree, and reads when they agree.
        for (label, override, expectOK) in [("glued vs AXValue", Optional("We saw te\nh dog and ran"), false), ("agree", Optional<String>.none, true)] {
            let field = Field(glued)
            field.selection = NSRange(location: 22, length: 0)
            field.valueOverride = override
            // the count follows AXValue, as it does in Noet (150 = 150)
            field.hiddenCount = (override?.utf16.count ?? 22) - 22
            let ax = LuskoWriterAX(backend: field, clock: { 0 })
            let read = ax.readField(pid: 1, budget: 2)
            if expectOK {
                suite.expect({ if case .ok = read { return true } else { return false } }(), "\(name): readField \(label): reads (\(read))")
            } else {
                suite.expect({ if case .unavailable = read { return true } else { return false } }(), "\(name): readField \(label): unavailable (\(read))")
            }
        }
    }

    /// Real Chrome, 2026-12-07: `writeSpan` returned `.landed` while the caret keys were still on their way, and the caller then measured the
    /// red line by selecting the word and putting the selection back to the caret it had READ, which was the stale one: the person's held
    /// keys were replayed into the middle of the sentence. The write must not return until the caret is where the park puts it. The field
    /// applies one key per pause, so a return that does not wait finds the caret still next to the replacement.
    private static func caretKeysLandedAtReturn(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testTheCaretKeysHaveLandedWhenTheWriteReturns"
        let mid = Field("We saw teh dog and ran" + "\n\nBest,\nSam")
        mid.selection = NSRange(location: 22, length: 0)
        mid.delayed = true
        var seen: (selection: NSRange, pending: Int)?
        let m = raceFix(mid, keyTicks: 100, continuation: "", atReturn: { f in seen = (f.selection, f.keyQueue.count) })
        suite.expect({ if case .landed = m.outcome { return true } else { return false } }(), "\(name): mid-text: landed (\(m.outcome))")
        suite.expect(seen?.selection == NSRange(location: 22, length: 0) && seen?.pending == 0,
                     "\(name): mid-text: at return the caret is where it was and no key is pending (\(String(describing: seen)))")
        let end = Field("We saw teh dog and ran")
        end.delayed = true
        var seenEnd: (selection: NSRange, pending: Int)?
        let e = raceFix(end, keyTicks: 100, continuation: "", atReturn: { f in seenEnd = (f.selection, f.keyQueue.count) })
        suite.expect({ if case .landed = e.outcome { return true } else { return false } }(), "\(name): at the end: landed (\(e.outcome))")
        suite.expect(seenEnd?.selection == NSRange(location: 22, length: 0) && seenEnd?.pending == 0,
                     "\(name): at the end: at return the caret is at the end and no key is pending (\(String(describing: seenEnd)))")
    }

    /// More than 200 Characters between the span and the caret: the fix is skipped, nothing written.
    private static func tooFarToWalkBack(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testACaretTooFarFromTheFixIsSkipped"
        let head = "We saw teh " + String(repeating: "x", count: 250)
        let far = Field(head + "\nSig")
        far.selection = NSRange(location: (head as NSString).length, length: 0)
        let r = raceFix(far, keyTicks: 0, continuation: "", text: head)
        suite.expect(r.outcome == .caretNotAtEnd && far.text as String == head + "\nSig" && r.poster.caretKeys == 0, "\(name): skipped (\(r.outcome))")
        let near = Field("We saw teh " + String(repeating: "x", count: 190) + "\nSig")
        near.selection = NSRange(location: 11 + 190, length: 0)
        let n = raceFix(near, keyTicks: 0, continuation: "", text: "We saw teh " + String(repeating: "x", count: 190))
        suite.expect({ if case .landed = n.outcome { return true } else { return false } }() && n.poster.rightKeys == 191, "\(name): 191 Characters: made (\(n.outcome), \(n.poster.rightKeys))")
    }

    /// STRIKE_LATENCY A3. A WebKit contenteditable with several paragraphs reports its text with a trailing newline (68 characters, the
    /// caret at 67, measured live by Track B): the caret IS at the end of what the person typed. An automatic fix is made there, and the
    /// caret goes back through AX to where it was (the Cmd+Down key would move it past the newline). Text after the caret that is not
    /// blank still skips the fix.
    private static func caretBeforeBlankTail(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testACaretBeforeOnlyBlankTextIsTheEnd"
        for tail in ["\n", " \n", "\n\n"] {
            let field = Field("We saw teh dog and ran" + tail)
            field.selection = NSRange(location: 22, length: 0)
            let r = raceFix(field, keyTicks: 0)
            suite.expect({ if case .landed = r.outcome { return true } else { return false } }(), "\(name): tail \(tail.debugDescription): the fix is made (\(r.outcome))")
            suite.expect(r.poster.cmdDowns == 0 && r.poster.rightKeys == 12, "\(name): tail \(tail.debugDescription): no Cmd+Down, it would pass the newline (\(r.poster.cmdDowns), right \(r.poster.rightKeys))")
            suite.expect(field.text as String == "We saw the dog and ranXY" + tail,
                         "\(name): tail \(tail.debugDescription): the fix, then what was typed meanwhile at the caret, before the newline (\"\(field.text)\")")
        }
        let words = Field("We saw teh dog and ran\nmore")
        words.selection = NSRange(location: 22, length: 0)
        let skipped = raceFix(words, keyTicks: 0, continuation: "")
        suite.expect({ if case .landed = skipped.outcome { return true } else { return false } }() && words.text as String == "We saw the dog and ran\nmore"
                     && words.selection == NSRange(location: 22, length: 0),
                     "\(name): a newline and then more text: fixed, the caret where it was (\(skipped.outcome), \"\(words.text)\", \(words.selection))")
    }

    /// A write that did not land names its cause in a short code (strike-events `note`): which stage ran out of time, which guard failed, and
    /// how much text follows a caret that is not at the end (a bucket and blank or not). Expected codes are hardcoded; a code never holds
    /// the field's text.
    private static func skipDetail(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testASkippedWriteNamesItsCause"
        // caretNotAtEnd: the units after the caret, in a bucket, and whether they are all blank
        func tail(_ after: String) -> (outcome: LuskoWriterWriter.SpanOutcome, detail: String?) {
            // the caret is more than 200 Characters past the fix (the only reason left to skip), so the text after it is what is bucketed
            let head = "We saw teh " + String(repeating: "x", count: 250)
            let field = Field(head + after)
            field.selection = NSRange(location: (head as NSString).length, length: 0)
            let r = raceFix(field, keyTicks: 0, continuation: "", text: head)
            return (r.outcome, r.detail)
        }
        let cases: [(after: String, code: String)] = [
            (" tail", "after1to8_text"), (String(repeating: "x", count: 8), "after1to8_text"),
            (String(repeating: "x", count: 9), "after9to32_text"), (String(repeating: " ", count: 8) + "\nq", "after9to32_text"),
            (String(repeating: "\n", count: 9), "after9to32_blank"), (String(repeating: " ", count: 32), "after9to32_blank"),
            (String(repeating: "x", count: 33), "after33to128_text"), (String(repeating: "x", count: 128), "after33to128_text"),
            (String(repeating: " ", count: 100), "after33to128_blank"),
            (String(repeating: "x", count: 129), "after129plus_text"), (String(repeating: "x", count: 5000), "after129plus_text"),
            (String(repeating: " ", count: 5000), "after129plus_blank"),
        ]
        for c in cases {
            let got = tail(c.after)
            suite.expect(got.outcome == .caretNotAtEnd && got.detail == c.code,
                         "\(name): \(c.after.utf16.count) units after the caret: \(c.code) (\(got.outcome), \(String(describing: got.detail)))")
        }
        // a write that landed has no detail, and neither has a skip that is not one of the three
        let landed = raceFix(Field("We saw teh dog and ran"), keyTicks: 0, continuation: "")
        suite.expect(landed.detail == nil, "\(name): a landed write has no detail (\(String(describing: landed.detail)))")
        let sel = Field("We saw teh dog and ran")
        sel.selection = NSRange(location: 18, length: 4)
        suite.expect(raceFix(sel, keyTicks: 0, continuation: "").detail == nil, "\(name): a selection skip has no detail")
        // timedOut: the re-find ran out of time (the deadline was gone before the first look)
        let none = raceFix(Field("We saw teh dog and ran"), keyTicks: 0, continuation: "", budget: 0)
        suite.expect(none.outcome == .timedOut && none.detail == "refind.focusedElement",
                     "\(name): no time for the first look (\(none.outcome), \(String(describing: none.detail)))")
        // unavailable: which guard failed
        let blind = Field("We saw teh dog and ran")
        blind.failFocusReads = 99
        let noFocus = raceFix(blind, keyTicks: 0, continuation: "")
        suite.expect(noFocus.outcome == .unavailable && noFocus.detail == "refind.noFocusedElement",
                     "\(name): no focused element (\(noFocus.outcome), \(String(describing: noFocus.detail)))")
        let outOfRange = Field("We saw teh dog and ran")
        outOfRange.selection = NSRange(location: 40, length: 0)
        let range = raceFix(outOfRange, keyTicks: 0, continuation: "")
        suite.expect(range.outcome == .unavailable && range.detail == "refind.selectionOrCountBad",
                     "\(name): selection past the end (\(range.outcome), \(String(describing: range.detail)))")
        // the write's own stages, straight on the AX layer: each names where its deadline ran out
        let f = Field("We saw teh dog and ran")
        var now = 0.0
        let ax = LuskoWriterAX(backend: f, clock: { now })
        guard case .ok(let before) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { suite.expect(false, "\(name): snapshot"); return }
        let span = NSRange(location: 7, length: 3)
        ax.writeStage = nil
        suite.expect(ax.replace(range: span, with: "the", in: before, budget: 0) == .timedOut && ax.writeStage == "axSelectionWrite",
                     "\(name): AX route, selection write: \(String(describing: ax.writeStage))")
        ax.writeStage = nil
        suite.expect(ax.replaceByKeys(pid: 1, range: span, with: "the", in: before, budget: 0, preflight: { true }, type: { true }, wait: {}) == .timedOut
                     && ax.writeStage == "keysSelectionWrite", "\(name): key route, selection write: \(String(describing: ax.writeStage))")
        // the look after the keys: they never show, the landing time runs out, and the code names the read that did not answer
        ax.writeStage = nil
        let late = ax.replaceByKeys(pid: 1, range: span, with: "the", in: before, budget: 1, preflight: { true },
                                    type: { true }, wait: { now += 0.3 })
        suite.expect(late == .timedOut && ax.writeStage == "readbackLook.selectionRange",
                     "\(name): the read-back look ran out of time (\(late), \(String(describing: ax.writeStage)))")
        // every code passes the event file's filter and holds none of the field's words
        let all = cases.map(\.code) + ["refind.focusedElement", "refind.noFocusedElement", "refind.selectionOrCountBad", "axSelectionWrite",
                                       "keysSelectionWrite", "readbackLook.selectionRange"]
        for code in all {
            suite.expect(LuskoWriterEventLog.isCode(code) && !code.contains("teh") && !code.contains("dog"), "\(name): \(code) is a code")
        }
    }

    /// A page that is busy with its own input handler shows the typed replacement only after the write's 0.5 s: the fix landed, so it is
    /// verified, not a time-out counted toward Manual. Keys that never show are still a time-out, after the landing time.
    private static func slowPageTakesTheKeysLate(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testKeysThatLandAfterTheWriteBudgetAreNotATimeout"
        func run(landsAfter: TimeInterval?) -> (LuskoWriterAXWriteResult, String, TimeInterval) {
            let field = Field("We saw teh dog and ran")
            var now = 0.0
            var due: TimeInterval?
            let ax = LuskoWriterAX(backend: field, clock: { now })
            guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { return (.rejected, "", 0) }
            let result = ax.replaceByKeys(pid: 1, range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 0.5,
                                          preflight: { true }, type: { due = landsAfter.map { now + $0 }; return true },
                                          wait: {
                                              now += 0.05
                                              if let at = due, now >= at { due = nil; field.typeKeys("the") }
                                          })
            return (result, field.text as String, now)
        }
        let slow = run(landsAfter: 0.75)
        suite.expect(slow.0 == .verified && slow.1 == "We saw the dog and ran", "\(name): landed at 0.75 s (\(slow.0), \"\(slow.1)\")")
        let never = run(landsAfter: nil)
        suite.expect(never.0 == .timedOut && never.2 >= 1.5 && never.2 < 2, "\(name): keys never show (\(never.0) at \(never.2))")
    }

    /// The deadline is spent while the keys are typed: the same field is still focused, so the look after the keys must not read as
    /// "focus moved" (which skips the caret park) just because the shared deadline is gone.
    private static func caretParkedWhenDeadlineEndsDuringKeys(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testCaretIsParkedWhenTheDeadlineEndsWhileTyping"
        let field = Field("We saw teh dog and ran")
        var now = 0.0
        let ax = LuskoWriterAX(backend: field, clock: { now += 0.01; return now })
        guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { suite.expect(false, "\(name): snapshot"); return }
        let result = ax.replaceByKeys(pid: 1, range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 1, restoreCaret: 22,
                                      preflight: { true }, type: { field.typeKeys("the"); now += 5; return true }, wait: { field.tick() })
        suite.expect(field.text as String == "We saw the dog and ran", "\(name): the text landed (\(field.text))")
        suite.expect(result != .focusMoved, "\(name): the same field is not reported as focus moved (\(result))")
        suite.expect(field.selection == NSRange(location: 22, length: 0), "\(name): the caret is back at the end (\(field.selection))")
    }

    // MARK: keys go where they were aimed, or nowhere

    private static func keysGoWhereAimed(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testKeysNeverGoToTheWrongPlace"
        func attempt(preflight: @escaping () -> Bool = { true }, prepare: (Field) -> Void = { _ in }, typed: @escaping (Field) -> Void = { $0.typeKeys("the") })
            -> (result: LuskoWriterAXWriteResult, field: Field, keysSent: Int) {
            let field = Field("We saw teh dog")
            prepare(field)
            var now = 0.0
            let ax = LuskoWriterAX(backend: field, clock: { now += 0.01; return now })
            guard case .ok(let snap) = ax.snapshot(pid: 1, budget: 1, needCount: true) else { return (.rejected, field, 0) }
            var sent = 0
            let r = ax.replaceByKeys(pid: 1, range: NSRange(location: 7, length: 3), with: "the", in: snap, budget: 1, restoreCaret: nil,
                                     preflight: preflight, type: { sent += 1; typed(field); return true }, wait: { [field] in field.tick() })
            return (r, field, sent)
        }
        let normal = attempt()
        suite.expect(normal.result == .verified && normal.keysSent == 1 && normal.field.text as String == "We saw the dog", "\(name): the normal path types once and verifies (\(normal.result))")
        // the app is no longer frontmost, secure input came on, or the app is excluded: `preflight` says no
        let app = attempt(preflight: { false })
        suite.expect(app.result == .focusMoved && app.keysSent == 0 && app.field.text as String == "We saw teh dog", "\(name): another app in front: no key is typed (\(app.result), keys \(app.keysSent))")
        suite.expect(app.field.selection == NSRange(location: 14, length: 0), "\(name): ... and the selection is put back")
        // focus swapped to another field between the selection and the keys
        let swap = attempt(prepare: { f in f.afterSelect = { $0.element = NSObject() } })
        suite.expect(swap.result == .focusMoved && swap.keysSent == 0, "\(name): the focus moved to another field after the selection: no key is typed (\(swap.result), keys \(swap.keysSent))")
        // the editor moved the selection away from the span
        let moved = attempt(prepare: { f in f.afterSelect = { $0.selection = NSRange(location: 0, length: 0) } })
        suite.expect(moved.result == .focusMoved && moved.keysSent == 0, "\(name): the selection is no longer the span: no key is typed (\(moved.result), keys \(moved.keysSent))")
        // a renderer that applies the selection and the keys later (Chromium): the look is repeated, not failed, and the caret is restored late too
        let late = attempt(prepare: { $0.delayed = true })
        suite.expect(late.result == .verified && late.field.text as String == "We saw the dog" && late.keysSent == 1,
                     "\(name): selection and keys applied a moment later still verify (\(late.result), \"\(late.field.text)\")")
        // equal hash, different element: CFEqual, not CFHash, decides where keys go
        let collide = attempt(prepare: { f in f.element = Collider(); f.afterSelect = { $0.element = Collider() } })
        suite.expect(collide.result == .focusMoved && collide.keysSent == 0, "\(name): a different element with the SAME hash is another field: no key is typed (\(collide.result), keys \(collide.keysSent))")
        suite.expect(LuskoWriterAXIdentity.of(Collider()) == LuskoWriterAXIdentity.of(Collider()) && !LuskoWriterAXIdentity.same(Collider(), Collider()),
                     "\(name): (the two share a hash and are not equal)")
        // the focus moves in the gap: the keys go to another field, this one is untouched, and it is reported (detection; nothing is retried)
        let gap = attempt(typed: { f in f.element = NSObject() })
        suite.expect(gap.result == .focusMoved && gap.keysSent == 1 && gap.field.text as String == "We saw teh dog",
                     "\(name): focus moved in the gap: .focusMoved, this field untouched, sent once (\(gap.result), keys \(gap.keysSent), \"\(gap.field.text)\")")
        // the destination does not hold the replacement: reported as a failed write, and NEVER fixed with an AX text write (the write these apps get wrong)
        let mangled = attempt(prepare: { $0.allowTextWrite = true }, typed: { $0.typeKeys("thx") })
        suite.expect((mangled.result == .readbackMismatch || mangled.result == .timedOut) && mangled.field.text as String == "We saw thx dog" && mangled.keysSent == 1,
                     "\(name): the editor mangled the replacement: reported, left as it is, no AX text write (\(mangled.result), \"\(mangled.field.text)\")")
        // the focus moved while the keys went: reported, never retried (the keys were sent exactly once)
        let after = attempt(typed: { f in f.typeKeys("the"); f.element = NSObject() })
        suite.expect(after.result == .focusMoved && after.keysSent == 1, "\(name): focus moved after the keys: .focusMoved, sent once, no retry (\(after.result), keys \(after.keysSent))")
        // the writer's own gate: unknown means no keys; frontmost, no secure input and not excluded means yes
        let writer = LuskoWriterWriter(ax: nil, poster: NullPoster(), book: LuskoWriterCapabilityBook(clock: { 0 }))
        suite.expect(!writer.keysMayBeTyped(bundleID: "a", pid: 5), "\(name): with nothing known, no keys")
        writer.frontmostPID = { 5 }; writer.secureInputActive = { false }; writer.appExcluded = { _ in false }
        suite.expect(writer.keysMayBeTyped(bundleID: "a", pid: 5), "\(name): frontmost, no secure input, not excluded: keys may go")
        suite.expect(!writer.keysMayBeTyped(bundleID: "a", pid: 6), "\(name): another pid in front: no")
        writer.secureInputActive = { true }
        suite.expect(!writer.keysMayBeTyped(bundleID: "a", pid: 5), "\(name): secure input: no")
        writer.secureInputActive = { false }; writer.appExcluded = { $0 == "a" }
        suite.expect(!writer.keysMayBeTyped(bundleID: "a", pid: 5), "\(name): an excluded app: no")
    }

    /// Two DIFFERENT elements that share a hash: a hash is a bucket, not an identity.
    private final class Collider: NSObject {
        override var hash: Int { 7 }
        override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }
    }

    private final class NullPoster: LuskoWriterKeyPoster {
        func post(_ plan: LuskoWriterKeyPlan) -> Bool { false }
    }

    // MARK: a Chromium-like host: reads work, the selection can be set, an AX text write is refused (Brave)

    private static func chromiumRig(seed: UInt64) -> SimRig {
        var cfg = SimHost.Config()
        cfg.axMode = .chromiumLike
        var s = LuskoWriterSettings()
        s.t2Enabled = false
        let r = SimRig(seed: seed, host: cfg, settings: s, mode: .sentence)
        r.writer.frontmostPID = { [pid = r.pid] in pid }
        r.writer.secureInputActive = { false }
        r.writer.appExcluded = { _ in false }
        return r
    }

    private static func typeText(_ rig: SimRig, _ text: String) {
        rig.type(SimRig.keys(for: text, gaps: [0.07], injectorStyle: false), startAfter: 0.05)
        rig.finish()
    }

    private static func chromiumByDefault(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testChromiumWritesWithKeysByDefault"
        let sentence = "we saw teh dog. "
        // the default: a Chromium browser is written with keys, a native app is not
        let plain = LuskoWriterWriter(ax: nil, poster: NullPoster(), book: LuskoWriterCapabilityBook(clock: { 0 }))
        suite.expect(plain.keyWriteApp("com.brave.Browser") && plain.keyWriteApp("com.google.Chrome") && !plain.keyWriteApp("com.apple.TextEdit"),
                     "\(name): by default Chromium browsers are key-written and a native app is not")
        // new Teams (WebView2 inside a native shell, no Electron framework) takes the same key route; before, its AX text write was reverted
        // by the editor three times and Strike switched itself to Manual there
        suite.expect(plain.keyWriteApp("com.microsoft.teams2") && plain.keyWriteApp("com.microsoft.teams") && !plain.keyWriteApp("com.microsoft.Word"),
                     "\(name): Microsoft Teams (new and classic) is key-written; other Microsoft apps are not")
        // the symptom (solar.io, in Brave): the mistake is recognised and nothing is replaced because the AX text write is refused
        let control = chromiumRig(seed: 31)
        control.writer.keyWriteApp = { _ in false }
        typeText(control, sentence)
        suite.expect(control.host.string == sentence && control.host.selectedTextWrites >= 1,
                     "\(name): with AX writes (no key route) a Chromium-like host leaves the text as typed (\"\(control.host.string)\", AX text writes \(control.host.selectedTextWrites))")
        // the fix: typed over the AX-selected span, no AX text write at all
        let fixed = chromiumRig(seed: 32)
        fixed.writer.keyWriteApp = { _ in true }
        typeText(fixed, sentence)
        suite.expect(fixed.host.string == "we saw the dog. " && fixed.host.selectedTextWrites == 0,
                     "\(name): written with keys: fixed, and no AX text write was attempted (\"\(fixed.host.string)\", AX text writes \(fixed.host.selectedTextWrites))")
        suite.expect(fixed.book.capability(for: fixed.bundle).failures.isEmpty, "\(name): nothing is counted against the app")
        // the controls hold on this path: another app in front, nothing typed
        let away = chromiumRig(seed: 33)
        away.writer.keyWriteApp = { _ in true }
        away.writer.frontmostPID = { 1 }
        typeText(away, sentence)
        suite.expect(away.host.string == sentence && away.flow.autoStats.skips["focusMoved"] == 1,
                     "\(name): the target is not frontmost: no key typed, skip code focusMoved (\"\(away.host.string)\", \(away.flow.autoStats.skips))")
        // paste as the other insertion method: the same controls, the replacement goes in through the paste closure
        let pasted = chromiumRig(seed: 34)
        pasted.writer.keyWriteApp = { _ in true }
        pasted.writer.insertMethod = { "paste" }
        var pastes = [String]()
        pasted.writer.pasteInsert = { [injector = pasted.injector!] text in pastes.append(text); return injector.post(LuskoWriterKeyPlan(deleteCount: 0, removed: "", insert: text)) }
        typeText(pasted, sentence)
        suite.expect(pasted.host.string == "we saw the dog. " && pastes == ["the"], "\(name): paste mode goes through the paste closure (\(pastes), \"\(pasted.host.string)\")")
    }

    // MARK: the wake (a role READ on the application element; nothing is set)

    private static func wakePlan(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testChromiumIsWokenByOneRoleRead"
        let brave = front(200, "com.brave.Browser", name: "Brave Browser")
        suite.expect(O.wake(front: brave, strikeOn: true, optIns: [:], keyWritten: true, woken: []) == 200,
                     "\(name): a frontmost Chromium browser is woken by default, with no opt-in")
        suite.expect(O.wake(front: brave, strikeOn: true, optIns: [:], keyWritten: true, woken: [200]) == nil, "\(name): once per pid")
        suite.expect(O.wake(front: front(9, "com.apple.TextEdit"), strikeOn: true, optIns: [:], keyWritten: false, woken: []) == nil,
                     "\(name): never a native app")
        suite.expect(O.wake(front: brave, strikeOn: false, optIns: [:], keyWritten: true, woken: []) == nil, "\(name): never while Strike is off")
        suite.expect(O.wake(front: front(200, "com.brave.Browser", excluded: true), strikeOn: true, optIns: [:], keyWritten: true, woken: []) == nil,
                     "\(name): never an excluded app")
        suite.expect(O.wake(front: brave, strikeOn: true, optIns: ["com.brave.Browser": false], keyWritten: true, woken: []) == nil,
                     "\(name): never when the person switched accessibility off for the app")
        let agent = front(300, "com.brave.Browser", name: "Brave Browser", path: "/Users/x/.claude/agent-brave.app/Contents/MacOS/Brave Browser")
        suite.expect(O.wake(front: agent, strikeOn: true, optIns: ["com.brave.Browser": true], keyWritten: true, woken: []) == nil,
                     "\(name): never Agent Brave")
        suite.expect(O.wake(front: nil, strikeOn: true, optIns: [:], keyWritten: true, woken: []) == nil, "\(name): no frontmost app, no wake")
        // Teams: in the Chromium family by bundle id, so it is woken, planned for the attribute, and the toggle/exclusion rules apply as for Brave
        let teams = front(400, "com.microsoft.teams2", name: "Microsoft Teams")
        suite.expect(O.isChromiumFamilyBundle("com.microsoft.teams2") && !O.isChromiumFamilyBundle("com.microsoft.Outlook")
                     && !O.isBrowserAppShim("com.microsoft.teams2"), "\(name): Teams is Chromium-family but not a browser shim")
        suite.expect(O.wake(front: teams, strikeOn: true, optIns: [:], keyWritten: O.isChromiumFamilyBundle(teams.bundleID), woken: []) == 400,
                     "\(name): Teams is woken by default")
        suite.expect(O.wake(front: teams, strikeOn: true, optIns: ["com.microsoft.teams2": false], keyWritten: true, woken: []) == nil,
                     "\(name): Teams toggle off is respected")
        suite.expect(O.wake(front: front(400, "com.microsoft.teams2", excluded: true), strikeOn: true, optIns: [:], keyWritten: true, woken: []) == nil,
                     "\(name): an excluded Teams is never woken")
        suite.expect(O.plan(front: teams, frontIsChromiumFamily: O.isChromiumFamilyBundle(teams.bundleID), strikeOn: true, optIns: [:],
                            excluded: [], unsupported: [], flagged: [:]).enable == 400
                     && O.plan(front: teams, frontIsChromiumFamily: true, strikeOn: true, optIns: [:], excluded: ["com.microsoft.teams2"],
                               unsupported: [], flagged: [:]).enable == nil,
                     "\(name): Teams gets the opt-in plan unless excluded")
        suite.expect(O.wakeAttribute == "AXRole" && LuskoWriterAXPolicy.isForbidden(O.wakeAttribute),
                     "\(name): the wake is the role read, and field reads still refuse it")
    }

    /// 2026-12-02 spike: the first focus question to Safari (and to Brave right after the wake) is answered "no value", the next one with the field.
    /// A review asks again before it calls the field unreadable, and the book learns "cannot be read" only when every look failed.
    private static func firstContactRetry(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAReviewAsksAgainWhenTheFirstLookIsEmpty"
        func rig(emptyLooks: Int) -> (writer: LuskoWriterWriter, naps: () -> [TimeInterval], book: LuskoWriterCapabilityBook) {
            let field = Field("We saw teh dog. ")
            field.failFocusReads = emptyLooks
            let clock = Clock()
            let book = LuskoWriterCapabilityBook(clock: { clock.now })
            let writer = LuskoWriterWriter(ax: LuskoWriterAX(backend: field, clock: { clock.now += 0.001; return clock.now }),
                                           poster: NullPoster(), book: book)
            writer.bundleIDForReads = "com.apple.Safari"
            var naps = [TimeInterval]()
            writer.sleep = { naps.append($0); clock.now += $0 }
            return (writer, { naps }, book)
        }
        // One empty first look (Safari): the second look, 60 ms later, reads the field and the book is not told "no".
        let once = rig(emptyLooks: 1)
        if case .read(let read) = once.writer.readForReview(pid: 1) {
            suite.expect(read.before == "We saw teh dog. " && read.caret == 16, "\(name): the field is read on the second look (\"\(read.before)\", \(read.caret))")
        } else {
            suite.expect(false, "\(name): one empty first look must not end the review")
        }
        suite.expect(once.naps() == [0.06], "\(name): one wait of 60 ms (\(once.naps()))")
        suite.expect(once.book.capability(for: "com.apple.Safari").axRead != .no, "\(name): the book is not told the app cannot be read")
        // Two empty looks (Brave right after the wake): the third look, 200 ms after the second, reads it.
        let twice = rig(emptyLooks: 2)
        if case .read = twice.writer.readForReview(pid: 1) {} else { suite.expect(false, "\(name): two empty looks still end in a read") }
        suite.expect(twice.naps() == [0.06, 0.2], "\(name): waits 60 then 200 ms (\(twice.naps()))")
        // A field that never answers: three more looks, then unavailable, and only now the book learns it.
        let never = rig(emptyLooks: 50)
        if case .unavailable = never.writer.readForReview(pid: 1) {} else { suite.expect(false, "\(name): a field that never answers is unavailable") }
        suite.expect(never.naps() == [0.06, 0.2, 0.5], "\(name): three waits then it gives up (\(never.naps()))")
        suite.expect(never.book.capability(for: "com.apple.Safari").axRead == .no, "\(name): the book learns \"cannot be read\" after the last look")
        // A selection or a timeout is an answer, not an empty look: no waiting.
        let selecting = rig(emptyLooks: 0)
        let backend = Field("We saw teh dog. ")
        backend.selection = NSRange(location: 3, length: 4)
        var napped = false
        let selWriter = LuskoWriterWriter(ax: LuskoWriterAX(backend: backend), poster: NullPoster(), book: selecting.book)
        selWriter.sleep = { _ in napped = true }
        if case .selection = selWriter.readForReview(pid: 1) {} else { suite.expect(false, "\(name): a selection is reported as a selection") }
        suite.expect(!napped, "\(name): a selection is not retried")
    }

    /// A Chromium app read before it was woken was learned as "not readable"; that must not stop reviews there for good.
    private static func askedAgain(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testAChromiumAppThatWasNotReadableIsAskedAgain"
        let sentence = "we saw teh dog. "
        let chromium = chromiumRig(seed: 41)
        chromium.writer.keyWriteApp = { _ in true }
        chromium.book.recordAXRead(chromium.bundle, works: false)
        typeText(chromium, sentence)
        suite.expect(chromium.host.string == "we saw the dog. ", "\(name): a Chromium app learned unreadable is read again and fixed (\"\(chromium.host.string)\")")
        // A native app that was once learned unreadable is asked again too: the stale answer no longer skips the review.
        let native = chromiumRig(seed: 42)
        native.writer.keyWriteApp = { _ in false }
        native.book.recordAXRead(native.bundle, works: false)
        typeText(native, sentence)
        suite.expect((native.flow.autoStats.skips["axUnavailable"] ?? 0) == 0,
                     "\(name): a native app learned unreadable is read again, not skipped (\(native.flow.autoStats.skips))")
        // An app whose field really cannot be read is put to the person once, after the threshold, and never switched off unasked.
        var cfg = SimHost.Config()
        cfg.axMode = .none
        var settings = LuskoWriterSettings()
        settings.t2Enabled = false
        let asked = SimRig(seed: 43, host: cfg, settings: settings, mode: .sentence)
        asked.writer.frontmostPID = { [pid = asked.pid] in pid }
        asked.writer.secureInputActive = { false }
        asked.writer.appExcluded = { _ in false }
        asked.writer.keyWriteApp = { _ in false }
        var askedFor: [String] = []
        asked.flow.onUnreadableApp = { askedFor.append($0) }
        for _ in 0..<5 { typeText(asked, sentence) }
        suite.expect(askedFor == [asked.bundle], "\(name): an unreadable app is put to the person once, after \(LuskoWriterFlowCore.unreadableThreshold) reviews (\(askedFor), \(asked.flow.autoStats.skips))")
    }

    // MARK: the red line in Chromium (word geometry is a placeholder until the accessibility switch has taken; rich editors only via markers)

    private static func geometryRig(seed: UInt64, _ g: SimChromiumGeometry) -> SimRig {
        var cfg = SimHost.Config()
        cfg.axMode = .chromiumLike
        cfg.chromiumGeometry = g
        var s = LuskoWriterSettings()
        s.t2Enabled = false
        s.hud = true
        s.line = true
        let r = SimRig(seed: seed, host: cfg, settings: s, mode: .sentence)
        r.writer.frontmostPID = { [pid = r.pid] in pid }
        r.writer.secureInputActive = { false }
        r.writer.appExcluded = { _ in false }
        r.writer.keyWriteApp = { _ in true }
        r.writer.measureBySelection = { _ in true }
        return r
    }

    private static func redLineGeometry(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testChromiumRedLineGeometry"
        let sentence = "we saw teh dog. "
        let the = SimHost.wordRect(NSRange(location: 7, length: 3))
        func run(_ seed: UInt64, _ g: SimChromiumGeometry) -> (rig: SimRig, rects: [CGRect], async: [LuskoWriterSentenceReview.LineSpan]) {
            let rig = geometryRig(seed: seed, g)
            var rects = [CGRect](), later = [LuskoWriterSentenceReview.LineSpan]()
            rig.flow.onReviewLineRects = { rects += $0 }
            rig.flow.onReviewLines = { later += $0 }
            typeText(rig, sentence)
            return (rig, rects, later)
        }
        // asleep (the switch has not taken): the fix lands, no rect is drawn, the plain field is left to the delayed check, which refuses
        let asleep = run(51, SimChromiumGeometry(awakeAt: .infinity))
        suite.expect(asleep.rig.host.string == "we saw the dog. " && asleep.rects.isEmpty && asleep.async.count == 1,
                     "\(name): geometry asleep: fixed, nothing drawn now (\(asleep.rects)), the span goes to the delayed check (\(asleep.async.count))")
        suite.expect(asleep.rig.writer.changedWordRect(pid: asleep.rig.pid, range: NSRange(location: 7, length: 3), text: "the", budget: 0.2) == nil,
                     "\(name): the delayed check refuses the zero-size placeholder")
        // awake textarea: AXBoundsForRange, validated, and the selection is not touched for it
        let plain = run(52, SimChromiumGeometry(awakeAt: 0))
        suite.expect(plain.rects == [the] && plain.async.isEmpty, "\(name): textarea: the line sits on the fixed word (\(plain.rects) vs \(the))")
        suite.expect(plain.rig.host.selection == NSRange(location: 16, length: 0), "\(name): textarea: the caret is where the writer left it")
        // rich editor, awake: AXBoundsForRange is a zero rect; the word is selected, the marker polled past its lag, bounds taken, caret back
        let rich = run(53, SimChromiumGeometry(awakeAt: 0, richEditor: true, markerLag: 2))
        suite.expect(rich.rects == [the], "\(name): rich editor: measured through the selection's text marker (\(rich.rects) vs \(the))")
        suite.expect(rich.rig.host.string == "we saw the dog. " && rich.rig.host.selection == NSRange(location: 16, length: 0),
                     "\(name): rich editor: the text is the fix and the caret is back at its end (\(rich.rig.host.selection))")
        suite.expect(rich.rig.host.selectionWrites == plain.rig.host.selectionWrites + 2,
                     "\(name): rich editor: exactly one select and one restore were added (\(rich.rig.host.selectionWrites) vs \(plain.rig.host.selectionWrites))")
        // outside the Chromium family the word is never selected to be measured: no select, no restore, no line, and the caret is not touched
        let native = geometryRig(seed: 55, SimChromiumGeometry(awakeAt: 0, richEditor: true, markerLag: 2))
        native.writer.measureBySelection = { _ in false }
        var nativeRects = [CGRect]()
        native.flow.onReviewLineRects = { nativeRects += $0 }
        typeText(native, sentence)
        suite.expect(nativeRects.isEmpty && native.host.selectionWrites == plain.rig.host.selectionWrites && native.host.selection == NSRange(location: 16, length: 0),
                     "\(name): not Chromium: no select-to-measure, no line (\(nativeRects), selection writes \(native.host.selectionWrites) vs \(plain.rig.host.selectionWrites))")
        // rich editor, asleep: the marker bounds are the whole page: refused, nothing drawn, caret back
        let richAsleep = run(54, SimChromiumGeometry(awakeAt: .infinity, richEditor: true))
        suite.expect(richAsleep.rects.isEmpty && richAsleep.rig.host.selection == NSRange(location: 16, length: 0),
                     "\(name): rich editor asleep: nothing drawn (\(richAsleep.rects)), caret back (\(richAsleep.rig.host.selection))")
    }

    private static func plausible(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testPlausibleWordRect"
        typealias L = LuskoWriterStrikeLine
        let field = CGRect(x: 100, y: 237, width: 700, height: 80)
        suite.expect(L.plausibleWordRect(CGRect(x: 120, y: 250, width: 30, height: 20), field: field, length: 3), "\(name): a word inside the field")
        suite.expect(!L.plausibleWordRect(CGRect(x: 100, y: 237, width: 0, height: 0), field: field, length: 3), "\(name): the page-corner placeholder")
        suite.expect(!L.plausibleWordRect(CGRect(x: 0, y: 1440, width: 0, height: 0), field: nil, length: 3), "\(name): the screen-corner placeholder")
        suite.expect(!L.plausibleWordRect(CGRect(x: 100, y: 237, width: 900, height: 563), field: nil, length: 3), "\(name): the whole page")
        suite.expect(!L.plausibleWordRect(CGRect(x: 120, y: 250, width: 300, height: 20), field: field, length: 3), "\(name): far too wide for 3 letters")
        suite.expect(!L.plausibleWordRect(CGRect(x: 900, y: 600, width: 30, height: 20), field: field, length: 3), "\(name): outside the field")
        suite.expect(!L.plausibleWordRect(CGRect(x: 120, y: 250, width: 30, height: 52), field: field, length: 3, maxHeight: L.chromiumMaxWordHeight),
                     "\(name): two lines tall in Chromium")
    }

    // MARK: the attribute is named in one place

    private static func namedOnce(_ suite: TestSuite) {
        let name = "LuskoWriterAXOptInTests.testTheAccessibilityAttributeIsNamedInOnePlace"
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Sources/Vorssaint/Lusko/Features/Writer")
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap({ $0 as? URL }).filter({ $0.pathExtension == "swift" }),
              !files.isEmpty else {
            suite.expect(false, "\(name): the Writer sources were not found from \(FileManager.default.currentDirectoryPath)")
            return
        }
        var settingFiles = [String](), enhanced = [String]()
        for file in files {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            if text.contains("AXManualAccessibility") { settingFiles.append(file.lastPathComponent) }
            if text.contains("AXEnhancedUserInterface") { enhanced.append(file.lastPathComponent) }
        }
        // The guard's own list (it REFUSES the attribute) and its comment, the opt-in's named site (and its comment), nothing else.
        suite.expect(Set(settingFiles) == ["LuskoWriterAXAccess.swift", "LuskoWriterAXOptIn.swift"], "\(name): the manual attribute appears in \(settingFiles.sorted())")
        suite.expect(Set(enhanced) == ["LuskoWriterAXAccess.swift", "LuskoWriterAXOptIn.swift"], "\(name): the switch Strike sets is named by the guard (which refuses it) and the opt-in only: \(enhanced.sorted())")
        let optIn = (try? String(contentsOf: root.appendingPathComponent("LuskoWriterAXOptIn.swift"), encoding: .utf8)) ?? ""
        suite.expect(!optIn.contains("kCFBooleanTrue") && !optIn.contains("AXUIElementSetAttributeValue"), "\(name): the pure file only NAMES the attribute; the live controller sets it")
        let live = (try? String(contentsOf: root.appendingPathComponent("Live/LuskoWriterAXOptInController.swift"), encoding: .utf8)) ?? ""
        var roleFiles = [String]()
        for file in files where ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("\"AXRole\"") { roleFiles.append(file.lastPathComponent) }
        suite.expect(Set(roleFiles) == ["LuskoWriterAXAccess.swift", "LuskoWriterAXOptIn.swift"] && live.contains("LuskoWriterAXOptIn.wakeAttribute")
                     && !live.contains("\"AXRole\""), "\(name): the role is named by the guard and the wake only, and the controller reads the named constant (\(roleFiles.sorted()))")
        suite.expect(live.contains("LuskoWriterAXOptIn.attribute") && !live.contains("AXEnhancedUserInterface"),
                     "\(name): the controller uses the named constant and never the VoiceOver flag")
    }
}
