// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §6). Edits, alignment, and guards G1-G10.
//
// PURE and TEST-LINKED. A fix is a list of EDITS against the input, never a free rewrite.
// Model text is parsed back into edits by token alignment, and every edit has to pass every
// per-edit guard; the surviving edits are then checked as a whole. Each guard is a separate,
// named predicate (true = passes) so a test can pin it on its own.

import Foundation

// MARK: - edits

struct LuskoWriterEdit: Equatable {
    enum Kind: String, Equatable, CaseIterable {
        case spelling, confusable, contraction, capital, endMark, other
        /// WPW-8 (spec 4): a comma inserted after a word. Off unless the person turns commas on.
        case comma
        /// Strike L2 (minor grammar, model path only): see LuskoWriterL2. Never produced outside L2 mode.
        case article, agreement, inflection, duplicate, spacing
        /// Kinds that change a word (as opposed to a capital or the final mark).
        var changesWords: Bool {
            switch self {
            case .spelling, .confusable, .contraction, .article, .agreement, .inflection, .duplicate, .spacing: return true
            default: return false
            }
        }
        /// Kinds that edit the middle of a line and so need the buffer verified against Accessibility before they are written
        /// (a word change, or a comma), and that make a Return hold for a second press when "ask when words change" is set.
        var editsMidLine: Bool { changesWords || self == .comma }
    }
    /// UTF-16 range in the original text. Empty for an insertion.
    var range: Range<Int>
    var old: String
    var new: String
    var kind: Kind
}

enum LuskoWriterGuardID: String, Equatable, CaseIterable {
    case g1 = "G1", g2 = "G2", g3 = "G3", g4 = "G4", g5 = "G5"
    case g6 = "G6", g7 = "G7", g8 = "G8", g9 = "G9", g10 = "G10"
    /// WPW-7 delta (spec 2.3): a model result is dropped when the text changed, or a key arrived, while it was computed.
    case g11 = "G11"
    /// WPW-8 (spec 4): the comma rule's budget, a sentence's few commas.
    case g12 = "G12"
    case alignment = "ALIGN"
    /// Strike L2 reason codes (LuskoWriterL2). Each L2 edit kind has its own rule and code.
    case l2Unlisted = "L2-unlisted", l2Spelling = "L2-spelling", l2Article = "L2-article", l2Agreement = "L2-agreement"
    case l2Inflection = "L2-inflection", l2Confusable = "L2-confusable", l2Duplicate = "L2-duplicate", l2Spacing = "L2-spacing"
    case l2Budget = "L2-budget", l2Negation = "L2-negation", l2Number = "L2-number", l2Name = "L2-name", l2Question = "L2-question"
    case l2Echo = "L2-echo", l2Structure = "L2-structure"
    /// L2 v2 (loose): a protected span did not survive; the answer shares too little with the input (runaway, hijack, wrong length).
    case l2Protected = "L2-protected", l2Overlap = "L2-overlap"
}

/// Everything the guards need to know that is not in the text itself.
struct LuskoWriterGuardContext {
    var dialect: LuskoWriterDialect = .enUS
    var dictionary = LuskoWriterDictionary()
    /// Spell-checker guesses for a word, in the selected dialect.
    var guesses: (String) -> [String] = { _ in [] }
    /// Whether `word` spells correctly in the given dialect.
    var isCorrect: (String, LuskoWriterDialect) -> Bool = { _, _ in true }
    /// Keys of words the MODEL was asked to judge although the checker accepts them alone (`form` for `from`): the "old word is a
    /// real word" refusals in G1 do not apply to those, and only those.
    var modelJudged: Set<String> = []
    /// Words whose fix the user reverted this session.
    var revertedWords: Set<String> = []
    var protectQuotes = false
    /// WPW-8: comma insertion is allowed (the setting). Off, every comma edit is refused by G1.
    var commasEnabled = false
    /// Strike L2: judge edits by the L2 kinds and rules (LuskoWriterL2) instead of G1's spelling-on-checker-flags path, and
    /// skip the per-sentence G2 budget (the L2 budget is "at most 3 changed words", checked by LuskoWriterL2).
    var l2 = false
    /// G3 length window. The Return path keeps 0.9-1.1; L2 uses 0.85-1.15.
    var lengthRatio: ClosedRange<Double> = 0.9...1.1
    /// Ranges of the typo table's edits (forced corrections: deterministic, one word each). G2's word budget and G3's length window were
    /// written for model rewrites and do not apply to them (guard audit D3/D4).
    var forcedRanges: Set<Range<Int>> = []
}

// MARK: - tables (G1)

