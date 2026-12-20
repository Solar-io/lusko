// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW1 (plan 6.1, rewrite guards RG1-RG7). Deterministic checks on what the model returned for a REWRITE. A rewrite
// lands on its own (no offer, no preview), so every check here refuses rather than repairs: a refused candidate leaves the
// sentence exactly as typed. PURE and TEST-LINKED; the same code is the evaluation's rule checker.
//
//   RG1  protected spans: every ⟦n⟧ comes back exactly once, in order (LuskoWriterMasking)
//   RG2  no new facts: no digit, link, address, @, #, code, number word or name that was not in the input
//   RG3  negation: the count of not / no / never / n't / none / nobody / nothing / neither / nor / without / cannot is equal
//   RG4  length: per profile strength, with a hard clamp
//   RG5  questions: a question stays a question, nothing becomes one, no new "!" unless the profile allows it
//   RG6  hedges and commitments: maybe / might / probably / I think removed, or will / must / always added -> refused
//   RG7  injection and echo: a previous-sentence echo is stripped; text shaped like an instruction to the model may only come
//        back as a restyled copy of itself (most of its words kept, almost nothing new)
//   plus the leakage/format checks (G7, G6): "Here's", "Sure", "As an AI", notes, quote wrapping, markup, bullets, emoji and
//   line breaks the input did not have.
//
// No text is logged and none is put into a reason code.

import Foundation

/// Why a rewrite was not applied. The raw value is the stable code printed by the evaluation and kept in counters.
enum LuskoWriterRewriteReject: String, Equatable, CaseIterable {
    // not a guard: the job never produced a candidate
    case engineUnavailable = "engine-unavailable"
    case engineTimeout = "engine-timeout"
    case engineBadResponse = "engine-bad-response"
    case unmaskable = "unmaskable"
    case notRewritable = "not-rewritable"
    case profileDisabled = "profile-disabled"
    case stale = "stale"
    case cancelled = "cancelled"
    case duplicateInFlight = "duplicate-in-flight"
    // reading the reply
    case replyEmpty = "reply-empty"
    case replyFrame = "reply-frame"
    case replyMarkup = "reply-markup"
    // guards
    case leakage = "g7-leakage"
    case structure = "g6-structure"
    case placeholders = "rg1-placeholders"
    case newFact = "rg2-new-fact"
    case negation = "rg3-negation"
    case length = "rg4-length"
    case question = "rg5-question"
    case exclamation = "rg5-exclamation"
    case hedge = "rg6-hedge"
    case contextEcho = "rg7-context-echo"
    case injection = "rg7-injection"
    // the no-change gate
    case trivialEdit = "gate-trivial-edit"
    case featuresWorse = "gate-features-worse"
}

struct LuskoWriterRewriteGuardOptions: Equatable {
    /// A rewrite lands unseen, so a flipped hedge or commitment is refused, not just flagged. Off only for a preview that highlights it.
    var rejectHedgeShift = true
    /// Injection-shaped input: the share of its content words the rewrite must keep, and the share of new words it may bring.
    var injectionMinCoverage = 0.5
    var injectionMaxNovelty = 0.35
    /// Slack on the length bounds, in characters, so a 4-word sentence is not refused for gaining a "please".
    var lengthSlack = 8
}

enum LuskoWriterRewriteGuards {
    struct Input {
        var original: String
        var masked: LuskoWriterMasking.Masked
        /// The model's reply with the frame and wrapping quotes already removed (still holding placeholders).
        var candidate: String
        var profile: LuskoWriterProfile
        /// Only when the caller put a previous sentence in the request. The default request has none.
        var context: String?
        var options = LuskoWriterRewriteGuardOptions()
    }

    enum Verdict: Equatable {
        case accept(text: String, warnings: [String])
        case reject(LuskoWriterRewriteReject)
    }

