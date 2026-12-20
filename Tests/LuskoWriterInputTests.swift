// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4: Strike's input layer, the pure parts (docs/lusko/WPW-WRITER.md §4, §5.6, §6.4): the shadow buffer
// and the tap's brain, key plans, the Accessibility policy and reader/writer over a scripted fake field, the
// verify-before-write rule, and the capability learner. Run with `./build.sh --test-suite=lusko-writer` (called from
// LuskoWriterTests.run, so no further upstream line is needed). Expected values are HARDCODED, never derived from
// the tables under test. Tests/LuskoWriterInputMutations.sh breaks each mechanism and names the test that must fail.
//
// The live half (the CGEvent tap and the system AX calls) needs an Accessibility grant and is exercised by
// Tools/lusko-writer-live-check.sh.

import Foundation

enum LuskoWriterInputTests {
    static let caseNames = [
        "testShadowEditing", "testShadowResetPoints", "testSecureInputBuffersNothing", "testDisabledModesBufferNothing",
        "testPostedKeys", "testReturnFactsAndIntercept", "testPrewarmSignal", "testKeyPlanMinimalDiff",
        "testKeyPlanInverseAndRefusals", "testCapabilityLearner", "testAXPolicy", "testAXNeverRequestsRole",
        "testAXSnapshotAndVerify", "testAXReplace", "testKeyPlanWriteVerifiesFirst", "testThreeFailuresSwitchToManual",
        "testTapStatusHonoursStop",
    ]
    static let expectedCases = 17

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterInputTests"
        suite.run("\(t).testShadowEditing") { shadowEditing(suite) }
        suite.run("\(t).testShadowResetPoints") { shadowResetPoints(suite) }
        suite.run("\(t).testSecureInputBuffersNothing") { secureInputBuffersNothing(suite) }
        suite.run("\(t).testDisabledModesBufferNothing") { disabledModesBufferNothing(suite) }
        suite.run("\(t).testPostedKeys") { postedKeys(suite) }
        suite.run("\(t).testReturnFactsAndIntercept") { returnFactsAndIntercept(suite) }
        suite.run("\(t).testPrewarmSignal") { prewarmSignal(suite) }
        suite.run("\(t).testKeyPlanMinimalDiff") { keyPlanMinimalDiff(suite) }
        suite.run("\(t).testKeyPlanInverseAndRefusals") { keyPlanInverseAndRefusals(suite) }
        suite.run("\(t).testCapabilityLearner") { capabilityLearner(suite) }
        suite.run("\(t).testAXPolicy") { axPolicy(suite) }
        suite.run("\(t).testAXNeverRequestsRole") { axNeverRequestsRole(suite) }
        suite.run("\(t).testAXSnapshotAndVerify") { axSnapshotAndVerify(suite) }
        suite.run("\(t).testAXReplace") { axReplace(suite) }
        suite.run("\(t).testKeyPlanWriteVerifiesFirst") { keyPlanWriteVerifiesFirst(suite) }
        suite.run("\(t).testThreeFailuresSwitchToManual") { threeFailuresSwitchToManual(suite) }
        suite.run("\(t).testTapStatusHonoursStop") { tapStatusHonoursStop(suite) }
        return caseNames.count
    }

    // MARK: helpers

    private static func key(_ characters: String, code: Int = 0, command: Bool = false, control: Bool = false,
                            posted: Bool = false) -> LuskoWriterKeyEvent {
        LuskoWriterKeyEvent(kind: .keyDown, keyCode: code, characters: characters, command: command, control: control,
                            postedByUs: posted)
    }

    private static func code(_ code: Int) -> LuskoWriterKeyEvent { LuskoWriterKeyEvent(kind: .keyDown, keyCode: code) }
    private static let click = LuskoWriterKeyEvent(kind: .mouseDown)

    @discardableResult
    private static func type(_ text: String, into shadow: inout LuskoWriterShadow,
                             context: LuskoWriterInputContext = LuskoWriterInputContext()) -> LuskoWriterInputOutcome {
        var last = LuskoWriterInputOutcome()
        for character in text { last = LuskoWriterInput.handle(key(String(character)), context: context, shadow: &shadow) }
        return last
    }

    // MARK: the shadow buffer

    private static func shadowEditing(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        type("what does this do", into: &shadow)
        suite.expect(shadow.text == "what does this do", "typed characters accumulate in order")
        LuskoWriterInput.handle(code(51), context: LuskoWriterInputContext(), shadow: &shadow)
        LuskoWriterInput.handle(code(51), context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(shadow.text == "what does this ", "Backspace pops exactly one character each time")
        type("😀é", into: &shadow)
        LuskoWriterInput.handle(code(51), context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(shadow.text == "what does this 😀", "Backspace pops one whole character, not a UTF-16 half")

        var empty = LuskoWriterShadow()
        LuskoWriterInput.handle(code(51), context: LuskoWriterInputContext(), shadow: &empty)
        suite.expect(empty.text.isEmpty && !empty.isValid, "Backspace on an empty buffer does nothing and is not valid text")

        // the cap: 2,000 UTF-16 units, older text dropped, start marked unknown
        var long = LuskoWriterShadow()
        type(String(repeating: "a", count: 1990), into: &long)
        suite.expect(long.utf16Count == 1990 && long.startKnown, "under the cap the start is known")
        type(String(repeating: "b", count: 30), into: &long)
        suite.expect(long.utf16Count == 2000 && !long.startKnown, "past the cap the buffer holds the newest 2000 units, start unknown")
        suite.expect(long.text.hasSuffix(String(repeating: "b", count: 30)) && long.text.hasPrefix("aaa"),
                     "the NEWEST text is kept, the oldest dropped")
        suite.expect(LuskoWriterShadow.capacity == 2000, "the cap is 2,000 UTF-16 units (§4.1)")
    }

    private static func shadowResetPoints(_ suite: TestSuite) {
        // every reset point of §4.1 clears the buffer
        let resets: [(String, LuskoWriterKeyEvent)] = [
            ("click", click),
            ("left arrow", code(123)), ("right arrow", code(124)), ("down arrow", code(125)), ("up arrow", code(126)),
            ("home", code(115)), ("end", code(119)), ("page up", code(116)), ("page down", code(121)),
            ("forward delete", code(117)), ("escape", code(53)), ("tab", code(48)),
            ("command chord (paste)", key("v", code: 9, command: true)),
            ("control chord", key("\u{01}", code: 0, control: true)),
            ("function key", key("\u{F704}", code: 122)),
            ("command chord that produces no text", key("", code: 9, command: true)),
            ("control chord that produces no text", key("", code: 9, control: true)),
        ]
        for (name, event) in resets {
            var shadow = LuskoWriterShadow()
            type("hello there", into: &shadow)
            LuskoWriterInput.handle(event, context: LuskoWriterInputContext(), shadow: &shadow)
            suite.expect(shadow.text.isEmpty, "\(name) invalidates the buffer")
        }
        var afterReturn = LuskoWriterShadow()
        type("hello there", into: &afterReturn)
        LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(), shadow: &afterReturn)
        suite.expect(afterReturn.text.isEmpty, "a delivered Return starts a new line")
        var afterEnter = LuskoWriterShadow()
        type("hello there", into: &afterEnter)
        LuskoWriterInput.handle(code(76), context: LuskoWriterInputContext(), shadow: &afterEnter)
        suite.expect(afterEnter.text.isEmpty, "the keypad Enter does too")

        // and typing afterwards starts a fresh buffer rather than appending to the old one
        var fresh = LuskoWriterShadow()
        type("old text", into: &fresh)
        LuskoWriterInput.handle(click, context: LuskoWriterInputContext(), shadow: &fresh)
        type("new", into: &fresh)
        suite.expect(fresh.text == "new", "after a click the buffer holds only what is typed next")
        // shift and option are not chords: a capital and an option-character are text
        var shifted = LuskoWriterShadow()
        type("Hi ", into: &shifted)
        LuskoWriterInput.handle(key("ç", code: 8), context: LuskoWriterInputContext(), shadow: &shifted)
        suite.expect(shifted.text == "Hi ç", "Shift and Option produce text and do not reset")
        // a key that produced nothing (a dead key) neither resets nor appends
        LuskoWriterInput.handle(key("", code: 14), context: LuskoWriterInputContext(), shadow: &shifted)
        suite.expect(shifted.text == "Hi ç", "a dead key leaves the buffer alone")
    }

    private static func secureInputBuffersNothing(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        let secure = LuskoWriterInputContext(secureInput: true)
        for character in "hunter2-correct-horse-battery-staple" {
            LuskoWriterInput.handle(key(String(character)), context: secure, shadow: &shadow)
        }
        suite.expect(shadow.utf16Count == 0 && shadow.text.isEmpty, "secure input -> zero buffered characters")

        // text typed before the field became secure does not survive into it
        var before = LuskoWriterShadow()
        type("some text", into: &before)
        LuskoWriterInput.handle(key("x"), context: secure, shadow: &before)
        suite.expect(before.utf16Count == 0, "turning secure input on discards what was buffered")
        suite.expect(before.lastReset == .secureInput, "and says why")
        // once it is off again, typing buffers normally and starts from nothing
        type("ok", into: &before)
        suite.expect(before.text == "ok", "after secure input ends the buffer starts fresh")
        // a Return in secure input yields no facts and no text
        var secureReturn = LuskoWriterShadow()
        let outcome = LuskoWriterInput.handle(code(36), context: secure, shadow: &secureReturn)
        suite.expect(outcome.returnFacts == nil && outcome.returnText.isEmpty, "a Return in secure input produces no Return facts")
    }

    private static func disabledModesBufferNothing(_ suite: TestSuite) {
        let cases: [(String, LuskoWriterInputContext)] = [
            ("Strike off or paused", LuskoWriterInputContext(active: false)),
            ("an Off app", LuskoWriterInputContext(mode: .off)),
            ("a Manual app", LuskoWriterInputContext(mode: .manual)),
            ("an input method selected", LuskoWriterInputContext(inputMethodActive: true)),
        ]
        for (name, context) in cases {
            var shadow = LuskoWriterShadow()
            type("typing in secret", into: &shadow, context: context)
            suite.expect(shadow.utf16Count == 0, "nothing is buffered for \(name)")
        }
        for mode in [LuskoWriterMode.automatic, .sentenceEnd, .endingOnly] {
            var shadow = LuskoWriterShadow()
            type("abc", into: &shadow, context: LuskoWriterInputContext(mode: mode))
            suite.expect(shadow.text == "abc", "\(mode.rawValue) buffers")
        }
        // the tap exists only when Strike is installed, on and not paused
        suite.expect(LuskoWriterInput.tapWanted(installed: true, masterEnabled: true, paused: false), "installed, on, running: the tap is wanted")
        suite.expect(!LuskoWriterInput.tapWanted(installed: false, masterEnabled: true, paused: false), "not installed: no tap")
        suite.expect(!LuskoWriterInput.tapWanted(installed: true, masterEnabled: false, paused: false), "master switch off: no tap")
        suite.expect(!LuskoWriterInput.tapWanted(installed: true, masterEnabled: true, paused: true), "paused: no tap")
        var wasTyping = LuskoWriterShadow()
        type("abc", into: &wasTyping)
        type("d", into: &wasTyping, context: LuskoWriterInputContext(active: false))
        suite.expect(wasTyping.utf16Count == 0, "switching Strike off or pausing it drops what was buffered")
    }

    private static func postedKeys(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        type("abc", into: &shadow)
        // Strike's own typing right after a write: ignored, the buffer is left for the writer to update
        LuskoWriterInput.handle(key("x", posted: true), context: LuskoWriterInputContext(inSelfPostWindow: true), shadow: &shadow)
        suite.expect(shadow.text == "abc", "a key posted inside Strike's own write window is neither buffered nor a reset")
        // a posted key outside it is a snippet expansion (or someone else's): the buffer is unknowable
        LuskoWriterInput.handle(key("x", posted: true), context: LuskoWriterInputContext(inSelfPostWindow: false), shadow: &shadow)
        suite.expect(shadow.text.isEmpty && shadow.lastReset == .ownPostedKey, "a posted key outside the window resets the buffer (§4.3)")
        // and a posted key is never buffered either way
        var other = LuskoWriterShadow()
        LuskoWriterInput.handle(key("x", posted: true), context: LuskoWriterInputContext(inSelfPostWindow: true), shadow: &other)
        suite.expect(other.utf16Count == 0, "posted characters are never buffered")
    }

    // MARK: Return (acceptance: never intercepted while a completion menu or IME composition is active)

    private static func returnFactsAndIntercept(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        type("can you check whether the deploy finished.", into: &shadow)
        let normal = LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(), shadow: &shadow)
        suite.expect(normal.returnFacts == LuskoWriterReturnPolicy.Facts(shadowValid: true, imeComposing: false, completionMenuVisible: false),
                     "an ordinary Return sees a valid shadow, no IME, no menu")
        suite.expect(normal.returnText == "can you check whether the deploy finished.", "the facts carry the line BEFORE the Return reset it")
        suite.expect(shadow.text.isEmpty, "and the Return then resets the line")
        suite.expect(LuskoWriterReturnPolicy.interceptBlocker(text: normal.returnText, facts: normal.returnFacts!) == nil,
                     "an ordinary line may be intercepted")

        // a completion menu: the key before Return was Tab / Up / Down / Esc
        for (name, menuKey) in [("Tab", 48), ("Up", 126), ("Down", 125), ("Esc", 53)] {
            var s = LuskoWriterShadow()
            type("see the config file", into: &s)
            LuskoWriterInput.handle(code(menuKey), context: LuskoWriterInputContext(), shadow: &s)
            let out = LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(), shadow: &s)
            suite.expect(out.returnFacts?.completionMenuVisible == true, "Return right after \(name) is treated as a menu Return")
            suite.expect(LuskoWriterReturnPolicy.interceptBlocker(text: "see the config file today please", facts: out.returnFacts!) == .completionMenu,
                         "and is not intercepted after \(name)")
        }
        // typing after the menu key clears the suspicion
        var recovered = LuskoWriterShadow()
        LuskoWriterInput.handle(code(48), context: LuskoWriterInputContext(), shadow: &recovered)
        type("is this fine", into: &recovered)
        let recoveredOut = LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(), shadow: &recovered)
        suite.expect(recoveredOut.returnFacts?.completionMenuVisible == false && recoveredOut.returnFacts?.shadowValid == true,
                     "typing after Tab means the Return is the user's again")

        // an input method: even with a valid, fixable line, the Return is not ours
        var ime = LuskoWriterShadow()
        type("nihao", into: &ime)
        let imeOut = LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(inputMethodActive: true), shadow: &ime)
        suite.expect(imeOut.returnFacts?.imeComposing == true, "a Return while an input method is selected carries imeComposing")
        suite.expect(LuskoWriterReturnPolicy.interceptBlocker(text: "can you check whether the deploy finished.", facts: imeOut.returnFacts!) == .imeComposing,
                     "and is never intercepted")

        // the decision itself: IME and menu beat a fix that has edits
        let edit = LuskoWriterEdit(range: 0..<3, old: "teh", new: "the", kind: .spelling)
        let busy = LuskoWriterReturnPolicy.Facts(shadowValid: true, imeComposing: true, completionMenuVisible: false)
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh deploy finished already", facts: busy, edits: [edit], ask: .never) == .passThrough(.imeComposing),
                     "decide: IME composition passes the Return through even when a fix exists")
        let menu = LuskoWriterReturnPolicy.Facts(shadowValid: true, imeComposing: false, completionMenuVisible: true)
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh deploy finished already", facts: menu, edits: [edit], ask: .never) == .passThrough(.completionMenu),
                     "decide: a completion menu passes the Return through even when a fix exists")
        // an empty shadow (after a click) is unknown: pass through
        var unknown = LuskoWriterShadow()
        let unknownOut = LuskoWriterInput.handle(code(36), context: LuskoWriterInputContext(), shadow: &unknown)
        suite.expect(LuskoWriterReturnPolicy.interceptBlocker(text: unknownOut.returnText, facts: unknownOut.returnFacts!) == .shadowInvalid,
                     "an unknown buffer is never intercepted: unknown means pass through")
    }

    private static func prewarmSignal(_ suite: TestSuite) {
        var shadow = LuskoWriterShadow()
        let first = LuskoWriterInput.handle(key("h"), context: LuskoWriterInputContext(mode: .automatic), shadow: &shadow)
        suite.expect(first.wantsPrewarm && first.buffered, "the first typing in an Automatic app asks for the engine")
        var sentence = LuskoWriterShadow()
        suite.expect(LuskoWriterInput.handle(key("h"), context: LuskoWriterInputContext(mode: .sentenceEnd), shadow: &sentence).wantsPrewarm,
                     "and in a Sentence-end app")
        var off = LuskoWriterShadow()
        suite.expect(!LuskoWriterInput.handle(key("h"), context: LuskoWriterInputContext(mode: .off), shadow: &off).wantsPrewarm,
                     "an Off app never starts the engine")
        var secure = LuskoWriterShadow()
        suite.expect(!LuskoWriterInput.handle(key("h"), context: LuskoWriterInputContext(secureInput: true), shadow: &secure).wantsPrewarm,
                     "secure input never starts the engine")
        var paused = LuskoWriterShadow()
        suite.expect(!LuskoWriterInput.handle(key("h"), context: LuskoWriterInputContext(active: false), shadow: &paused).wantsPrewarm,
                     "a paused Strike never starts the engine")
        var chord = LuskoWriterShadow()
        suite.expect(!LuskoWriterInput.handle(key("c", command: true), context: LuskoWriterInputContext(), shadow: &chord).wantsPrewarm,
                     "a shortcut is not typing")
        var arrow = LuskoWriterShadow()
        suite.expect(!LuskoWriterInput.handle(code(123), context: LuskoWriterInputContext(), shadow: &arrow).wantsPrewarm,
                     "an arrow key is not typing")
    }

    // MARK: key plans

    private static func keyPlanMinimalDiff(_ suite: TestSuite) {
        let cases: [(String, String, Int, String, String)] = [
            // before, after, deleteCount, removed, insert
            ("what does this do.", "what does this do?", 1, ".", "?"),
            ("teh", "the", 2, "eh", "he"),
            ("hello wrld", "hello world", 3, "rld", "orld"),
            ("abc", "abcd", 0, "", "d"),
            ("abcd", "abc", 1, "d", ""),
            ("i think its fine", "I think it's fine", 16, "i think its fine", "I think it's fine"),
            ("hi 👍🏽", "hi 👍", 1, "👍🏽", "👍"),
            ("cafe\u{301}", "caf\u{E9}", 1, "e\u{301}", "\u{E9}"),
        ]
        for (before, after, deletes, removed, insert) in cases {
            switch LuskoWriterKeyPlanner.plan(from: before, to: after) {
            case .success(let plan):
                suite.expect(plan.deleteCount == deletes && plan.removed == removed && plan.insert == insert,
                             "\(before) -> \(after): got delete \(plan.deleteCount) '\(plan.removed)' insert '\(plan.insert)'")
                suite.expect(plan.applied(to: before) == after, "\(before) -> \(after): applying the plan gives the fixed text")
            case .failure(let refusal):
                suite.expect(false, "\(before) -> \(after) was refused: \(refusal)")
            }
        }
        if case .failure(.noChange) = LuskoWriterKeyPlanner.plan(from: "same", to: "same") {} else {
            suite.expect(false, "identical text is noChange")
        }
        suite.expect(LuskoWriterKeyPlanner.sameScalars("a", "a") && !LuskoWriterKeyPlanner.sameScalars("\u{E9}", "e\u{301}"),
                     "scalars compare as scalars: precomposed and combining are different bytes")
        suite.expect(LuskoWriterKeyCode.returnKey == 36 && LuskoWriterKeyCode.delete == 51 && LuskoWriterKeyCode.tab == 48
                        && LuskoWriterKeyCode.escape == 53 && LuskoWriterKeyCode.keypadEnter == 76,
                     "the key codes are the real macOS virtual key codes")
    }

    private static func keyPlanInverseAndRefusals(_ suite: TestSuite) {
        let pairs: [(String, String)] = [
            ("what does this do.", "what does this do?"), ("teh deploy", "the deploy"), ("i dont know", "I don't know"),
            ("abc", "abcd"), ("abcd", "ab"), ("hi 👍🏽", "hi 👍"),
        ]
        for (before, after) in pairs {
            guard case .success(let plan) = LuskoWriterKeyPlanner.plan(from: before, to: after) else {
                suite.expect(false, "\(before) -> \(after) refused"); continue
            }
            suite.expect(plan.inverse.applied(to: after) == before, "the inverse of \(before) -> \(after) restores the original exactly")
            suite.expect(plan.inverse.inverse == plan, "the inverse of the inverse is the plan")
        }
        let plan = LuskoWriterKeyPlan(deleteCount: 1, removed: ".", insert: "?")
        suite.expect(plan.applied(to: "done,") == nil, "a plan whose deleted text is not the end of the buffer does not apply")
        suite.expect(plan.applied(to: "") == nil, "and does not apply to an empty buffer")

        if case .failure(.controlCharacters) = LuskoWriterKeyPlanner.plan(from: "line one", to: "line one\nline two") {} else {
            suite.expect(false, "a result with a newline is refused: a key plan types text, it does not press Return")
        }
        if case .failure(.controlCharacters) = LuskoWriterKeyPlanner.plan(from: "a\tb", to: "a b") {} else {
            suite.expect(false, "a tab in the deleted text is refused")
        }
        let long = String(repeating: "x", count: 401)
        if case .failure(.tooManyDeletes) = LuskoWriterKeyPlanner.plan(from: long, to: "y") {} else {
            suite.expect(false, "more than 400 backspaces is a rewrite, not a fix")
        }
        if case .success = LuskoWriterKeyPlanner.plan(from: String(repeating: "x", count: 400), to: "y") {} else {
            suite.expect(false, "exactly 400 backspaces is allowed")
        }
        suite.expect(LuskoWriterKeyPlanner.maxDeletes == 400, "the delete cap is 400")
    }

    // MARK: capability learner (acceptance 4)

    private final class Clock { var now: TimeInterval = 1_000 }

    private static func capabilityLearner(_ suite: TestSuite) {
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        let app = "com.tinyspeck.slackmacgap"
        suite.expect(!book.recordFailure(app, .axMismatch) && !book.recordFailure(app, .axMismatch), "two failures do not switch an app")
        suite.expect(!book.isDowngraded(app), "still automatic after two failures")
        suite.expect(book.recordFailure(app, .axTimeout), "the third failure within ten minutes switches the app, and says so")
        suite.expect(book.isDowngraded(app), "the app is now downgraded")
        let reason = book.downgradeReason(for: app) ?? ""
        suite.expect(reason.hasPrefix("3 failed fixes in 10 minutes:") && reason.contains("did not match what Strike had recorded (2x)")
                        && reason.contains("too slow to answer"),
                     "the reason names the count and the causes: \(reason)")
        suite.expect(!book.recordFailure(app, .axMismatch), "an already-downgraded app is not reported as newly switched")
        suite.expect(!book.isDowngraded("com.apple.Notes"), "other apps are unaffected")

        // the window: failures older than ten minutes fall out
        let slow = LuskoWriterCapabilityBook(clock: { clock.now })
        clock.now = 0
        slow.recordFailure("a", .axMismatch)
        clock.now = 300
        slow.recordFailure("a", .axMismatch)
        clock.now = 601
        slow.recordFailure("a", .axMismatch)
        suite.expect(!slow.isDowngraded("a"), "failures at 0, 300 and 601 s are not three within ten minutes")
        let edge = LuskoWriterCapabilityBook(clock: { clock.now })
        clock.now = 0
        edge.recordFailure("a", .axMismatch)
        clock.now = 300
        edge.recordFailure("a", .axMismatch)
        clock.now = 600
        edge.recordFailure("a", .axMismatch)
        suite.expect(edge.isDowngraded("a"), "failures at 0, 300 and 600 s are within ten minutes (inclusive)")

        // reset
        book.reset(app)
        suite.expect(!book.isDowngraded(app) && book.capability(for: app).failures.isEmpty, "Reset lifts the downgrade and forgets the failures")

        // learned answers
        book.recordAXRead(app, works: true)
        book.recordAXWrite(app, works: false)
        book.recordKeysVerified(app)
        book.recordKeysVerified(app)
        let cap = book.capability(for: app)
        suite.expect(cap.axRead == .yes && cap.axWrite == .no && cap.keysVerified == 2, "axRead, axWrite and keysVerified are learned")
        suite.expect(LuskoWriterCapability().axRead == .unknown && LuskoWriterCapability().axWrite == .unknown, "an unseen app is unknown")

        // persistence carries counts and reasons, nothing else
        let restored = LuskoWriterCapabilityBook(clock: { clock.now })
        if let data = book.encoded() { restored.load(data) }
        suite.expect(restored.capability(for: app) == cap, "the book round-trips through its file")
        restored.load(Data("not json".utf8))
        suite.expect(restored.capability(for: app) == cap, "a corrupt file leaves the learned state alone")

        // the effect on resolution: a downgraded app is capped at Manual; Off stays Off
        let down = LuskoWriterCapabilityBook(clock: { clock.now })
        for _ in 0..<3 { down.recordFailure(app, .axMismatch) }
        let resolved = LuskoWriterAppRules.resolve(bundleID: app, secureInput: false, ownWindowKey: false,
                                                   autoDowngraded: down.isDowngraded(app), userRules: [:],
                                                   globalDefault: .automatic, ownBundleID: "x")
        suite.expect(resolved == LuskoWriterResolution(mode: .manual, source: .autoDowngrade), "three failures put the app on Manual (auto-switched)")
        suite.expect(LuskoWriterCapabilityBook.failureThreshold == 3 && LuskoWriterCapabilityBook.failureWindow == 600,
                     "three failures in 600 seconds")
    }

    // MARK: Accessibility policy and layer (acceptance 2)

    /// A scripted text field. Records every attribute it is asked for, and every timeout it is given.
    private final class FakeField: LuskoWriterAXBackend {
        let element = NSObject()
        var text = NSMutableString()
        var selection = NSRange(location: 0, length: 0)
        var hasFocus = true
        var exposeSelection = true
        var rangedQuestion = true
        var rejectSetRange = false
        var rejectSetText = false
        var swallowSetText = false
        var markedLength: Int?
        /// Called on every request, e.g. to advance a clock.
        var onRequest: (() -> Void)?
        private(set) var requested: [String] = []
        private(set) var written: [String] = []
        private(set) var timeouts: [TimeInterval] = []

        init(_ text: String, caretAtEnd: Bool = true) {
            self.text = NSMutableString(string: text)
            if caretAtEnd { selection = NSRange(location: self.text.length, length: 0) }
        }

        var roleRequests: Int {
            // The list is restated here on purpose: a test that read it from the policy could not catch the policy being emptied.
            let forbidden = ["AXRole", "AXSubrole", "AXManualAccessibility", "AXEnhancedUserInterface"]
            return (requested + written).filter { name in forbidden.contains(where: name.hasPrefix) }.count
        }

        func copy(attribute: String, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            requested.append(attribute); timeouts.append(timeout); onRequest?()
            switch (attribute, target) {
            case ("AXFocusedUIElement", .application): return hasFocus ? .element(element) : nil
            case ("AXSelectedTextRange", .element): return exposeSelection ? .range(location: selection.location, length: selection.length) : nil
            case ("AXNumberOfCharacters", .element): return exposeSelection ? .integer(text.length) : nil
            case ("AXValue", .element): return .string(text as String)
            case ("AXTextInputMarkedRange", .element): return markedLength.map { .range(location: 0, length: $0) }
            default: return nil
            }
        }

        func copy(parameterized attribute: String, range: NSRange, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> LuskoWriterAXValue? {
            requested.append(attribute); timeouts.append(timeout); onRequest?()
            guard attribute == "AXStringForRange", rangedQuestion, NSMaxRange(range) <= text.length else { return nil }
            return .string(text.substring(with: range))
        }

        func set(attribute: String, to value: LuskoWriterAXValue, of target: LuskoWriterAXTarget, timeout: TimeInterval) -> Bool {
            written.append(attribute); timeouts.append(timeout); onRequest?()
            switch (attribute, value) {
            case ("AXSelectedTextRange", .range(let location, let length)):
                if rejectSetRange { return false }
                selection = NSRange(location: location, length: length)
                return true
            case ("AXSelectedText", .string(let replacement)):
                if rejectSetText { return false }
                if swallowSetText { return true }
                text.replaceCharacters(in: selection, with: replacement)
                selection = NSRange(location: selection.location + (replacement as NSString).length, length: 0)
                return true
            default:
                return false
            }
        }
    }

    private static func ax(_ field: FakeField, clock: Clock = Clock()) -> LuskoWriterAX {
        LuskoWriterAX(backend: field, clock: { clock.now })
    }

    private static func axPolicy(_ suite: TestSuite) {
        for name in ["AXRole", "AXRoleDescription", "AXSubrole", "AXManualAccessibility", "AXEnhancedUserInterface"] {
            suite.expect(LuskoWriterAXPolicy.isForbidden(name), "\(name) is forbidden")
            suite.expect(!LuskoWriterAXPolicy.readable.contains(name) && !LuskoWriterAXPolicy.writable.contains(name),
                         "\(name) is on no allow-list")
        }
        for name in ["AXValue", "AXSelectedTextRange", "AXFocusedUIElement", "AXNumberOfCharacters", "AXStringForRange"] {
            suite.expect(!LuskoWriterAXPolicy.isForbidden(name), "\(name) is not forbidden")
        }
        suite.expect(LuskoWriterAXPolicy.readable == ["AXFocusedUIElement", "AXValue", "AXSelectedTextRange", "AXSelectedText",
                                                      "AXNumberOfCharacters", "AXTextInputMarkedRange", "AXPosition", "AXSize"],
                     "the readable attributes are exactly these eight")
        suite.expect(LuskoWriterAXPolicy.markerReadable == ["AXSelectedTextMarkerRange"]
                     && LuskoWriterAXPolicy.markerParameterized == ["AXStringForTextMarkerRange", "AXBoundsForTextMarkerRange"],
                     "the text-marker questions are exactly the selection's marker range, its text and its bounds")
        suite.expect(LuskoWriterAXPolicy.writable == ["AXSelectedTextRange", "AXSelectedText"], "the writable attributes are exactly these two")
        suite.expect(LuskoWriterAXPolicy.parameterizedReadable == ["AXStringForRange", "AXBoundsForRange"],
                     "the only parameterized reads are the string for a range and (WPW-8, the red line) its bounds; neither is a role query")

        // the guard refuses before the backend: the field never sees the request
        let field = FakeField("hello")
        let guarded = ax(field)
        for name in ["AXRole", "AXSubrole", "AXRoleDescription", "AXManualAccessibility", "AXTitle", "AXChildren", "AXParent"] {
            suite.expect(!guarded.probeRead(name, pid: 42), "\(name) gets no answer")
        }
        suite.expect(field.requested.isEmpty, "none of them reached the app")
        suite.expect(guarded.refusedRequests == 7, "all seven were counted as refused, got \(guarded.refusedRequests)")
        suite.expect(guarded.probeRead("AXFocusedUIElement", pid: 42) && field.requested == ["AXFocusedUIElement"],
                     "an allowed attribute does reach the field (the guard is not refusing everything)")
    }

    private static func axNeverRequestsRole(_ suite: TestSuite) {
        // Every operation Strike has, against a field that records what it is asked.
        let field = FakeField("so i think its fine")
        field.markedLength = 0
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        let poster = FakePoster()
        let layer = ax(field, clock: clock)
        let writer = LuskoWriterWriter(ax: layer, poster: poster, book: book)

        if case .ok(let snapshot) = layer.snapshot(pid: 7, budget: 0.15) {
            _ = LuskoWriterAX.verify(shadowText: "its fine", snapshot: snapshot)
            _ = layer.replace(range: NSRange(location: 11, length: 3), with: "it's", in: snapshot, budget: 0.35)
        } else {
            suite.expect(false, "the snapshot of a plain field works")
        }
        _ = layer.isComposing(pid: 7, budget: 0.15)
        field.text = NSMutableString(string: "so i think its fine")
        field.selection = NSRange(location: field.text.length, length: 0)
        _ = writer.writeKeyPlan(bundleID: "x", pid: 7, shadowText: "its fine", fixedText: "it's fine")
        _ = writer.writeRange(bundleID: "x", pid: 7, range: NSRange(location: 0, length: 2), replacement: "So")
        // and the shapes that skip steps: no ranged question, no focus
        field.rangedQuestion = false
        _ = layer.snapshot(pid: 7, budget: 0.15)
        field.hasFocus = false
        _ = layer.snapshot(pid: 7, budget: 0.15)

        suite.expect(field.requested.count + field.written.count > 20, "the run really exercised the layer: \(field.requested.count + field.written.count) requests")
        suite.expect(field.roleRequests == 0, "no AXRole*, AXSubrole, AXManualAccessibility or AXEnhancedUserInterface was requested or set")
        let allowed = LuskoWriterAXPolicy.readable.union(LuskoWriterAXPolicy.parameterizedReadable)
        suite.expect(field.requested.allSatisfy { allowed.contains($0) }, "every attribute asked for is on the allow-list")
        suite.expect(field.written.allSatisfy { LuskoWriterAXPolicy.writable.contains($0) }, "every attribute set is on the write list")
        suite.expect(layer.refusedRequests == 0, "and the production paths never even tried a refused one")

        // a probing caller is stopped, whatever else is allowed
        let probe = ax(FakeField("x"))
        _ = probe.probeRead("AXRole", pid: 1)
        _ = probe.probeRead("AXSubrole", pid: 1)
        suite.expect(probe.refusedRequests == 2, "a role probe is refused by the guard and counted")
    }

    private static func axSnapshotAndVerify(_ suite: TestSuite) {
        // a caret at the end of a short field
        let field = FakeField("i think there going to merge it tomorow")
        guard case .ok(let snap) = ax(field).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "snapshot failed"); return }
        suite.expect(snap.selection == NSRange(location: 39, length: 0) && snap.characterCount == 39, "caret and length read")
        suite.expect(snap.beforeCaret == "i think there going to merge it tomorow", "the text before the caret is the whole field")
        suite.expect(LuskoWriterAX.verify(shadowText: "merge it tomorow", snapshot: snap) == .match, "a shadow that ends the field's text matches")
        suite.expect(LuskoWriterAX.verify(shadowText: "merge it tomorrow", snapshot: snap) == .mismatch(.textDiffers),
                     "a shadow the field does not hold is a mismatch (autocorrect changed it)")
        suite.expect(LuskoWriterAX.verify(shadowText: "tomorow ", snapshot: snap) == .mismatch(.textDiffers), "a shadow longer than the field's tail mismatches")

        // a caret in the middle: only the text BEFORE it is compared
        let middle = FakeField("hello world", caretAtEnd: false)
        middle.selection = NSRange(location: 5, length: 0)
        guard case .ok(let midSnap) = ax(middle).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "mid snapshot failed"); return }
        suite.expect(midSnap.beforeCaret == "hello" && LuskoWriterAX.verify(shadowText: "hello", snapshot: midSnap) == .match,
                     "with the caret mid-field the text before it is what counts")
        suite.expect(LuskoWriterAX.verify(shadowText: "world", snapshot: midSnap) == .mismatch(.textDiffers), "text after the caret is not the shadow")

        // a selection is not a caret
        let selected = FakeField("hello world", caretAtEnd: false)
        selected.selection = NSRange(location: 6, length: 5)
        guard case .ok(let selSnap) = ax(selected).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "sel snapshot failed"); return }
        suite.expect(LuskoWriterAX.verify(shadowText: "hello ", snapshot: selSnap) == .mismatch(.selectionNotCollapsed),
                     "a non-empty selection means the shadow cannot be trusted")

        // the ranged question is optional for a short field: the whole value is the fallback
        let noRange = FakeField("short field")
        noRange.rangedQuestion = false
        guard case .ok(let fallback) = ax(noRange).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "fallback failed"); return }
        suite.expect(fallback.beforeCaret == "short field" && noRange.requested.contains("AXValue"), "a short field falls back to the whole value")
        // but a long field is never read whole
        let huge = FakeField(String(repeating: "x", count: 5000))
        huge.rangedQuestion = false
        guard case .ok(let hugeSnap) = ax(huge).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "huge failed"); return }
        suite.expect(hugeSnap.beforeCaret == nil && !huge.requested.contains("AXValue"), "a field over 4,096 units without a ranged answer is not read whole")
        suite.expect(LuskoWriterAX.verify(shadowText: "x", snapshot: hugeSnap) == .unavailable, "and so cannot verify")
        // a long field with a ranged answer gives the newest 2,000 units
        let longField = FakeField(String(repeating: "x", count: 5000) + "end")
        guard case .ok(let longSnap) = ax(longField).snapshot(pid: 9, budget: 0.15) else { suite.expect(false, "long failed"); return }
        suite.expect(longSnap.beforeCaret?.utf16.count == 2000 && longSnap.beforeCaret?.hasSuffix("xend") == true,
                     "a long field gives the newest 2,000 units before the caret")

        // an app that exposes nothing
        let blind = FakeField("text")
        blind.exposeSelection = false
        if case .unavailable = ax(blind).snapshot(pid: 9, budget: 0.15) {} else { suite.expect(false, "no selection range means unavailable") }
        let unfocused = FakeField("text")
        unfocused.hasFocus = false
        if case .unavailable = ax(unfocused).snapshot(pid: 9, budget: 0.15) {} else { suite.expect(false, "no focused element means unavailable") }

        // IME composition
        let composing = FakeField("text")
        composing.markedLength = 3
        suite.expect(ax(composing).isComposing(pid: 9, budget: 0.15) == true, "marked text means composing")
        composing.markedLength = 0
        suite.expect(ax(composing).isComposing(pid: 9, budget: 0.15) == false, "an empty marked range means not composing")
        composing.markedLength = nil
        suite.expect(ax(composing).isComposing(pid: 9, budget: 0.15) == nil, "an app that does not say gives nil (unknown)")

        // the shared deadline: each request gets what is left, and a spent budget stops the series
        let clock = Clock()
        let slow = FakeField("hello world")
        slow.onRequest = { clock.now += 0.06 }
        if case .timedOut = ax(slow, clock: clock).snapshot(pid: 9, budget: 0.15) {} else { suite.expect(false, "a slow app times the snapshot out") }
        suite.expect(slow.timeouts.allSatisfy { $0 > 0 && $0 <= 0.15 }, "every request was given a positive timeout within the budget")
        suite.expect(zip(slow.timeouts, slow.timeouts.dropFirst()).allSatisfy { $0 > $1 }, "and each later request got LESS time than the one before")
        suite.expect(slow.requested.count + slow.written.count < 6, "a spent budget stops asking: \(slow.requested.count) requests")
        suite.expect(LuskoWriterDeadline.returnPath == 0.150 && LuskoWriterDeadline.manual == 0.350, "150 ms on the Return path, 350 ms for Manual")
    }

    private static func axReplace(_ suite: TestSuite) {
        let original = "so i think its fine"
        // a cooperative field
        let field = FakeField(original)
        guard case .ok(let snap) = ax(field).snapshot(pid: 3, budget: 0.35) else { suite.expect(false, "snapshot failed"); return }
        let ok = ax(field).replace(range: NSRange(location: 11, length: 3), with: "it's", in: snap, budget: 0.35)
        suite.expect(ok == .verified && field.text as String == "so i think it's fine", "a cooperative field is written and read back: \(field.text)")
        suite.expect(field.written == ["AXSelectedTextRange", "AXSelectedText"], "the write is a range set and then a text set, nothing else")

        // the app refuses the range
        let noRange = FakeField(original)
        guard case .ok(let s1) = ax(noRange).snapshot(pid: 3, budget: 0.35) else { suite.expect(false, "snapshot failed"); return }
        noRange.rejectSetRange = true
        suite.expect(ax(noRange).replace(range: NSRange(location: 11, length: 3), with: "it's", in: s1, budget: 0.35) == .rejected,
                     "a refused range set is rejected")

        // the app refuses the text: the caret goes back where it was
        let noText = FakeField(original)
        guard case .ok(let s2) = ax(noText).snapshot(pid: 3, budget: 0.35) else { suite.expect(false, "snapshot failed"); return }
        noText.rejectSetText = true
        suite.expect(ax(noText).replace(range: NSRange(location: 11, length: 3), with: "it's", in: s2, budget: 0.35) == .rejected,
                     "a refused text set is rejected")
        suite.expect(noText.selection == NSRange(location: original.count, length: 0) && noText.text as String == original,
                     "and the original caret is put back, the text untouched")

        // the app says yes and does nothing
        let liar = FakeField(original)
        guard case .ok(let s3) = ax(liar).snapshot(pid: 3, budget: 0.35) else { suite.expect(false, "snapshot failed"); return }
        liar.swallowSetText = true
        suite.expect(ax(liar).replace(range: NSRange(location: 11, length: 3), with: "it's", in: s3, budget: 0.35) == .readbackMismatch,
                     "an edit the app accepted but did not make is caught by the read-back")

        // too slow
        let clock = Clock()
        let slow = FakeField(original)
        guard case .ok(let s4) = ax(slow, clock: clock).snapshot(pid: 3, budget: 0.35) else { suite.expect(false, "snapshot failed"); return }
        slow.onRequest = { clock.now += 0.2 }
        suite.expect(ax(slow, clock: clock).replace(range: NSRange(location: 11, length: 3), with: "it's", in: s4, budget: 0.35) == .timedOut,
                     "a slow app times the write out")
    }

    // MARK: the writer: verify first, abort on mismatch (acceptance 3)

    private final class FakePoster: LuskoWriterKeyPoster {
        var accepts = true
        private(set) var plans: [LuskoWriterKeyPlan] = []
        func post(_ plan: LuskoWriterKeyPlan) -> Bool { plans.append(plan); return accepts }
    }

    private static func keyPlanWriteVerifiesFirst(_ suite: TestSuite) {
        let app = "com.example.chat"
        // AX agrees with the shadow: the keys are sent
        // The fix reaches the shadow's first letter, so the shadow must start a line in the field (I-K, 1c).
        let good = FakeField("ok so\nwhat does this do.")
        let poster = FakePoster()
        let book = LuskoWriterCapabilityBook()
        let writer = LuskoWriterWriter(ax: ax(good), poster: poster, book: book)
        let outcome = writer.writeKeyPlan(bundleID: app, pid: 5, shadowText: "what does this do.", fixedText: "What does this do?")
        suite.expect(outcome == .sent(shadowText: "What does this do?", verifiedAgainstAX: true), "a verified buffer is written: \(outcome)")
        suite.expect(poster.plans.count == 1 && poster.plans[0].deleteCount == 18 && poster.plans[0].insert == "What does this do?",
                     "the plan sent is the minimal suffix edit")
        suite.expect(book.capability(for: app).axRead == .yes && book.capability(for: app).keysVerified == 1, "a verified send is learned")

        // AX disagrees (macOS autocorrect changed the word): NOTHING is sent
        let drifted = FakeField("ok so what does this do?")
        let poster2 = FakePoster()
        let book2 = LuskoWriterCapabilityBook()
        let writer2 = LuskoWriterWriter(ax: ax(drifted), poster: poster2, book: book2)
        let aborted = writer2.writeKeyPlan(bundleID: app, pid: 5, shadowText: "what does this do.", fixedText: "What does this do?")
        suite.expect(aborted == .abortedMismatch, "a mismatch aborts: \(aborted)")
        suite.expect(poster2.plans.isEmpty, "and not one key was sent")
        suite.expect(book2.capability(for: app).failures.isEmpty, "and the mismatch is NOT counted against the app: a stale belief is not the app's fault")

        // AX exposes nothing (Chromium): the shadow alone is trusted, and it is said to be unverified
        let blind = FakeField("whatever")
        blind.exposeSelection = false
        let poster3 = FakePoster()
        let book3 = LuskoWriterCapabilityBook()
        let writer3 = LuskoWriterWriter(ax: ax(blind), poster: poster3, book: book3)
        let unverified = writer3.writeKeyPlan(bundleID: app, pid: 5, shadowText: "teh", fixedText: "the")
        suite.expect(unverified == .sent(shadowText: "the", verifiedAgainstAX: false) && poster3.plans.count == 1,
                     "without AX the key plan is sent unverified: \(unverified)")
        suite.expect(book3.capability(for: app).axRead == .no && book3.capability(for: app).keysVerified == 0, "and the app is learned as no-AX")
        let noAX = LuskoWriterWriter(ax: nil, poster: poster3, book: book3).writeKeyPlan(bundleID: app, pid: 5, shadowText: "teh", fixedText: "the")
        suite.expect(noAX == .sent(shadowText: "the", verifiedAgainstAX: false), "with no AX layer at all it is the same")

        // AX too slow: abort, counted
        let clock = Clock()
        let slow = FakeField("teh")
        slow.onRequest = { clock.now += 0.1 }
        let poster4 = FakePoster()
        let book4 = LuskoWriterCapabilityBook()
        let timedOut = LuskoWriterWriter(ax: ax(slow, clock: clock), poster: poster4, book: book4)
            .writeKeyPlan(bundleID: app, pid: 5, shadowText: "teh", fixedText: "the")
        suite.expect(timedOut == .abortedTimeout && poster4.plans.isEmpty, "a slow app aborts the write: \(timedOut)")
        suite.expect(book4.capability(for: app).failures.isEmpty, "and a timeout before any write is not counted against the app")

        // nothing to do / not a key plan: no AX call, no keys
        let idle = FakeField("same")
        let poster5 = FakePoster()
        let writer5 = LuskoWriterWriter(ax: ax(idle), poster: poster5, book: LuskoWriterCapabilityBook())
        suite.expect(writer5.writeKeyPlan(bundleID: app, pid: 5, shadowText: "same", fixedText: "same") == .noChange, "identical text is noChange")
        suite.expect(writer5.writeKeyPlan(bundleID: app, pid: 5, shadowText: "line", fixedText: "line\nmore") == .refused(.controlCharacters), "a newline result is refused")
        suite.expect(poster5.plans.isEmpty && idle.requested.isEmpty, "neither asked the app anything or sent a key")

        // the poster fails
        let failing = FakePoster()
        failing.accepts = false
        let book6 = LuskoWriterCapabilityBook()
        let failed = LuskoWriterWriter(ax: ax(FakeField("teh")), poster: failing, book: book6)
            .writeKeyPlan(bundleID: app, pid: 5, shadowText: "teh", fixedText: "the")
        suite.expect(failed == .failed(.keysRejected) && book6.capability(for: app).failures.count == 1 && book6.capability(for: app).keysVerified == 0,
                     "a poster that fails is a counted failure and not a verified send")

        // writing by range learns axWrite
        let rangeField = FakeField("so i think its fine")
        let book7 = LuskoWriterCapabilityBook()
        let rangeWrite = LuskoWriterWriter(ax: ax(rangeField), poster: FakePoster(), book: book7)
            .writeRange(bundleID: app, pid: 5, range: NSRange(location: 11, length: 3), replacement: "it's")
        suite.expect(rangeWrite == .sent(shadowText: "it's", verifiedAgainstAX: true) && book7.capability(for: app).axWrite == .yes,
                     "a verified range write teaches axWrite = yes")
        rangeField.swallowSetText = true
        let bad = LuskoWriterWriter(ax: ax(rangeField), poster: FakePoster(), book: book7)
            .writeRange(bundleID: app, pid: 5, range: NSRange(location: 0, length: 2), replacement: "So")
        suite.expect(bad == .failed(.axReadbackMismatch) && book7.capability(for: app).axWrite == .no
                        && book7.capability(for: app).failures.last?.reason == .axReadbackMismatch,
                     "a range write that does not read back teaches axWrite = no and is counted")
    }

    private static func threeFailuresSwitchToManual(_ suite: TestSuite) {
        let app = "com.example.chat"
        let clock = Clock()
        let book = LuskoWriterCapabilityBook(clock: { clock.now })
        // Disagreement before a write (STEP 3): a field that holds other text never counts, however often it happens.
        let drifted = FakeField("autocorrected text")
        let calm = LuskoWriterWriter(ax: ax(drifted, clock: clock), poster: FakePoster(), book: book)
        for _ in 1...5 {
            _ = calm.writeKeyPlan(bundleID: app, pid: 5, shadowText: "what I typed", fixedText: "What I typed")
            clock.now += 30
        }
        suite.expect(!book.isDowngraded(app) && book.capability(for: app).failures.isEmpty, "five mismatches before any write switch nothing")

        // Failed writes do count: the keys are rejected three times in ten minutes.
        let agreeing = FakeField("what I typed")
        let poster = FakePoster()
        poster.accepts = false
        let writer = LuskoWriterWriter(ax: ax(agreeing, clock: clock), poster: poster, book: book)
        for attempt in 1...3 {
            let outcome = writer.writeKeyPlan(bundleID: app, pid: 5, shadowText: "what I typed", fixedText: "What I typed")
            suite.expect(outcome == .failed(.keysRejected), "attempt \(attempt) fails for real")
            clock.now += 30
            suite.expect(book.isDowngraded(app) == (attempt == 3), "after attempt \(attempt) the app is\(attempt == 3 ? "" : " not") switched")
        }
        let reason = book.downgradeReason(for: app) ?? ""
        suite.expect(reason.contains("3 failed fixes in 10 minutes") && reason.contains("the keystrokes could not be sent (3x)"),
                     "the row shows why: \(reason)")
        let resolution = LuskoWriterAppRules.resolve(bundleID: app, secureInput: false, ownWindowKey: false,
                                                     autoDowngraded: book.isDowngraded(app), userRules: [:],
                                                     globalDefault: .automatic, ownBundleID: "x")
        suite.expect(resolution == LuskoWriterResolution(mode: .manual, source: .autoDowngrade), "and the app now resolves to Manual (auto-switched)")
        // The switch lasts for the session: it is not written to the capability file, and one found there is dropped at load.
        let stored = book.encoded() ?? Data()
        let reloaded = LuskoWriterCapabilityBook()
        reloaded.load(stored)
        suite.expect(!reloaded.isDowngraded(app), "a downgrade is not persisted across launches")
        let earlier = Data("{\"\(app)\":{\"axRead\":\"unknown\",\"axWrite\":\"unknown\",\"keysVerified\":0,\"failures\":[{\"at\":1,\"reason\":\"axMismatch\"}],\"downgradeReason\":\"3 failed fixes\"}}".utf8)
        let cleaned = LuskoWriterCapabilityBook()
        cleaned.load(earlier)
        suite.expect(!cleaned.isDowngraded(app) && cleaned.capability(for: app).failures.isEmpty, "a downgrade written by an earlier build is cleared at load")
        book.reset(app)
        let after = LuskoWriterAppRules.resolve(bundleID: app, secureInput: false, ownWindowKey: false,
                                                autoDowngraded: book.isDowngraded(app), userRules: [:],
                                                globalDefault: .automatic, ownBundleID: "x")
        suite.expect(after.mode == .automatic, "Reset puts the app back")
    }

    /// Live-check I-N and I-G: `stop()` writes the status before the tap thread unwinds (the tap is still held) and then
    /// stops the status timer, so the file said `running: true` for good after a pause. And the disable the tap gets when
    /// Strike itself stops it must not be counted as the system disabling it.
    private static func tapStatusHonoursStop(_ suite: TestSuite) {
        suite.expect(LuskoWriterTapStatus.running(tapHeld: true, stopRequested: false), "a held tap with no stop request is running")
        suite.expect(!LuskoWriterTapStatus.running(tapHeld: true, stopRequested: true), "a held tap that stop() was called on is not running")
        suite.expect(!LuskoWriterTapStatus.running(tapHeld: false, stopRequested: false), "no tap is not running")
        suite.expect(LuskoWriterTapStatus.countsAsSystemDisable(tapHeld: true), "a disable while the tap is live is the system's")
        suite.expect(LuskoWriterManualGate.ownProcessRefusal(enabled: true, paused: true) == .paused, "paused wins when Lusko itself is in front")
        suite.expect(LuskoWriterManualGate.ownProcessRefusal(enabled: false, paused: true) == .masterOff, "master off wins over paused")
        suite.expect(LuskoWriterManualGate.ownProcessRefusal(enabled: true, paused: false) == .ownWindow, "otherwise it is its own windows")
        suite.expect(!LuskoWriterTapStatus.countsAsSystemDisable(tapHeld: false), "a disable after Strike stopped the tap is its own doing")
    }
}
