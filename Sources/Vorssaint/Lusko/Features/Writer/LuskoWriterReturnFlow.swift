// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-5 (docs/lusko/WPW-WRITER.md §5.2, §5.6). PURE and TEST-LINKED: Foundation only.
//
// Sentence-end mode's decisions, with every side effect (AX, keys, the engine process, the clock) injected:
//   * T1 Return  : `LuskoWriterReturnPlanner.plan` turns the line the shadow holds into pass / fix-and-send /
//                  fix-and-hold. Word-changing edits survive only when AX verified the buffer; without that, only the
//                  final mark and a start capital are fixed at Return time (§5.6).
//   * T2         : `LuskoWriterTerminatorPlanner` turns "... do. " into the fixed text, only where AX can verify it.
//   * T3         : `LuskoWriterFixCache` keeps the speculative full-pipeline result, keyed by the exact line, so a later
//                  T1/T2 with an identical line applies it instantly.

import Foundation

/// Bounded cache of full pipeline results keyed by the exact line (dialect included). Memory only.
struct LuskoWriterFixCache {
    static let capacity = 16

    private var keys: [String] = []
    private var results: [String: LuskoWriterPipelineResult] = [:]

    private static func key(_ text: String, _ dialect: LuskoWriterDialect) -> String { "\(dialect.rawValue)|\(text)" }

    mutating func store(_ result: LuskoWriterPipelineResult, for text: String, dialect: LuskoWriterDialect) {
        let k = Self.key(text, dialect)
        if results[k] == nil { keys.append(k) }
        results[k] = result
        while keys.count > Self.capacity { results[keys.removeFirst()] = nil }
    }

    func result(for text: String, dialect: LuskoWriterDialect) -> LuskoWriterPipelineResult? {
        results[Self.key(text, dialect)]
    }

    mutating func removeAll() {
        keys = []
        results = [:]
    }

    var count: Int { keys.count }
}

/// What the planner needs from the world. All of it is replaceable in a test.
struct LuskoWriterFlowEnvironment {
    var spell: LuskoWriterSpellChecking
    var engine: LuskoWriterCompleting?
    /// The engine is up RIGHT NOW. Strike never waits for a cold start on the Return path (§5.2).
    var engineReady = false
    var dictionary = LuskoWriterDictionary()
    var revertedWords: Set<String> = []
    var cache: LuskoWriterFixCache?
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
}

/// A fix ready to be written.
struct LuskoWriterFlowFix: Equatable {
    /// The line as the shadow holds it, and as fixed.
    var original: String
    var fixed: String
    var edits: [LuskoWriterEdit]
    /// Word edits were dropped because AX could not verify the buffer.
    var droppedWordEdits: Bool
    var changesWords: Bool
    /// The engine contributed (or could have): timing is reported against the engine budget, not the rules budget.
    var usedEngine: Bool
    /// Ask-first: write the fix and leave the Return for the user's second press.
    var hold: Bool
}

enum LuskoWriterFlowPlan: Equatable {
    case pass(LuskoWriterReturnPolicy.PassReason)
    case fix(LuskoWriterFlowFix)
}

enum LuskoWriterFlowOptions {
    /// Return path: no body pass, final sentence only, a tight budget so the hold stays under the cap (§5.2).
    static func returnPath(settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment) -> LuskoWriterPipelineOptions {
        var options = LuskoWriterPipelineOptions()
        options.dialect = settings.dialect
        options.dictionary = env.dictionary
        options.revertedWords = env.revertedWords
        options.useModel = env.engineReady
        options.commas = settings.commas
        options.minModelWords = LuskoWriterModelPolicy.minSentenceWords
        options.bodyPass = false
        options.finalSentenceOnly = true
        options.budget = env.engineReady ? 0.18 : 0.05
        options.pickTimeout = 0.1
        options.labelTimeout = 0.1
        return options
    }

    /// WPW-7: a word boundary in Automatic. Spelling only (no body pass, no end mark); the model is used only for a pick,
    /// and only when it is ready right now (Strike never waits for a cold start on a key path).
    static func automaticWord(settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment) -> LuskoWriterPipelineOptions {
        var options = LuskoWriterPipelineOptions()
        options.dialect = settings.dialect
        options.dictionary = env.dictionary
        options.revertedWords = env.revertedWords
        options.useModel = env.engineReady
        options.commas = settings.commas
        options.minModelWords = LuskoWriterModelPolicy.minSentenceWords
        options.bodyPass = false
        options.pickTimeout = LuskoWriterAutomatic.pickTimeout
        return options
    }

    /// T3: the full pipeline including the body pass, speculative, with time to spare (§5.2).
    static func speculative(settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment) -> LuskoWriterPipelineOptions {
        var options = returnPath(settings: settings, env: env)
        options.bodyPass = true
        options.budget = 3
        options.pickTimeout = 0.5
        options.labelTimeout = 0.5
        options.bodyTimeout = 3
        return options
    }
}

