// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-7 (docs/lusko/WPW-WRITER.md §5.4, §5.5). PURE and TEST-LINKED: Foundation only.
//
// Automatic mode's word-boundary decisions, with every side effect (keys, AX, the engine, the clock) left to the flow:
//   * `finishedWord`  : the key that was just typed ends a word (space or closing punctuation after a letter).
//   * `plan`          : the just-finished word, checked against NSSpellChecker through the guards. A forced correction or
//                       a single guess is applied at once; several guesses are returned as a question for J1 (pick).
//   * `verdict`       : whether a fix may still be written, given how much was typed since the word ended. Up to 12 newer
//                       characters: the word is replaced by AX range, and nothing is backspaced over newer text. More
//                       than 12, or a buffer that no longer starts with the stored line: nothing is written.
//   * `fieldRange`    : where the word sits in the field, from the caret, for the AX range write.
//   * `evaluate`      : the `--writer-eval … --mode auto` run. It simulates a word boundary after every word of each
//                       correct line and counts the lines Automatic would change (the §10 false-fix rate).

import Foundation

enum LuskoWriterAutomatic {
    /// §5.4: a question to the model is only answered while the fix is still this close.
    static let maxNewerCharacters = 12
    /// The pick is asked asynchronously, after the word was typed; it is never waited for on the key path.
    static let pickTimeout: TimeInterval = 1.0
    /// Keys that finish a word. A letter, an apostrophe, a hyphen or an underscore does not: those belong to the word or
    /// to a protected token (`port-registry`, `don't`).
    static let boundaries: Set<Character> = [" ", "\t", ".", ",", ";", "!", "?", ")", "]", "}", "\"", "\u{201D}"]

    /// The part of `seed` that ends where the word finished by the last key of `typedLine` ends (word and boundary, matched without
    /// regard to case: the host may have capitalised it). The seed read from a field may run past that word (letters typed since);
    /// the word is judged where it ended and the rest is newer text. Nil when the word is not in the seed.
    static func lineEnding(with typedLine: String, in seed: String) -> String? {
        guard let finished = finishedWord(in: typedLine) else { return seed }
        let needle = finished.word.text + finished.boundary
        guard let found = seed.range(of: needle, options: [.backwards, .caseInsensitive]) else { return nil }
        return String(seed[..<found.upperBound])
    }

    static func isBoundary(_ characters: String) -> Bool {
        characters.count == 1 && boundaries.contains(characters.first!)
    }

    /// The word the boundary at the end of `line` just finished. `body` is the line without that one boundary character.
    /// Nil when the line does not end in a boundary right after a word (`hello,` ends after a comma, not a word).
    static func finishedWord(in line: String) -> (body: String, word: LuskoWriterWord, boundary: String)? {
        guard let last = line.last, boundaries.contains(last) else { return nil }
        let body = String(line.dropLast())
        // `words(in:)` joins apostrophes only between letters, so a word never ends in one: the last word must end at the body's end.
        guard let word = LuskoWriterText.words(in: body).last, word.range.upperBound == body.utf16.count else { return nil }
        return (body, word, String(last))
    }

    /// One word fix, ready to be written. `fixedLine` is `storedLine` with `edit` applied (boundary kept).
    struct Fix: Equatable {
        var storedLine: String
        var edit: LuskoWriterEdit
        var word: LuskoWriterWord
        var fixedLine: String
    }

    /// J1 asked: several guesses for one word. `resolve` turns the model's pick into a `Fix` through the guards.
    struct Ask: Equatable {
        var storedLine: String
        var body: String
        var word: LuskoWriterWord
        var boundary: String
        var options: [String]
        /// The checker accepts the word alone: `options` ends with the word itself (keep), and only the model may choose another.
        var contextual = false
    }

    enum Decision: Equatable {
        case nothing
        case apply(Fix)
        case ask(Ask)
        /// WPW-7 delta: not looked at, for a reason that is logged by code (the lookup was too slow).
        case skip(LuskoWriterAutoSkip)
    }

