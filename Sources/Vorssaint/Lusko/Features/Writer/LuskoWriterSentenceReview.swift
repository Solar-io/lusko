// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure, SENTENCE REVIEW (STRIKE_INPUT_LAYER_REVIEW.md Addendum 3; the maintainer, 2026-10-26). PURE and TEST-LINKED. The
// primary Automatic mechanism: nothing is written while a word is being typed. A finished sentence (`.?!` and a space, Return, or a pause)
// is READ FROM THE FIELD, the model proposes one corrected sentence under the L2 guards, and ONE write replaces the span that changed.
//
//   trigger --> target (the sentence, read from the field's own text) --> review (rules, then the model, then the guards)
//           --> span (the one contiguous stretch that changed) --> write transaction (re-read, hold keys, AX range, caret back, read back)
//
// Apple's checker and the typo table are only hints and the fallback: they run first (deterministic, instant), the model reviews what is
// left, and when the engine is cold or down the rules result is what ships. Nothing here logs text.

import Foundation

enum LuskoWriterAutomaticMode: String, Equatable, CaseIterable {
    /// Review a finished sentence (default). Nothing is written while a word is being typed; Return is never held.
    case sentence
    /// The earlier per-word mechanism (instant fixes at the word boundary, the Return hold, T2). Kept in the code, off by default.
    case word
}

enum LuskoWriterReviewTrigger: String, Equatable {
    /// `.?!` followed by a space.
    case punctuation
    /// Return was pressed.
    case returnKey
    /// Typing paused with three or more words since the last review.
    case pause
}

/// The sentence a review works on, in the field's own text.
struct LuskoWriterReviewTarget: Equatable {
    /// The sentence as the field holds it (leading spaces dropped, trailing spaces dropped, its end mark kept).
    var text: String
    /// UTF-16 offset of `text` inside the text before the caret that was read.
    var start: Int
    /// Up to `LuskoWriterL2.contextCharacters` of the text before it: DATA for the model, never edited.
    var preceding: String
    var finished: Bool
}

/// One contiguous change: replace `old` at `range` (UTF-16, inside the sentence) with `new`.
struct LuskoWriterReviewSpan: Equatable {
    var range: Range<Int>
    var old: String
    var new: String
}

struct LuskoWriterReviewResult: Equatable {
    /// The sentence to ship (equals the target when nothing changed).
    var text: String
    var modelCalled: Bool
    /// Why the model's answer was refused, as a guard code (never text).
    var refusedBy: String?
    /// The engine was not used: the rules result is what ships.
    var rulesOnly: Bool
    /// L2 v2: the model's change is large (more than a quarter of the sentence's words): `text` is then the PROPOSAL, to be offered to the
    /// writer and not applied behind their back. `changedWords` counts the words that differ (no text).
    var offer = false
    var changedWords = 0
}

enum LuskoWriterSentenceReview {
    static let minimumWordsForPause = 3
    static let punctuationDebounce = 0.15
    /// Return waits this long so an app that sends has cleared the field before the review reads it (the stale guard then skips).
    static let returnDelay = 0.12
    /// A fix that has not landed this long after its trigger is dropped: text moving under the typist reads as a bug.
    static let dropAfter: TimeInterval = 2.0

    // MARK: 1. the target

    private static let endMarks: Set<Character> = [".", "?", "!"]