enum LuskoWriterTables {
    /// `from` (lower case, no apostrophe) -> `to` exactly as it must be written.
    static let contractions: [String: String] = [
        "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "cant": "can't", "wont": "won't",
        "wouldnt": "wouldn't", "couldnt": "couldn't", "shouldnt": "shouldn't", "isnt": "isn't",
        "arent": "aren't", "wasnt": "wasn't", "werent": "weren't", "havent": "haven't",
        "hasnt": "hasn't", "hadnt": "hadn't", "im": "I'm", "ive": "I've", "thats": "that's",
        "whats": "what's", "youre": "you're", "theyre": "they're", "itll": "it'll",
        "thatll": "that'll", "youll": "you'll", "theyll": "they'll", "wouldve": "would've",
        "couldve": "could've", "shouldve": "should've", "heres": "here's", "theres": "there's",
    ]

    /// Days of the week (lower case). The only proper nouns G1 lets a capital fix reach mid-sentence.
    static let weekdayNames: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

    /// Real words people confuse. A confusable edit swaps two members of one group.
    static let confusableGroups: [[String]] = [
        ["its", "it's"], ["wether", "whether", "weather"], ["then", "than"],
        ["there", "their", "they're"], ["your", "you're"], ["loose", "lose"],
        ["affect", "effect"], ["to", "too"], ["whose", "who's"], ["accept", "except"],
        ["lets", "let's"],
    ]

    static func isConfusablePair(_ a: String, _ b: String) -> Bool {
        let x = LuskoWriterDictionary.key(a), y = LuskoWriterDictionary.key(b)
        guard x != y else { return false }
        return confusableGroups.contains { $0.contains(x) && $0.contains(y) }
    }

    static func isContraction(old: String, new: String) -> Bool {
        guard let target = contractions[LuskoWriterDictionary.key(old)] else { return false }
        return LuskoWriterDictionary.key(new) == LuskoWriterDictionary.key(target)
    }

    static let assistantOpeners = ["sure", "here", "certainly", "of course", "okay,", "ok,", "i'm sorry", "i am sorry",
                                   "as an ai", "sorry,", "absolutely", "corrected", "fixed"]

    /// Spelling variants that differ only between US and UK. Used with the spell checker so a
    /// real typo (`advize`) is not mistaken for a variant.
    static func dialectKey(_ word: String) -> String {
        var w = LuskoWriterDictionary.key(word)
        let suffixes: [(String, String)] = [("isation", "ization"), ("ising", "izing"), ("ised", "ized"),
                                            ("ises", "izes"), ("ise", "ize"), ("yse", "yze"), ("ysing", "yzing"),
                                            ("ysed", "yzed"), ("elling", "eling"), ("elled", "eled"),
                                            ("tre", "ter"), ("ence", "ense")]
        for (from, to) in suffixes where w.hasSuffix(from) {
            w = String(w.dropLast(from.count)) + to
            break
        }
        // -our -> -or, also before a suffix (colourful, favourite)
        if let range = w.range(of: "our", options: .backwards), w.count > 4 {
            w.replaceSubrange(range, with: "or")
        }
        return w
    }
}

// MARK: - alignment

enum LuskoWriterAlignment {
    private struct Token {
        var text: String
        var start: Int
        var end: Int
    }

    private static func tokens(_ text: String) -> [Token] {
        let scan = LuskoWriterText.Scan(text)
        let n = scan.scalars.count
        var result = [Token]()
        var i = 0
        func emit(_ lo: Int, _ hi: Int) {
            let r = scan.range(lo, hi)
            result.append(Token(text: LuskoWriterText.substring(text, r), start: r.lowerBound, end: r.upperBound))
        }
        while i < n {
            let s = scan.scalars[i]
            if LuskoWriterText.isWordScalar(s) {
                var j = i + 1
                while j < n {
                    let c = scan.scalars[j]
                    if LuskoWriterText.isWordScalar(c) { j += 1; continue }
                    if LuskoWriterText.isApostrophe(c), j + 1 < n, LuskoWriterText.isLetter(scan.scalars[j - 1]),
                       LuskoWriterText.isLetter(scan.scalars[j + 1]) { j += 1; continue }
                    break
                }
                emit(i, j); i = j
            } else if s.properties.isWhitespace {
                var j = i + 1
                while j < n, scan.scalars[j].properties.isWhitespace { j += 1 }
                emit(i, j); i = j
            } else {
                var j = i + 1
                while j < n, !LuskoWriterText.isWordScalar(scan.scalars[j]), !scan.scalars[j].properties.isWhitespace { j += 1 }
                emit(i, j); i = j
            }
        }
        return result
    }