    /// Decides what Automatic does at a word boundary. Pure: the spell checker is the only outside input.
    static func plan(line: String, spell: LuskoWriterSpellChecking, options: LuskoWriterPipelineOptions,
                     now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> Decision {
        guard let finished = finishedWord(in: line), LuskoWriterText.hasLetters(finished.word.text) else { return .nothing }
        // The candidates are computed on the body, so protected spans and dictionary words are judged in context. The lookup
        // has a budget: past `spellSkipAfter` the word is skipped, never waited for (spec 2.1, fail open).
        // (10-26) and the load findings: the checker is only a hint source. A table word (or the person's own entry) needs no
        // checker at all, so it is settled before the checker is asked; a checker that answers slowly is still answered by, never
        // a reason to drop the word (the old 20 ms skip dropped table words and model corrections under machine load).
        let forcedOnly = LuskoWriterSpelling.candidates(in: finished.body, checker: LuskoWriterNoSpellChecker(), dialect: options.dialect,
                                                        dictionary: options.dictionary, protectQuotes: options.protectQuotes)
        let candidates = forcedOnly.contains(where: { $0.range == finished.word.range })
            ? forcedOnly
            : LuskoWriterSpelling.candidates(in: finished.body, checker: spell, dialect: options.dialect,
                                             dictionary: options.dictionary, protectQuotes: options.protectQuotes)
        guard let candidate = candidates.first(where: { $0.range == finished.word.range }) else { return .nothing }
        switch candidate.action {
        case .noGuess:
            return .nothing
        case .forced(let to), .single(let to):
            let edit = LuskoWriterEdit(range: candidate.range, old: candidate.word, new: to, kind: .spelling)
            guard let fix = makeFix(storedLine: line, body: finished.body, edit: edit, word: finished.word,
                                    options: options, spell: spell) else { return .nothing }
            return .apply(fix)
        case .choose(let guesses):
            return .ask(Ask(storedLine: line, body: finished.body, word: finished.word, boundary: finished.boundary, options: guesses))
        case .contextual(let slips):
            // Keep is the last option; the pick request allows at most `maxPickOptions` answers.
            let offered = Array(slips.prefix(LuskoWriterPrompt.maxPickOptions - 1)) + [candidate.word]
            return .ask(Ask(storedLine: line, body: finished.body, word: finished.word, boundary: finished.boundary, options: offered,
                            contextual: true))
        }
    }

    /// Resolves the model's pick (`index` into `ask.options`). Nil when the index is not an option or the guards refuse it.
    static func resolve(_ ask: Ask, choice index: Int, options: LuskoWriterPipelineOptions,
                        spell: LuskoWriterSpellChecking) -> Fix? {
        guard ask.options.indices.contains(index) else { return nil }
        // The last option of a contextual ask is the word itself: keep, no fix.
        if ask.contextual, index == ask.options.count - 1 { return nil }
        let edit = LuskoWriterEdit(range: ask.word.range, old: ask.word.text, new: ask.options[index], kind: .spelling)
        return makeFix(storedLine: ask.storedLine, body: ask.body, edit: edit, word: ask.word, options: options, spell: spell,
                       modelJudged: ask.contextual)
    }

    /// The single-word edit, judged by G1-G10 exactly as the pipeline judges its spelling edits. Nil when refused.
    private static func makeFix(storedLine: String, body: String, edit: LuskoWriterEdit, word: LuskoWriterWord,
                                options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking, modelJudged: Bool = false) -> Fix? {
        var context = LuskoWriterPipeline.guardContext(options: options, spell: spell)
        if modelJudged { context.modelJudged = [LuskoWriterDictionary.key(edit.old)] }
        let review = LuskoWriterGuards.review(original: body, edits: [edit], context: context)
        guard review.accepted == [edit], review.result != body else { return nil }
        let boundary = String(storedLine.dropFirst(body.count))
        let fixedBody = LuskoWriterAlignment.apply([edit], to: body)
        return Fix(storedLine: storedLine, edit: edit, word: word, fixedLine: fixedBody + boundary)
    }

    // MARK: the ambiguity window (§5.4)

    enum Verdict: Equatable {
        /// Nothing typed since the word ended: the key plan may backspace over the word and the boundary, and nothing else.
        case keyPlan
        /// Newer text was typed: the word is replaced by AX range, never by backspace.
        case axRange
        case skip(Skip)

        enum Skip: Equatable {
            /// The buffer no longer starts with the stored line (a click, a backspace into the word, a reset).
            case bufferChanged
            /// More than `maxNewerCharacters` were typed after the word.
            case tooManyNewer
        }
    }

    static func verdict(storedLine: String, current: String) -> Verdict {
        guard current.utf16.starts(with: storedLine.utf16) else { return .skip(.bufferChanged) }
        let newer = current.utf16.count - storedLine.utf16.count
        if newer > maxNewerCharacters { return .skip(.tooManyNewer) }
        return newer == 0 ? .keyPlan : .axRange
    }

    /// The word's UTF-16 range in the field, given the caret and the buffer that ends at it. Nil if it would start before 0.
    static func fieldRange(caret: Int, bufferUTF16Count: Int, word: Range<Int>) -> NSRange? {
        let start = caret - bufferUTF16Count + word.lowerBound
        guard start >= 0, word.count > 0 else { return nil }
        return NSRange(location: start, length: word.count)
    }

    // MARK: evaluation (`--writer-eval … --mode auto`)

    struct Report: Equatable {
        var lines = 0
        var boundaries = 0
        var fixesByRules = 0
        var asks = 0
        var asksAnswered = 0
        var falseFixes = 0
        var falseFixIDs: [String] = []
        var engineUsed = false

        var falseFixRate: Double { lines == 0 ? 0 : Double(falseFixes) / Double(lines) }

        /// Human-readable reasons the run fails §10. Empty = pass.
        var violations: [String] {
            var out = [String]()
            if lines == 0 { out.append("no correct lines were scored") }
            if falseFixRate > LuskoWriterEval.maxFalseFixRate {
                out.append(String(format: "false-fix rate %.1f%% on correct text is above %.0f%%", locale: LuskoWriterFormat.posix,
                                  falseFixRate * 100, LuskoWriterEval.maxFalseFixRate * 100))
            }
            return out
        }
    }

    /// Every word boundary of every correct line is simulated on the text typed up to it (no earlier fix carried over: a
    /// correct line should need none). A line counts as a false fix when Automatic would change it at any boundary.
    static func evaluate(_ lines: [LuskoWriterCorpus.Line], options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking,
                         engine: LuskoWriterCompleting?) -> Report {
        var report = Report()
        report.engineUsed = engine != nil && options.useModel
        for line in lines where line.category == "correct" {
            report.lines += 1
            var prefix = ""
            var changed = false
            for character in line.text {
                prefix.append(character)
                guard isBoundary(String(character)), finishedWord(in: prefix) != nil else { continue }
                report.boundaries += 1
                switch plan(line: prefix, spell: spell, options: options) {
                case .nothing, .skip:
                    break
                case .apply:
                    report.fixesByRules += 1
                    changed = true
                case .ask(let ask):
                    report.asks += 1
                    let modelMayRun = LuskoWriterModelPolicy.allowsModel(
                        sentenceWords: LuskoWriterModelPolicy.wordCountWithContext(in: ask.body), minimum: options.minModelWords)
                    let fix = modelMayRun && engine != nil ? pick(ask, engine: engine, options: options, spell: spell)
                                                             : confidentFix(ask, options: options, spell: spell)
                    if fix != nil {
                        report.asksAnswered += 1
                        changed = true
                    }
                }
                if changed { break }
            }
            if changed { report.falseFixes += 1; report.falseFixIDs.append(line.id) }
        }
        return report
    }

    /// No model for this word (a short sentence, no engine): the checker's guess that clearly beats the others, if there is
    /// one, through the same guards. Nil leaves the word alone.
    static func confidentFix(_ ask: Ask, options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking) -> Fix? {
        // A word the checker accepts is changed by the model alone (10-26).
        guard !ask.contextual else { return nil }
        guard let guess = LuskoWriterSpelling.confidentGuess(for: ask.word.text, among: ask.options),
              let index = ask.options.firstIndex(of: guess) else { return nil }
        return resolve(ask, choice: index, options: options, spell: spell)
    }

    /// Asks J1 for the pick and resolves it through the guards. Nil when there is no engine, no answer, or a refused edit.
    static func pick(_ ask: Ask, engine: LuskoWriterCompleting?, options: LuskoWriterPipelineOptions,
                     spell: LuskoWriterSpellChecking) -> Fix? {
        guard let engine, options.useModel, let request = LuskoWriterPrompt.pickRequest(
            sentence: ask.body, wordRange: ask.word.range, options: ask.options, keepsLast: ask.contextual) else { return nil }
        guard case .text(let answer) = engine.complete(request, timeout: pickTimeout),
              let index = LuskoWriterPrompt.parsePick(answer, optionCount: ask.options.count) else { return nil }
        return resolve(ask, choice: index, options: options, spell: spell)
    }

    /// WPW-7 delta (G11): like `pick`, but the text and the key count are read before and after the model job and the result is
    /// dropped when either moved. `snapshot` is the live shadow in the app and a scripted one in the test, whose engine moves it
    /// during the call to stand for time passing.
    struct PickOutcome: Equatable {
        var fix: Fix?
        var skip: LuskoWriterAutoSkip?
        /// A model job was really sent (the A4 counter counts these).
        var modelCalled = false
    }

    static func pickGuarded(_ ask: Ask, engine: LuskoWriterCompleting?, options: LuskoWriterPipelineOptions,
                            spell: LuskoWriterSpellChecking, snapshot: () -> LuskoWriterStaleSnapshot) -> PickOutcome {
        guard let engine, options.useModel, let request = LuskoWriterPrompt.pickRequest(
            sentence: ask.body, wordRange: ask.word.range, options: ask.options, keepsLast: ask.contextual) else { return PickOutcome() }
        let started = snapshot()
        let reply = engine.complete(request, timeout: pickTimeout)
        if let stale = LuskoWriterStaleGuard.verdict(started: started, finished: snapshot()) {
            return PickOutcome(fix: nil, skip: stale, modelCalled: true)
        }
        guard case .text(let answer) = reply, let index = LuskoWriterPrompt.parsePick(answer, optionCount: ask.options.count) else {
            return PickOutcome(fix: nil, skip: nil, modelCalled: true)
        }
        return PickOutcome(fix: resolve(ask, choice: index, options: options, spell: spell), skip: nil, modelCalled: true)
    }

    static func render(_ r: Report) -> String {
        func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "n/a" : String(format: "%.1f%%", locale: LuskoWriterFormat.posix, Double(a) * 100 / Double(b)) }
        var out = ["AUTOMATIC mode, synthetic corpus: \(r.lines) correct lines, \(r.boundaries) word boundaries, engine \(r.engineUsed ? "model" : "rules only")"]
        out.append("  false fixes:     \(r.falseFixes)/\(r.lines) correct lines = \(pct(r.falseFixes, r.lines))  (threshold \(Int(LuskoWriterEval.maxFalseFixRate * 100))%)")
        if !r.falseFixIDs.isEmpty { out.append("    changed: \(r.falseFixIDs.joined(separator: ", "))") }
        out.append("  word fixes:      \(r.fixesByRules) by rules; \(r.asksAnswered)/\(r.asks) questions answered by the model")
        return out.joined(separator: "\n")
    }
}
