// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §2.3, §5.2, §6.2 G8). The rule classifier that decides
// whether a sentence should end in `?` or `.`.
//
// PURE and TEST-LINKED. Rules first; whatever they cannot decide comes back `.unsure` so the
// model tie-break (J2, WPW-2) can look at it. A rules-only Writer leaves unsure endings as
// typed. The classifier never proposes `!`, and a sentence the user ended with `?`, `!` or an
// ellipsis is never touched (G8).

import Foundation

enum LuskoWriterSentenceEnd {
    enum Kind: String, Equatable {
        case question, statement, exclamation, keep
    }

    enum Confidence: String, Equatable {
        case sure, unsure
    }

    struct Verdict: Equatable {
        var kind: Kind
        var confidence: Confidence
        var rule: String
    }

    /// What to do about a message that has no final mark at all.
    enum AddMissing: String, Equatable {
        case never
        case questionsOnly   // add `?` to a sure question; leave statements bare
        case always
    }

    // MARK: word lists (lower-case; ASCII apostrophe)

    static let wh: Set<String> = [
        "what", "why", "how", "where", "when", "who", "whom", "whose", "which",
        "what's", "where's", "how's", "who's", "why's", "when's", "whats", "hows", "wheres",
    ]
    static let whContractions: Set<String> = ["what's", "where's", "how's", "who's", "why's", "when's", "whats", "hows", "wheres"]

    static let aux: Set<String> = [
        "is", "are", "was", "were", "am", "do", "does", "did", "can", "could", "would", "will",
        "should", "shall", "may", "might", "have", "has", "had", "must",
    ]

    /// Words that make `aux + word` an inverted question when they follow the auxiliary.
    static let subjects: Set<String> = [
        "i", "you", "we", "they", "he", "she", "it", "this", "that", "these", "those", "there",
        "anyone", "anybody", "someone", "everyone", "everybody", "the", "a", "an", "my", "your",
        "our", "their", "his", "her", "its", "any", "some", "each", "every",
    ]

    /// `aux + word` that is a plain statement or request ("would be nice", "will do", "can't wait").
    static let statementAfterAux: Set<String> = [
        "be", "not", "never", "also", "just", "only", "still", "always", "probably", "definitely",
        "do", "love", "like", "prefer", "rather", "appreciate",
    ]

    static let haveIdioms: Set<String> = ["look", "go", "think", "try", "nice", "good", "great", "safe", "fun", "chance"]

    static let openers: [String] = [
        "any idea", "any chance", "how about", "what about", "why not", "anyone know", "anybody know",
        "does anyone", "who knows", "is there", "are there", "was there", "were there",
    ]

    static let indirect: [String] = [
        "i wonder", "i was wondering", "let me know", "i'm not sure", "im not sure", "not sure",
        "i don't know", "i dont know", "i have no idea", "no idea", "tell me", "ask ", "check if",
        "check whether", "see if", "find out", "the question is", "explain", "remind me", "describe",
    ]

    static let tags: [String] = [
        ", right", ", ok", ", okay", ", yes", ", no", ", correct", ", yeah", ", isn't it",
        ", don't you", ", didn't you", ", won't it", ", aren't you", ", doesn't it", ", wasn't it",
    ]

    static let fillers: Set<String> = [
        "so", "ok", "okay", "and", "but", "also", "well", "hey", "hi", "hello", "um", "uh", "btw",
        "actually", "alright", "anyway", "wait", "hmm", "oh", "please", "now", "then", "ah",
    ]

    /// Fillers that only count when followed by a comma ("thanks, can you ...").
    static let commaFillers: Set<String> = ["yes", "no", "yeah", "thanks", "thx", "sure", "right", "cool", "great", "nice", "perfect", "good"]

    static let whPronounSubjects: Set<String> = [
        "you", "we", "i", "they", "he", "she", "it", "this", "that", "the", "a", "an", "my",
        "your", "our", "their", "these", "those", "his", "her", "its", "there",
    ]