    static let maxCells = 1_000_000

    /// Edits that turn `original` into `candidate`, or nil when the texts differ too much to align.
    static func edits(from original: String, to candidate: String) -> [LuskoWriterEdit]? {
        if original == candidate { return [] }
        let a = tokens(original), b = tokens(candidate)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix].text == b[prefix].text { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix].text == b[b.count - 1 - suffix].text { suffix += 1 }
        let am = Array(a[prefix..<(a.count - suffix)]), bm = Array(b[prefix..<(b.count - suffix)])
        guard am.count * bm.count <= maxCells else { return nil }

        // LCS table over the differing middle
        let rows = am.count, cols = bm.count
        var table = [[Int]](repeating: [Int](repeating: 0, count: cols + 1), count: rows + 1)
        if rows > 0, cols > 0 {
            for i in stride(from: rows - 1, through: 0, by: -1) {
                for j in stride(from: cols - 1, through: 0, by: -1) {
                    table[i][j] = am[i].text == bm[j].text ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        // walk it into hunks
        var hunks = [Hunk]()
        var i = 0, j = 0
        var curOld = [Token](), curNew = [Token]()
        let anchorBase = a.isEmpty ? 0 : (prefix < a.count ? a[prefix].start : a[a.count - 1].end)
        var anchor = anchorBase
        func flush() {
            if !curOld.isEmpty || !curNew.isEmpty { hunks.append((curOld, curNew, anchor)) }
            curOld = []; curNew = []
        }
        while i < rows || j < cols {
            if i < rows, j < cols, am[i].text == bm[j].text {
                flush()
                i += 1; j += 1
                anchor = i < rows ? am[i].start : (suffix > 0 ? a[a.count - suffix].start : (a.last?.end ?? 0))
            } else if j < cols, i == rows || table[i][j + 1] >= table[i + 1][j] {
                if curOld.isEmpty && curNew.isEmpty {
                    anchor = i < rows ? am[i].start : (suffix > 0 ? a[a.count - suffix].start : (a.last?.end ?? 0))
                }
                curNew.append(bm[j]); j += 1
            } else {
                if curOld.isEmpty && curNew.isEmpty { anchor = am[i].start }
                curOld.append(am[i]); i += 1
            }
        }
        flush()

        let contentEnd = LuskoWriterText.contentEnd(of: original)
        hunks = hunks.flatMap { splitTrailingMark($0, contentEnd: contentEnd) }
        return hunks.map { hunk in
            let oldText = hunk.oldTokens.map { $0.text }.joined()
            let newText = hunk.newTokens.map { $0.text }.joined()
            let lower = hunk.oldTokens.first?.start ?? hunk.anchor
            let upper = hunk.oldTokens.last?.end ?? hunk.anchor
            let range = lower..<upper
            return LuskoWriterEdit(range: range, old: oldText, new: newText,
                                   kind: classify(old: oldText, new: newText, range: range, contentEnd: contentEnd))
        }
    }

    private typealias Hunk = (oldTokens: [Token], newTokens: [Token], anchor: Int)

    /// A model that fixes a word and the final mark in one go ("correct" -> "Correct?") produces
    /// ONE hunk, because the mark touches the word. Split the mark off so each gets its own guard.
    private static func splitTrailingMark(_ hunk: Hunk, contentEnd: Int) -> [Hunk] {
        let isMark: (Token) -> Bool = { t in !t.text.isEmpty && t.text.unicodeScalars.allSatisfy { [".", "?", "!"].contains($0) } }
        guard hunk.newTokens.count >= 2, let lastNew = hunk.newTokens.last, isMark(lastNew) else { return [hunk] }
        let reachesEnd = (hunk.oldTokens.last?.end ?? hunk.anchor) >= contentEnd
        guard reachesEnd else { return [hunk] }
        var oldHead = hunk.oldTokens
        var oldTail = [Token]()
        if let lastOld = oldHead.last, isMark(lastOld) { oldTail = [oldHead.removeLast()] }
        let head: Hunk = (oldHead, Array(hunk.newTokens.dropLast()), hunk.anchor)
        let tailAnchor = oldTail.first?.start ?? (oldHead.last?.end ?? hunk.anchor)
        let tail: Hunk = (oldTail, [lastNew], tailAnchor)
        if head.oldTokens.isEmpty && head.newTokens.isEmpty { return [tail] }
        return [head, tail]
    }

    static func classify(old: String, new: String, range: Range<Int>, contentEnd: Int) -> LuskoWriterEdit.Kind {
        // WPW-8: an insertion of exactly one comma.
        if old.isEmpty, new == "," { return .comma }
        let marks: Set<Unicode.Scalar> = [".", "?", "!"]
        let isMarkOnly: (String) -> Bool = { $0.unicodeScalars.allSatisfy { marks.contains($0) } }
        if isMarkOnly(old), isMarkOnly(new), !new.isEmpty, range.upperBound >= contentEnd { return .endMark }

        let oldWords = LuskoWriterText.words(in: old), newWords = LuskoWriterText.words(in: new)
        let isSingleWord: (String, [LuskoWriterWord]) -> Bool = { text, words in
            words.count == 1 && words[0].text == text
        }
        guard isSingleWord(old, oldWords), isSingleWord(new, newWords) else { return .other }

        let o = old.replacingOccurrences(of: "\u{2019}", with: "'"), n = new.replacingOccurrences(of: "\u{2019}", with: "'")
        if o != n, o.lowercased() == n.lowercased() {
            // case-only change: only "lower-case first letter -> upper-case first letter" is a capital
            guard let first = o.first, let nFirst = n.first, first.isLowercase, nFirst.isUppercase,
                  o.dropFirst() == n.dropFirst() else { return .other }
            return .capital
        }
        if LuskoWriterTables.isContraction(old: o, new: n) { return .contraction }
        if LuskoWriterTables.isConfusablePair(o, n) { return .confusable }
        return .spelling
    }

    static func apply(_ edits: [LuskoWriterEdit], to text: String) -> String {
        var result = text as NSString
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            guard edit.range.lowerBound >= 0, edit.range.upperBound <= result.length else { continue }
            result = result.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.new) as NSString
        }
        return result as String
    }
}

