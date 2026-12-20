// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's custom words: names and terms the speech engine tends to mishear ("zenith" heard as "be spent"). TEST-LINKED,
// Foundation only. Three uses, all on this Mac: the words are hinted to the recognizer, "heard as" phrases are replaced
// deterministically after it, and the tidying model is told the preferred spellings. The list is stored as JSON in one
// preference; garbage reads as an empty list. Nothing here logs the words.

import Foundation

struct LuskoDictationWord: Equatable, Sendable, Codable {
    /// The spelling wanted ("zenith", "Lusko").
    var word: String
    /// What the engine tends to write instead ("be spent"); empty when only the hint and the spelling matter.
    var heard: String = ""
}

enum LuskoDictationVocabulary {
    static let maxEntries = 200
    static let maxLength = 60

    // MARK: storage

    static func decode(_ json: String) -> [LuskoDictationWord] {
        guard let data = json.data(using: .utf8), let raw = try? JSONDecoder().decode([LuskoDictationWord].self, from: data) else { return [] }
        return clean(raw)
    }

    static func encode(_ words: [LuskoDictationWord]) -> String {
        guard let data = try? JSONEncoder().encode(words), let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// Trims and collapses spaces, drops empty and over-long words, and keeps the first of any repeated pair.
    static func clean(_ words: [LuskoDictationWord]) -> [LuskoDictationWord] {
        var seen = Set<String>()
        var out: [LuskoDictationWord] = []
        for entry in words {
            let word = tidy(entry.word), heard = tidy(entry.heard)
            guard !word.isEmpty, word.count <= maxLength, heard.count <= maxLength else { continue }
            guard seen.insert(word.lowercased() + "\u{1}" + heard.lowercased()).inserted else { continue }
            out.append(LuskoDictationWord(word: word, heard: heard))
            if out.count == maxEntries { break }
        }
        return out
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // MARK: the three uses

    /// The words as the recognizer's contextual strings.
    static func hints(_ words: [LuskoDictationWord]) -> [String] {
        var seen = Set<String>()
        return clean(words).map(\.word).filter { seen.insert($0.lowercased()).inserted }
    }

    /// One line per word for the tidying model: the spelling, and what it is often mis-heard as.
    static func preferredSpellings(_ words: [LuskoDictationWord]) -> [String] {
        clean(words).map { entry in
            entry.heard.isEmpty ? entry.word : "\(entry.word) (often mis-heard as \(entry.heard))"
        }
    }

    /// Replaces every "heard as" phrase with its word, and fixes the case of a listed word itself ("lusko" becomes "Lusko").
    /// Case-insensitive and whole words only, so "be spent" inside "unbe spent" is left alone. A match that opens a
    /// sentence with a capital keeps its capital ("Be spent" becomes "Zenith").
    static func apply(_ text: String, words: [LuskoDictationWord]) -> String {
        var rules: [(pattern: String, replacement: String)] = []
        for entry in clean(words) {
            if !entry.heard.isEmpty { rules.append((entry.heard, entry.word)) }
            rules.append((entry.word, entry.word))
        }
        guard !rules.isEmpty, !text.isEmpty else { return text }
        let source = text as NSString
        var found: [(range: NSRange, replacement: String)] = []
        for rule in rules {
            let phrase = rule.pattern.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
            let pattern = "(?<![\\p{L}\\p{N}_])" + phrase + "(?![\\p{L}\\p{N}_])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                found.append((match.range, rule.replacement))
            }
        }
        // Earliest first, the longer phrase first at the same place, and nothing overlaps: a phrase beats the word inside it.
        found.sort { $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length }
        var chosen: [(range: NSRange, replacement: String)] = []
        var end = 0
        for item in found where item.range.location >= end {
            chosen.append(item)
            end = item.range.location + item.range.length
        }
        var result = source
        for item in chosen.reversed() {
            var replacement = item.replacement
            if opensSentence(source, at: item.range.location), source.substring(with: item.range).first?.isUppercase == true,
               let first = replacement.first, first.isLowercase {
                replacement = first.uppercased() + replacement.dropFirst()
            }
            result = result.replacingCharacters(in: item.range, with: replacement) as NSString
        }
        return result as String
    }

    /// True at the start of the text, or after sentence-ending punctuation or a line break (and the spaces after it).
    private static func opensSentence(_ text: NSString, at location: Int) -> Bool {
        var index = location - 1
        var sawBreak = false
        while index >= 0, let scalar = Unicode.Scalar(text.character(at: index)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            if scalar == "\n" { sawBreak = true }
            index -= 1
        }
        if index < 0 || sawBreak { return true }
        return [".", "!", "?"].contains(text.substring(with: NSRange(location: index, length: 1)))
    }
}
