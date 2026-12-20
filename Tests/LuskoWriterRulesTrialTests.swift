// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Prompt and Rules page's workbench (solar.io, 2026-10-27: tweak the prompt and rules live): which check took out which change of the
// model's answer, the page's one-line summary, and "Try a sentence" on a scripted engine. A switched check must change the trial's result
// at once from the answer already in hand; a prompt edit must reach the next request and mark the old answer stale. Expected values are
// HARDCODED. Run with `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run).
//
// What this cannot show: a real model's answers, or the page drawing them (the VM walkthrough does).

import Foundation

enum LuskoWriterRulesTrialTests {
    static let caseNames = ["testDroppedChangesNameTheirCheck", "testSummaryLine", "testTrialOnAScriptedEngine", "testTrialFailures"]
    static let expectedCases = 4

    /// Answers every request with `reply` inside the frame, and keeps the system prompt it was sent.
    private final class ScriptedEngine: LuskoWriterCompleting {
        var reply: String?
        var raw: String?
        var prompts = [String]()
        init(reply: String? = nil, raw: String? = nil) { self.reply = reply; self.raw = raw }
        func complete(_ request: LuskoWriterCompletionRequest, timeout: TimeInterval) -> LuskoWriterCompletionResult {
            prompts.append(request.system)
            if let raw { return .text(raw) }
            guard let reply else { return .failed(.timeout) }
            return .text("<text>" + reply + "</text>")
        }
    }

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterRulesTrialTests"
        let domain = "vorss.tests.lusko-writer.trial.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        let saved = LuskoWriterRules.store
        LuskoWriterRules.store = defaults
        defer { LuskoWriterRules.store = saved; defaults.removePersistentDomain(forName: domain) }
        defaults.removePersistentDomain(forName: domain)
        suite.run("\(t).testDroppedChangesNameTheirCheck") { dropped(suite) }
        suite.run("\(t).testSummaryLine") { summary(suite) }
        suite.run("\(t).testTrialOnAScriptedEngine") { trial(suite) }
        suite.run("\(t).testTrialFailures") { failures(suite) }
        LuskoWriterRules.resetAll()
        return caseNames.count
    }

    private static func dropped(_ suite: TestSuite) {
        let name = "LuskoWriterRulesTrialTests.testDroppedChangesNameTheirCheck"
        LuskoWriterRules.resetAll()
        let digits = LuskoWriterL2.reviewLoose(body: "It takes 3 weeks and teh review", candidate: "It takes 2 weeks and the review", precedingText: "")
        suite.expect(digits.text == "It takes 3 weeks and the review" && digits.dropped.map(\.rule) == [.digitRuns]
                     && digits.dropped.map(\.edit.old) == ["3"] && digits.dropped.map(\.edit.new) == ["2"],
                     "\(name): the changed number is taken out by Numbers, the spelling fix is kept (\(digits.dropped))")
        let comma = LuskoWriterL2.reviewLoose(body: "Ask Tomas, he knows the answer", candidate: "Ask Tomas; he knows the answer", precedingText: "")
        suite.expect(comma.text == "Ask Tomas, he knows the answer" && comma.dropped.map(\.rule) == [.punctuationOnly],
                     "\(name): a comma turned into a semicolon is taken out by Commas and apostrophes, and the answer is unchanged")
        let deletion = LuskoWriterL2.reviewLoose(body: "Your welcome to join us", candidate: "Welcome to join us", precedingText: "")
        suite.expect(deletion.dropped.map(\.rule) == [.unsafeDeletion], "\(name): a deleted word names Deleted words")
        let url = LuskoWriterL2.reviewLoose(body: "See https://example.com/a for teh docs", candidate: "See https://example.com/b for the docs", precedingText: "")
        suite.expect(url.dropped.map(\.rule) == [.protectedSpans] && url.text == "See https://example.com/a for the docs",
                     "\(name): a changed link names Links, code and quotes")
        let clean = LuskoWriterL2.reviewLoose(body: "He dont know", candidate: "He doesn't know", precedingText: "")
        suite.expect(clean.dropped.isEmpty && clean.text == "He doesn't know", "\(name): a plain fix is dropped by nothing")
        LuskoWriterRules.setOn(.digitRuns, false)
        let off = LuskoWriterL2.reviewLoose(body: "It takes 3 weeks and teh review", candidate: "It takes 2 weeks and the review", precedingText: "")
        suite.expect(off.dropped.isEmpty && off.text == "It takes 2 weeks and the review", "\(name): with Numbers off nothing is taken out and the number lands")
        LuskoWriterRules.resetAll()
        suite.expect(LuskoWriterRules.Rule.allCases.map(\.title) == ["Commas and apostrophes", "Deleted words", "Added words", "Links, code and quotes",
                                                                       "Numbers", "Rewritten sentences"], "\(name): the six checks' names, in the page's order")
        suite.expect(LuskoWriterRulesTrial.Note(rule: .digitRuns, old: "3", new: "2").change == "\u{201C}3\u{201D} \u{2192} \u{201C}2\u{201D}"
                     && LuskoWriterRulesTrial.Note(rule: .unsafeInsertion, old: "", new: " code").change == "adds \u{201C}code\u{201D}"
                     && LuskoWriterRulesTrial.Note(rule: .unsafeDeletion, old: "Your ", new: "").change == "deletes \u{201C}Your\u{201D}",
                     "\(name): how a taken-out change reads")
    }

    private static func summary(_ suite: TestSuite) {
        let name = "LuskoWriterRulesTrialTests.testSummaryLine"
        LuskoWriterRules.resetAll()
        suite.expect(LuskoWriterRules.summary == "Strike is using the shipped prompt and all 6 checks.", "\(name): defaults (\(LuskoWriterRules.summary))")
        LuskoWriterRules.setOn(.digitRuns, false)
        LuskoWriterRules.setPromptOverride("Fix typos only.")
        suite.expect(LuskoWriterRules.summary == "Strike is using your own prompt and 5 of 6 checks.", "\(name): one check off and a prompt (\(LuskoWriterRules.summary))")
        for rule in LuskoWriterRules.Rule.allCases { LuskoWriterRules.setOn(rule, false) }
        LuskoWriterRules.setAutoSharePercent(40)
        suite.expect(LuskoWriterRules.summary == "Strike is using your own prompt and no checks. Fixes up to 40 % of a sentence apply by themselves.",
                     "\(name): every check off and a new limit (\(LuskoWriterRules.summary))")
        LuskoWriterRules.resetAll()
        suite.expect(LuskoWriterRules.summary == "Strike is using the shipped prompt and all 6 checks.", "\(name): Reset all reads as the defaults again")
    }

    private static func trial(_ suite: TestSuite) {
        let name = "LuskoWriterRulesTrialTests.testTrialOnAScriptedEngine"
        LuskoWriterRules.resetAll()
        let engine = ScriptedEngine(reply: "It takes 2 weeks and the review")
        guard case .success(let answer) = LuskoWriterRulesTrial.ask("It takes 3 weeks and teh review.", engine: engine, timeout: 1) else {
            suite.expect(false, "\(name): the scripted engine's answer was not read"); return
        }
        suite.expect(answer.body == "It takes 3 weeks and teh review" && answer.offset == 0 && answer.reply == "It takes 2 weeks and the review"
                     && answer.prompt == LuskoWriterL2.systemGuidance && engine.prompts == [LuskoWriterL2.systemGuidance],
                     "\(name): the model sees the sentence without its final mark, with the shipped prompt")
        var outcome = LuskoWriterRulesTrial.outcome(answer)
        suite.expect(outcome.model == "It takes 2 weeks and the review." && outcome.strike == "It takes 3 weeks and the review."
                     && outcome.verdict == .applies && outcome.dropped == [LuskoWriterRulesTrial.Note(rule: .digitRuns, old: "3", new: "2")],
                     "\(name): with every check on, Numbers takes the 2 out and the spelling fix applies (\(outcome))")
        // A switch is live on the answer already in hand: no second request.
        LuskoWriterRules.setOn(.digitRuns, false)
        outcome = LuskoWriterRulesTrial.outcome(answer)
        suite.expect(outcome.strike == "It takes 2 weeks and the review." && outcome.dropped.isEmpty && engine.prompts.count == 1,
                     "\(name): with Numbers off the same answer lands whole, without asking the model again (\(outcome.strike))")
        LuskoWriterRules.setOn(.digitRuns, true)
        suite.expect(LuskoWriterRulesTrial.outcome(answer).strike == "It takes 3 weeks and the review.", "\(name): back on, the number is taken out again")
        // The limit: the same answer moves from applied to offered.
        let many = ScriptedEngine(reply: "the dog and the cat saw the bird near the tree")
        guard case .success(let four) = LuskoWriterRulesTrial.ask("teh dog and teh cat saw teh bird near teh tree", engine: many, timeout: 1) else {
            suite.expect(false, "\(name): the second answer was not read"); return
        }
        suite.expect(LuskoWriterRulesTrial.outcome(four).verdict == .offered, "\(name): four changed words of nine is offered at 25 %")
        LuskoWriterRules.setAutoSharePercent(50)
        suite.expect(LuskoWriterRulesTrial.outcome(four).verdict == .applies, "\(name): and applies at 50 %, from the same answer")
        // A refused answer names its check and keeps the sentence as typed.
        let long = ScriptedEngine(reply: "we saw the dog in the park today and then we all went home to eat dinner")
        guard case .success(let runaway) = LuskoWriterRulesTrial.ask("we saw teh dog in the park today", engine: long, timeout: 1) else {
            suite.expect(false, "\(name): the long answer was not read"); return
        }
        let refused = LuskoWriterRulesTrial.outcome(runaway)
        suite.expect(refused.verdict == .ignored && refused.ignoredBy == .lengthAndOverlap && refused.strike == "we saw teh dog in the park today"
                     && refused.ignoredReason == "The answer was far longer or shorter than the sentence, or kept too few of its words.",
                     "\(name): a runaway answer is ignored by Rewritten sentences (\(refused))")
        LuskoWriterRules.setOn(.lengthAndOverlap, false)
        suite.expect(LuskoWriterRulesTrial.outcome(runaway).verdict != .ignored, "\(name): with that check off the same answer is no longer ignored")
        // The prompt: the next request carries the edit, and the old answer is stale until then.
        LuskoWriterRules.resetAll()
        suite.expect(!LuskoWriterRulesTrial.isStale(answer), "\(name): the answer is current while the prompt is unchanged")
        LuskoWriterRules.setPromptOverride("Fix spelling only.")
        suite.expect(LuskoWriterRulesTrial.isStale(answer), "\(name): an edited prompt marks the answer stale")
        guard case .success(let again) = LuskoWriterRulesTrial.ask("It takes 3 weeks and teh review.", engine: engine, timeout: 1) else {
            suite.expect(false, "\(name): the second ask was not read"); return
        }
        suite.expect(engine.prompts.last == "Fix spelling only.\n" + LuskoWriterRules.framingSentence && !LuskoWriterRulesTrial.isStale(again),
                     "\(name): the next Try sends the edited prompt with the framing sentence, and is current")
        LuskoWriterRules.resetPrompt()
        suite.expect(LuskoWriterRulesTrial.isStale(again) && !LuskoWriterRulesTrial.isStale(answer), "\(name): Reset to default makes the first answer current again")
        let unchanged = ScriptedEngine(reply: "He knows the answer")
        if case .success(let same) = LuskoWriterRulesTrial.ask("He knows the answer?", engine: unchanged, timeout: 1) {
            let o = LuskoWriterRulesTrial.outcome(same)
            suite.expect(o.verdict == .unchanged && o.strike == "He knows the answer?", "\(name): an unchanged answer is No change, mark kept")
        } else {
            suite.expect(false, "\(name): the unchanged answer was not read")
        }
        LuskoWriterRules.resetAll()
    }

    private static func failures(_ suite: TestSuite) {
        let name = "LuskoWriterRulesTrialTests.testTrialFailures"
        suite.expect(LuskoWriterRulesTrial.ask("1234 ...", engine: ScriptedEngine(reply: "x"), timeout: 1) == .failure(.nothingToTry),
                     "\(name): no letters, nothing is sent")
        let silent = ScriptedEngine()
        suite.expect(LuskoWriterRulesTrial.ask("He dont know", engine: silent, timeout: 1) == .failure(.noAnswer) && silent.prompts.count == 1,
                     "\(name): no answer from the engine")
        suite.expect(LuskoWriterRulesTrial.ask("He dont know", engine: ScriptedEngine(raw: "Sure! He doesn't know."), timeout: 1) == .failure(.unreadable),
                     "\(name): an answer outside the frame is unreadable")
    }
}
