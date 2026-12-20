// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3, §6). The orchestration: text in, a guarded Fix out.
//
//   1. spelling    NSSpellChecker (through the seam) finds misspellings and proposes guesses;
//                  forced corrections and single guesses apply, several guesses go to J1 (pick).
//   2. capitals    sentence starts and the pronoun I, by rules.
//   3. end mark    rules first; only an UNSURE verdict goes to J2 (label).
//   4. body pass   J3 proposes word-level substitutions; its output is parsed back into EDITS.
//   5. guards      every edit, from every source, goes through G1-G10 together. The model only ever
//                  contributes candidates; nothing it says is applied without passing the guards.
//
// FAIL-OPEN: an engine that is missing, slow, or wrong costs a job, never the text. Rules still run, and an
// edit the guards refuse is dropped. PURE and TEST-LINKED; the clock and the engine are injected.

import Foundation

struct LuskoWriterPipelineOptions {
    var dialect: LuskoWriterDialect = .enUS
    var dictionary = LuskoWriterDictionary()
    var revertedWords: Set<String> = []
    var protectQuotes = false
    var addMissing: LuskoWriterSentenceEnd.AddMissing = .questionsOnly
    /// Fix capitals at sentence starts and the pronoun I.
    var capitals = true
    /// Allow the engine at all (J1, J2, J3). False = rules only.
    var useModel = true
    /// J3. The Return path leaves this off (§5.2); Manual and the pause cache turn it on.
    var bodyPass = true
    /// Only edits in the final sentence (the Return and terminator triggers).
    var finalSentenceOnly = false
    /// Total time Writer may spend on model jobs for one run.
    var budget: TimeInterval = 3
    var pickTimeout: TimeInterval = 0.15
    var labelTimeout: TimeInterval = 0.15
    var bodyTimeout: TimeInterval = 3
    /// WPW-8 (spec 4): insert missing commas (introductory word, list, date, direct address). Off unless the person turns it on.
    var commas = false
    /// WPW-7 delta (spec 2.4): a sentence of fewer words than this gets rules only, no model job. 0 = no limit (the pipeline
    /// default, so the engine tests are unchanged); every live path sets `LuskoWriterModelPolicy.minSentenceWords`.
    var minModelWords = 0
    /// SENTENCE REVIEW: the rules may apply only the typo table (and the person's own entries); the checker's guesses are left to the model.
    /// Set while a model is ready to review the sentence (Apple is only a first pass, the model is the judge).
    var forcedOnly = false
    /// A capitalised word the checker flags is never replaced by one of its guesses, not even at a sentence start (a name such as Ornith is
    /// not a misspelling of Ornate). Set for the rules fallback of a review.
    var protectNamesAtStart = false
}

struct LuskoWriterJobRecord: Equatable {
    enum Kind: String, Equatable { case pick = "J1", label = "J2", substitute = "J3" }
    enum Outcome: Equatable {
        case ok
        case failed(LuskoWriterEngineFailure)
        /// The engine answered but the answer was unusable (not a listed option, unreadable label).
        case unreadable
        /// The job was never sent: out of budget, engine already known to be down, or the text cannot be offered.
        case skipped
    }
    var kind: Kind
    var seconds: TimeInterval
    var outcome: Outcome
}

struct LuskoWriterPipelineResult: Equatable {
    /// The fixed text; equals the input when nothing changed.
    var text: String
    /// Edits that were applied, against the input.
    var edits: [LuskoWriterEdit]
    /// Edits the guards refused, with the guard that did.
    var rejected: [LuskoWriterGuards.Rejection]
    /// Set when the guards refused the whole result.
    var refusedBy: LuskoWriterGuardID?
    var jobs: [LuskoWriterJobRecord]
    /// The J2 answer when one was asked for and readable: true = question.
    var labelAnswer: Bool?
    /// True when the engine was not usable at all for this run (rules-only result).
    var rulesOnly: Bool

    var changed: Bool { !edits.isEmpty }
}