// MARK: - guards

enum LuskoWriterGuards {
    // G1: only allowed edit kinds, each verified rather than trusted.
    static func g1AllowedKind(_ edit: LuskoWriterEdit, original: String, context: LuskoWriterGuardContext) -> Bool {
        switch edit.kind {
        case .other:
            return false
        case .article, .agreement, .inflection, .duplicate, .spacing:
            // Strike L2 kinds are judged only in L2 mode (LuskoWriterL2.judge). On the Return path they are never allowed.
            return false
        case .spelling:
            // Two words run together ("Thisis" -> "This is"): the new text is the old letters cut in two at one space.
            let split = isSplit(edit.old, into: edit.new)
            guard isSingleWord(edit.old), isSingleWord(edit.new) || split else { return false }
            if let forced = context.dictionary.forcedCorrection(for: edit.old) {
                return LuskoWriterDictionary.key(forced) == LuskoWriterDictionary.key(edit.new)
            }
            let judged = context.modelJudged.contains(LuskoWriterDictionary.key(edit.old))
            guard judged || !context.isCorrect(edit.old, context.dialect) else { return false }
            // Identity: a word that is a real word once capitalised (a name, a day: "friday") is not a misspelling, and
            // replacing it with another word is a substitution. Refused even when the checker offers it as a guess.
            // "im" -> "I'm" is the same word with its apostrophe, not a substitution, so the table's contractions are exempt.
            guard judged || LuskoWriterTables.isContraction(old: edit.old, new: edit.new)
                    || !context.isCorrect(capitalised(edit.old), context.dialect) else { return false }
            // Sanity: a fix stays close to the word it replaces (an abbreviation like plz -> please is still allowed).
            guard editDistance(LuskoWriterDictionary.key(edit.old), LuskoWriterDictionary.key(edit.new))
                    <= max(4, LuskoWriterDictionary.key(edit.old).count) else { return false }
            return judged || split || context.guesses(edit.old).contains { LuskoWriterDictionary.key($0) == LuskoWriterDictionary.key(edit.new) }
        case .confusable:
            return LuskoWriterTables.isConfusablePair(edit.old, edit.new)
        case .contraction:
            return LuskoWriterTables.isContraction(old: edit.old, new: edit.new)
        case .capital:
            guard let first = edit.old.first, let nFirst = edit.new.first, first.isLowercase, nFirst.isUppercase,
                  edit.old.dropFirst() == edit.new.dropFirst() else { return false }
            let lower = LuskoWriterDictionary.key(edit.old)
            if lower == "i" || lower.hasPrefix("i'") { return true }
            // Narrow proper-noun rule (2026-10-26): a day of the week is always capitalised.
            if LuskoWriterTables.weekdayNames.contains(lower) { return true }
            return isSentenceStart(original, at: edit.range.lowerBound)
        case .endMark:
            return edit.new.unicodeScalars.allSatisfy { [".", "?"].contains($0) } && !edit.new.isEmpty
        case .comma:
            return context.commasEnabled && edit.old.isEmpty && edit.new == "," && edit.range.isEmpty
                && commaPositionIsClear(original, at: edit.range.lowerBound)
        }
    }

