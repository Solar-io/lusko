// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW1, rewrite guard RG1 (plan 6.1). Before the model sees a sentence, every protected span becomes a
// placeholder `⟦n⟧`; after, each placeholder is put back byte for byte. The model therefore never holds the facts it is
// not allowed to change, and a candidate that loses, repeats, invents or reorders a placeholder is refused.
//
// Masked: numbers and anything with a digit (times, money, percentages, dates), month and weekday names, URLs, emails,
// paths, @mentions, #tags, emoji, code, quoted text, the personal dictionary, tokens with angle brackets, and names
// (a capitalised word that does not start a sentence, plus runs of them: "Ana Maria Lopez" is one span).
//
// PURE and TEST-LINKED. No text is logged.

import Foundation

enum LuskoWriterMasking {
    static let open = "\u{27E6}"     // ⟦
    static let close = "\u{27E7}"    // ⟧

    struct Masked: Equatable {
        /// The text with spans replaced by `⟦1⟧ ⟦2⟧ …`, numbered in reading order.
        var text: String
        /// The original text of placeholder n, at index n - 1.
        var originals: [String]
    }

    static func placeholder(_ n: Int) -> String { open + String(n) + close }

    private static let months: Set<String> = ["january", "february", "march", "april", "june", "july", "august", "september", "october",
                                              "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec"]
    private static let weekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
                                                "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun"]
    /// Words that are capitalised mid-sentence for no reason but are not names; "I" and its contractions are handled apart.
    private static let capitalisedNonNames: Set<String> = ["i"]

    /// nil when the text already contains a bracket glyph (the placeholder alphabet is then ambiguous) or has nothing to mask safely.
    static func mask(_ text: String, dictionaryWords: Set<String> = []) -> Masked? {
        guard !text.contains(open), !text.contains(close) else { return nil }
        let spans = spanRanges(in: text, dictionaryWords: dictionaryWords)
        var out = "", originals = [String](), cursor = 0
        let ns = text as NSString
        for range in spans {
            out += ns.substring(with: NSRange(location: cursor, length: range.lowerBound - cursor))
            originals.append(ns.substring(with: NSRange(location: range.lowerBound, length: range.count)))
            out += placeholder(originals.count)
            cursor = range.upperBound
        }
        out += ns.substring(from: cursor)
        return Masked(text: out, originals: originals)
    }

    /// All protected ranges (UTF-16), sorted, merged, non-overlapping.
    static func spanRanges(in text: String, dictionaryWords: Set<String> = []) -> [Range<Int>] {
        let found = analyse(text, dictionaryWords: dictionaryWords)
        return merged(found.fixed + found.names)
    }

    /// `fixed`: numbers, links, code, quotes, dictionary words, dates. `names`: capitalised mid-sentence words.
    /// Kept apart so a guard can tell a NEW fact from a name that was already in the input.
    static func analyse(_ text: String, dictionaryWords: Set<String> = []) -> (fixed: [Range<Int>], names: [Range<Int>]) {
        var spans = LuskoWriterText.protectedSpans(in: text, dictionaryWords: dictionaryWords, protectQuotes: true)
        let ns = text as NSString
        let words = LuskoWriterText.words(in: text)

        // anything with a digit ($5.00, 10%, 3:30pm, 2026-10-26) is already a protected span (mixedToken) from LuskoWriterText

        // angle brackets: markup, or a tag trying to close the prompt's own frame
        let angle = try? NSRegularExpression(pattern: "<[^<>\\s]*>?|[^\\s<>]*>", options: [])
        angle?.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let r = match?.range, r.length > 0 else { return }
            spans.append(LuskoWriterSpan(range: r.location..<(r.location + r.length), kind: .code))
        }

        // month and weekday names (Capitalised only: "march" and "sat" are ordinary words)
        for word in words {
            guard let first = word.text.unicodeScalars.first, LuskoWriterText.isUpper(first) else { continue }
            let lower = word.text.lowercased()
            if lower != "may", months.contains(lower) || weekdays.contains(lower) {
                spans.append(LuskoWriterSpan(range: word.range, kind: .mixedToken))
            }
        }

        // names: capitalised, not at a sentence start, not "I"; consecutive ones separated by single spaces merge
        var run: Range<Int>?
        var names = [Range<Int>]()
        for word in words {
            let scalars = word.text.unicodeScalars
            guard let first = scalars.first else { continue }
            let isName = LuskoWriterText.isUpper(first) && LuskoWriterText.isLetter(first) && !startsSentence(text, at: word.range.lowerBound)
                && !capitalisedNonNames.contains(word.text.lowercased()) && !isFirstPersonContraction(word.text)
            if isName {
                if let current = run, ns.substring(with: NSRange(location: current.upperBound, length: word.range.lowerBound - current.upperBound)) == " " {
                    run = current.lowerBound..<word.range.upperBound
                } else {
                    if let current = run { names.append(current) }
                    run = word.range
                }
            } else if let current = run {
                names.append(current); run = nil
            }
        }
        if let current = run { names.append(current) }

        return (merged(spans.map { $0.range }), merged(names))
    }

    private static func isFirstPersonContraction(_ word: String) -> Bool {
        let lower = word.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        return lower == "i" || lower.hasPrefix("i'")
    }

    /// True when the character before `offset` (skipping spaces and opening punctuation) ends a sentence, or there is none.
    private static func startsSentence(_ text: String, at offset: Int) -> Bool {
        let ns = text as NSString
        var i = offset - 1
        while i >= 0 {
            let c = ns.character(at: i)
            if let scalar = Unicode.Scalar(c), CharacterSet.whitespaces.contains(scalar) || "([{\"'\u{201C}\u{2018}-*_".unicodeScalars.contains(scalar) { i -= 1; continue }
            break
        }
        guard i >= 0 else { return true }
        let c = ns.character(at: i)
        return c == 0x2E || c == 0x3F || c == 0x21 || c == 0x0A || c == 0x0D
    }

    private static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var out = [Range<Int>]()
        for r in ranges.sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) where !r.isEmpty {
            if let last = out.last, r.lowerBound <= last.upperBound {
                out[out.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }

    // MARK: placeholders in text

    /// The placeholder numbers in reading order (repeats included), or nil when a bracket glyph is malformed.
    static func placeholderNumbers(in text: String) -> [Int]? {
        var numbers = [Int]()
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = String(scalars[i])
            if s == close { return nil }
            if s == open {
                var j = i + 1, digits = ""
                while j < scalars.count, scalars[j].properties.numericType == .decimal, scalars[j].isASCII { digits.unicodeScalars.append(scalars[j]); j += 1 }
                guard j < scalars.count, String(scalars[j]) == close, let n = Int(digits), !digits.isEmpty else { return nil }
                numbers.append(n)
                i = j + 1
                continue
            }
            i += 1
        }
        return numbers
    }

    /// Puts the originals back. nil unless EVERY placeholder appears exactly once, in order 1…n, with nothing invented.
    static func unmask(_ masked: String, originals: [String]) -> String? {
        guard let numbers = placeholderNumbers(in: masked), numbers == (0..<originals.count).map({ $0 + 1 }) else { return nil }
        var out = masked
        // replace from the highest number down so "⟦1⟧" can never be a prefix of "⟦10⟧"; the glyph pair makes that safe anyway
        for n in stride(from: originals.count, through: 1, by: -1) {
            out = out.replacingOccurrences(of: placeholder(n), with: originals[n - 1])
        }
        return out
    }

    /// True when `text` carries no protected span of its own (placeholders aside): what a stored writing sample must look like.
    static func isMasked(_ text: String) -> Bool {
        let pattern = try? NSRegularExpression(pattern: "\u{27E6}[0-9]+\u{27E7}")
        let ns = text as NSString
        let probe = pattern?.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "placeholder") ?? text
        return spanRanges(in: probe).isEmpty
    }

    /// Masks a stored sample so it carries phrasing and not facts (digits, links, emails, names).
    static func maskForStorage(_ text: String, dictionaryWords: Set<String> = []) -> String? {
        mask(text, dictionaryWords: dictionaryWords)?.text
    }
}