    /// The sentence to review in `before` (the field's text before the caret), or nil when there is nothing to review.
    ///
    /// * `punctuation` and `returnKey`: the last FINISHED sentence (ending `.?!`, or for Return the end of the last line). Text typed after
    ///   it (the start of the next sentence) is left alone.
    /// * `pause`: the unfinished sentence at the end when it holds three or more words, else the last finished one.
    static func target(in before: String, trigger: LuskoWriterReviewTrigger) -> LuskoWriterReviewTarget? {
        let chars = Array(before)
        guard !chars.isEmpty else { return nil }
        // A mark ends a sentence when whitespace follows it (or it is the last character); "3.5" and "e.g.x" do not.
        func isBoundaryMark(_ i: Int) -> Bool {
            guard endMarks.contains(chars[i]) else { return false }
            return i + 1 >= chars.count || chars[i + 1].isWhitespace
        }
        // Where the text ends once trailing whitespace is dropped.
        var textEnd = chars.count
        while textEnd > 0, chars[textEnd - 1].isWhitespace { textEnd -= 1 }
        guard textEnd > 0 else { return nil }
        let trailing = Array(chars[textEnd...])
        let endsWithNewline = trailing.contains { $0.isNewline }

        // The last finished sentence ends at the last boundary mark; the tail after it is the unfinished one.
        var lastMark: Int?
        var paragraphStart = 0
        var i = textEnd - 1
        while i >= 0 {
            if isBoundaryMark(i) { lastMark = i; break }
            if chars[i].isNewline { paragraphStart = i + 1; break }       // a paragraph break ends a sentence even without a mark
            i -= 1
        }
        let endIndex: Int
        let finished: Bool
        switch trigger {
        case .returnKey:
            // The Return has just ended the last line: its text is the sentence, mark or no mark.
            endIndex = textEnd
            finished = true
        case .punctuation:
            guard let mark = lastMark, mark + 1 <= textEnd else { return nil }
            endIndex = mark + 1
            finished = true
        case .pause:
            let tailStart = max((lastMark ?? -1) + 1, paragraphStart)
            // A pause in the middle of a word is not a finished word: the word under the caret is left out of the review (and out of
            // the write), so the letters still to come are never typed onto a fix.
            var tailEnd = textEnd
            if trailing.isEmpty {
                while tailEnd > tailStart, !chars[tailEnd - 1].isWhitespace, !endMarks.contains(chars[tailEnd - 1]) { tailEnd -= 1 }
                while tailEnd > tailStart, chars[tailEnd - 1].isWhitespace { tailEnd -= 1 }
            }
            let tailText = tailEnd > tailStart ? String(chars[tailStart..<tailEnd]) : ""
            if !endsWithNewline, LuskoWriterText.words(in: tailText).count >= minimumWordsForPause {
                endIndex = tailEnd
                finished = false
            } else if let mark = lastMark {
                endIndex = mark + 1
                finished = true
            } else {
                return nil
            }
        }
        // The sentence starts after the previous boundary mark or line break before endIndex.
        var start = endIndex - 1
        if finished, endIndex - 1 >= 0, endMarks.contains(chars[endIndex - 1]) { start = endIndex - 2 }
        while start >= 0 {
            if chars[start].isNewline { break }
            if isBoundaryMark(start) { break }
            start -= 1
        }
        var from = start + 1
        while from < endIndex, chars[from].isWhitespace { from += 1 }
        guard from < endIndex else { return nil }
        let sentence = String(chars[from..<endIndex])
        guard sentence.unicodeScalars.contains(where: { LuskoWriterText.isLetter($0) }) else { return nil }
        let startUnits = String(chars[0..<from]).utf16.count
        let preceding = String(String(chars[0..<from]).suffix(LuskoWriterL2.contextCharacters))
        return LuskoWriterReviewTarget(text: sentence, start: startUnits, preceding: preceding, finished: finished)
    }

    // MARK: 2. the span