    /// The comma rule: a comma goes right after a letter or a number, before exactly one space and then a word, a number or
    /// an opening quote. Never next to other punctuation, never before the end of the text or a line break (that would be
    /// "how the sentence ends"), never beside an existing comma.
    static func commaPositionIsClear(_ text: String, at offset: Int) -> Bool {
        let scan = LuskoWriterText.Scan(text)
        guard let index = scan.offsets.firstIndex(of: offset), index > 0, index + 1 < scan.scalars.count else { return false }
        let before = scan.scalars[index - 1], at = scan.scalars[index], after = scan.scalars[index + 1]
        guard LuskoWriterText.isLetter(before) || before.properties.numericType != nil, at == " " else { return false }
        return LuskoWriterText.isLetter(after) || after.properties.numericType != nil || after == "\"" || after == "\u{201C}"
    }

    /// The most commas Strike inserts in one sentence: a quarter of its words, at least two.
    static func commaLimit(_ original: String) -> Int {
        let words = LuskoWriterText.words(in: original).count
        return max(2, Int((Double(words) * 0.25).rounded(.up)))
    }

    // G2: word edits per sentence stay small.
    static func g2EditBudget(_ edits: [LuskoWriterEdit], original: String) -> Bool {
        let wordEdits = edits.filter { $0.kind != .capital && $0.kind != .endMark && $0.kind != .comma }.count
        return wordEdits <= wordEditLimit(original)
    }

    /// `max(2, ceil(words * 0.2))`
    static func wordEditLimit(_ original: String) -> Int {
        let words = LuskoWriterText.words(in: original).count
        return max(2, Int((Double(words) * 0.2).rounded(.up)))
    }

    // G3: length ratio of the result stays within 0.9-1.1 for text over 20 characters.
    static func g3LengthRatio(original: String, result: String, bounds: ClosedRange<Double> = 0.9...1.1) -> Bool {
        let before = original.utf16.count
        guard before > 20 else { return true }
        let ratio = Double(result.utf16.count) / Double(before)
        return bounds.contains(ratio)
    }

    // G4: case never changes except through the capital kind, and never goes lower. A word edit
    // may be capitalised in the same breath only at a sentence start or for the pronoun I.
    static func g4Case(_ edit: LuskoWriterEdit, original: String) -> Bool {
        switch edit.kind {
        case .capital:
            guard let first = edit.old.first, let nFirst = edit.new.first else { return false }
            return first.isLowercase && nFirst.isUppercase && edit.old.dropFirst() == edit.new.dropFirst()
        case .endMark:
            return true
        default:
            // A run-together word split in two keeps its letters and their case exactly.
            if edit.kind == .spelling, isSplit(edit.old, into: edit.new) { return true }
            let old = LuskoWriterCase.pattern(of: edit.old), new = LuskoWriterCase.pattern(of: edit.new)
            if old == new { return true }
            guard old == .lower, new == .capitalised else { return false }
            // "im" -> "I'm": the pronoun I is upper case by definition
            if edit.kind == .contraction, LuskoWriterDictionary.key(edit.new).hasPrefix("i'") { return true }
            return isSentenceStart(original, at: edit.range.lowerBound)
        }
    }

    // G5, per edit: an edit never overlaps a protected span.
    static func g5Edit(_ edit: LuskoWriterEdit, spans: [LuskoWriterSpan], text: String? = nil) -> Bool {
        if edit.kind == .comma {
            // An insertion inside a protected span, or right at its end (`user@example.com now`), would alter the span. A plain
            // number is the one span a comma may follow (`October 5, 2026`): `text` says whether the span is only digits.
            let at = edit.range.lowerBound
            return !spans.contains { span in
                guard at > span.range.lowerBound && at <= span.range.upperBound else { return false }
                if at == span.range.upperBound, let text,
                   LuskoWriterText.substring(text, span.range).unicodeScalars.allSatisfy({ $0.properties.numericType != nil }) { return false }
                return true
            }
        }
        return !LuskoWriterText.overlaps(edit.range, spans)
    }

    // G5, whole result: protected spans are byte-identical and in the same order.
    static func g5Result(original: String, result: String, context: LuskoWriterGuardContext) -> Bool {
        let dictionaryWords = context.dictionary.contentSet
        let before = LuskoWriterText.protectedSpans(in: original, dictionaryWords: dictionaryWords, protectQuotes: context.protectQuotes)
            .map { LuskoWriterText.substring(original, $0.range) }
        let after = LuskoWriterText.protectedSpans(in: result, dictionaryWords: dictionaryWords, protectQuotes: context.protectQuotes)
            .map { LuskoWriterText.substring(result, $0.range) }
        return before == after
    }