    // MARK: classification

    /// Classify one sentence (the text the user typed, trailing mark included).
    static func classify(_ sentence: String) -> Verdict {
        let normalised = sentence.replacingOccurrences(of: "\u{2019}", with: "'")
        let (mark, _) = LuskoWriterText.trailingMark(of: normalised)
        if mark.contains("?") || mark.contains("!") || mark.contains("\u{2026}") || mark.count > 1 {
            return Verdict(kind: .keep, confidence: .sure, rule: "user-mark")
        }
        let trimmed = normalised.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(":") { return Verdict(kind: .keep, confidence: .sure, rule: "colon-lead") }

        let tokens = tokenise(trimmed)
        guard !tokens.isEmpty, LuskoWriterText.hasLetters(trimmed) else { return Verdict(kind: .keep, confidence: .sure, rule: "no-letters") }

        var words = stripFillers(tokens)
        if words.isEmpty { return Verdict(kind: .statement, confidence: .sure, rule: "filler-only") }

        // tag question: "..., right"
        let joined = words.map { $0.word + ($0.endsClause ? "," : "") }.joined(separator: " ")
        for tag in tags where joined.hasSuffix(tag) { return Verdict(kind: .question, confidence: .sure, rule: "tag") }

        let first = words[0].word
        let lowerPrefix = words.map { $0.word }.joined(separator: " ")
        for phrase in indirect where lowerPrefix.hasPrefix(phrase) {
            return Verdict(kind: .statement, confidence: .sure, rule: "indirect")
        }
        for phrase in openers where lowerPrefix.hasPrefix(phrase) {
            return Verdict(kind: .question, confidence: .sure, rule: "opener")
        }
        _ = first

        let clauses = splitClauses(&words)
        guard let lastClause = clauses.last, let firstClause = clauses.first else {
            return Verdict(kind: .statement, confidence: .sure, rule: "default")
        }
        if let verdict = clauseVerdict(lastClause, isFirst: clauses.count == 1) { return verdict }
        if clauses.count > 1, let verdict = clauseVerdict(firstClause, isFirst: true) {
            // a question-shaped opener followed by something else: ambiguous
            return Verdict(kind: verdict.kind, confidence: .unsure, rule: "first-clause-" + verdict.rule)
        }
        return Verdict(kind: .statement, confidence: .sure, rule: "default")
    }

    // MARK: internals

    private struct Token {
        var raw: String      // as typed, trailing comma kept
        var word: String     // lower-case, punctuation stripped
        var endsClause: Bool // had a trailing `,` or `;`
        var original: String // case kept, punctuation stripped
    }