    /// The one contiguous stretch between the sentence as it is and as it should be: everything that differs, widened to whole words at
    /// both ends so the replacement never starts or stops inside a word the model left alone. Nil when they are equal.
    static func span(from original: String, to fixed: String) -> LuskoWriterReviewSpan? {
        guard original != fixed else { return nil }
        let a = Array(original), b = Array(fixed)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        // Widen to word boundaries (a letter on both sides of the cut means the cut is inside a word).
        func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "\u{2019}" }
        while prefix > 0, prefix < a.count, isWordChar(a[prefix - 1]), isWordChar(a[prefix]) || (prefix < b.count && isWordChar(b[prefix])) { prefix -= 1 }
        // `b.count - suffix` can be 0 (the fixed text is all suffix, e.g. a dropped first word): then b has no letter before the cut.
        while suffix > 0, a.count - suffix > 0, isWordChar(a[a.count - suffix]),
              isWordChar(a[a.count - suffix - 1]) || (b.count - suffix > 0 && isWordChar(b[b.count - suffix - 1])) {
            suffix -= 1
        }
        let oldMid = String(a[prefix..<(a.count - suffix)])
        let newMid = String(b[prefix..<(b.count - suffix)])
        let lower = String(a[0..<prefix]).utf16.count
        return LuskoWriterReviewSpan(range: lower..<(lower + oldMid.utf16.count), old: oldMid, new: newMid)
    }

    // MARK: 2b. the red line

    /// One changed word (or short phrase) to draw the red line over: its place in the FIELD (UTF-16, absolute) and its text.
    struct LineSpan: Equatable {
        var range: NSRange
        var text: String
    }

    /// The places of the words a review changed, in the field, from the first letter to the last letter of each (a leading or trailing space an
    /// edit carries is not part of the line; a capital or a pure deletion has no line). `fieldStart` is where the sentence starts in the field.
    static func lineSpans(original: String, fixed: String, fieldStart: Int) -> [LineSpan] {
        // Any edit that changes letters (spelling, a word the model changed, a split or joined word); a capital or an end mark alone gets no line.
        let edits = (LuskoWriterAlignment.edits(from: original, to: fixed) ?? []).filter { $0.kind != .capital && $0.kind != .endMark && $0.kind != .comma }
        var out = [LineSpan]()
        for edit in edits {
            let range = LuskoWriterStrikeLine.newRange(of: edit, among: edits)
            let units = Array(edit.new.utf16)
            var lower = 0, upper = units.count
            while lower < upper, LuskoWriterStrikeSentence.isSpace(units[lower]) { lower += 1 }
            while upper > lower, LuskoWriterStrikeSentence.isSpace(units[upper - 1]) { upper -= 1 }
            guard upper > lower else { continue }
            let text = String(decoding: units[lower..<upper], as: UTF16.self)
            out.append(LineSpan(range: NSRange(location: fieldStart + range.lowerBound + lower, length: upper - lower), text: text))
        }
        return out
    }

    // MARK: 3. the review

    /// The rules pass (the typo table and the checker's settled guesses, plus capitals and the end mark when asked), then the model's L2
    /// review of what is left. Never throws; an engine that is missing, slow or wrong leaves the rules result.
    static func review(_ target: LuskoWriterReviewTarget, options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking,
                       engine: LuskoWriterCompleting?, useRulesFallback: Bool, timeout: TimeInterval, wordsOnly: Bool = false,
                       style: LuskoWriterReviewStyle? = nil,
                       now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> LuskoWriterReviewResult {
        var rulesOptions = options
        rulesOptions.useModel = false
        rulesOptions.bodyPass = false
        rulesOptions.finalSentenceOnly = false
        // A pause review is of a sentence still being typed (solar.io 12/05: "you can? Find that..."): it never adds an end mark.
        if !target.finished { rulesOptions.addMissing = .never }
        // With a model ready the rules are only the typo table: the model is the judge of everything else. Without one, the checker's settled
        // guesses ship too, but a capitalised word (a name, a product) is never swapped for one of them.
        let modelWillReview = engine != nil && options.useModel
        rulesOptions.forcedOnly = modelWillReview
        rulesOptions.protectNamesAtStart = true
        // `wordsOnly` (the "terminators and capitals" setting is off): the rules may change words, never capitals or the final mark.
        // A profile with its own instruction decides capitals and the end mark itself: the rules never touch them for that app.
        let wordsOnly = wordsOnly || style != nil
        func rulesText() -> String {
            let run = LuskoWriterPipeline.run(target.text, options: rulesOptions, spell: spell, engine: nil, now: now)
            guard wordsOnly else { return run.text }
            return LuskoWriterAlignment.apply(run.edits.filter { $0.kind.changesWords }, to: target.text)
        }
        let rules = (engine == nil || useRulesFallback) ? rulesText() : target.text
        guard let engine, options.useModel else {
            return LuskoWriterReviewResult(text: useRulesFallback ? rules : target.text, modelCalled: false, refusedBy: nil, rulesOnly: true)
        }
        // The model reviews the sentence without its final mark (kept as typed, outside the model's view).
        let mark = LuskoWriterText.trailingMark(of: rules).mark
        guard let body = LuskoWriterPipeline.bodyWindow(of: rules),
              let request = LuskoWriterL2.request(body: body.text, preceding: target.preceding, style: style) else {
            return LuskoWriterReviewResult(text: rules, modelCalled: false, refusedBy: "not-sent", rulesOnly: true)
        }
        guard case .text(let reply) = engine.complete(request, timeout: timeout) else {
            return LuskoWriterReviewResult(text: rules, modelCalled: true, refusedBy: "engine-failed", rulesOnly: true)
        }
        guard let parsed = LuskoWriterPrompt.parseSubstitute(reply) else {
            return LuskoWriterReviewResult(text: rules, modelCalled: true, refusedBy: "reply-frame", rulesOnly: true)
        }
        let candidate = body.text.contains("<") || body.text.contains(">") ? LuskoWriterL2.unescapeAngles(parsed) : parsed
        let context = LuskoWriterL2.guardContext(dialect: options.dialect, dictionary: options.dictionary, spell: spell)
        let reviewed = LuskoWriterL2.review(body: body.text, candidate: candidate, precedingText: target.preceding, mark: mark, context: context, style: style)
        let ns = rules as NSString
        var shipped = ns.substring(to: body.offset) + reviewed.text + ns.substring(from: body.offset + body.text.utf16.count)
        if !target.finished, LuskoWriterText.trailingMark(of: target.text).mark.isEmpty {
            let added = LuskoWriterText.trailingMark(of: shipped).range
            if !added.isEmpty { shipped = (shipped as NSString).replacingCharacters(in: NSRange(location: added.lowerBound, length: added.count), with: "") }
        }
        // Routing by size is judged on everything that would change in the sentence the person typed: the rules' fixes (the typo table runs
        // first) and the model's together. Four typos fixed by the table and two words by the model is six changed words, not two.
        let whole = LuskoWriterL2.changedWordCount(LuskoWriterAlignment.edits(from: target.text, to: shipped) ?? [])
        let route = LuskoWriterL2.routing(changedWords: whole, totalWords: LuskoWriterText.words(in: target.text).count)
        return LuskoWriterReviewResult(text: shipped, modelCalled: true, refusedBy: reviewed.refusedBy?.rawValue, rulesOnly: false,
                                       offer: LuskoWriterL2.mode == .loose && route == .offer && reviewed.refusedBy == nil && reviewed.changed,
                                       changedWords: whole)
    }

    /// The options a review runs its rules pass under: the person's dialect and dictionary, capitals and end marks only when the
    /// "terminators and capitals" setting is on, commas as set.
    static func options(settings: LuskoWriterSettings, env: LuskoWriterFlowEnvironment) -> LuskoWriterPipelineOptions {
        var options = LuskoWriterPipelineOptions()
        options.dialect = settings.dialect
        options.dictionary = env.dictionary
        options.revertedWords = env.revertedWords
        options.useModel = env.engineReady
        options.commas = settings.commas
        options.capitals = settings.t2Enabled
        options.addMissing = settings.t2Enabled ? .questionsOnly : .never
        options.bodyPass = false
        return options
    }
}