    // G6, per edit: new characters are letters, apostrophes, or the end mark only.
    /// `allowSpace`: L2 edits may insert or collapse a space (an article, a split word, a doubled space). The whole-result
    /// check in LuskoWriterL2 still refuses any new punctuation.
    static func g6Characters(_ edit: LuskoWriterEdit, allowSpace: Bool = false) -> Bool {
        edit.new.unicodeScalars.allSatisfy { s in
            if LuskoWriterText.isLetter(s) || LuskoWriterText.isApostrophe(s) { return true }
            if allowSpace, s == " " { return true }
            if s == " ", edit.kind == .spelling, isSplit(edit.old, into: edit.new) { return true }
            if edit.kind == .comma { return s == "," }
            return edit.kind == .endMark && (s == "." || s == "?")
        }
    }

    // G6, whole result: the newline count is unchanged.
    static func g6Newlines(original: String, result: String) -> Bool {
        newlineCount(original) == newlineCount(result)
    }

    // G7: the model output must not echo the delimiters or open like an assistant.
    static func g7Leakage(modelOutput: String, input: String) -> Bool {
        let out = modelOutput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if out.contains("<text>") || out.contains("</text>") { return false }
        let inLower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for opener in LuskoWriterTables.assistantOpeners where out.hasPrefix(opener) && !inLower.hasPrefix(opener) {
            return false
        }
        return true
    }

    // G8: end-mark edits. `.` -> `?`, or add a missing `.`/`?`. Never remove, never touch `?`,
    // `!` or an ellipsis, and only at the very end of the text.
    static func g8EndMark(_ edit: LuskoWriterEdit, original: String) -> Bool {
        guard edit.kind == .endMark else { return true }
        guard edit.range.lowerBound >= LuskoWriterText.trailingMark(of: original).range.lowerBound,
              edit.range.upperBound >= LuskoWriterText.contentEnd(of: original) else { return false }
        let existing = LuskoWriterText.trailingMark(of: original).mark
        switch (edit.old, edit.new) {
        case (".", "?"): return existing == "."
        case ("", "."), ("", "?"): return existing.isEmpty
        default: return false
        }
    }

    // G9: no spelling-class fix on a dictionary word or a word the user reverted this session.
    static func g9Reverted(_ edit: LuskoWriterEdit, context: LuskoWriterGuardContext) -> Bool {
        guard edit.kind.changesWords else { return true }
        let key = LuskoWriterDictionary.key(edit.old)
        return !context.revertedWords.contains(key) && !context.dictionary.contains(edit.old)
    }

    // G10: the new spelling is clean in the selected dialect, and is not a US/UK flip.
    static func g10Dialect(_ edit: LuskoWriterEdit, context: LuskoWriterGuardContext) -> Bool {
        guard edit.kind == .spelling else { return true }
        guard context.isCorrect(edit.new, context.dialect) else { return false }
        let other: LuskoWriterDialect = context.dialect == .enUS ? .enGB : .enUS
        let flips = LuskoWriterTables.dialectKey(edit.old) == LuskoWriterTables.dialectKey(edit.new)
            && LuskoWriterDictionary.key(edit.old) != LuskoWriterDictionary.key(edit.new)
            && context.isCorrect(edit.old, other) && !context.isCorrect(edit.old, context.dialect)
        return !flips
    }

    // MARK: review

    struct Rejection: Equatable {
        var edit: LuskoWriterEdit
        var guardID: LuskoWriterGuardID
    }

    struct Review: Equatable {
        var accepted: [LuskoWriterEdit]
        var rejected: [Rejection]
        var result: String
        /// Set when the whole result was refused (the text is returned unchanged).
        var noChange: LuskoWriterGuardID?
    }

    /// Run `candidate` (model output, or a rule-built string) against `original`.
    static func review(original: String, candidate: String, context: LuskoWriterGuardContext,
                       checkModelLeakage: Bool = true) -> Review {
        func refuse(_ id: LuskoWriterGuardID, _ rejected: [Rejection] = []) -> Review {
            Review(accepted: [], rejected: rejected, result: original, noChange: id)
        }
        if checkModelLeakage, !g7Leakage(modelOutput: candidate, input: original) { return refuse(.g7) }
        guard let edits = LuskoWriterAlignment.edits(from: original, to: candidate) else { return refuse(.alignment) }
        return review(original: original, edits: edits, context: context)
    }