enum LuskoWriterPipeline {
    /// Runs one text through the pipeline. Never throws; any engine problem leaves the rules-only result.
    static func run(_ original: String, options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking,
                    engine: LuskoWriterCompleting?, now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> LuskoWriterPipelineResult {
        let started = now()
        var context = guardContext(options: options, spell: spell)
        let floor = options.finalSentenceOnly ? (LuskoWriterText.finalSentence(of: original)?.range.lowerBound ?? 0) : 0
        var jobs = [LuskoWriterJobRecord]()
        // Spec 2.4: very short sentences are rules only. The count is the sentence being worked on (the final one on the
        // Return path, the whole text otherwise).
        // The words before the sentence (up to `contextCharacters`) count too: they are in the text J1 is shown.
        let sentenceWords = LuskoWriterModelPolicy.wordCount(of: original, from: max(0, floor - LuskoWriterModelPolicy.contextCharacters))
        var engineDown = engine == nil || !options.useModel || !LuskoWriterModelPolicy.allowsModel(sentenceWords: sentenceWords, minimum: options.minModelWords)

        func remaining() -> TimeInterval { options.budget - (now() - started) }
        /// Sends one job if there is budget left; records how it went.
        func send(_ kind: LuskoWriterJobRecord.Kind, _ request: LuskoWriterCompletionRequest?, timeout: TimeInterval) -> String? {
            let t0 = now()
            guard let engine, !engineDown, let request else {
                jobs.append(LuskoWriterJobRecord(kind: kind, seconds: 0, outcome: .skipped)); return nil
            }
            let allowed = min(timeout, remaining())
            guard allowed > 0.005 else {
                jobs.append(LuskoWriterJobRecord(kind: kind, seconds: 0, outcome: .skipped)); return nil
            }
            switch engine.complete(request, timeout: allowed) {
            case .text(let answer):
                jobs.append(LuskoWriterJobRecord(kind: kind, seconds: now() - t0, outcome: .ok))
                return answer
            case .failed(let why):
                if why == .unavailable { engineDown = true }
                jobs.append(LuskoWriterJobRecord(kind: kind, seconds: now() - t0, outcome: .failed(why)))
                return nil
            }
        }
        func markUnreadable(_ kind: LuskoWriterJobRecord.Kind) {
            if let i = jobs.lastIndex(where: { $0.kind == kind && $0.outcome == .ok }) { jobs[i].outcome = .unreadable }
        }

        var ruleEdits = [LuskoWriterEdit]()

        // 1. spelling ---------------------------------------------------------------------------------
        for candidate in LuskoWriterSpelling.candidates(in: original, checker: spell, dialect: options.dialect,
                                                         dictionary: options.dictionary, protectQuotes: options.protectQuotes,
                                                         protectNamesAtStart: options.protectNamesAtStart)
        where candidate.range.lowerBound >= floor {
            if options.forcedOnly, case .forced = candidate.action {} else if options.forcedOnly { continue }
            switch candidate.action {
            case .forced(let to), .single(let to):
                if case .forced = candidate.action { context.forcedRanges.insert(candidate.range) }
                ruleEdits.append(LuskoWriterEdit(range: candidate.range, old: candidate.word, new: to, kind: .spelling))
            case .choose(let options3):
                var chosen: String?
                if let answer = send(.pick, LuskoWriterPrompt.pickRequest(sentence: original, wordRange: candidate.range,
                                                                           options: options3), timeout: options.pickTimeout) {
                    if let index = LuskoWriterPrompt.parsePick(answer, optionCount: options3.count), options3.indices.contains(index) {
                        chosen = options3[index]
                    } else { markUnreadable(.pick) }
                } else {
                    // No model answer (a short sentence, no engine, out of budget): a guess that clearly beats the rest settles it.
                    chosen = LuskoWriterSpelling.confidentGuess(for: candidate.word, among: options3)
                }
                if let chosen {
                    ruleEdits.append(LuskoWriterEdit(range: candidate.range, old: candidate.word, new: chosen, kind: .spelling))
                }
            case .noGuess, .contextual:
                // A real-word slip is the Automatic word path's to judge (the model, with a keep option), never the Return rules'.
                break
            }
        }

        // 2. capitals ---------------------------------------------------------------------------------
        let capitals = options.capitals ? capitalEdits(in: original, options: options, floor: floor) : []

        // 3. end mark ---------------------------------------------------------------------------------
        var endEdit: LuskoWriterEdit?
        var labelAnswer: Bool?
        if let sure = LuskoWriterSentenceEnd.proposal(for: original, addMissing: options.addMissing, applyUnsure: false) {
            endEdit = sure.edit
        } else if let sentence = LuskoWriterText.finalSentence(of: original), sentence.range.lowerBound >= floor,
                  LuskoWriterSentenceEnd.classify(sentence.text).confidence == .unsure,   // a typed ? or ! is `keep`, never unsure: no job
                  let answer = send(.label, LuskoWriterPrompt.labelRequest(sentence: sentence.text), timeout: options.labelTimeout) {
            if let isQuestion = LuskoWriterPrompt.parseLabel(answer) {
                labelAnswer = isQuestion
                if isQuestion { endEdit = questionEdit(for: original, sentence: sentence, addMissing: options.addMissing) }
            } else { markUnreadable(.label) }
        }

        // 4. body pass --------------------------------------------------------------------------------
        var modelEdits = [LuskoWriterEdit]()
        if options.bodyPass, let body = bodyWindow(of: original) {
            let request = LuskoWriterPrompt.substituteRequest(body: body.text, commas: options.commas)
            if let answer = send(.substitute, request, timeout: options.bodyTimeout) {
                if let candidate = LuskoWriterPrompt.parseSubstitute(answer) {
                    // The model's candidate is judged ON ITS OWN first: a rewrite, a leak, an unalignable answer is
                    // thrown away as a whole, and only the rules' edits survive.
                    let review = LuskoWriterGuards.review(original: body.text, candidate: candidate, context: context)
                    // `review.accepted` is empty whenever the whole candidate was refused (G7, alignment, a rewrite).
                    modelEdits = review.accepted
                        .filter { $0.kind != .endMark }                 // the pipeline owns the end mark
                        .map { edit in
                            var shifted = edit
                            shifted.range = (edit.range.lowerBound + body.offset)..<(edit.range.upperBound + body.offset)
                            return shifted
                        }
                        .filter { $0.range.lowerBound >= floor }
                } else {
                    markUnreadable(.substitute)       // not exactly one <text></text> frame
                }
            }
        }

        // 5. merge, then judge everything together ------------------------------------------------------
        // A word that is both misspelled/confused and at a sentence start gets ONE edit that carries the capital (G4 allows
        // a capitalised replacement at a sentence start); a lone capital edit is added only where nothing else touches the word.
        var merged = [LuskoWriterEdit]()
        var consumed = Set<Int>()
        func absorbingCapital(_ edit: LuskoWriterEdit) -> LuskoWriterEdit {
            guard let cap = capitals.first(where: { $0.range == edit.range }), let first = edit.new.first, first.isLowercase else { return edit }
            consumed.insert(cap.range.lowerBound)
            var capitalised = edit
            capitalised.new = first.uppercased() + edit.new.dropFirst()
            return capitalised
        }
        merged += ruleEdits.map(absorbingCapital)
        for edit in modelEdits where !merged.contains(where: { overlaps($0.range, edit.range) }) { merged.append(absorbingCapital(edit)) }
        for cap in capitals where !consumed.contains(cap.range.lowerBound) && !merged.contains(where: { overlaps($0.range, cap.range) }) {
            merged.append(cap)
        }
        if let endEdit, !merged.contains(where: { overlaps($0.range, endEdit.range) }) { merged.append(endEdit) }
        merged.sort { $0.range.lowerBound < $1.range.lowerBound }

        let review = LuskoWriterGuards.review(original: original, edits: merged, context: context)
        let usable = engine != nil && options.useModel
        let rulesOnly = !usable || jobs.contains(where: { if case .failed(.unavailable) = $0.outcome { return true } else { return false } })
        return LuskoWriterPipelineResult(text: review.result, edits: review.accepted, rejected: review.rejected,
                                         refusedBy: review.noChange, jobs: jobs, labelAnswer: labelAnswer, rulesOnly: rulesOnly)
    }

    // MARK: pieces

    static func guardContext(options: LuskoWriterPipelineOptions, spell: LuskoWriterSpellChecking) -> LuskoWriterGuardContext {
        var context = LuskoWriterGuardContext()
        context.dialect = options.dialect
        context.dictionary = options.dictionary
        context.revertedWords = options.revertedWords
        context.protectQuotes = options.protectQuotes
        context.commasEnabled = options.commas
        context.guesses = { word in
            let length = (word as NSString).length
            return LuskoWriterSpelling.usableGuesses(spell.guesses(forRange: 0..<length, in: word, dialect: options.dialect), for: word)
        }
        context.isCorrect = { word, dialect in spell.isCorrect(word, dialect: dialect) }
        return context
    }

    /// The text J3 sees: leading/trailing whitespace and the final mark removed. `offset` maps its ranges back.
    static func bodyWindow(of text: String) -> (text: String, offset: Int)? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        var start = 0
        while start < ns.length, let u = Unicode.Scalar(ns.character(at: start)), u.properties.isWhitespace { start += 1 }
        var end = LuskoWriterText.contentEnd(of: text)
        let mark = LuskoWriterText.trailingMark(of: text)
        if !mark.mark.isEmpty { end = mark.range.lowerBound }
        while end > start, let u = Unicode.Scalar(ns.character(at: end - 1)), u.properties.isWhitespace { end -= 1 }
        guard end > start else { return nil }
        return (ns.substring(with: NSRange(location: start, length: end - start)), start)
    }

