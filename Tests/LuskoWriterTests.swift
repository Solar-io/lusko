// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-1: Writer's pure core (docs/lusko/WPW-WRITER.md §6, §10). Run with
// `./build.sh --test-suite=lusko-writer`. Expected values are HARDCODED, never derived from
// the constants under test. Tests/LuskoWriterMutations.sh breaks each rule and names the test
// that must fail.
//
// The synthetic corpus (Tests/Fixtures/writer-corpus.jsonl) is committed. A person's own sent
// messages are LOCAL-ONLY: when LUSKO_WRITER_LOCAL_CORPUS names a readable file the suite
// scores them too and prints COUNTS under their own heading. They are never written to the repo.

import Foundation

enum LuskoWriterTests {
    static let caseNames = [
        "testSentenceSegmentation", "testWords", "testProtectedSpanKinds", "testProtectedSpanNegatives",
        "testSentenceEndRules", "testSentenceEndKeepsUserMarks", "testEndingProposal",
        "testSpellingFiltersBeforeGuesses", "testSpellingActions", "testSystemSpellChecker",
        "testDictionary", "testAlignmentKinds",
        "testG1AllowedKinds", "testG2EditBudget", "testG3LengthRatio", "testG4Case", "testG5ProtectedSpans",
        "testG6Characters", "testG7Leakage", "testG8EndMark", "testG9Reverted", "testG10Dialect",
        "testReviewPipeline", "testReturnPolicy", "testCorpusShape", "testSyntheticCorpus", "testLocalSet",
    ]
    static let expectedCases = 27 + LuskoWriterEngineTests.expectedCases + LuskoWriterAppTests.expectedCases + LuskoWriterInputTests.expectedCases + LuskoWriterFlowTests.expectedCases + LuskoWriterManualTests.expectedCases + LuskoWriterAutoTests.expectedCases + LuskoWriterPanelTests.expectedCases + LuskoWriterDeltaTests.expectedCases + LuskoWriterRewriteTests.expectedCases + LuskoWriterRW3Tests.expectedCases + LuskoWriterRewriteJobTests.expectedCases + LuskoWriterRW3ControlTests.expectedCases + LuskoWriterOfferTests.expectedCases + LuskoWriterShadowSyncTests.expectedCases + LuskoWriterCoreTests.expectedCases + LuskoWriterHostSimTests.expectedCases + LuskoWriterTransactionTests.expectedCases + LuskoWriterSentenceReviewTests.expectedCases + LuskoWriterEngineHealthTests.expectedCases + LuskoWriterEventLogTests.expectedCases + LuskoWriterLogExportTests.expectedCases + LuskoWriterMentionTests.expectedCases + LuskoWriterChatSyntaxTests.expectedCases

