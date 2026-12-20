// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §2.4, §3.3). The spell-check seam.
//
// The protocol is PURE and TEST-LINKED. `LuskoWriterSystemSpellChecker` is the one AppKit
// adapter (NSSpellChecker). It is always called with an explicit language: without one,
// automatic language identification missed `teh` in a short sentence (spike S0, §2.4).
//
// Order matters and is what the tests pin: protected tokens and dictionary words are removed
// BEFORE guesses are asked for, because developer vocabulary (`webhook`, `npm`) is flagged and
// would otherwise get "corrections".

import AppKit
import Foundation

enum LuskoWriterDialect: String, Equatable, CaseIterable {
    case enUS = "en_US"
    case enGB = "en_GB"
    var language: String { rawValue }
}

protocol LuskoWriterSpellChecking {
    /// UTF-16 ranges of misspelled words in `text`, in the given dialect.
    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>]
    /// Candidate corrections for the word at `range` of `text`.
    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String]
    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool
}

/// No checker at all: nothing is misspelled. `candidates` over this yields only the forced corrections (the typo table and the
/// person's own entries), which need no checker.
struct LuskoWriterNoSpellChecker: LuskoWriterSpellChecking {
    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] { [] }
    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] { [] }
    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool { true }
}

/// What the pipeline does with one misspelling.
struct LuskoWriterSpellCandidate: Equatable {
    enum Action: Equatable {
        case forced(String)          // personal forced correction, no model
        case single(String)          // exactly one usable guess: apply
        case choose([String])        // several guesses: J1 picks
        /// The checker accepts the word on its own but flagged it in its sentence, and a guess is one slip of the hand away (`form`
        /// for `from`). Only the model may change it: it picks among the guesses and the word itself (keep).
        case contextual([String])
        case noGuess
    }
    var range: Range<Int>
    var word: String
    var action: Action
}

enum LuskoWriterSpelling {
    static let maxGuesses = 5

    /// Keep one-word, letters-and-apostrophe guesses, drop duplicates and the word itself.
    static func usableGuesses(_ raw: [String], for word: String) -> [String] {
        var seen = Set<String>([LuskoWriterDictionary.key(word)])
        var result = [String]()
        for guess in raw {
            let g = guess.trimmingCharacters(in: .whitespaces)
            guard !g.isEmpty,
                  g.unicodeScalars.allSatisfy({ LuskoWriterText.isLetter($0) || LuskoWriterText.isApostrophe($0) }),
                  seen.insert(LuskoWriterDictionary.key(g)).inserted else { continue }
            result.append(g)
            if result.count == maxGuesses { break }
        }
        return result
    }