    /// Lower-case sentence starts and a bare `i`, `i'm`, `i'll`, `i've`, `i'd`. Protected words are never touched.
    static func capitalEdits(in text: String, options: LuskoWriterPipelineOptions, floor: Int) -> [LuskoWriterEdit] {
        let spans = LuskoWriterText.protectedSpans(in: text, dictionaryWords: options.dictionary.contentSet, protectQuotes: options.protectQuotes)
        var edits = [LuskoWriterEdit]()
        var seen = Set<Int>()
        func consider(_ word: LuskoWriterWord) {
            guard word.range.lowerBound >= floor, !seen.contains(word.range.lowerBound),
                  !LuskoWriterText.overlaps(word.range, spans), let first = word.text.first, first.isLowercase,
                  word.text.dropFirst().allSatisfy({ $0.isLowercase || $0 == "'" || $0 == "\u{2019}" }),
                  word.text.unicodeScalars.allSatisfy({ LuskoWriterText.isLetter($0) || LuskoWriterText.isApostrophe($0) }) else { return }
            seen.insert(word.range.lowerBound)
            edits.append(LuskoWriterEdit(range: word.range, old: word.text, new: first.uppercased() + word.text.dropFirst(), kind: .capital))
        }
        let words = LuskoWriterText.words(in: text)
        for word in words {
            let key = LuskoWriterDictionary.key(word.text)
            if key == "i" || key.hasPrefix("i'") { consider(word) }
            // (2026-10-26): a day of the week is always capitalised, wherever it stands ("friday" -> "Friday")
            if LuskoWriterTables.weekdayNames.contains(key) { consider(word) }
        }
        for sentence in LuskoWriterText.sentences(in: text) where LuskoWriterText.hasLetters(sentence.text) {
            if let word = words.first(where: { $0.range.lowerBound >= sentence.range.lowerBound }), word.range.lowerBound < sentence.range.upperBound,
               LuskoWriterGuards.isSentenceStart(text, at: word.range.lowerBound) {
                consider(word)
            }
        }
        return edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The edit that makes the final sentence end in `?`, or nil when it already does (or is not ours to punctuate).
    static func questionEdit(for text: String, sentence: LuskoWriterSentence,
                             addMissing: LuskoWriterSentenceEnd.AddMissing) -> LuskoWriterEdit? {
        if let last = sentence.text.unicodeScalars.last, [")", "]", "\"", "\u{201D}", "'", "\u{2019}"].contains(last) { return nil }
        let (mark, markRange) = LuskoWriterText.trailingMark(of: sentence.text)
        let base = sentence.range.lowerBound
        switch mark {
        case ".":
            return LuskoWriterEdit(range: (base + markRange.lowerBound)..<(base + markRange.upperBound), old: ".", new: "?", kind: .endMark)
        case "":
            guard addMissing != .never else { return nil }
            let at = base + markRange.lowerBound
            return LuskoWriterEdit(range: at..<at, old: "", new: "?", kind: .endMark)
        default:
            return nil
        }
    }

    private static func overlaps(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
        if a.isEmpty && b.isEmpty { return a.lowerBound == b.lowerBound }
        if a.isEmpty { return a.lowerBound > b.lowerBound && a.lowerBound < b.upperBound }
        if b.isEmpty { return b.lowerBound > a.lowerBound && b.lowerBound < a.upperBound }
        return a.lowerBound < b.upperBound && b.lowerBound < a.upperBound
    }
}
