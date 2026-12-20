// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW1, THE NO-CHANGE GATE (plan 7, decision 4). A rewrite lands without being asked for, so a sentence that already
// fits the profile must come back untouched. RW0 measured the model alone: Qwen3-4B rewrote 7 of 12 already-professional
// sentences, Ornith 5 of 12. Two deterministic checks sit around the model:
//
//   PRE   "does this sentence need rewriting for this profile?" Cheap rule features (casual wording, text-speak, contractions,
//         filler, length, long words, formal stiffness) are counted against the profile. Zero = it already meets the profile:
//         the model is not even called.
//   POST  a rewrite is refused when its normalised edit distance is below `minEditDistance` AND no profile-relevant feature
//         improved (a cosmetic reshuffle), and when the profile's feature count got WORSE.
//
// Every threshold is a field of `LuskoWriterRewriteGateSettings` with its default documented there. PURE and TEST-LINKED.

import Foundation

struct LuskoWriterRewriteGateSettings: Equatable {
    /// POST: below this share of changed characters (Levenshtein / longer length) a rewrite with no improved feature is refused.
    /// 0.10 is the plan's "an offer must change at least 10 % of characters", applied here to a silent rewrite.
    var minEditDistance = 0.10
    /// Words in a sentence above which it counts as long, per basis. Professional is lenient (business sentences run long);
    /// Concise and Plain are strict because shortness is their point.
    var maxWordsImprove = 40
    var maxWordsProfessional = 45
    var maxWordsConcise = 18
    var maxWordsPlain = 25
    /// Plain: a word with this many letters or more counts as a long word.
    var plainLongWordLetters = 10
    /// Professional and Improve: one filler word is normal speech; this many in one sentence is a feature.
    var fillerThreshold = 2
}

enum LuskoWriterRewriteGate {
    // MARK: word lists (lower case)

    static let casualWords: Set<String> = [
        "gonna", "wanna", "gotta", "kinda", "sorta", "lemme", "gimme", "dunno", "yeah", "yep", "yup", "nope", "nah", "hey", "hiya", "dude", "guys",
        "bro", "lol", "lmao", "omg", "btw", "tbh", "imo", "idk", "ikr", "thx", "pls", "plz", "u", "ur", "cuz", "cos", "coz", "awesome", "cool",
        "sucks", "crap", "damn", "dumb", "stupid", "super", "totally", "stuff", "whatever", "yikes", "oops", "ya", "y'all", "ain't", "tho", "haha", "hehe",
    ]
    static let casualPhrases = ["no worries", "hit me up", "ping me", "heads up", "a bunch", "tons of", "loads of", "figure out", "get back to me", "check out",
                                "sounds good", "my bad", "for sure", "no biggie", "kind of", "sort of"]
    static let fillerWords: Set<String> = ["just", "really", "very", "basically", "actually", "literally", "honestly", "totally", "simply", "quite", "pretty"]
    static let fillerPhrases = ["you know", "i mean", "a bit", "a little", "kind of", "sort of", "pretty much"]
    static let wordyPhrases = ["in order to", "due to the fact that", "at this point in time", "i just wanted to", "i was wondering if", "needless to say",
                               "it is important to note", "as a matter of fact", "for the purpose of", "in the event that", "with regard to", "the fact that"]
    static let formalWords: Set<String> = ["regarding", "pursuant", "hereby", "herewith", "aforementioned", "furthermore", "therefore", "sincerely", "kindly",
                                           "utilize", "commence", "henceforth", "whereas", "thereof", "notwithstanding"]
    static let jargonWords: Set<String> = ["utilize", "leverage", "synergy", "facilitate", "commence", "endeavor", "endeavour", "aforementioned", "paradigm",
                                           "holistic", "stakeholder", "stakeholders", "bandwidth", "ideate", "operationalize", "optimize", "proactively", "streamline"]
    private static let expandedForms = ["do not", "does not", "did not", "is not", "are not", "was not", "were not", "have not", "has not", "had not", "will not",
                                        "would not", "could not", "should not", "cannot", "i am", "i will", "i have", "i would", "it is", "that is", "we are",
                                        "you are", "they are", "there is", "what is", "let us"]

    struct Features: Equatable {
        var words = 0
        var casual = 0
        var contractions = 0
        var expanded = 0
        var fillers = 0
        var wordy = 0
        var formal = 0
        var jargon = 0
        var longWords = 0
        var exclamations = 0
        var emoji = 0
        var allCapsWords = 0
        var repeatedWords = 0
    }