    /// `guess` when it is exactly `word` cut in two at one space, each half a correct word ("This is" for "Thisis").
    static func splitGuess(_ guess: String, of word: String, checker: LuskoWriterSpellChecking, dialect: LuskoWriterDialect) -> String? {
        let parts = guess.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { LuskoWriterText.isLetter($0) } }),
              LuskoWriterDictionary.key(parts[0] + parts[1]) == LuskoWriterDictionary.key(word),
              parts.allSatisfy({ $0.count >= 2 || ["a", "i"].contains($0.lowercased()) }),
              parts.allSatisfy({ checker.isCorrect($0, dialect: dialect) }) else { return nil }
        return guess
    }

    /// Upper-case first letter followed only by lower-case letters, two letters or more ("Ornith"; not "I", "NASA", "iPhone").
    static func looksLikeName(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard scalars.count >= 2, LuskoWriterText.isUpper(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { LuskoWriterText.isLower($0) }
    }

    // MARK: a settled guess, no model

    /// The checker's guess for a misspelled `word` that needs no model: it shares the word's first letter, is within two edits,
    /// and beats EVERY other guess (any first letter) on a fixed ranking: fewer edits first, then a typo shape a hand makes (two
    /// letters swapped, a letter typed three times, a double letter dropped). A tie, or a rival that ranks as well, returns nil
    /// and the word is left alone (or goes to the model). Guesses are the checker's only; nothing is invented here. Measured,
    /// not guessed: `beees` -> `bees` (the checker lists `beers` first), `teh` -> `the`, `definately` -> `definitely`;
    /// `helo`, `wich`, `Thx` stay (several guesses rank alike).
    static func confidentGuess(for word: String, among guesses: [String]) -> String? {
        let typed = Array(LuskoWriterDictionary.key(word))
        guard typed.count >= 3, typed.allSatisfy({ $0.isLetter }) else { return nil }
        struct Ranked { var guess: String; var first: Bool; var distance: Int; var shaped: Bool }
        var ranked = [Ranked]()
        for guess in guesses {
            let other = Array(LuskoWriterDictionary.key(guess))
            // An apostrophe, space or hyphen guess is a different word (bee's), not the one that was meant.
            guard !other.isEmpty, other.allSatisfy({ $0.isLetter }) else { continue }
            let distance = restrictedDistance(typed, other)
            ranked.append(Ranked(guess: guess, first: other.first == typed.first, distance: distance,
                                 shaped: distance == 1 && isTypoShape(typed, other)))
        }
        ranked.sort { ($0.distance, $0.shaped ? 0 : 1) < ($1.distance, $1.shaped ? 0 : 1) }
        guard let best = ranked.first, best.first, (1...2).contains(best.distance) else { return nil }
        if ranked.count > 1 {
            let next = ranked[1]
            let clearer = best.distance < next.distance || (best.distance == next.distance && best.shaped && !next.shaped)
            guard clearer else { return nil }
        }
        return best.guess
    }

    /// Edit distance with an adjacent swap counted as one edit (optimal string alignment).
    static func restrictedDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { table[i][0] = i }
        for j in 0...b.count { table[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                table[i][j] = min(table[i - 1][j] + 1, table[i][j - 1] + 1, table[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    table[i][j] = min(table[i][j], table[i - 2][j - 2] + 1)
                }
            }
        }
        return table[a.count][b.count]
    }

    /// One edit that a hand makes: two neighbouring letters swapped; a letter typed one time too many next to its twin
    /// (`beees`, `Whaat`); a double letter typed once (`realy`, `occured`).
    static func isTypoShape(_ typed: [Character], _ guess: [Character]) -> Bool {
        if typed.count == guess.count {
            let differing = (0..<typed.count).filter { typed[$0] != guess[$0] }
            return differing.count == 2 && differing[1] == differing[0] + 1
                && typed[differing[0]] == guess[differing[1]] && typed[differing[1]] == guess[differing[0]]
        }
        let (longer, shorter) = typed.count > guess.count ? (typed, guess) : (guess, typed)
        guard longer.count == shorter.count + 1 else { return false }
        for i in 0..<longer.count {
            var cut = longer
            cut.remove(at: i)
            guard cut == shorter else { continue }
            if (i > 0 && longer[i] == longer[i - 1]) || (i + 1 < longer.count && longer[i] == longer[i + 1]) { return true }
        }
        return false
    }

    /// Candidates for `text`, already filtered. Forced corrections come first and need no flag
    /// from the checker; the checker is consulted for everything else.
    static func candidates(in text: String, checker: LuskoWriterSpellChecking, dialect: LuskoWriterDialect,
                           dictionary: LuskoWriterDictionary, protectQuotes: Bool = false,
                           protectNamesAtStart: Bool = false) -> [LuskoWriterSpellCandidate] {
        let spans = LuskoWriterText.protectedSpans(in: text, dictionaryWords: dictionary.contentSet, protectQuotes: protectQuotes)
        var result = [LuskoWriterSpellCandidate]()
        var handled = Set<Range<Int>>()

        for word in LuskoWriterText.words(in: text) where !LuskoWriterText.overlaps(word.range, spans) {
            if let forced = dictionary.forcedCorrection(for: word.text) {
                result.append(LuskoWriterSpellCandidate(range: word.range, word: word.text, action: .forced(forced)))
                handled.insert(word.range)
            }
        }
        for range in checker.misspelledRanges(in: text, dialect: dialect) where !handled.contains(range) {
            if LuskoWriterText.overlaps(range, spans) { continue }          // before guesses are asked for
            let word = LuskoWriterText.substring(text, range)
            // A word the checker accepts on its own is a dictionary word, whatever the sentence around it made the checker say
            // (2026-10-26: `is` came back as `as` in a fresh document). The CHECKER's guess never replaces it. (10-26): the model
            // fixes what Apple misses, so such a word may still be a real-word slip (`form` for `from`) that only the model may
            // settle, and only against a guess that is one hand slip away (swap or doubled letter): `is` -> `as` is neither. Forced
            // corrections (the typo table, the person's own entries) are handled above and never pass through here.
            if checker.isCorrect(word, dialect: dialect) {
                if looksLikeName(word) && !LuskoWriterGuards.isSentenceStart(text, at: range.lowerBound) { continue }
                let typed = Array(LuskoWriterDictionary.key(word))
                let slips = usableGuesses(checker.guesses(forRange: range, in: text, dialect: dialect), for: word).filter {
                    isTypoShape(typed, Array(LuskoWriterDictionary.key($0))) && checker.isCorrect($0, dialect: dialect)
                }
                if !slips.isEmpty {
                    result.append(LuskoWriterSpellCandidate(range: range, word: word, action: .contextual(slips.map { LuskoWriterCase.transfer(from: word, to: $0) })))
                }
                continue
            }
            // A capitalised word in the middle of a sentence is a name (Ornith, Beatrix): the checker's guess for it is a
            // different word, never a correction. A capitalised word at a sentence start is still judged.
            if looksLikeName(word), protectNamesAtStart || !LuskoWriterGuards.isSentenceStart(text, at: range.lowerBound) { continue }
            let rawGuesses = checker.guesses(forRange: range, in: text, dialect: dialect)
            // Two words run together ("Thisis"): when the checker's FIRST guess is the same letters split in two, that is the fix.
            // Otherwise the one-word guesses win ("Thisis" -> "Thesis").
            if let split = rawGuesses.first.flatMap({ splitGuess($0, of: word, checker: checker, dialect: dialect) }) {
                result.append(LuskoWriterSpellCandidate(range: range, word: word, action: .single(LuskoWriterCase.transfer(from: word, to: split))))
                continue
            }
            let guesses = usableGuesses(rawGuesses, for: word)
            let action: LuskoWriterSpellCandidate.Action
            switch guesses.count {
            case 0: action = .noGuess
            case 1: action = .single(LuskoWriterCase.transfer(from: word, to: guesses[0]))
            default: action = .choose(guesses.map { LuskoWriterCase.transfer(from: word, to: $0) })
            }
            result.append(LuskoWriterSpellCandidate(range: range, word: word, action: action))
        }
        return result.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

/// NSSpellChecker behind the protocol. App-side only; tests use a fake for the pipeline and one
/// real-checker case for the contract in §2.4.
final class LuskoWriterSystemSpellChecker: LuskoWriterSpellChecking {
    private let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private var checker: NSSpellChecker { NSSpellChecker.shared }

    func misspelledRanges(in text: String, dialect: LuskoWriterDialect) -> [Range<Int>] {
        let length = (text as NSString).length
        var result = [Range<Int>]()
        var offset = 0
        var iterations = 0
        while offset < length, iterations < 5_000 {
            iterations += 1
            let found = checker.checkSpelling(of: text, startingAt: offset, language: dialect.language,
                                              wrap: false, inSpellDocumentWithTag: tag, wordCount: nil)
            guard found.location != NSNotFound, found.length > 0 else { break }
            result.append(found.location..<(found.location + found.length))
            offset = found.location + found.length
        }
        return result
    }

    func guesses(forRange range: Range<Int>, in text: String, dialect: LuskoWriterDialect) -> [String] {
        checker.guesses(forWordRange: NSRange(location: range.lowerBound, length: range.count), in: text,
                        language: dialect.language, inSpellDocumentWithTag: tag) ?? []
    }

    func isCorrect(_ word: String, dialect: LuskoWriterDialect) -> Bool {
        let found = checker.checkSpelling(of: word, startingAt: 0, language: dialect.language,
                                          wrap: false, inSpellDocumentWithTag: tag, wordCount: nil)
        return found.location == NSNotFound
    }
}