    static func review(original: String, edits: [LuskoWriterEdit], context: LuskoWriterGuardContext) -> Review {
        let spans = LuskoWriterText.protectedSpans(in: original, dictionaryWords: context.dictionary.contentSet,
                                                   protectQuotes: context.protectQuotes)
        var accepted = [LuskoWriterEdit]()
        var rejected = [Rejection]()
        for edit in edits {
            var failed: LuskoWriterGuardID?
            var judged = edit
            if context.l2 {
                // Strike L2: the kind is decided by LuskoWriterL2's shape and rule, not by the Return-path classifier.
                (judged, failed) = LuskoWriterL2.judge(edit, original: original, context: context)
            } else if !g1AllowedKind(edit, original: original, context: context) {
                failed = .g1
            }
            if failed == nil {
                if !g4Case(judged, original: original) { failed = .g4 }
                else if !g5Edit(judged, spans: spans, text: original) { failed = .g5 }
                else if !g6Characters(judged, allowSpace: context.l2) { failed = .g6 }
                else if !g8EndMark(judged, original: original) { failed = .g8 }
                else if !g9Reverted(judged, context: context) { failed = .g9 }
                else if !g10Dialect(judged, context: context) { failed = .g10 }
            }
            if let failed { rejected.append(Rejection(edit: judged, guardID: failed)) } else { accepted.append(judged) }
        }
        // A candidate whose rejected word edits alone overrun the budget is a rewrite. Its stray end mark or capital is not
        // trusted either. A rejected structural edit (a deleted or inserted word, G1) is dropped on its own, as §6 says: the
        // remaining edits are still checked one by one against G2-G6 and applied to the original text.
        // L2 drops per edit and enforces its own total (LuskoWriterL2), so this whole-candidate budget does not apply to it.
        let rejectedWordEdits = rejected.filter { $0.edit.kind != .capital && $0.edit.kind != .endMark && $0.edit.kind != .comma
            && !context.forcedRanges.contains($0.edit.range) }.count
        if !context.l2, rejectedWordEdits > wordEditLimit(original) {
            return Review(accepted: [], rejected: rejected + accepted.map { Rejection(edit: $0, guardID: .g2) },
                          result: original, noChange: .g2)
        }
        // A candidate that also adds or removes text is not trusted for its end mark (G8 ending churn): the appended
        // sentence's full stop is the typical case. Its word and capital edits still have to pass their own guards.
        if rejected.contains(where: { isStructural($0.edit) }) {
            rejected += accepted.filter { $0.kind == .endMark }.map { Rejection(edit: $0, guardID: .g1) }
            accepted.removeAll { $0.kind == .endMark }
        }
        // G12: a sentence gets only a few commas; past the budget none of them is trusted.
        if accepted.filter({ $0.kind == .comma }).count > commaLimit(original) {
            rejected += accepted.filter { $0.kind == .comma }.map { Rejection(edit: $0, guardID: .g12) }
            accepted.removeAll { $0.kind == .comma }
        }
        guard !accepted.isEmpty else {
            return Review(accepted: [], rejected: rejected, result: original, noChange: rejected.first?.guardID)
        }
        if !context.l2, !g2EditBudget(accepted.filter { !context.forcedRanges.contains($0.range) }, original: original) {
            return Review(accepted: [], rejected: rejected + accepted.map { Rejection(edit: $0, guardID: .g2) },
                          result: original, noChange: .g2)
        }
        let result = LuskoWriterAlignment.apply(accepted, to: original)
        // The length window is judged from the text with the table's fixes already in it: they are not what G3 is there to watch.
        let lengthBase = context.forcedRanges.isEmpty ? original
            : LuskoWriterAlignment.apply(accepted.filter { context.forcedRanges.contains($0.range) }, to: original)
        if !g3LengthRatio(original: lengthBase, result: result, bounds: context.lengthRatio) {
            return Review(accepted: [], rejected: rejected, result: original, noChange: .g3)
        }
        if !g5Result(original: original, result: result, context: context) {
            return Review(accepted: [], rejected: rejected, result: original, noChange: .g5)
        }
        if !g6Newlines(original: original, result: result) {
            return Review(accepted: [], rejected: rejected, result: original, noChange: .g6)
        }
        return Review(accepted: accepted, rejected: rejected, result: result, noChange: nil)
    }

    // MARK: helpers

