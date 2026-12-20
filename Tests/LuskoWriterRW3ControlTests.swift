// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3, controls: hotkey bindings and collisions, the exclude list, profile resolution and the per-profile auto-apply switch,
// and the manual rewrite's chunking. Run with `./build.sh --test-suite=lusko-writer`. Expected values are HARDCODED.
// Tests/LuskoWriterRW3ControlMutations.sh breaks each rule and names the test that must fail.

import Foundation

enum LuskoWriterRW3ControlTests {
    static let caseNames = [
        "testHotkeyBindingStorage", "testHotkeyCollisions", "testExclusionSuggestions", "testExcludingWritesOff",
        "testProfileResolutionAndBindings", "testAutoApplyDefaults", "testChunksLossless", "testSplitKeepsWhitespace",
        "testManualRewriteRewritesOnlyChangedChunks", "testManualRewriteCancelled",
    ]
    static let expectedCases = 10

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterRW3ControlTests"
        suite.run("\(t).testHotkeyBindingStorage") { bindingStorage(suite) }
        suite.run("\(t).testHotkeyCollisions") { collisions(suite) }
        suite.run("\(t).testExclusionSuggestions") { suggestions(suite) }
        suite.run("\(t).testExcludingWritesOff") { excluding(suite) }
        suite.run("\(t).testProfileResolutionAndBindings") { resolution(suite) }
        suite.run("\(t).testAutoApplyDefaults") { autoApply(suite) }
        suite.run("\(t).testChunksLossless") { chunks(suite) }
        suite.run("\(t).testSplitKeepsWhitespace") { split(suite) }
        suite.run("\(t).testManualRewriteRewritesOnlyChangedChunks") { manualRewrite(suite) }
        suite.run("\(t).testManualRewriteCancelled") { manualCancelled(suite) }
        return expectedCases
    }

    private final class FakeEngine: LuskoWriterCompleting {
        var reply: String
        var calls = 0
        init(reply: String) { self.reply = reply }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            calls += 1
            return .text("<rewrite>" + reply + "</rewrite>")
        }
    }

    private static var improve: LuskoWriterProfile {
        LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0)).first { $0.builtIn == "improve" }!
    }

    private static func bindingStorage(_ suite: TestSuite) {
        suite.expect(LuskoWriterHotkeyBinding(storage: "double:shift") == .doubleTap(.shift), "hotkeys: double:shift parses to a Shift double tap")
        suite.expect(LuskoWriterHotkeyBinding(storage: "double:banana") == .none, "hotkeys: an unknown modifier reads as none")
        suite.expect(LuskoWriterHotkeyBinding(storage: "") == .none && LuskoWriterHotkeyBinding(storage: nil) == .none, "hotkeys: empty and missing are none")
        suite.expect(LuskoWriterHotkeyBinding(storage: "not a shortcut") == .none, "hotkeys: garbage reads as none, never a crash")
        let rewrite = LuskoWriterHotkeyBinding.chord(LuskoWriterDefaults.defaultRewriteHotkey)
        suite.expect(LuskoWriterHotkeyBinding(storage: rewrite.storageValue) == rewrite, "hotkeys: a chord round-trips through storage")
        suite.expect(LuskoWriterHotkeyBinding.doubleTap(.option).storageValue == "double:option", "hotkeys: a double tap stores as double:<modifier>")
    }

    private static func collisions(_ suite: TestSuite) {
        suite.expect(LuskoWriterHotkeyConflicts.collisions(LuskoWriterHotkeyConflicts.defaults()).isEmpty, "hotkeys: the defaults do not collide")
        var toggleOnFix = LuskoWriterHotkeyConflicts.defaults()
        toggleOnFix[.toggle] = toggleOnFix[.fix]
        suite.expect(LuskoWriterHotkeyConflicts.collisions(toggleOnFix).contains { $0.0 == .fix && $0.1 == .toggle },
                     "hotkeys: the toggle on the fix chord is a collision")
        var doubles: [LuskoWriterHotkeyAction: LuskoWriterHotkeyBinding] = [.fix: .none, .rewrite: .doubleTap(.shift), .toggle: .doubleTap(.shift)]
        suite.expect(LuskoWriterHotkeyConflicts.collisions(doubles).count == 1, "hotkeys: two actions on the same Shift double tap collide")
        doubles[.toggle] = .doubleTap(.control)
        suite.expect(LuskoWriterHotkeyConflicts.collisions(doubles).isEmpty, "hotkeys: different double taps do not collide")
        suite.expect(LuskoWriterHotkeyConflicts.collisions([.fix: .none, .rewrite: .none, .toggle: .none]).isEmpty, "hotkeys: unset bindings never collide")
    }

    private static func suggestions(_ suite: TestSuite) {
        let all = LuskoWriterExclusions.pending(userRules: [:], dismissed: [])
        suite.expect(all.count == 8, "exclusions: eight suggested exclusions with nothing decided (got \(all.count))")
        suite.expect(all.contains { $0.bundleID == "com.microsoft.VSCode" } && all.contains { $0.bundleID == "com.apple.dt.Xcode" },
                     "exclusions: VS Code and Xcode are suggested")
        let decided = LuskoWriterExclusions.pending(userRules: ["com.microsoft.VSCode": .off], dismissed: ["com.apple.Terminal"])
        suite.expect(!decided.contains { $0.bundleID == "com.microsoft.VSCode" } && !decided.contains { $0.bundleID == "com.apple.Terminal" },
                     "exclusions: an excluded or dismissed suggestion is no longer offered")
        suite.expect(decided.count == 6, "exclusions: the other six are still offered")
    }

    private static func excluding(_ suite: TestSuite) {
        let next = LuskoWriterExclusions.excluding("com.example.chat", from: ["com.other": "automatic"])
        suite.expect(next == ["com.example.chat": "off", "com.other": "automatic"], "exclusions: Exclude writes Off and keeps other rules")
        suite.expect(LuskoWriterExclusions.excludedApps(in: ["b": .off, "a": .off, "c": .automatic]) == ["a", "b"],
                     "exclusions: the excluded list is the Off rules, sorted")
    }

    private static func resolution(_ suite: TestSuite) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rw3-profiles-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        suite.expect(LuskoWriterProfileResolution.resolve(forApp: "com.a", in: dir)?.builtIn == "improve",
                     "profiles: with nothing set, an app uses Improve (seeded on first use)")
        suite.expect(LuskoWriterProfileResolution.setBinding("builtin-professional", forApp: "com.a", in: dir),
                     "profiles: a binding is saved")
        suite.expect(LuskoWriterProfileResolution.resolve(forApp: "com.a", in: dir)?.builtIn == "professional",
                     "profiles: a bound app uses its profile")
        suite.expect(LuskoWriterProfileResolution.resolve(forApp: "com.b", in: dir)?.builtIn == "improve",
                     "profiles: an unbound app still uses the default")
        _ = LuskoWriterProfileResolution.setBinding(nil, forApp: "com.a", in: dir)
        suite.expect(LuskoWriterProfileResolution.resolve(forApp: "com.a", in: dir)?.builtIn == "improve",
                     "profiles: removing a binding returns the app to the default")
    }

    private static func autoApply(_ suite: TestSuite) {
        let professional = LuskoWriterProfile.builtInProfiles(now: Date(timeIntervalSince1970: 0)).first { $0.builtIn == "professional" }!
        suite.expect(!LuskoWriterStrikeSentence.autoApplies(improve, setting: nil), "auto-apply: Improve is off by default too (decision 9)")
        suite.expect(!LuskoWriterStrikeSentence.autoApplies(professional, setting: nil), "auto-apply: Professional is off by default")
        suite.expect(LuskoWriterStrikeSentence.autoApplies(professional, setting: true), "auto-apply: the person can switch Professional on")
        suite.expect(LuskoWriterStrikeSentence.autoApplies(improve, setting: true) && !LuskoWriterStrikeSentence.autoApplies(improve, setting: false), "auto-apply: the person can switch Improve on or off")
    }

    private static func chunks(_ suite: TestSuite) {
        let text = "One. Two! Three? Four. Five.\nSix here."
        let chunks = LuskoWriterManualRewrite.chunks(text)
        suite.expect(chunks.joined() == text, "chunks: joined chunks give the text back exactly (lossless)")
        suite.expect(chunks == ["One. Two! Three? ", "Four. Five.", "\n", "Six here."],
                     "chunks: at most three sentences per chunk, a line break ends a chunk (got \(chunks))")
        suite.expect(LuskoWriterManualRewrite.chunks("no end mark").joined() == "no end mark", "chunks: text with no end mark is one chunk")
    }

    private static func split(_ suite: TestSuite) {
        let parts = LuskoWriterManualRewrite.split("  hi there. \n")
        suite.expect(parts.0 == "  " && parts.1 == "hi there." && parts.2 == " \n", "split: leading and trailing whitespace are kept apart from the sentence")
    }

    private static func manualRewrite(_ suite: TestSuite) {
        let engine = FakeEngine(reply: "The plan works out.")
        let text = "the the plan works out.\nThe plan is fine."
        let result = LuskoWriterManualRewrite.rewrite(text, profile: improve, engine: engine, dictionaryWords: [])
        suite.expect(result.text == "The plan works out.\nThe plan is fine.", "manual rewrite: only the changed sentence changes, the line break stays (got \(result.text))")
        suite.expect(result.edits == 1 && engine.calls == 1, "manual rewrite: one model call, one edit (calls \(engine.calls), edits \(result.edits))")
        suite.expect(!result.cancelled && !result.unsafe, "manual rewrite: not cancelled, not refused as unsafe")
        suite.expect(result.refusedSentences == 0 && result.modelReturnedSame == 0 && result.lines > result.rulesOnlyLines,
                     "manual rewrite: a working rewrite refuses nothing and counts the model as used")
        // No model to ask: the sentence is kept, but it is reported as refused (engine-failed), never as "nothing to change".
        let offline = LuskoWriterManualRewrite.rewrite("the the plan works out.", profile: improve, engine: nil, dictionaryWords: [])
        suite.expect(offline.text == "the the plan works out." && offline.refusedSentences == 1 && offline.refusalCodes == ["engine-failed"],
                     "manual rewrite: no engine is a refusal, not an unchanged pass (got \(offline.refusedSentences) \(offline.refusalCodes))")
        suite.expect(offline.lines == offline.rulesOnlyLines, "manual rewrite: no engine means the model was not used")
    }

    private static func manualCancelled(_ suite: TestSuite) {
        let engine = FakeEngine(reply: "The plan works out.")
        let text = "the the plan works out."
        let result = LuskoWriterManualRewrite.rewrite(text, profile: improve, engine: engine, dictionaryWords: [], isCancelled: { true })
        suite.expect(result.text == text && engine.calls == 0, "manual rewrite: a cancelled run keeps the text and calls no model")
    }
}