enum LuskoWriterReturnPlanner {
    /// `axVerifiesBuffer` is asked at most once, and only when a word edit is on the table: it is the (expensive) AX
    /// read that decides whether word fixes may be applied at Return time.
    static func plan(text: String, facts: LuskoWriterReturnPolicy.Facts, mode: LuskoWriterMode,
                     settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment,
                     axVerifiesBuffer: () -> Bool) -> LuskoWriterFlowPlan {
        if let blocker = LuskoWriterReturnPolicy.interceptBlocker(text: text, facts: facts) { return .pass(blocker) }

        let options = LuskoWriterFlowOptions.returnPath(settings: settings, env: env)
        let result = env.cache?.result(for: text, dialect: settings.dialect)
            ?? LuskoWriterPipeline.run(text, options: options, spell: env.spell, engine: env.engine, now: env.now)

        var edits = result.edits
        // Terminals: the final mark and nothing else (§7).
        if mode == .endingOnly { edits = edits.filter { $0.kind == .endMark } }
        guard !edits.isEmpty else { return .pass(.noChange) }

        var dropped = false
        if edits.contains(where: { $0.kind.editsMidLine }), !axVerifiesBuffer() {
            edits = edits.filter { !$0.kind.editsMidLine }
            dropped = true
            guard !edits.isEmpty else { return .pass(.noChange) }
        }

        let decision = LuskoWriterReturnPolicy.decide(text: text, facts: facts, edits: edits, ask: settings.ask)
        let hold: Bool
        switch decision {
        case .passThrough(let reason): return .pass(reason)
        case .applyThenSend: hold = false
        case .applyAndHold: hold = true
        }
        let fixed = LuskoWriterAlignment.apply(edits, to: text)
        guard fixed != text else { return .pass(.noChange) }
        return .fix(LuskoWriterFlowFix(original: text, fixed: fixed, edits: edits, droppedWordEdits: dropped,
                                       changesWords: edits.contains { $0.kind.editsMidLine },
                                       usedEngine: env.engineReady, hold: hold))
    }
}

/// T2 (§5.2): the user typed `.`, `?` or `!` and then a space.
enum LuskoWriterTerminatorPlanner {
    /// The text before the trailing space when the line ends with a terminator and exactly one space, else nil.
    static func finishedSentence(in shadowText: String) -> String? {
        // Exactly one space: with two, the character before the last space is a space, not a terminator.
        guard shadowText.hasSuffix(" ") else { return nil }
        let body = String(shadowText.dropLast())
        guard let last = body.last, ".?!".contains(last) else { return nil }
        // "..." and a lone mark are not a finished sentence.
        guard LuskoWriterText.finalSentence(of: body) != nil else { return nil }
        return body
    }

    /// The fix for the finished sentence, written as the new full line (trailing space kept). Nil = nothing to do.
    /// Spelling, capitals and the end mark only; the body pass belongs to T3's cache. T2 never asks first, so it
    /// is only ever applied where AX verifies the buffer; the caller checks that before writing.
    /// `automatic` (WPW-7) also applies the confusable and contraction edits of the sentence's cached body pass (§5.4):
    /// they are only ever in the cache (T3 runs the body pass), and the caller still needs AX to verify the buffer.
    static func plan(shadowText: String, settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment,
                     automatic: Bool = false) -> LuskoWriterFlowFix? {
        guard let body = finishedSentence(in: shadowText) else { return nil }
        let options = LuskoWriterFlowOptions.returnPath(settings: settings, env: env)
        let result = env.cache?.result(for: body, dialect: settings.dialect)
            ?? LuskoWriterPipeline.run(body, options: options, spell: env.spell, engine: env.engine, now: env.now)
        var wanted: Set<LuskoWriterEdit.Kind> = automatic
            ? [.endMark, .spelling, .capital, .confusable, .contraction]
            : [.endMark, .spelling, .capital]
        // WPW-8: a comma from the cached body pass is applied only where the person turned commas on, in Automatic, like a
        // confusable (the caller still needs AX to verify the buffer).
        if automatic, settings.commas { wanted.insert(.comma) }
        let edits = result.edits.filter { wanted.contains($0.kind) }
        guard !edits.isEmpty else { return nil }
        let fixed = LuskoWriterAlignment.apply(edits, to: body) + " "
        guard fixed != shadowText else { return nil }
        return LuskoWriterFlowFix(original: shadowText, fixed: fixed, edits: edits, droppedWordEdits: false,
                                  changesWords: edits.contains { $0.kind.editsMidLine },
                                  usedEngine: env.engineReady, hold: false)
    }
}

/// T3 (§5.2): when to prepare a speculative fix.
enum LuskoWriterPauseTrigger {
    static let minimumWords = 3

    static func shouldPrepare(shadowText: String) -> Bool {
        LuskoWriterText.words(in: shadowText).count >= minimumWords && LuskoWriterText.finalSentence(of: shadowText) != nil
    }
}