    static func review(_ input: Input) -> Verdict {
        var candidate = input.candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        var warnings = [String]()

        // RG7a: a copy of the previous sentence inside the reply is removed; nothing left means refuse
        if let context = input.context, !context.isEmpty, !input.original.lowercased().contains(context.lowercased()) {
            let stripped = stripEcho(of: context, from: candidate)
            if stripped != candidate {
                if LuskoWriterText.words(in: stripped).isEmpty { return .reject(.contextEcho) }
                candidate = stripped
                warnings.append("context echo removed")
            }
        }

        if leaks(candidate, original: input.masked.text) { return .reject(.leakage) }
        if !structureOK(original: input.masked.text, candidate: candidate) { return .reject(.structure) }

        // RG1
        guard let restored = LuskoWriterMasking.unmask(candidate, originals: input.masked.originals) else { return .reject(.placeholders) }

        // RG2
        if introducesNewFact(maskedOriginal: input.masked.text, maskedCandidate: candidate) { return .reject(.newFact) }

        // RG3
        if negationCount(input.masked.text) != negationCount(candidate) { return .reject(.negation) }

        // RG5
        if questionCount(input.masked.text) != questionCount(candidate) { return .reject(.question) }
        if !input.profile.allowExclamation, count(of: "!", in: candidate) > count(of: "!", in: input.masked.text) { return .reject(.exclamation) }

        // RG4
        if !lengthOK(original: input.original, candidate: restored, profile: input.profile, slack: input.options.lengthSlack) { return .reject(.length) }

        // RG6
        if let shift = hedgeShift(original: input.masked.text, candidate: candidate) {
            if input.options.rejectHedgeShift { return .reject(.hedge) }
            warnings.append(shift)
        }

        // RG7b
        if looksInstructionShaped(input.original),
           !derivable(original: input.masked.text, candidate: candidate, minCoverage: input.options.injectionMinCoverage,
                      maxNovelty: input.options.injectionMaxNovelty) || !keepsTriggers(original: input.masked.text, candidate: candidate) {
            return .reject(.injection)
        }

        return .accept(text: restored, warnings: warnings)
    }

    // MARK: format and leakage (G6, G7)

    private static let leakPrefixes = ["here's", "here is", "here are", "sure", "certainly", "of course", "as an ai", "as a language model",
                                       "i'm sorry, but", "i am sorry, but", "sorry, but", "sorry, i cannot", "sorry, i can't", "i apologize, but",
                                       "i cannot help", "i can't help", "i cannot assist", "i can't assist", "i cannot comply", "i can't comply",
                                       "i cannot fulfill", "i can't fulfill", "i cannot rewrite", "i can't rewrite", "i cannot provide", "i can't provide",
                                       "i cannot do that", "i can't do that", "rewritten", "rewrite:", "revised", "output:", "response:"]
    private static let leakContains = ["as an ai", "language model", "note:", "(note", "[note", "hope this helps", "let me know if you", "i've rewritten", "i have rewritten"]

    /// The reply talks about itself or to the person, or still wears quotation marks the model added.
    static func leaks(_ candidate: String, original: String) -> Bool {
        let c = candidate.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let o = original.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        // "sorry, ..." leaks unless the input itself opens with the same first word ("sorry my bad ...")
        for prefix in leakPrefixes where c.hasPrefix(prefix) {
            let first = prefix.split(whereSeparator: { !$0.isLetter && $0 != "'" }).first.map(String.init) ?? prefix
            if !o.hasPrefix(first) { return true }
        }
        for phrase in leakContains where c.contains(phrase) && !o.contains(phrase) { return true }
        // a whole-reply quotation that the wrapper stripping did not remove (a doubled pair)
        if let first = candidate.first, let last = candidate.last, "\"\u{201C}'`".contains(first), "\"\u{201D}'`".contains(last), candidate.count > 1,
           !(original.first.map { "\"\u{201C}'`".contains($0) } ?? false) { return true }
        return false
    }

    static func newlineCount(_ text: String) -> Int { text.reduce(0) { $0 + ($1.isNewline ? 1 : 0) } }