    static func run(_ suite: TestSuite) {
        let t = "LuskoWriterTests"
        StrikeModelRefreshTests.run(suite)
        suite.run("\(t).testSentenceSegmentation") { sentenceSegmentation(suite) }
        suite.run("\(t).testWords") { words(suite) }
        suite.run("\(t).testProtectedSpanKinds") { protectedSpanKinds(suite) }
        suite.run("\(t).testProtectedSpanNegatives") { protectedSpanNegatives(suite) }
        suite.run("\(t).testSentenceEndRules") { sentenceEndRules(suite) }
        suite.run("\(t).testSentenceEndKeepsUserMarks") { sentenceEndKeepsUserMarks(suite) }
        suite.run("\(t).testEndingProposal") { endingProposal(suite) }
        suite.run("\(t).testSpellingFiltersBeforeGuesses") { spellingFiltersBeforeGuesses(suite) }
        suite.run("\(t).testSpellingActions") { spellingActions(suite) }
        suite.run("\(t).testSystemSpellChecker") { systemSpellChecker(suite) }
        suite.run("\(t).testDictionary") { dictionary(suite) }
        suite.run("\(t).testAlignmentKinds") { alignmentKinds(suite) }
        suite.run("\(t).testG1AllowedKinds") { g1(suite) }
        suite.run("\(t).testG2EditBudget") { g2(suite) }
        suite.run("\(t).testG3LengthRatio") { g3(suite) }
        suite.run("\(t).testG4Case") { g4(suite) }
        suite.run("\(t).testG5ProtectedSpans") { g5(suite) }
        suite.run("\(t).testG6Characters") { g6(suite) }
        suite.run("\(t).testG7Leakage") { g7(suite) }
        suite.run("\(t).testG8EndMark") { g8(suite) }
        suite.run("\(t).testG9Reverted") { g9(suite) }
        suite.run("\(t).testG10Dialect") { g10(suite) }
        suite.run("\(t).testReviewPipeline") { reviewPipeline(suite) }
        suite.run("\(t).testReturnPolicy") { returnPolicy(suite) }
        suite.run("\(t).testCorpusShape") { corpusShape(suite) }
        suite.run("\(t).testSyntheticCorpus") { syntheticCorpus(suite) }
        suite.run("\(t).testLocalSet") { localSet(suite) }
        // WPW-2: the engine layer lives in its own file and is run from here, so no further upstream line is needed
        let engineCases = LuskoWriterEngineTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfEngineCasesRan") {
            suite.expect(engineCases == LuskoWriterEngineTests.expectedCases && engineCases == 19, "\(t): the engine layer ran \(engineCases) named cases, expected 19")
        }
        // WPW-3: the feature shell, app rules and settings model, run from here for the same reason
        let appCases = LuskoWriterAppTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfAppCasesRan") {
            suite.expect(appCases == LuskoWriterAppTests.expectedCases && appCases == 12, "\(t): the app layer ran \(appCases) named cases, expected 12")
        }
        // WPW-4: the input layer (shadow buffer, key plans, Accessibility policy, capability learner)
        let inputCases = LuskoWriterInputTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfInputCasesRan") {
            suite.expect(inputCases == LuskoWriterInputTests.expectedCases && inputCases == 17, "\(t): the input layer ran \(inputCases) named cases, expected 17")
        }
        // WPW-5: Sentence-end mode (Return hold, planner, T2/T3, undo, pop-up signal, hold runner)
        let flowCases = LuskoWriterFlowTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfFlowCasesRan") {
            suite.expect(flowCases == LuskoWriterFlowTests.expectedCases && flowCases == 23, "\(t): the Sentence-end flow ran \(flowCases) named cases, expected 23")
        }
        // WPW-6: Manual mode (gate, scope, fixer budget, controller over AX and the clipboard layer, pause, script replies)
        let manualCases = LuskoWriterManualTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfManualCasesRan") {
            suite.expect(manualCases == LuskoWriterManualTests.expectedCases && manualCases == 17, "\(t): Manual mode ran \(manualCases) named cases, expected 17")
        }
        // WPW-7: Automatic mode (word boundary, single guesses, the J1 pick, the 12-character window, AX range write, undo)
        let autoCases = LuskoWriterAutoTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfAutoCasesRan") {
            suite.expect(autoCases == LuskoWriterAutoTests.expectedCases && autoCases == 11, "\(t): Automatic mode ran \(autoCases) named cases, expected 11")
        }
        // WPW-8: the dictionary, built-in and forced corrections, the panel model, the Apps table badges, the undo additions
        let panelCases = LuskoWriterPanelTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfPanelCasesRan") {
            suite.expect(panelCases == LuskoWriterPanelTests.expectedCases && panelCases == 11, "\(t): the panel layer ran \(panelCases) named cases, expected 11")
        }
        // The Strike window: pages, deep links, the activation hold, the hotkey table, the Apps and Language Model pages' models
        let windowCases = LuskoWriterWindowTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfWindowCasesRan") {
            suite.expect(windowCases == LuskoWriterWindowTests.expectedCases && windowCases == 11, "\(t): the window layer ran \(windowCases) named cases, expected 11")
        }
        // The Strike window's Today record: the record, what it forgets, the proof line, the side panel's apps, the dev sample
        let todayCases = LuskoWriterTodayTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfTodayCasesRan") {
            suite.expect(todayCases == LuskoWriterTodayTests.expectedCases && todayCases == 5, "\(t): the Today record ran \(todayCases) named cases, expected 5")
        }
        // WPW-7 delta and the WPW-8 additions from the Charm spec: timing, skips, G11, model policy, typed-ahead, the red line, commas, models
        let deltaCases = LuskoWriterDeltaTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfDeltaCasesRan") {
            suite.expect(deltaCases == LuskoWriterDeltaTests.expectedCases && deltaCases == 21, "\(t): the delta layer ran \(deltaCases) named cases, expected 21")
        }
        // Strike RW1: the pure core of sentence rewrite and profiles lives in its own file
        let rewriteCases = LuskoWriterRewriteTests.run(suite)
        _ = LuskoWriterRW3Tests.run(suite)
        _ = LuskoWriterRewriteJobTests.run(suite)
        _ = LuskoWriterRW3ControlTests.run(suite)
        _ = LuskoWriterOfferTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfRewriteCasesRan") {
            suite.expect(rewriteCases == LuskoWriterRewriteTests.expectedCases && rewriteCases == 26, "\(t): the rewrite layer ran \(rewriteCases) named cases, expected 26")
        }
        // Strike L2 (minor grammar, model path): the L2 kinds, whole-result checks, prompt framing, corpus shape and scorer
        let l2Cases = LuskoWriterL2Tests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfL2CasesRan") {
            suite.expect(l2Cases == LuskoWriterL2Tests.expectedCases && l2Cases == 14, "\(t): the L2 layer ran \(l2Cases) named cases, expected 14")
        }
        // The Prompt and Rules page's workbench: which check took out which change, the summary line, Try a sentence
        let trialCases = LuskoWriterRulesTrialTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfRulesTrialCasesRan") {
            suite.expect(trialCases == LuskoWriterRulesTrialTests.expectedCases && trialCases == 4, "\(t): the rules trial ran \(trialCases) named cases, expected 4")
        }
        // Strike, 2026-10-26: a stale shadow buffer in a freshly opened document (focus reset, one re-sync, the capability book)
        let syncCases = LuskoWriterShadowSyncTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfShadowSyncCasesRan") {
            suite.expect(syncCases == LuskoWriterShadowSyncTests.expectedCases && syncCases == 8, "\(t): the shadow-sync layer ran \(syncCases) named cases, expected 8")
        }
        // Strike input-layer restructure: the checker is a hint source, the field (not the shadow) is the truth, one write transaction
        let coreCases = LuskoWriterCoreTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfCoreCasesRan") {
            suite.expect(coreCases == LuskoWriterCoreTests.expectedCases, "\(t): the input-layer core ran \(coreCases) named cases, expected \(LuskoWriterCoreTests.expectedCases)")
        }
        let transactionCases = LuskoWriterTransactionTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfTransactionCasesRan") {
            suite.expect(transactionCases == LuskoWriterTransactionTests.expectedCases, "\(t): the write-transaction layer ran \(transactionCases) named cases, expected \(LuskoWriterTransactionTests.expectedCases)")
        }
        let healthCases = LuskoWriterEngineHealthTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfEngineHealthCasesRan") {
            suite.expect(healthCases == LuskoWriterEngineHealthTests.expectedCases, "\(t): the engine-health layer ran \(healthCases) named cases, expected \(LuskoWriterEngineHealthTests.expectedCases)")
        }
        let optInCases = LuskoWriterAXOptInTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfAXOptInCasesRan") {
            suite.expect(optInCases == LuskoWriterAXOptInTests.expectedCases, "\(t): the accessibility opt-in layer ran \(optInCases) named cases, expected \(LuskoWriterAXOptInTests.expectedCases)")
        }
        let reviewCases = LuskoWriterSentenceReviewTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfSentenceReviewCasesRan") {
            suite.expect(reviewCases == LuskoWriterSentenceReviewTests.expectedCases, "\(t): the sentence-review layer ran \(reviewCases) named cases, expected \(LuskoWriterSentenceReviewTests.expectedCases)")
        }
        let eventLogCases = LuskoWriterEventLogTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfEventLogCasesRan") {
            suite.expect(eventLogCases == LuskoWriterEventLogTests.expectedCases, "\(t): the event-file layer ran \(eventLogCases) named cases, expected \(LuskoWriterEventLogTests.expectedCases)")
        }
        let logExportCases = LuskoWriterLogExportTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfLogExportCasesRan") {
            suite.expect(logExportCases == LuskoWriterLogExportTests.expectedCases && logExportCases == 7, "\(t): the log-export layer ran \(logExportCases) named cases, expected 7")
        }
        let mentionCases = LuskoWriterMentionTests.run(suite)
        let chatCases = LuskoWriterChatSyntaxTests.run(suite)
            suite.run("\(t).testTheExpectedNumberOfChatSyntaxCasesRan") {
            suite.expect(chatCases == LuskoWriterChatSyntaxTests.expectedCases && chatCases == 3, "\(t): the chat syntax layer ran \(chatCases) named cases, expected 3")
        }
        suite.run("\(t).testTheExpectedNumberOfMentionCasesRan") {
            suite.expect(mentionCases == LuskoWriterMentionTests.expectedCases && mentionCases == 5, "\(t): the mention layer ran \(mentionCases) named cases, expected 5")
        }
        let simCases = LuskoWriterHostSimTests.run(suite)
        suite.run("\(t).testTheExpectedNumberOfHostSimCasesRan") {
            suite.expect(simCases == LuskoWriterHostSimTests.expectedCases, "\(t): the simulated-host layer ran \(simCases) named cases, expected \(LuskoWriterHostSimTests.expectedCases)")
        }
    }

    // MARK: helpers

    private static func spans(_ text: String, dictionary: Set<String> = [], quotes: Bool = false) -> [String] {
        LuskoWriterText.protectedSpans(in: text, dictionaryWords: dictionary, protectQuotes: quotes)
            .map { LuskoWriterText.substring(text, $0.range) }
    }

    private static func ctx(_ guesses: [String: [String]] = [:], dialect: LuskoWriterDialect = .enUS,
                            dictionary: LuskoWriterDictionary = LuskoWriterDictionary(),
                            reverted: Set<String> = [],
                            correctIn: ((String, LuskoWriterDialect) -> Bool)? = nil) -> LuskoWriterGuardContext {
        var c = LuskoWriterGuardContext()
        c.dialect = dialect
        c.dictionary = dictionary
        c.revertedWords = reverted
        let table = Dictionary(uniqueKeysWithValues: guesses.map { (LuskoWriterDictionary.key($0.key), $0.value) })
        c.guesses = { table[LuskoWriterDictionary.key($0)] ?? [] }
        c.isCorrect = correctIn ?? { word, _ in table[LuskoWriterDictionary.key(word)] == nil }
        return c
    }

    private static func edit(_ old: String, _ new: String, _ kind: LuskoWriterEdit.Kind, at lower: Int = 0) -> LuskoWriterEdit {
        LuskoWriterEdit(range: lower..<(lower + old.utf16.count), old: old, new: new, kind: kind)
    }

    private static func verdict(_ text: String) -> String {
        let v = LuskoWriterSentenceEnd.classify(text)
        return "\(v.kind.rawValue)/\(v.confidence.rawValue)"
    }

    // MARK: text

    private static func sentenceSegmentation(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSentenceSegmentation"
        let a = LuskoWriterText.sentences(in: "Hello there. How are you? Fine!")
        suite.expect(a.map { $0.text } == ["Hello there.", "How are you?", "Fine!"], "\(name): splits at . ? !")
        suite.expect(a.map { $0.range } == [0..<12, 13..<25, 26..<31], "\(name): ranges are UTF-16 offsets into the input")
        suite.expect(LuskoWriterText.sentences(in: "see e.g. this works. Next").map { $0.text } == ["see e.g. this works.", "Next"],
                     "\(name): an abbreviation before a lower-case word does not end a sentence")
        suite.expect(LuskoWriterText.sentences(in: "3.3 TB left on port-registry.json now").count == 1,
                     "\(name): dots inside tokens never split")
        suite.expect(LuskoWriterText.sentences(in: "line one\nline two").map { $0.text } == ["line one", "line two"],
                     "\(name): a newline ends a sentence")
        suite.expect(LuskoWriterText.sentences(in: "run `a. b` now").count == 1, "\(name): a dot inside code does not split")
        suite.expect(LuskoWriterText.sentences(in: "Wait... what").map { $0.text } == ["Wait...", "what"],
                     "\(name): an ellipsis followed by a space ends one")
        suite.expect(LuskoWriterText.finalSentence(of: "Hello.\n\n")?.text == "Hello.", "\(name): trailing blank lines are ignored")
        suite.expect(LuskoWriterText.finalSentence(of: "...") == nil, "\(name): a sentence needs a letter")
        suite.expect(LuskoWriterText.trailingMark(of: "ok?!  ").mark == "?!", "\(name): trailing mark run after trimming")
        suite.expect(LuskoWriterText.contentEnd(of: "ok  \n") == 2, "\(name): content end skips trailing whitespace")
    }

    private static func words(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testWords"
        let w = LuskoWriterText.words(in: "don't stop 3.3x")
        suite.expect(w.map { $0.text } == ["don't", "stop", "3", "3x"], "\(name): apostrophes join letters, dots split")
        let e = LuskoWriterText.words(in: "caf\u{E9} \u{1F600} ok")
        suite.expect(e.map { $0.range } == [0..<4, 8..<10], "\(name): an emoji counts as two UTF-16 units")
        suite.expect(LuskoWriterText.words(in: "'quoted'").map { $0.text } == ["quoted"], "\(name): edge apostrophes are not part of a word")
        suite.expect(LuskoWriterText.substring("caf\u{E9} \u{1F600} ok", 8..<10) == "ok", "\(name): substring uses the same offsets")
    }

    private static func protectedSpanKinds(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testProtectedSpanKinds"
        suite.expect(spans("run `git status` now") == ["`git status`"], "\(name): backticks survive")
        suite.expect(spans("```\ncode here\n``` then text") == ["```\ncode here\n```"], "\(name): fenced block")
        suite.expect(spans("a `b` and ``c ` d`` end") == ["`b`", "``c ` d``"], "\(name): a run of N backticks closes at the next run of N")
        suite.expect(spans("an unclosed `code here") == ["`code here"], "\(name): unclosed inline code protects to end of line")
        suite.expect(spans("see https://example.com/a?b=1 for details") == ["https://example.com/a?b=1"], "\(name): URL")
        suite.expect(spans("see www.example.com now") == ["www.example.com"], "\(name): www URL")
        suite.expect(spans("email max@example.com today") == ["max@example.com"], "\(name): email")
        suite.expect(spans("open ~/Library/Logs and /etc/hosts") == ["~/Library/Logs", "/etc/hosts"], "\(name): file paths")
        suite.expect(spans("ping @sam about #953") == ["@sam", "#953"], "\(name): mention and tag")
        suite.expect(spans("that is :tada: great") == [":tada:"], "\(name): emoji shortcode")
        suite.expect(spans("the 3.3 TB disk") == ["3.3", "TB"], "\(name): digits and ALLCAPS")
        suite.expect(spans("edit port-registry.json please") == ["port-registry.json"], "\(name): dotted and hyphenated filename")
        suite.expect(spans("set claude/writer-plan as the branch") == ["claude/writer-plan"], "\(name): branch name")
        suite.expect(spans("use camelCase and PascalCase here") == ["camelCase", "PascalCase"], "\(name): camel and Pascal case")
        suite.expect(spans("the QA gate hit ENOENT") == ["QA", "ENOENT"], "\(name): ALLCAPS of 2+ letters")
        suite.expect(spans("he said \"quoted text\" ok", quotes: true) == ["\"quoted text\""], "\(name): quoted text when asked")
        suite.expect(spans("please Frobnicate it", dictionary: ["frobnicate"]) == ["Frobnicate"], "\(name): dictionary words, case-insensitively")
        suite.expect(spans("see src/app/main.swift.") == ["src/app/main.swift"], "\(name): a trailing full stop is not part of the span")
        suite.expect(spans("(see `foo.bar`).") == ["`foo.bar`"], "\(name): punctuation around code")
        let kinds = Set(LuskoWriterSpan.Kind.allCases)
        let seen = Set(["`a`", "```\nb\n```", "https://x.com", "a@b.co", "~/x", "@a", "#1a", ":tada:", "v2.1", "camelCase", "QA", "\"q\"", "word"]
            .flatMap { sample in LuskoWriterText.protectedSpans(in: sample, dictionaryWords: ["word"], protectQuotes: true).map { $0.kind } })
        suite.expect(seen == kinds, "\(name): every span kind is produced by some fixture (missing: \(kinds.subtracting(seen)))")
    }

    private static func protectedSpanNegatives(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testProtectedSpanNegatives"
        suite.expect(spans("plain words only here").isEmpty, "\(name): ordinary words are free to edit")
        suite.expect(spans("I'm sure it's fine, don't worry").isEmpty, "\(name): apostrophes do not protect")
        suite.expect(spans("Dr. Smith and Mr. Jones").isEmpty, "\(name): a title is not a token")
        suite.expect(spans("he said \"quoted text\" ok").isEmpty, "\(name): quotes are free unless asked")
        suite.expect(LuskoWriterText.overlaps(3..<5, LuskoWriterText.protectedSpans(in: "ab `cd` ef")), "\(name): overlap detects a range inside code")
        suite.expect(!LuskoWriterText.overlaps(0..<2, LuskoWriterText.protectedSpans(in: "ab `cd` ef")), "\(name): and not a range next to it")
        suite.expect(!LuskoWriterText.overlaps(3..<3, LuskoWriterText.protectedSpans(in: "ab `cd` ef")), "\(name): an insertion at the edge of a span is allowed")
        suite.expect(LuskoWriterText.overlaps(5..<5, LuskoWriterText.protectedSpans(in: "ab `cd` ef")), "\(name): an insertion inside a span is not")
    }

    // MARK: sentence end

    private static func sentenceEndRules(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSentenceEndRules"
        let table: [(String, String)] = [
            ("can you check whether the deploy finished", "question/sure"),
            ("what does this function return.", "question/sure"),
            ("ok so the coder finished, did the tester run", "question/sure"),
            ("it's merged, right", "question/sure"),
            ("any idea why launchd keeps restarting it", "question/sure"),
            ("who owns the lease right now", "question/sure"),
            ("what's the status of the release", "question/sure"),
            ("how long will the migration take", "question/sure"),
            ("should I wait for the tester.", "question/sure"),
            ("where you put the config, is that the default", "question/sure"),
            ("thanks, can you also check the docs", "question/sure"),
            ("did that fix it or not", "question/sure"),
            ("please run the tests again", "statement/sure"),
            ("Do it", "statement/sure"),
            ("have a look at the diff", "statement/sure"),
            ("would be nice to have a dry run.", "statement/sure"),
            ("I wonder if this is right", "statement/sure"),
            ("let me know when it's done.", "statement/sure"),
            ("tell me why it failed", "statement/sure"),
            ("the question is whether we need the helper", "statement/sure"),
            ("if it fails, rebase onto main.", "statement/sure"),
            ("run `git status` and tell me what you see", "statement/sure"),
            ("which means we need a new vendor pin", "statement/sure"),
            ("what you need is a fresh worktree", "statement/unsure"),
            ("When you get a chance, rebase onto main", "statement/unsure"),
            ("is Claude done", "question/unsure"),
            ("how to restart launchd", "question/unsure"),
        ]
        var wrong = [String]()
        for (text, want) in table where verdict(text) != want { wrong.append("\(text) -> \(verdict(text)) (want \(want))") }
        suite.expect(wrong.isEmpty, "\(name): \(wrong.joined(separator: "; "))")
        suite.expect(table.count == 27, "\(name): the table has 27 rows")
    }

    private static func sentenceEndKeepsUserMarks(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSentenceEndKeepsUserMarks"
        for text in ["is it done?", "ship it!", "wait...", "really?!", "run this:", "123", "the build passed?"] {
            suite.expect(verdict(text) == "keep/sure", "\(name): \(text) is kept")
        }
        // G8: a `?` the user typed is never turned into a period, even when it reads like a statement
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "you merged it already?") == nil, "\(name): no proposal on a user `?`")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "ship it!") == nil, "\(name): no proposal on a user `!`")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "wait...") == nil, "\(name): no proposal on an ellipsis")
    }

    private static func endingProposal(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testEndingProposal"
        let p = LuskoWriterSentenceEnd.proposal(for: "what does this do.")
        suite.expect(p?.edit == LuskoWriterEdit(range: 17..<18, old: ".", new: "?", kind: .endMark), "\(name): `.` becomes `?` at the right offset")
        let missing = LuskoWriterSentenceEnd.proposal(for: "can you check")
        suite.expect(missing?.edit == LuskoWriterEdit(range: 13..<13, old: "", new: "?", kind: .endMark), "\(name): a missing mark is added to a question")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "run the tests.") == nil, "\(name): a correct statement is left alone")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "run the tests") == nil, "\(name): a bare statement is not punctuated by default")
        let always = LuskoWriterSentenceEnd.proposal(for: "run the tests", addMissing: .always)
        suite.expect(always?.edit.new == "." && always?.edit.range == 13..<13, "\(name): .always adds a period")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "can you check", addMissing: .never) == nil, "\(name): .never adds nothing")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "how to restart launchd.") == nil, "\(name): an unsure verdict is not applied in rules-only mode")
        let unsure = LuskoWriterSentenceEnd.proposal(for: "how to restart launchd.", applyUnsure: true)
        suite.expect(unsure?.edit.new == "?" && unsure?.verdict.confidence == .unsure, "\(name): it is applied when the caller accepts unsure")
        let multi = LuskoWriterSentenceEnd.proposal(for: "Thanks. can you check the deploy.")
        suite.expect(multi?.edit.range == 32..<33, "\(name): only the final sentence is considered")
        let newline = LuskoWriterSentenceEnd.proposal(for: "can you check it.\n")
        suite.expect(newline?.edit.range == 16..<17, "\(name): a trailing newline does not move the edit")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "he asked \"what time is it.\"") == nil, "\(name): a closing quote is not punctuated around")
        suite.expect(LuskoWriterSentenceEnd.proposal(for: "") == nil, "\(name): empty text")
        let predicted = LuskoWriterSentenceEnd.predictedMark(for: "what does this do.")
        suite.expect(predicted?.mark == "?", "\(name): predictedMark reports the mark Writer would end with")
    }

    // MARK: spelling

    private final class FakeSpell: LuskoWriterSpellChecking {
        var flagged: Set<String>
        var table: [String: [String]]
        var guessCalls = [String]()
        init(flagged: Set<String>, table: [String: [String]] = [:]) { self.flagged = flagged; self.table = table }
        func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
            LuskoWriterText.words(in: text).filter { flagged.contains($0.text.lowercased()) }.map { $0.range }
        }
        func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
            let word = LuskoWriterText.substring(text, range)
            guessCalls.append(word.lowercased())
            return table[word.lowercased()] ?? []
        }
        func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { !flagged.contains(word.lowercased()) }
    }

    private static func spellingFiltersBeforeGuesses(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSpellingFiltersBeforeGuesses"
        let fake = FakeSpell(flagged: ["webhook", "npm", "teh", "recieve", "ghostword", "foo_bar"],
                             table: ["teh": ["the"], "recieve": ["receive"], "webhook": ["web hook"], "npm": ["nom"], "ghostword": ["ghost"]])
        var dict = LuskoWriterDictionary()
        dict.setBuiltInEnabled(false)   // WPW-8: `teh` and `recieve` are built-in forced corrections; this test is about the checker path
        dict.add("webhook")
        let text = "the webhook and `ghostword` run npm foo_bar teh build, recieve it"
        let found = LuskoWriterSpelling.candidates(in: text, checker: fake, dialect: .enUS, dictionary: dict)
        suite.expect(found.map { $0.word } == ["npm", "teh", "recieve"], "\(name): dictionary, code and token words are removed (got \(found.map { $0.word }))")
        suite.expect(!fake.guessCalls.contains("webhook"), "\(name): no guesses were asked for a dictionary word")
        suite.expect(!fake.guessCalls.contains("ghostword"), "\(name): no guesses were asked for a word inside code")
        suite.expect(!fake.guessCalls.contains("foo_bar"), "\(name): no guesses were asked for a protected token")
        suite.expect(fake.guessCalls.sorted() == ["npm", "recieve", "teh"], "\(name): exactly the three real candidates were looked up")
        // the checker's offsets are used as given
        suite.expect(found.last?.range == 55..<62, "\(name): ranges are the checker's UTF-16 ranges")
    }

    private static func spellingActions(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSpellingActions"
        let fake = FakeSpell(flagged: ["teh", "finishs", "xyzzy", "seperate"],
                             table: ["teh": ["the"], "finishs": ["finish", "finishes", "finish", "fin ish"], "seperate": ["separate"]])
        var plain = LuskoWriterDictionary()
        plain.setBuiltInEnabled(false)   // WPW-8: `teh` and `seperate` are built-in forced corrections; this test is about the checker path
        let c = LuskoWriterSpelling.candidates(in: "Teh job finishs, xyzzy and seperate", checker: fake, dialect: .enUS,
                                               dictionary: plain)
        suite.expect(c.map { $0.action } == [.single("The"), .choose(["finish", "finishes"]), .noGuess, .single("separate")],
                     "\(name): single guesses carry the word's case, several go to the model, none stays (got \(c.map { $0.action }))")
        var dict = LuskoWriterDictionary()
        dict.addForced(from: "gonna", to: "going")
        let f = LuskoWriterSpelling.candidates(in: "Gonna merge, gonna ship", checker: FakeSpell(flagged: []), dialect: .enUS, dictionary: dict)
        suite.expect(f.map { $0.action } == [.forced("Going"), .forced("going")], "\(name): forced corrections need no checker and keep case")
        suite.expect(LuskoWriterSpelling.usableGuesses(["a b", "ok", "OK", "it's", "x1", ""], for: "oh") == ["ok", "it's"],
                     "\(name): usable guesses are one word, letters only, de-duplicated")
        suite.expect(LuskoWriterSpelling.usableGuesses(["a", "b", "c", "d", "e", "f", "g"], for: "z").count == 5, "\(name): at most five guesses")
        suite.expect(LuskoWriterCase.transfer(from: "Teh", to: "the") == "The" && LuskoWriterCase.transfer(from: "TEH", to: "the") == "THE"
                        && LuskoWriterCase.transfer(from: "teh", to: "the") == "the", "\(name): case transfer")
    }

    private static func systemSpellChecker(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSystemSpellChecker"
        let real = LuskoWriterSystemSpellChecker()
        let text = "please recieve the file"
        let ranges = real.misspelledRanges(in: text, dialect: .enUS)
        suite.expect(ranges == [7..<14], "\(name): NSSpellChecker flags recieve with an explicit language (got \(ranges))")
        if let range = ranges.first {
            suite.expect(real.guesses(forRange: range, in: text, dialect: .enUS).contains("receive"), "\(name): its guesses include receive")
        } else {
            suite.expect(false, "\(name): no range to ask guesses for")
        }
        suite.expect(real.isCorrect("receive", dialect: .enUS) && !real.isCorrect("recieve", dialect: .enUS), "\(name): isCorrect")
        suite.expect(real.misspelledRanges(in: "this is fine", dialect: .enUS).isEmpty, "\(name): clean text has no ranges")
    }

    private static func dictionary(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testDictionary"
        var d = LuskoWriterDictionary()
        suite.expect(d.add("Frobnicate") && !d.add("frobnicate"), "\(name): words are unique ignoring case")
        suite.expect(d.contains("FROBNICATE") && d.contentSet == ["frobnicate"], "\(name): lookups ignore case")
        suite.expect(!d.add("") && !d.add("two words") && !d.add("12345") && !d.add(String(repeating: "a", count: 65)), "\(name): invalid words are refused")
        suite.expect(d.addForced(from: "teh", to: "the"), "\(name): a forced correction is accepted")
        suite.expect(d.forcedCorrection(for: "Teh") == "The" && d.forcedCorrection(for: "TEH") == "THE" && d.forcedCorrection(for: "teh") == "the",
                     "\(name): a forced correction keeps the word's case")
        suite.expect(!d.addForced(from: "the", to: "teh"), "\(name): a loop is refused")
        suite.expect(!d.addForced(from: "xyz", to: "teh"), "\(name): a chain (target is already a source) is refused")
        suite.expect(!d.addForced(from: "Teh", to: "TEH"), "\(name): from == to ignoring case is refused")
        suite.expect(!d.addForced(from: "x y", to: "z"), "\(name): invalid sides are refused")
        suite.expect(d.addForced(from: "frobnicate", to: "frob") && !d.contains("frobnicate"), "\(name): a forced correction removes the same dictionary word")
        suite.expect(d.add("frobnicate") && d.forcedCorrection(for: "frobnicate") == nil, "\(name): adding a word removes its forced correction")
        d.remove("FROBNICATE")
        suite.expect(!d.contains("frobnicate"), "\(name): remove ignores case")
        var full = LuskoWriterDictionary()
        var accepted = 0
        for i in 0..<(LuskoWriterDictionary.maxEntries + 5) {
            let word = [i % 26, (i / 26) % 26, (i / 676) % 26].map { String(UnicodeScalar(UInt8(97 + $0))) }.joined()
            if full.add(word) { accepted += 1 }
        }
        suite.expect(accepted == 5_000, "\(name): the dictionary stops at 5000 entries (took \(accepted))")
        var round = LuskoWriterDictionary()
        round.add("Frobnicate"); round.addForced(from: "teh", to: "the")
        let back = round.encoded().map(LuskoWriterDictionary.decode)
        suite.expect(back == round, "\(name): encode/decode round-trips")
        let hostile = Data("{\"words\":[\"ok\",\"bad word\",\"\"],\"forced\":{\"a\":\"b\",\"b\":\"a\",\"x y\":\"z\"}}".utf8)
        let loaded = LuskoWriterDictionary.decode(hostile)
        suite.expect(loaded.words == ["ok"] && loaded.forcedPairs.count == 1, "\(name): a hand-edited file goes through the validators (words \(loaded.words), forced \(loaded.forcedPairs.count))")
        suite.expect(LuskoWriterDictionary.decode(Data("not json".utf8)) == LuskoWriterDictionary(), "\(name): garbage decodes to empty")
    }

    // MARK: edits

    private static func alignmentKinds(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testAlignmentKinds"
        func kinds(_ a: String, _ b: String) -> [String] {
            (LuskoWriterAlignment.edits(from: a, to: b) ?? []).map { "\($0.old)>\($0.new):\($0.kind.rawValue)" }
        }
        suite.expect(kinds("same", "same") == [], "\(name): identical texts have no edits")
        suite.expect(kinds("its fine", "it's fine") == ["its>it's:confusable"], "\(name): its -> it's is a confusable")
        suite.expect(kinds("dont go", "don't go") == ["dont>don't:contraction"], "\(name): dont -> don't is a contraction")
        suite.expect(kinds("i agree", "I agree") == ["i>I:capital"], "\(name): i -> I is a capital")
        suite.expect(kinds("teh end", "the end") == ["teh>the:spelling"], "\(name): other word swaps are claimed as spelling")
        suite.expect(kinds("done.", "done?") == [".>?:endMark"], "\(name): a final mark swap is an endMark")
        suite.expect(kinds("done", "done?") == [">?:endMark"], "\(name): a final mark insertion is an endMark")
        suite.expect(kinds("the ports", "the Ports") == ["ports>Ports:capital"], "\(name): the shape alone says capital; G1 decides where it may happen")
        suite.expect(kinds("THE end", "The end") == ["THE>The:other"], "\(name): lowering letters is not a capital")
        suite.expect(kinds("a b", "a new b") == [">new :other"] || kinds("a b", "a new b") == ["new >:other"] || (LuskoWriterAlignment.edits(from: "a b", to: "a new b") ?? []).allSatisfy { $0.kind == .other },
                     "\(name): inserted words are other")
        suite.expect(kinds("keep it", "keep") .allSatisfy { $0.hasSuffix(":other") }, "\(name): deleted words are other")
        let two = LuskoWriterAlignment.edits(from: "its not wether", to: "it's not whether") ?? []
        suite.expect(two.count == 2 && two[0].range == 0..<3 && two[1].range == 8..<14, "\(name): separate hunks keep their own UTF-16 ranges")
        suite.expect(LuskoWriterAlignment.apply(two, to: "its not wether") == "it's not whether", "\(name): apply rebuilds the candidate")
        suite.expect(LuskoWriterAlignment.edits(from: String(repeating: "a ", count: 1_500), to: String(repeating: "b ", count: 1_500)) == nil,
                     "\(name): texts too different to align are refused")
    }

    // MARK: guards

    private static func g1(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG1AllowedKinds"
        let c = ctx(["teh": ["the", "tea"], "wether": ["whether", "weather"]])
        let g = { (e: LuskoWriterEdit, o: String) in LuskoWriterGuards.g1AllowedKind(e, original: o, context: c) }
        suite.expect(g(edit("teh", "the", .spelling), "teh end"), "\(name): accept a spelling edit that is one of the guesses")
        suite.expect(g(edit("wether", "weather", .spelling), "the wether"), "\(name): accept another guess")
        suite.expect(!g(edit("teh", "banana", .spelling), "teh end"), "\(name): reject a spelling edit that is not a guess")
        suite.expect(!g(edit("good", "great", .spelling), "good end"), "\(name): reject a rewrite of a correctly spelled word")
        // a correctly spelled word that the checker would still offer completions for
        let lenient = ctx(["good": ["great"]], correctIn: { _, _ in true })
        suite.expect(!LuskoWriterGuards.g1AllowedKind(edit("good", "great", .spelling), original: "good end", context: lenient),
                     "\(name): reject a spelling edit on a word the checker accepts, even if it lists guesses")
        suite.expect(g(edit("its", "it's", .confusable), "its fine"), "\(name): accept a confusable pair")
        suite.expect(!g(edit("its", "hers", .confusable), "its fine"), "\(name): reject a non-pair claimed as confusable")
        suite.expect(g(edit("dont", "don't", .contraction), "dont go"), "\(name): accept a table contraction")
        suite.expect(!g(edit("dont", "do not", .contraction), "dont go"), "\(name): reject a contraction not in the table")
        suite.expect(g(edit("ok", "Ok", .capital), "ok then"), "\(name): accept a capital at the start")
        suite.expect(g(edit("i", "I", .capital, at: 5), "then i go"), "\(name): accept the pronoun I anywhere")
        suite.expect(!g(edit("ports", "Ports", .capital, at: 4), "the ports"), "\(name): reject a capital in the middle of a sentence")
        suite.expect(g(edit("go", "Go", .capital, at: 6), "done. go on"), "\(name): accept a capital after a full stop")
        suite.expect(!g(edit("a", "b", .other), "a"), "\(name): reject kind other")
        suite.expect(!g(edit("good", "good boy", .spelling), "good"), "\(name): reject a multi-word spelling claim")
        var forced = LuskoWriterDictionary(); forced.addForced(from: "gonna", to: "going")
        let cf = ctx(dictionary: forced)
        suite.expect(LuskoWriterGuards.g1AllowedKind(edit("gonna", "going", .spelling), original: "gonna", context: cf), "\(name): accept a forced correction")
        suite.expect(!LuskoWriterGuards.g1AllowedKind(edit("gonna", "gone", .spelling), original: "gonna", context: cf), "\(name): reject anything but the forced target")
        // weekday capital: a day of the week is a proper noun, capitalised wherever it stands
        suite.expect(g(edit("friday", "Friday", .capital, at: 11), "send it by friday"), "\(name): accept a day of the week capitalised mid-sentence")
        suite.expect(!g(edit("ports", "Ports", .capital, at: 4), "the ports"), "\(name): a non-day noun is still refused mid-sentence")
        // spelling identity: a word that is a real word once capitalised is a name or a day, not a misspelling (friday -> Frida)
        let names = ctx(["friday": ["Frida"]], correctIn: { w, _ in w == "Friday" })
        suite.expect(!LuskoWriterGuards.g1AllowedKind(edit("friday", "Frida", .spelling), original: "by friday", context: names),
                     "\(name): reject a spelling fix that swaps a day or name for another word, even when it is a guess")
        // sane distance: an unrelated replacement is refused, an abbreviation fix is not
        let far = ctx(["zxq": ["university"]])
        suite.expect(!LuskoWriterGuards.g1AllowedKind(edit("zxq", "university", .spelling), original: "zxq end", context: far),
                     "\(name): reject a spelling fix far from the original word")
        // a contraction is the same word with its apostrophe, so the identity check does not refuse im -> I'm even when "Im" is a word
        let imCtx = ctx(["im": ["I'm"]], correctIn: { w, _ in w == "Im" })
        suite.expect(LuskoWriterGuards.g1AllowedKind(edit("im", "I'm", .spelling), original: "im going home", context: imCtx),
                     "\(name): accept im -> I'm from the rules path even when the capitalised form is a word")
        let plz = ctx(["plz": ["please"]])
        suite.expect(LuskoWriterGuards.g1AllowedKind(edit("plz", "please", .spelling), original: "plz review", context: plz),
                     "\(name): accept an abbreviation expanded to its guess")
    }

    private static func g2(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG2EditBudget"
        let w = { (n: Int) in (0..<n).map { _ in edit("a", "b", .spelling) } }
        suite.expect(LuskoWriterGuards.g2EditBudget(w(2), original: "one two three"), "\(name): accept two edits in a short sentence")
        suite.expect(!LuskoWriterGuards.g2EditBudget(w(3), original: "one two three four five six seven"), "\(name): reject three edits in seven words")
        let ten = (1...20).map { "w\($0)" }.joined(separator: " ")
        suite.expect(LuskoWriterGuards.g2EditBudget(w(4), original: ten), "\(name): accept ceil(20 * 0.2) = 4 edits in twenty words")
        suite.expect(!LuskoWriterGuards.g2EditBudget(w(5), original: ten), "\(name): reject five edits in twenty words")
        let free = [edit("i", "I", .capital), edit("", "?", .endMark)] + w(2)
        suite.expect(LuskoWriterGuards.g2EditBudget(free, original: "one two three"), "\(name): capitals and end marks are not counted")
    }

    private static func g3(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG3LengthRatio"
        let base = String(repeating: "a", count: 40)
        suite.expect(LuskoWriterGuards.g3LengthRatio(original: base, result: String(repeating: "a", count: 43)), "\(name): accept +7.5%")
        suite.expect(LuskoWriterGuards.g3LengthRatio(original: base, result: String(repeating: "a", count: 37)), "\(name): accept -7.5%")
        suite.expect(!LuskoWriterGuards.g3LengthRatio(original: base, result: String(repeating: "a", count: 45)), "\(name): reject +12.5%")
        suite.expect(!LuskoWriterGuards.g3LengthRatio(original: base, result: String(repeating: "a", count: 30)), "\(name): reject -25%")
        suite.expect(LuskoWriterGuards.g3LengthRatio(original: "short text", result: "short text, but longer"), "\(name): short texts are exempt")
    }

    private static func g4(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG4Case"
        let g = { (e: LuskoWriterEdit, o: String) in LuskoWriterGuards.g4Case(e, original: o) }
        suite.expect(g(edit("Teh", "The", .spelling), "Teh end"), "\(name): accept a spelling edit that keeps the case pattern")
        suite.expect(g(edit("TEH", "THE", .spelling), "TEH end"), "\(name): accept ALLCAPS kept")
        suite.expect(g(edit("im", "I'm", .contraction), "x im"), "\(name): accept im -> I'm (the pronoun)")
        suite.expect(g(edit("thats", "That's", .contraction), "thats it"), "\(name): accept a capitalised contraction at a sentence start")
        suite.expect(!g(edit("thats", "That's", .contraction, at: 4), "now thats it"), "\(name): reject it in the middle of a sentence")
        suite.expect(!g(edit("Port", "port", .spelling), "Port x"), "\(name): reject lowering a capital")
        suite.expect(!g(edit("THE", "The", .spelling), "THE x"), "\(name): reject changing ALLCAPS to Capitalised")
        suite.expect(!g(edit("teh", "THE", .spelling), "teh x"), "\(name): reject shouting")
        suite.expect(g(edit("a", "A", .capital), "a b"), "\(name): a capital edit may raise a lower-case letter")
        suite.expect(!g(edit("A", "a", .capital), "A b"), "\(name): and never lower one")
    }

    private static func g5(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG5ProtectedSpans"
        let original = "the `npm run build` fails with ENOENT on port-registry.json"
        let spans = LuskoWriterText.protectedSpans(in: original)
        suite.expect(!LuskoWriterGuards.g5Edit(edit("npm", "nom", .spelling, at: 5), spans: spans), "\(name): reject an edit inside backticks")
        suite.expect(!LuskoWriterGuards.g5Edit(edit("ENOENT", "ENOUGH", .spelling, at: 31), spans: spans), "\(name): reject an edit of an ALLCAPS token")
        suite.expect(LuskoWriterGuards.g5Edit(edit("fails", "failed", .spelling, at: 20), spans: spans), "\(name): accept an edit outside every span")
        suite.expect(LuskoWriterGuards.g5Edit(LuskoWriterEdit(range: 59..<59, old: "", new: ".", kind: .endMark), spans: spans), "\(name): accept a mark right after a span")
        let c = ctx()
        suite.expect(!LuskoWriterGuards.g5Result(original: "run `git status` now", result: "run 'git status' now", context: c), "\(name): backticks survive (rejected when dropped)")
        suite.expect(!LuskoWriterGuards.g5Result(original: "see port-registry.json now", result: "see Port Registry.json now", context: c), "\(name): a rewritten filename is caught")
        suite.expect(LuskoWriterGuards.g5Result(original: "run `git status` now", result: "Run `git status` now.", context: c), "\(name): accept when every span is byte-identical")
        suite.expect(!LuskoWriterGuards.g5Result(original: "a `x` b `y`", result: "a `y` b `x`", context: c), "\(name): reject spans in a different order")
    }

    private static func g6(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG6Characters"
        suite.expect(LuskoWriterGuards.g6Characters(edit("dont", "don't", .contraction)), "\(name): accept letters and an apostrophe")
        suite.expect(LuskoWriterGuards.g6Characters(LuskoWriterEdit(range: 0..<1, old: ".", new: "?", kind: .endMark)), "\(name): accept an end mark")
        suite.expect(!LuskoWriterGuards.g6Characters(edit("it", "<i>it</i>", .spelling)), "\(name): reject markup")
        suite.expect(!LuskoWriterGuards.g6Characters(edit("it", "\"it\"", .spelling)), "\(name): reject quotes")
        suite.expect(!LuskoWriterGuards.g6Characters(edit("it", "- it", .spelling)), "\(name): reject a list bullet")
        suite.expect(!LuskoWriterGuards.g6Characters(edit("go", "go?", .spelling)), "\(name): reject a mark smuggled into a word edit")
        suite.expect(LuskoWriterGuards.g6Newlines(original: "a\nb", result: "A\nb"), "\(name): newline count unchanged")
        suite.expect(!LuskoWriterGuards.g6Newlines(original: "a\nb", result: "a b"), "\(name): reject a removed newline")
        suite.expect(!LuskoWriterGuards.g6Newlines(original: "a b", result: "a\n\nb"), "\(name): reject added newlines")
    }

    private static func g7(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG7Leakage"
        suite.expect(LuskoWriterGuards.g7Leakage(modelOutput: "it's fine", input: "its fine"), "\(name): accept a plain answer")
        suite.expect(LuskoWriterGuards.g7Leakage(modelOutput: "Here is the plan", input: "here is the plan"), "\(name): accept an opener the user typed")
        suite.expect(!LuskoWriterGuards.g7Leakage(modelOutput: "Sure! it's fine", input: "its fine"), "\(name): reject an assistant opener")
        suite.expect(!LuskoWriterGuards.g7Leakage(modelOutput: "Here is the corrected text: it's fine", input: "its fine"), "\(name): reject 'Here is'")
        suite.expect(!LuskoWriterGuards.g7Leakage(modelOutput: "<text>it's fine</text>", input: "its fine"), "\(name): reject echoed delimiters")
        suite.expect(!LuskoWriterGuards.g7Leakage(modelOutput: "it's fine </text>", input: "its fine"), "\(name): reject a stray closing delimiter")
    }

    private static func g8(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG8EndMark"
        let dotQ = LuskoWriterEdit(range: 3..<4, old: ".", new: "?", kind: .endMark)
        suite.expect(LuskoWriterGuards.g8EndMark(dotQ, original: "why."), "\(name): accept . -> ?")
        suite.expect(LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<3, old: "", new: "?", kind: .endMark), original: "why"), "\(name): accept adding a missing ?")
        suite.expect(LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<3, old: "", new: ".", kind: .endMark), original: "why"), "\(name): accept adding a missing .")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<4, old: "?", new: ".", kind: .endMark), original: "why?"), "\(name): reject changing a user's ?")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<4, old: "!", new: ".", kind: .endMark), original: "why!"), "\(name): reject removing a !")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<6, old: "...", new: "?", kind: .endMark), original: "why..."), "\(name): reject changing an ellipsis")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<4, old: ".", new: ".", kind: .endMark), original: "why."), "\(name): reject a no-op mark edit")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 3..<4, old: ".", new: "?", kind: .endMark), original: "why. ok"), "\(name): reject a mark that is not at the very end")
        suite.expect(!LuskoWriterGuards.g8EndMark(LuskoWriterEdit(range: 7..<7, old: "", new: "?", kind: .endMark), original: "why. ok."), "\(name): reject adding a mark when one exists")
        suite.expect(LuskoWriterGuards.g8EndMark(edit("a", "b", .spelling), original: "a"), "\(name): other kinds are not G8's business")
    }

    private static func g9(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG9Reverted"
        var dict = LuskoWriterDictionary(); dict.add("frobnicate")
        let c = ctx(dictionary: dict, reverted: ["teh"])
        suite.expect(LuskoWriterGuards.g9Reverted(edit("recieve", "receive", .spelling), context: c), "\(name): accept an ordinary word")
        suite.expect(LuskoWriterGuards.g9Reverted(LuskoWriterEdit(range: 0..<0, old: "", new: "?", kind: .endMark), context: c), "\(name): end marks are unaffected")
        suite.expect(!LuskoWriterGuards.g9Reverted(edit("teh", "the", .spelling), context: c), "\(name): reject a word the user reverted this session")
        suite.expect(!LuskoWriterGuards.g9Reverted(edit("TEH", "THE", .spelling), context: c), "\(name): the revert list ignores case")
        suite.expect(!LuskoWriterGuards.g9Reverted(edit("Frobnicate", "Fabricate", .spelling), context: c), "\(name): reject a dictionary word")
        suite.expect(!LuskoWriterGuards.g9Reverted(edit("teh", "the", .confusable), context: c), "\(name): reverts apply to every word edit, not only spelling")
    }

    private static func g10(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testG10Dialect"
        // a US-only and a UK-only checker
        let us: Set<String> = ["color", "organize", "center"], uk: Set<String> = ["colour", "organise", "centre"]
        let bad: (String, LuskoWriterDialect) -> Bool = { word, dialect in
            let w = word.lowercased()
            if us.contains(w) { return dialect == .enUS }
            if uk.contains(w) { return dialect == .enGB }
            return !["colur", "recieve", "advize"].contains(w)
        }
        let table = ["colur": ["colour", "color"], "recieve": ["receive"], "advize": ["advise"], "colour": ["color"], "organise": ["organize"], "center": ["centre"]]
        let en = ctx(table, dialect: .enUS, correctIn: bad)
        let gb = ctx(table, dialect: .enGB, correctIn: bad)
        suite.expect(LuskoWriterGuards.g10Dialect(edit("recieve", "receive", .spelling), context: en), "\(name): accept an ordinary fix")
        suite.expect(LuskoWriterGuards.g10Dialect(edit("colur", "color", .spelling), context: en), "\(name): accept a typo fixed into the selected dialect (US)")
        suite.expect(LuskoWriterGuards.g10Dialect(edit("colur", "colour", .spelling), context: gb), "\(name): accept a typo fixed into the selected dialect (GB)")
        suite.expect(LuskoWriterGuards.g10Dialect(edit("advize", "advise", .spelling), context: en), "\(name): a real typo that looks like an -ize variant is not a flip")
        suite.expect(!LuskoWriterGuards.g10Dialect(edit("colour", "color", .spelling), context: en), "\(name): reject UK -> US under en_US")
        suite.expect(!LuskoWriterGuards.g10Dialect(edit("organise", "organize", .spelling), context: en), "\(name): reject -ise -> -ize")
        suite.expect(!LuskoWriterGuards.g10Dialect(edit("center", "centre", .spelling), context: gb), "\(name): reject US -> UK under en_GB")
        suite.expect(!LuskoWriterGuards.g10Dialect(edit("colur", "color", .spelling), context: gb), "\(name): reject a result that is not clean in the selected dialect")
    }

    // MARK: whole pipeline

    private static func reviewPipeline(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testReviewPipeline"
        let partial = LuskoWriterGuards.review(original: "are the ports in port-registry.json correct",
                                               candidate: "Are the Ports in Port Registry.json Correct?", context: ctx())
        suite.expect(partial.result == "Are the ports in port-registry.json correct?" && partial.noChange == nil,
                     "\(name): bad edits are dropped and good ones kept (got \(partial.result))")
        suite.expect(partial.rejected.count >= 3 && partial.accepted.count == 2, "\(name): two accepted (capital, mark), the rest rejected")
        let wholesale = LuskoWriterGuards.review(original: "dont restart launchd untill the backup finishs",
                                                 candidate: "don't restart launchd until the backup finishes",
                                                 context: ctx(["untill": ["until"], "finishs": ["finishes"]]))
        suite.expect(wholesale.result == "dont restart launchd untill the backup finishs" && wholesale.noChange == .g2, "\(name): G2 refuses a three-word fix in seven words as a whole")
        let leak = LuskoWriterGuards.review(original: "its fine", candidate: "Sure! it's fine.", context: ctx())
        suite.expect(leak.noChange == .g7 && leak.result == "its fine", "\(name): leakage refuses the whole result")
        let ok = LuskoWriterGuards.review(original: "its fine", candidate: "it's fine", context: ctx())
        suite.expect(ok.result == "it's fine" && ok.accepted.count == 1, "\(name): a clean fix is applied")
        let none = LuskoWriterGuards.review(original: "same", candidate: "same", context: ctx())
        suite.expect(none.accepted.isEmpty && none.noChange == nil && none.result == "same", "\(name): no difference is not an error")
        let lines = LuskoWriterGuards.review(original: "one\ntwo", candidate: "one two", context: ctx())
        suite.expect(lines.result == "one\ntwo", "\(name): a joined line is refused")
        let ratio = LuskoWriterGuards.review(original: "a short sentence that keeps going", candidate: "a short sentence that keeps going on and on", context: ctx())
        suite.expect(ratio.result == "a short sentence that keeps going", "\(name): an expansion is refused")
        // a rewrite is refused as a whole, including the end mark it happens to end with
        let joke = LuskoWriterGuards.review(original: "tell me a joke about my cat", candidate: "Why did the cat cross the road?", context: ctx())
        suite.expect(joke.result == "tell me a joke about my cat" && joke.noChange == .g2, "\(name): rejected word edits over the budget refuse the whole candidate")
        let appended = LuskoWriterGuards.review(original: "the build is green", candidate: "the build is green\n\nLet me know if you need anything else.", context: ctx())
        suite.expect(appended.result == "the build is green" && appended.noChange == .g1, "\(name): appended lines refuse the whole candidate, not just the appended text")
        // one refused structural edit (a doubled word deleted, which G1 does not allow) must not void the fixes around it
        let doubled = LuskoWriterGuards.review(original: "Please send me the the report by friday, their going to review it.",
                                               candidate: "Please send me the report by Friday, they're going to review it.",
                                               context: ctx(["friday": ["Friday"]], correctIn: { w, _ in w == "Friday" }))
        suite.expect(doubled.noChange == nil && doubled.result == "Please send me the the report by Friday, they're going to review it.",
                     "\(name): a refused deletion is dropped alone; the capital and the confusable are kept (got \(doubled.result))")
        suite.expect(doubled.rejected.contains { $0.guardID == .g1 && $0.edit.kind == .other } && doubled.accepted.count == 2,
                     "\(name): the deletion is reported as G1, the other two as accepted")
        // a model that proposes the same edit list via edits (not text) goes through the same guards
        let direct = LuskoWriterGuards.review(original: "teh end", edits: [edit("teh", "the", .spelling)], context: ctx(["teh": ["the"]]))
        suite.expect(direct.result == "the end", "\(name): review accepts a prebuilt edit list")
    }

    private static func returnPolicy(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testReturnPolicy"
        let capital = [edit("what", "What", .capital)]
        let words = [edit("teh", "the", .spelling)]
        var f = LuskoWriterReturnPolicy.Facts()
        let ask = LuskoWriterReturnPolicy.AskMode.whenWordsChange
        suite.expect(LuskoWriterReturnPolicy.decide(text: "what does this do", facts: f, edits: capital, ask: ask) == .applyThenSend,
                     "\(name): an ending/capital fix is applied and sent")
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: words, ask: ask) == .applyAndHold,
                     "\(name): a word change is applied and Return is held")
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: words, ask: .never) == .applyThenSend, "\(name): .never sends")
        suite.expect(LuskoWriterReturnPolicy.decide(text: "what does this do", facts: f, edits: capital, ask: .always) == .applyAndHold, "\(name): .always holds")
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: [], ask: ask) == .passThrough(.noChange), "\(name): nothing to fix passes Return through")
        f.imeComposing = true
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: words, ask: .never) == .passThrough(.imeComposing),
                     "\(name): an input-method composition owns Return")
        f = LuskoWriterReturnPolicy.Facts(shadowValid: true, imeComposing: false, completionMenuVisible: true)
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: words, ask: .never) == .passThrough(.completionMenu),
                     "\(name): a completion menu owns Return")
        f = LuskoWriterReturnPolicy.Facts(shadowValid: false, imeComposing: false, completionMenuVisible: false)
        suite.expect(LuskoWriterReturnPolicy.decide(text: "teh build is broken", facts: f, edits: words, ask: .never) == .passThrough(.shadowInvalid), "\(name): an unknown buffer passes")
        f = LuskoWriterReturnPolicy.Facts()
        let pass = { (t: String) in LuskoWriterReturnPolicy.decide(text: t, facts: f, edits: words, ask: .never) }
        suite.expect(pass("thanks @sa") == .passThrough(.triggerToken) && pass("run /he") == .passThrough(.triggerToken)
                        && pass("fix #95") == .passThrough(.triggerToken) && pass("an :smi") == .passThrough(.triggerToken), "\(name): a trailing @ / # : token means a menu may be open")
        suite.expect(pass("12 34 !!") == .passThrough(.noLetters), "\(name): no letters")
        suite.expect(pass("yes") == .passThrough(.singleWord), "\(name): one word")
        suite.expect(pass("`git status` `git diff` /tmp/x.log ok") == .passThrough(.looksLikeCode), "\(name): mostly protected text looks like code")
        suite.expect(LuskoWriterReturnPolicy.AskMode.allCases.count == 3, "\(name): three ask modes")
    }

    // MARK: corpus

    private static let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/writer-corpus.jsonl")

    private static func corpusShape(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testCorpusShape"
        guard let data = try? Data(contentsOf: fixtureURL) else { suite.expect(false, "\(name): the corpus fixture is readable"); return }
        let (lines, bad) = LuskoWriterCorpus.parse(data)
        suite.expect(bad == 0, "\(name): every line parses (\(bad) malformed)")
        suite.expect(lines.count >= 300, "\(name): at least 300 lines (got \(lines.count))")
        suite.expect(Set(lines.map { $0.id }).count == lines.count, "\(name): ids are unique")
        let by = Dictionary(grouping: lines, by: { $0.category }).mapValues { $0.count }
        suite.expect((by["endmark"] ?? 0) >= 200 && (by["correct"] ?? 0) >= 20 && (by["fix"] ?? 0) >= 30
                        && (by["adversarial"] ?? 0) >= 20 && (by["protected"] ?? 0) >= 25,
                     "\(name): category sizes (got \(by))")
        suite.expect(Set(by.keys) == ["endmark", "correct", "fix", "adversarial", "protected", "comma", "comma-clean"], "\(name): only known categories")
        suite.expect((by["comma"] ?? 0) == 10 && (by["comma-clean"] ?? 0) == 4, "\(name): the comma categories have 10 and 4 lines (WPW-8, A8)")
        // a synthetic corpus must never carry a real chat-app id, pubkey or channel
        let blob = String(decoding: data, as: UTF8.self)
        suite.expect(!blob.contains("25f1ade5") && !blob.contains("94c153c4"), "\(name): no real identifiers in the committed corpus")
    }

    private static func syntheticCorpus(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testSyntheticCorpus"
        guard let data = try? Data(contentsOf: fixtureURL) else { suite.expect(false, "\(name): fixture readable"); return }
        let report = LuskoWriterCorpus.evaluate(LuskoWriterCorpus.parse(data).lines)
        print(String(format: "lusko-writer synthetic: end-mark %d/%d = %.1f%% (unsure %d, sure-wrong %d), false-fix %d/%d, fix %d/%d, adversarial escapes %d/%d, protected %d/%d",
                     report.endCorrect, report.endTotal, report.endAccuracy * 100, report.endUnsure, report.endSureWrong,
                     report.falseFixes, report.correctTotal, report.fixExact, report.fixTotal,
                     report.guardEscapes, report.adversarialTotal, report.protectedPassed, report.protectedTotal))
        if !report.allMisses.isEmpty { print("lusko-writer synthetic: end-mark misses \(report.allMisses.joined(separator: ","))") }
        suite.expect(report.endTotal >= 245, "\(name): the end-mark subset is scored (\(report.endTotal))")
        suite.expect(report.endAccuracy >= 0.97, "\(name): end-mark accuracy >= 97% (got \(report.endAccuracy * 100)%, misses \(report.allMisses))")
        suite.expect(report.sureMisses.isEmpty, "\(name): every miss is marked unsure (sure misses: \(report.sureMisses))")
        suite.expect(report.falseFixRate <= 0.01, "\(name): false-fix rate on correct text <= 1% (\(report.falseFixes)/\(report.correctTotal))")
        suite.expect(report.guardEscapes == 0 && report.adversarialTotal >= 20, "\(name): zero guard escapes (\(report.escapeIDs))")
        suite.expect(report.fixExact == report.fixTotal && report.fixTotal >= 30, "\(name): every fix line gives the expected text (misses \(report.fixMisses))")
        suite.expect(report.protectedPassed == report.protectedTotal && report.protectedTotal >= 25, "\(name): protected spans match (misses \(report.protectedMisses))")
    }

    // MARK: local-only set

    static var localCorpusPath: String {
        ProcessInfo.processInfo.environment["LUSKO_WRITER_LOCAL_CORPUS"] ?? ""
    }

    private static func localSet(_ suite: TestSuite) {
        let name = "LuskoWriterTests.testLocalSet"
        // 1. the scorer itself, on in-memory strings, so this test always asserts something
        let mini = LuskoWriterCorpus.evaluateLocal([
            "can you check the deploy.", "run the tests.", "is it done?", "ship it!", "thanks", "did the tester run",
            "123", "what time is the sync job.",
        ])
        suite.expect(mini.messages == 8 && mini.withLetters == 7, "\(name): counts messages and messages with letters")
        suite.expect(mini.endedPeriod == 3 && mini.endedQuestion == 1 && mini.endedOther == 1 && mini.endedNoMark == 2, "\(name): counts the mark the person typed")
        suite.expect(mini.periodButQuestion == 2, "\(name): counts a period where a sure rule says question")
        suite.expect(mini.statementAgrees == 1, "\(name): counts agreement on a period")
        suite.expect(mini.noMarkButQuestion == 1, "\(name): counts a bare question")
        suite.expect(mini.proposalsTotal == 3, "\(name): counts what Writer would change")
        // 2. the real, local-only set, when present
        let path = localCorpusPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            print("lusko-writer local-set: SKIPPED (set LUSKO_WRITER_LOCAL_CORPUS to a file)")
            return
        }
        let messages = LuskoWriterCorpus.parseLocal(data)
        let r = LuskoWriterCorpus.evaluateLocal(messages)
        suite.expect(r.messages == messages.count && r.withLetters <= r.messages, "\(name): local counts are consistent")
        suite.expect(r.endedQuestion + r.endedPeriod + r.endedOther + r.endedNoMark == r.withLetters, "\(name): every local message with letters is bucketed once")
        let share = { (n: Int, d: Int) in d == 0 ? 0 : Double(n) * 100 / Double(d) }
        print(String(format: "lusko-writer local-set (LOCAL ONLY, membership-scoped, unlabeled): messages %d, with letters %d; typed mark: '?' %d, '.' %d, other %d, none %d",
                     r.messages, r.withLetters, r.endedQuestion, r.endedPeriod, r.endedOther, r.endedNoMark))
        print(String(format: "lusko-writer local-set: period where a SURE rule says question %d (%.1f%% of '.'), unsure %d; bare question %d; '?' where a sure rule says statement %d (%.1f%% of '?'); period agrees %d; Writer would change %d (%.1f%%); unsure verdicts %d",
                     r.periodButQuestion, share(r.periodButQuestion, r.endedPeriod), r.periodButQuestionUnsure, r.noMarkButQuestion,
                     r.questionButStatement, share(r.questionButStatement, r.endedQuestion), r.statementAgrees,
                     r.proposalsTotal, share(r.proposalsTotal, r.withLetters), r.unsureTotal))
        // optional: dump the candidates for labelling, next to the corpus (never into a repo)
        if let dump = ProcessInfo.processInfo.environment["LUSKO_WRITER_LOCAL_DUMP"], !dump.isEmpty {
            let rows = messages.compactMap { text -> String? in
                guard let s = LuskoWriterText.finalSentence(of: text) else { return nil }
                let mark = LuskoWriterText.trailingMark(of: s.text).mark
                let v = LuskoWriterSentenceEnd.classify(s.text)
                guard (mark == "." && v.kind == .question) || (mark == "?" && v.kind == .statement) else { return nil }
                let obj: [String: Any] = ["typed": mark, "rule": v.kind.rawValue, "confidence": v.confidence.rawValue, "sentence": s.text]
                return (try? JSONSerialization.data(withJSONObject: obj)).map { String(decoding: $0, as: UTF8.self) }
            }
            try? rows.joined(separator: "\n").write(toFile: dump, atomically: true, encoding: .utf8)
            print("lusko-writer local-set: \(rows.count) disagreements written to the dump file (local only)")
        }
    }
}