    private static func tokenise(_ text: String) -> [Token] {
        var masked = text
        // inline code reads as one opaque word
        for span in LuskoWriterText.protectedSpans(in: text).filter({ $0.kind == .code || $0.kind == .fence }).reversed() {
            let ns = masked as NSString
            masked = ns.replacingCharacters(in: NSRange(location: span.range.lowerBound, length: span.range.count), with: "code")
        }
        var tokens = [Token]()
        for chunk in masked.split(whereSeparator: { $0.isWhitespace }) {
            var s = String(chunk)
            let ends = s.hasSuffix(",") || s.hasSuffix(";")
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"()[]{}*_~"))
            guard !s.isEmpty else { continue }
            tokens.append(Token(raw: String(chunk), word: s.lowercased(), endsClause: ends, original: s))
        }
        return tokens
    }

    private static func stripFillers(_ tokens: [Token]) -> [Token] {
        var result = tokens[...]
        while let head = result.first {
            if fillers.contains(head.word) || (commaFillers.contains(head.word) && head.endsClause) {
                result = result.dropFirst()
            } else if head.word == "thank", result.count > 1, result[result.startIndex + 1].word == "you" {
                result = result.dropFirst(2)
                if let next = result.first, next.word == "," { result = result.dropFirst() }
            } else { break }
        }
        return Array(result)
    }

    /// Split into clauses at tokens ending in `,`/`;` and at the conjunctions `so` / `but`.
    private static func splitClauses(_ words: inout [Token]) -> [[Token]] {
        var clauses = [[Token]]()
        var current = [Token]()
        for token in words {
            if (token.word == "so" || token.word == "but"), !current.isEmpty {
                clauses.append(current); current = []
                continue
            }
            current.append(token)
            if token.endsClause { clauses.append(current); current = [] }
        }
        if !current.isEmpty { clauses.append(current) }
        return clauses
    }

    private static func clauseVerdict(_ clause: [Token], isFirst: Bool) -> Verdict? {
        guard let head = clause.first else { return nil }
        // ", which hides it", ", who is on call": a relative clause, not a question
        if !isFirst, ["which", "who", "whom", "whose"].contains(head.word) { return nil }
        let w = clause.map { $0.word }
        let phrase = w.joined(separator: " ")
        for opener in openers where phrase.hasPrefix(opener) {
            return Verdict(kind: .question, confidence: .sure, rule: "opener")
        }
        if whContractions.contains(head.word) {
            return Verdict(kind: .question, confidence: .sure, rule: "wh-contraction")
        }
        if wh.contains(head.word) { return whVerdict(clause) }
        if aux.contains(head.word) || head.word.hasSuffix("n't") { return auxVerdict(clause) }
        return nil
    }

    private static func whVerdict(_ clause: [Token]) -> Verdict {
        let w = clause.map { $0.word }
        let head = w[0]
        guard w.count > 1 else { return Verdict(kind: .question, confidence: .sure, rule: "wh-alone") }
        let next = w[1]
        if head == "what", next == "a" || next == "an" {
            return Verdict(kind: .statement, confidence: .unsure, rule: "wh-exclaim")
        }
        if head == "how", ["nice", "cool", "great", "awesome", "amazing", "weird", "odd", "annoying"].contains(next), w.count <= 2 {
            return Verdict(kind: .statement, confidence: .unsure, rule: "wh-exclaim")
        }
        if head == "which", next == "means" || (next == "is" && w.count > 2 && ["why", "because"].contains(w[2])) {
            return Verdict(kind: .statement, confidence: .sure, rule: "wh-relative")
        }
        if (head == "how" || head == "what"), next == "to" {
            return Verdict(kind: .question, confidence: .unsure, rule: "wh-to")
        }
        if head == "which", ["is", "are", "was", "were"].contains(next) {
            // "which is the right branch" asks; "Which is exactly the kind of thing ..." does not
            return Verdict(kind: .question, confidence: .unsure, rule: "which-is")
        }
        if aux.contains(next) || next.hasSuffix("n't") {
            return Verdict(kind: .question, confidence: .sure, rule: "wh-aux")
        }
        if head == "when" {
            // "When there is an indicator ...", "When you get a chance ...": a time clause
            return Verdict(kind: .statement, confidence: .unsure, rule: "when-clause")
        }
        if whPronounSubjects.contains(next) {
            // "what you need is ...", "when you get a chance, ...": usually not a question
            let guess: Kind = (head == "when" || head == "what" || head == "which" || head == "whose") ? .statement : .question
            return Verdict(kind: guess, confidence: .unsure, rule: "wh-subject")
        }
        return Verdict(kind: .question, confidence: .sure, rule: "wh")
    }

    private static func auxVerdict(_ clause: [Token]) -> Verdict {
        let w = clause.map { $0.word }
        let head = w[0]
        guard w.count > 1 else { return Verdict(kind: .statement, confidence: .unsure, rule: "aux-alone") }
        let next = w[1]
        if head == "do", ["it", "this", "that", "them", "a", "an", "some", "number", "one", "all", "both"].contains(next) {
            return Verdict(kind: .statement, confidence: .sure, rule: "imperative-do-it")
        }
        if head == "do", ["the", "my", "your", "our", "their", "his", "her", "its"].contains(next) {
            return Verdict(kind: .question, confidence: .unsure, rule: "do-determiner")
        }
        if head == "have" || head == "has", ["a", "an", "some"].contains(next), w.count > 2, haveIdioms.contains(w[2]) {
            return Verdict(kind: .statement, confidence: .sure, rule: "have-idiom")
        }
        if head == "have", next == "fun" { return Verdict(kind: .statement, confidence: .sure, rule: "have-idiom") }
        if statementAfterAux.contains(next) { return Verdict(kind: .statement, confidence: .sure, rule: "aux-statement") }
        if subjects.contains(next) { return Verdict(kind: .question, confidence: .sure, rule: "aux-subject") }
        // a capitalised word after the auxiliary reads as a name: "is Claude done"
        let original = clause[1].original
        if original.first?.isUppercase == true {
            return Verdict(kind: .question, confidence: .unsure, rule: "aux-name")
        }
        if head.hasSuffix("n't") { return Verdict(kind: .statement, confidence: .sure, rule: "neg-statement") }
        return Verdict(kind: .question, confidence: .unsure, rule: "aux-unknown")
    }

    // MARK: ending proposal

    /// A proposed change to the final sentence's mark.
    struct Proposal: Equatable {
        var edit: LuskoWriterEdit
        var verdict: Verdict
    }

    /// The mark Writer would end `text` with, or nil to leave it. `applyUnsure` is false in
    /// rules-only mode: an unsure verdict then yields no proposal.
    static func proposal(for text: String, addMissing: AddMissing = .questionsOnly,
                         applyUnsure: Bool = false) -> Proposal? {
        guard let sentence = LuskoWriterText.finalSentence(of: text) else { return nil }
        let body = sentence.text
        // a quote or bracket as the very last character: not ours to punctuate around
        if let last = body.unicodeScalars.last, [")", "]", "\"", "\u{201D}", "'", "\u{2019}"].contains(last) { return nil }
        let verdict = classify(body)
        guard verdict.kind == .question || verdict.kind == .statement else { return nil }
        if verdict.confidence == .unsure && !applyUnsure { return nil }

        let (mark, markRange) = LuskoWriterText.trailingMark(of: body)
        let base = sentence.range.lowerBound
        let absoluteMark = (base + markRange.lowerBound)..<(base + markRange.upperBound)
        switch (mark, verdict.kind) {
        case (".", .question):
            return Proposal(edit: LuskoWriterEdit(range: absoluteMark, old: ".", new: "?", kind: .endMark), verdict: verdict)
        case ("", .question):
            guard addMissing != .never else { return nil }
            let at = base + markRange.lowerBound
            return Proposal(edit: LuskoWriterEdit(range: at..<at, old: "", new: "?", kind: .endMark), verdict: verdict)
        case ("", .statement):
            guard addMissing == .always else { return nil }
            let at = base + markRange.lowerBound
            return Proposal(edit: LuskoWriterEdit(range: at..<at, old: "", new: ".", kind: .endMark), verdict: verdict)
        default:
            return nil
        }
    }

    /// The mark the classifier would leave the message ending in, for the evaluation harness:
    /// the user's own mark if it is kept, otherwise `?` / `.`.
    static func predictedMark(for text: String) -> (mark: String, verdict: Verdict)? {
        guard let sentence = LuskoWriterText.finalSentence(of: text) else { return nil }
        let verdict = classify(sentence.text)
        switch verdict.kind {
        case .keep:
            return (LuskoWriterText.trailingMark(of: sentence.text).mark, verdict)
        case .question: return ("?", verdict)
        case .statement: return (".", verdict)
        case .exclamation: return ("!", verdict)
        }
    }
}