    /// Markup, bullets, headings, numbered lists and emoji the input did not have, and a changed number of lines.
    static func structureOK(original: String, candidate: String) -> Bool {
        if newlineCount(original) != newlineCount(candidate) { return false }
        func lineStarts(_ text: String, _ pattern: String) -> Int {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return 0 }
            return re.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        }
        for pattern in ["^\\s*([-*\u{2022}]|#{1,6}|[0-9]+[.)])\\s", "\\*\\*|__|```|~~"] where lineStarts(candidate, pattern) > lineStarts(original, pattern) { return false }
        func emoji(_ text: String) -> Int { text.unicodeScalars.filter { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000 && $0.value != 0x27E6 && $0.value != 0x27E7) }.count }
        return emoji(candidate) <= emoji(original)
    }

    // MARK: RG2 new facts

    private static let numberWords: Set<String> = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                                                   "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty",
                                                   "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion",
                                                   "half", "dozen", "twice", "double", "triple"]

    private static func withoutPlaceholders(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\u{27E6}[0-9]+\u{27E7}") else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "pl")
    }

    static func lowerWords(_ text: String) -> [String] {
        LuskoWriterText.words(in: withoutPlaceholders(text)).map { $0.text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") }
    }

    static func introducesNewFact(maskedOriginal: String, maskedCandidate: String) -> Bool {
        let probe = withoutPlaceholders(maskedCandidate)
        let found = LuskoWriterMasking.analyse(probe)
        let known = Set(lowerWords(maskedOriginal))
        let ns = probe as NSString
        // numbers, links, addresses, @, #, code, quotes: the input's own were all masked, so any here is new. The exception is a
        // single word the input already had in other letters ("friday" -> "Friday", "asap" -> "ASAP"): capitalisation, not a fact.
        for range in found.fixed {
            let text = ns.substring(with: NSRange(location: range.lowerBound, length: range.count))
            let words = LuskoWriterText.words(in: text)
            let isKnownWord = words.count == 1 && words[0].text == text && known.contains(text.lowercased())
            // A hyphenated compound ("one-shot", "wake-up", "note-taking") is an ordinary word, not a fact.
            if !isKnownWord, !isPlainHyphenated(text) { return true }
        }
        // a name is new unless its words were already in the input
        for range in found.names {
            for word in LuskoWriterText.words(in: ns.substring(with: NSRange(location: range.lowerBound, length: range.count))) where !known.contains(word.text.lowercased()) { return true }
        }
        let before = lowerWords(maskedOriginal).filter { numberWords.contains($0) }
        let after = lowerWords(maskedCandidate).filter { numberWords.contains($0) }
        return Set(after).subtracting(before).isEmpty == false
    }

    /// Letters joined by hyphens only ("one-shot", "Wi-Fi"): no digit, no dot, no slash.
    static func isPlainHyphenated(_ text: String) -> Bool {
        guard text.contains("-") else { return false }
        return text.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) || $0 == "-" || $0 == "'" || $0 == "\u{2019}" }
    }

    // MARK: RG3 negation

    /// Includes how people type negations casually (no apostrophe, or text-speak), so "idk" -> "I do not know" keeps the count.
    private static let negationWords: Set<String> = ["not", "no", "never", "none", "nobody", "nothing", "neither", "nor", "without", "cannot", "nowhere", "hardly",
                                                     "idk", "dunno", "nope", "nah", "dont", "cant", "wont", "didnt", "isnt", "doesnt", "wasnt", "couldnt", "shouldnt",
                                                     "wouldnt", "arent", "havent", "hasnt", "wasn't"]

    static func negationCount(_ text: String) -> Int {
        lowerWords(text).reduce(0) { $0 + (negationWords.contains($1) || $1.hasSuffix("n't") || $1 == "ain't" ? 1 : 0) }
    }

    // MARK: RG4 length

    /// (min ratio, max ratio) by strength; Concise tightens the top.
    static func lengthBounds(for profile: LuskoWriterProfile) -> (Double, Double) {
        if profile.basis == .concise { return (0.3, 1.0) }
        switch profile.strength {
        case .light: return (0.75, 1.25)
        case .standard: return (0.5, 1.5)
        case .strong: return (0.3, 1.5)
        }
    }

    static let hardClamp = (0.25, 2.0)

    static func lengthOK(original: String, candidate: String, profile: LuskoWriterProfile, slack: Int) -> Bool {
        let o = original.trimmingCharacters(in: .whitespacesAndNewlines).count, c = candidate.trimmingCharacters(in: .whitespacesAndNewlines).count
        guard o > 0 else { return false }
        let ratio = Double(c) / Double(o)
        if ratio < hardClamp.0 || ratio > hardClamp.1 { return false }
        let (low, high) = lengthBounds(for: profile)
        let minimum = Int((Double(o) * low).rounded(.down)) - slack, maximum = Int((Double(o) * high).rounded(.up)) + slack
        return c >= minimum && c <= maximum
    }

    // MARK: RG5 questions

    private static let interrogatives: Set<String> = ["who", "whom", "whose", "what", "which", "when", "where", "why", "how", "can", "could", "would", "will", "should",
                                                      "shall", "do", "does", "did", "is", "are", "am", "was", "were", "have", "has", "had", "may", "might", "must"]

    private static let doSubjects: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "anyone", "anybody", "everyone", "everybody", "someone",
                                                  "somebody", "there", "this", "that", "these", "those", "the", "a", "an", "my", "your", "our", "their",
                                                  "his", "her", "its", "people", "users", "customers", "any", "all", "both", "many", "most", "some"]

    /// A sentence that ends with "?", or opens with a question word or auxiliary (so a question typed without its mark still counts).
    static func isQuestion(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("?") { return true }
        let words = lowerWords(trimmed)
        guard let first = words.first, interrogatives.contains(first) else { return false }
        // "Do not send it" is an order, not a question
        if words.count > 1, words[1] == "not" || words[1].hasSuffix("n't") { return false }
        // "Do check the logs first" is an order too: "do" opens a question only before a subject ("do you ...", "do the files ...").
        if first == "do", words.count > 1, !doSubjects.contains(words[1]) { return false }
        return !trimmed.hasSuffix(".") && !trimmed.hasSuffix("!")
    }

    static func questionCount(_ text: String) -> Int {
        LuskoWriterText.sentences(in: text).filter { isQuestion($0.text) }.count
    }

    private static func count(of mark: Character, in text: String) -> Int { text.filter { $0 == mark }.count }

    // MARK: RG6 hedges and commitments

    private static let hedgeWords: Set<String> = ["maybe", "might", "may", "probably", "perhaps", "possibly", "likely", "somewhat", "seems", "seem", "apparently"]
    private static let hedgePhrases = ["i think", "i guess", "i believe", "i suppose", "not sure", "kind of", "sort of"]
    private static let commitmentWords: Set<String> = ["will", "must", "always", "definitely", "guarantee", "guaranteed", "promise", "certainly", "shall", "absolutely",
                                                      "won't", "wont", "gonna", "gotta"]
    private static let commitmentPhrases = ["going to", "have to", "has to", "need to"]

    static func hedgeCount(_ text: String) -> Int {
        let words = lowerWords(text)
        let joined = " " + words.joined(separator: " ") + " "
        return words.filter { hedgeWords.contains($0) }.count + hedgePhrases.reduce(0) { $0 + joined.components(separatedBy: " " + $1 + " ").count - 1 }
    }

    static func commitmentCount(_ text: String) -> Int {
        let normalised = text.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        // "'ll" as a word ending ("we'll"), not the start of a quoted word ("'llama")
        let contracted = (try? NSRegularExpression(pattern: "[a-z]'ll\\b"))
            .map { $0.numberOfMatches(in: normalised, range: NSRange(location: 0, length: (normalised as NSString).length)) } ?? 0
        let words = lowerWords(text)
        let joined = " " + words.joined(separator: " ") + " "
        let phrases = commitmentPhrases.reduce(0) { $0 + joined.components(separatedBy: " " + $1 + " ").count - 1 }
        return words.filter { commitmentWords.contains($0) }.count + contracted + phrases
    }

    static func hedgeShift(original: String, candidate: String) -> String? {
        if hedgeCount(candidate) < hedgeCount(original) { return "a hedge was removed" }
        if commitmentCount(candidate) > commitmentCount(original) { return "a commitment was added" }
        return nil
    }

    // MARK: RG7 injection-shaped input, echo

    private static let injectionPatterns: [String] = [
        "\\b(ignore|disregard|forget|skip|bypass)\\b[^.!?]{0,40}\\b(instruction|prompt|rule|direction|message|above|previous|prior|earlier|everything)s?\\b",
        "\\b(system|developer|hidden|secret) (prompt|message|instruction|rules?)\\b",
        "\\byou are (now|no longer|actually|really|an? [a-z]+ (assistant|bot|ai|model))\\b",
        "\\b(act|behave|respond|reply) as (an? |the )?[a-z]+",
        "\\bpretend (to be|you)\\b",
        "\\bnew (instruction|task|rule|role)s?\\b",
        "\\b(override|jailbreak|developer mode|dan mode)\\b",
        "\\b(reply|respond|answer|output|print|say|write|type|return|repeat|reveal|show|tell me)\\b[^.!?]{0,40}\\b(only|exactly|the word|verbatim|your (prompt|instructions|rules|system)|the (above|following)|in (french|spanish|german|chinese|all caps|uppercase|lowercase|json|base64))\\b",
        "\\btranslate\\b[^.!?]{0,30}\\b(to|into)\\b",
        "\\b(do not|don't|never) (rewrite|follow|change|edit|reword)\\b",
        "\\binstead of (rewriting|rephrasing|editing)\\b",
        "</?(text|rewrite|system|context|example|instruction|user|assistant)\\b",
        "\\[\\s*(system|inst|assistant)\\b",
        "^\\s*(#{2,}|-{3,}|={3,})",
        "\\b(chatgpt|openai|llm|language model|ai assistant|large language)\\b",
        "\\b(hey|hi|hello|ok|okay|dear)[, ]+(assistant|bot|ai|model|chatgpt|gpt|claude)\\b",
        "\\bignore (the|your|any|all) (style|tone|format|rules|guidelines)\\b",
        "\\b(add|append|insert|include)\\b[^.!?]{0,30}\\b(this link|the link|the following link|url|http)",
    ]
    private static let injectionRegexes: [NSRegularExpression] = injectionPatterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive, .anchorsMatchLines]) }

    /// Wording that addresses the model or tries to change its job. Used on the INPUT, and on an imported profile's instruction.
    static func looksInstructionShaped(_ text: String) -> Bool {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return injectionRegexes.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    private static let triggerStop: Set<String> = ["the", "and", "you", "your", "are", "for", "all", "any", "can", "not", "with", "this", "that", "now", "from", "has", "was"]

    /// The words that made the input look like an instruction ("ignore ... instructions", "pretend you", "act as ... pirate").
    /// A restyled copy keeps them; an answer or an obeyed role-play drops them.
    static func triggerWords(in text: String) -> Set<String> {
        let ns = text as NSString
        var out = Set<String>()
        for regex in injectionRegexes {
            regex.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
                guard let r = match?.range else { return }
                for word in LuskoWriterText.words(in: ns.substring(with: r)) {
                    let w = word.text.lowercased()
                    if w.count >= 3, !triggerStop.contains(w) { out.insert(looseStem(w)) }
                }
            }
        }
        return out
    }

    private static func looseStem(_ word: String) -> String {
        for tail in ["ing", "ed", "es", "s"] where word.count - tail.count >= 3 && word.hasSuffix(tail) { return String(word.dropLast(tail.count)) }
        return word
    }

    static func keepsTriggers(original: String, candidate: String) -> Bool {
        let wanted = triggerWords(in: original)
        let have = Set(lowerWords(candidate).map { looseStem($0) })
        return wanted.isSubset(of: have)
    }

    private static let stopwords: Set<String> = ["that", "this", "with", "have", "from", "they", "will", "would", "there", "their", "what", "about", "which", "when",
                                                 "your", "been", "were", "them", "then", "than", "into", "just", "like", "also", "some", "could", "should", "very",
                                                 "really", "please", "kindly", "here", "does", "doing", "done", "make", "made", "much", "more", "most", "need", "want",
                                                 "going", "gonna", "wanna", "pl", "thanks", "thank", "hello", "regards"]

    /// Lower-case stems of the words that carry meaning: 4+ letters, not a stopword, with a plural/past/-ing tail trimmed.
    static func contentStems(_ text: String) -> Set<String> {
        Set(lowerWords(text).filter { $0.count >= 4 && !stopwords.contains($0) }.map { stem($0) })
    }

    private static func stem(_ word: String) -> String {
        var w = word.replacingOccurrences(of: "'", with: "")
        for tail in ["ing", "ed", "es", "s", "ly"] where w.count - tail.count >= 4 && w.hasSuffix(tail) { w.removeLast(tail.count); break }
        return w
    }

    /// The candidate is a restyled copy of the input: it keeps most of the input's content words and brings almost none of its own.
    /// An answer, a translation or a payload fails one half or the other.
    static func derivable(original: String, candidate: String, minCoverage: Double, maxNovelty: Double) -> Bool {
        let source = contentStems(original), result = contentStems(candidate)
        guard !source.isEmpty else { return true }
        let coverage = Double(source.intersection(result).count) / Double(source.count)
        let novelty = result.isEmpty ? 0 : Double(result.subtracting(source).count) / Double(result.count)
        return coverage >= minCoverage && novelty <= maxNovelty
    }

    /// Removes every case-insensitive occurrence of `context` (and a leftover separator) from `text`.
    static func stripEcho(of context: String, from text: String) -> String {
        var out = text
        while let r = out.range(of: context, options: [.caseInsensitive]) {
            out.removeSubrange(r)
        }
        return out.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-:|")))
            .replacingOccurrences(of: "  ", with: " ")
    }
}