    /// An edit that adds or removes words or line breaks rather than swapping one for another.
    static func isStructural(_ edit: LuskoWriterEdit) -> Bool {
        guard edit.kind == .other else { return false }
        if newlineCount(edit.old) != newlineCount(edit.new) { return true }
        return LuskoWriterText.words(in: edit.old).count != LuskoWriterText.words(in: edit.new).count
    }

    /// The word with its first letter upper-cased ("friday" -> "Friday").
    static func capitalised(_ word: String) -> String {
        guard let first = word.first else { return word }
        return first.uppercased() + word.dropFirst()
    }

    /// Levenshtein distance over characters. Inputs are short words, so the plain table is enough.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[y.count]
    }

    /// `new` is `old` with exactly one space inserted, the rest of the letters untouched ("Thisis" -> "This is").
    static func isSplit(_ old: String, into new: String) -> Bool {
        let parts = new.split(separator: " ", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty && String(parts[0]) + String(parts[1]) == old
    }

    static func isSingleWord(_ text: String) -> Bool {
        let words = LuskoWriterText.words(in: text)
        return words.count == 1 && words[0].text == text
    }

    static func newlineCount(_ text: String) -> Int {
        text.unicodeScalars.filter { $0 == "\n" || $0 == "\r" }.count
    }

    /// True at the start of the text, after a line break, or after `.`/`?`/`!` and whitespace.
    static func isSentenceStart(_ text: String, at offset: Int) -> Bool {
        let scan = LuskoWriterText.Scan(text)
        guard var index = scan.offsets.firstIndex(of: offset) else { return false }
        var sawBreak = false
        while index > 0, scan.scalars[index - 1].properties.isWhitespace {
            if scan.scalars[index - 1] == "\n" || scan.scalars[index - 1] == "\r" { sawBreak = true }
            index -= 1
        }
        if index == 0 || sawBreak { return true }
        return [".", "?", "!"].contains(scan.scalars[index - 1])
    }
}

// MARK: - Return policy (§5.2, the maintainer 2026-10-25)

/// Pure decision for an unmodified Return. the rule: when a completion menu or an input-method
/// composition is active, Return belongs to that UI and is NEVER intercepted. A fix that changes
/// words is applied but the Return is held for a second press, so a wrong guess is never sent.
enum LuskoWriterReturnPolicy {
    enum PassReason: String, Equatable {
        case imeComposing, completionMenu, shadowInvalid, triggerToken, noLetters, singleWord, looksLikeCode, noChange
    }

    enum AskMode: String, Equatable, CaseIterable {
        case always, whenWordsChange, never
    }

    enum Decision: Equatable {
        case passThrough(PassReason)
        case applyThenSend            // ending/capital only: write, then replay Return
        case applyAndHold             // words changed: write, show the HUD, wait for another Return
    }

    struct Facts: Equatable {
        var shadowValid = true
        var imeComposing = false
        var completionMenuVisible = false
    }

    static func decide(text: String, facts: Facts, edits: [LuskoWriterEdit], ask: AskMode) -> Decision {
        if let blocker = interceptBlocker(text: text, facts: facts) { return .passThrough(blocker) }
        guard !edits.isEmpty else { return .passThrough(.noChange) }
        let changesWords = edits.contains { $0.kind.editsMidLine }
        switch ask {
        case .always: return .applyAndHold
        case .whenWordsChange: return changesWords ? .applyAndHold : .applyThenSend
        case .never: return .applyThenSend
        }
    }

    /// Why a Return must NOT be intercepted, before anything looks at what a fix would change. The first two
    /// checks come before anything that reads the text (§5.6): a Return belongs to the input method or the
    /// completion menu that is using it. The input layer (WPW-4) asks this on every Return it sees.
    static func interceptBlocker(text: String, facts: Facts) -> PassReason? {
        if facts.imeComposing { return .imeComposing }
        if facts.completionMenuVisible { return .completionMenu }
        if !facts.shadowValid { return .shadowInvalid }
        return textPass(text)
    }

    /// Skip rules that depend only on the typed text.
    static func textPass(_ text: String) -> PassReason? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LuskoWriterText.hasLetters(trimmed) else { return .noLetters }
        // the last token starts with @ / : # : an autocomplete menu is probably open
        if let last = trimmed.split(whereSeparator: { $0.isWhitespace }).last, let head = last.unicodeScalars.first,
           ["@", "/", ":", "#"].contains(head) { return .triggerToken }
        if LuskoWriterText.words(in: trimmed).count <= 1 { return .singleWord }
        let spans = LuskoWriterText.protectedSpans(in: trimmed)
        if LuskoWriterText.protectedFraction(of: trimmed, spans: spans) > 0.5 { return .looksLikeCode }
        return nil
    }
}