    private static func normalised(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") }

    private static func occurrences(of phrase: String, in padded: String) -> Int { padded.components(separatedBy: " " + phrase + " ").count - 1 }

    static func features(of text: String, settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> Features {
        var f = Features()
        let words = LuskoWriterText.words(in: text).map { $0.text }
        let lower = words.map { normalised($0) }
        f.words = words.count
        let padded = " " + lower.joined(separator: " ") + " "
        f.casual = lower.filter { casualWords.contains($0) }.count + casualPhrases.reduce(0) { $0 + occurrences(of: $1, in: padded) }
        f.contractions = lower.filter { $0.contains("'") && !$0.hasSuffix("'s") }.count
        f.expanded = expandedForms.reduce(0) { $0 + occurrences(of: $1, in: padded) }
        f.fillers = lower.filter { fillerWords.contains($0) }.count + fillerPhrases.reduce(0) { $0 + occurrences(of: $1, in: padded) }
        f.wordy = wordyPhrases.reduce(0) { $0 + occurrences(of: $1, in: padded) }
        f.formal = lower.filter { formalWords.contains($0) }.count
        f.jargon = lower.filter { jargonWords.contains($0) }.count
        f.longWords = lower.filter { $0.count >= settings.plainLongWordLetters }.count
        f.exclamations = text.filter { $0 == "!" }.count
        f.emoji = text.unicodeScalars.filter { $0.properties.isEmojiPresentation }.count
        // shouting, not acronyms: most of the words are capitals, or one long word is ("UTC" and "API" are ordinary in business writing)
        let capsWords = words.filter { $0.count >= 3 && $0 == $0.uppercased() && LuskoWriterText.hasLetters($0) }
        let shouting = (capsWords.count >= 2 && capsWords.count * 2 >= words.count) || capsWords.contains(where: { $0.count >= 6 })
        f.allCapsWords = shouting ? capsWords.count : 0
        var repeats = 0
        for i in 1..<max(lower.count, 1) where lower[i] == lower[i - 1] && lower[i].count > 1 { repeats += 1 }
        f.repeatedWords = repeats
        return f
    }

    /// How many profile-relevant problems the sentence has. 0 = it already meets the profile.
    static func score(_ f: Features, profile: LuskoWriterProfile, settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> Int {
        var s = 0
        switch profile.basis {
        case .improve:
            // Improve changes no tone, so tone markers never count. It fixes clarity: very long sentences, stutters, stacked filler.
            s += f.words > settings.maxWordsImprove ? 1 : 0
            s += f.repeatedWords
            s += f.fillers >= settings.fillerThreshold ? f.fillers : 0
            s += f.wordy
        case .professional:
            s += f.casual + f.emoji + f.allCapsWords
            s += profile.allowExclamation ? 0 : f.exclamations
            s += f.fillers >= settings.fillerThreshold ? f.fillers : 0
            s += f.wordy
            s += f.words > settings.maxWordsProfessional ? 1 : 0
            s += f.repeatedWords
            if profile.contractions == .expand { s += f.contractions }
        case .friendly:
            // Already friendly = nothing stiff in it. Neutral, factual sentences stay as they are.
            s += f.formal + f.jargon
            s += profile.contractions == .expand ? 0 : f.expanded
            s += f.repeatedWords
        case .concise:
            s += f.fillers + f.wordy
            s += f.words > settings.maxWordsConcise ? (f.words - settings.maxWordsConcise + 5) / 6 : 0
            s += f.repeatedWords
        case .spelling, .spellingGrammar:
            // These never reword for style or tone; typos are the sentence review's job, so there is no rewrite problem to count.
            break
        case .plain:
            s += f.longWords + f.jargon + f.formal
            s += f.words > settings.maxWordsPlain ? 1 : 0
            s += f.wordy
            s += f.repeatedWords
        }
        return s
    }

    static func score(of text: String, profile: LuskoWriterProfile, settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> Int {
        score(features(of: text, settings: settings), profile: profile, settings: settings)
    }

    // MARK: PRE

    /// false = the sentence already meets the profile; do not call the model.
    static func needsRewrite(_ sentence: String, profile: LuskoWriterProfile, settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> Bool {
        score(of: sentence, profile: profile, settings: settings) > 0
    }

    // MARK: edit distance

    /// Levenshtein distance over characters (whitespace collapsed) divided by the longer length: 0 = identical, 1 = nothing shared.
    static func normalisedEditDistance(_ a: String, _ b: String) -> Double {
        func squash(_ s: String) -> [Character] { Array(s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")) }
        let x = squash(a), y = squash(b)
        if x.isEmpty && y.isEmpty { return 0 }
        if x.isEmpty || y.isEmpty { return 1 }
        var previous = Array(0...y.count), current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                current[j] = Swift.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return Double(previous[y.count]) / Double(Swift.max(x.count, y.count))
    }

    // MARK: POST

    enum PostVerdict: Equatable {
        case accept
        case reject(LuskoWriterRewriteReject)
    }

    static func postCheck(original: String, rewritten: String, profile: LuskoWriterProfile,
                          settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> PostVerdict {
        let before = score(of: original, profile: profile, settings: settings), after = score(of: rewritten, profile: profile, settings: settings)
        if after > before { return .reject(.featuresWorse) }
        if normalisedEditDistance(original, rewritten) < settings.minEditDistance, after >= before { return .reject(.trivialEdit) }
        return .accept
    }

    // MARK: summary

    struct EditSummary: Equatable {
        var wordsKept: Int
        var wordsAdded: Int
        var wordsRemoved: Int
        var distance: Double
        var featuresBefore: Int
        var featuresAfter: Int

        /// Counts only, no text: safe for a "last fix" row's tooltip and for logs.
        var description: String {
            String(format: "%d words kept, %d added, %d removed; %.0f%% of characters changed", locale: LuskoWriterFormat.posix, wordsKept, wordsAdded, wordsRemoved, distance * 100)
        }
    }

    static func summarise(original: String, rewritten: String, profile: LuskoWriterProfile,
                          settings: LuskoWriterRewriteGateSettings = LuskoWriterRewriteGateSettings()) -> EditSummary {
        let a = LuskoWriterText.words(in: original).map { normalised($0.text) }, b = LuskoWriterText.words(in: rewritten).map { normalised($0.text) }
        // longest common subsequence of words
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : Swift.max(table[i + 1][j], table[i][j + 1])
            }
        }
        let kept = table[0][0]
        return EditSummary(wordsKept: kept, wordsAdded: b.count - kept, wordsRemoved: a.count - kept,
                           distance: normalisedEditDistance(original, rewritten),
                           featuresBefore: score(of: original, profile: profile, settings: settings),
                           featuresAfter: score(of: rewritten, profile: profile, settings: settings))
    }
}
