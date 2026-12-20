// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §3.3, WPW-8). Personal dictionary and forced corrections.
//
// PURE and TEST-LINKED. Dictionary words are never edited (G9, and they are removed from the
// spell checker's candidates before guesses are considered). Forced corrections ("replacements")
// apply without the model. Writer's corrections are separate from upstream Text Snippets.

import Foundation

struct LuskoWriterDictionary: Equatable {
    static let maxEntries = 5_000
    static let maxWordLength = 64

    private(set) var words: [String] = []                 // as the user typed them, unique case-insensitively
    private(set) var forced: [String: String] = [:]       // lower-cased `from` -> `to`
    private var keys = Set<String>()                      // key(word) for every entry in `words`
    /// WPW-8: the built-in table of common typos (`LuskoWriterBuiltInCorrections`) applies unless the person turned it off.
    private(set) var builtInEnabled = true
    /// WPW-7 delta (spec 2.5): words whose fix the person undid three times. Strike stops fixing them, and this survives a
    /// restart (lower-cased keys). Unlike a dictionary word they are still checked; only Strike's own change is withheld.
    private(set) var suppressed = Set<String>()

    init() {}

    mutating func setBuiltInEnabled(_ on: Bool) { builtInEnabled = on }

    /// Stops Strike fixing `word` (case-insensitive). False when it is not a word the dictionary can hold or is already stopped.
    @discardableResult
    mutating func suppress(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidWord(trimmed), suppressed.count < Self.maxEntries else { return false }
        return suppressed.insert(Self.key(trimmed)).inserted
    }

    mutating func unsuppress(_ word: String) { suppressed.remove(Self.key(word)) }

    /// The words whose fix G9 refuses: the ones undone three times this session plus the ones undone three times ever.
    func revertedWords(session: Set<String>) -> Set<String> { session.union(suppressed) }

    /// Normal form for comparison: lower case, typographic apostrophe folded.
    static func key(_ word: String) -> String {
        word.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
    }

    /// A word Writer will store: letters, apostrophes and hyphens, 1...64 units, at least one letter.
    static func isValidWord(_ word: String) -> Bool {
        guard !word.isEmpty, word.utf16.count <= maxWordLength, LuskoWriterText.hasLetters(word) else { return false }
        return word.unicodeScalars.allSatisfy { LuskoWriterText.isLetter($0) || LuskoWriterText.isApostrophe($0) || $0 == "-" }
    }

    var contentSet: Set<String> { keys }

    func contains(_ word: String) -> Bool { keys.contains(Self.key(word)) }

    @discardableResult
    mutating func add(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidWord(trimmed), words.count + forced.count < Self.maxEntries, !contains(trimmed) else { return false }
        forced.removeValue(forKey: Self.key(trimmed))   // "never edit" wins over "always rewrite"
        words.append(trimmed)
        keys.insert(Self.key(trimmed))
        return true
    }

    mutating func remove(_ word: String) {
        let k = Self.key(word)
        words.removeAll { Self.key($0) == k }
        keys.remove(k)
    }

    /// Add `from -> to`. Refused when either side is invalid, they are equal ignoring case, `to`
    /// is itself a `from` (a loop), or the table is full.
    @discardableResult
    mutating func addForced(from: String, to: String) -> Bool {
        let f = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidWord(f), Self.isValidWord(t), Self.key(f) != Self.key(t),
              forced[Self.key(t)] == nil, !forced.values.contains(where: { Self.key($0) == Self.key(f) }),
              words.count + forced.count < Self.maxEntries else { return false }
        words.removeAll { Self.key($0) == Self.key(f) }
        keys.remove(Self.key(f))
        forced[Self.key(f)] = t
        return true
    }

    mutating func removeForced(from: String) { forced.removeValue(forKey: Self.key(from)) }

    /// The replacement for `word` with the case of `word` carried over ("Teh" -> "The"). Order: a word in the
    /// dictionary is never rewritten; the person's own forced correction wins; then the built-in table, unless it is off.
    func forcedCorrection(for word: String) -> String? {
        let k = Self.key(word)
        guard !keys.contains(k) else { return nil }
        if let target = forced[k] { return LuskoWriterCase.transfer(from: word, to: target) }
        guard builtInEnabled, let target = LuskoWriterBuiltInCorrections.table[k] else { return nil }
        return LuskoWriterCase.transfer(from: word, to: target)
    }

    var forcedPairs: [(from: String, to: String)] {
        forced.sorted { $0.key < $1.key }.map { (from: $0.key, to: $0.value) }
    }

    // MARK: persistence (data only; the live store lives in WPW-8)

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(Payload(words: words, forced: forced, builtIn: builtInEnabled, suppressed: suppressed.sorted()))
    }

    /// Rebuilds through the validating mutators so a hand-edited file cannot smuggle in an
    /// invalid word, a loop, or more than `maxEntries`.
    static func decode(_ data: Data) -> LuskoWriterDictionary {
        var result = LuskoWriterDictionary()
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return result }
        for word in payload.words { result.add(word) }
        for (from, to) in payload.forced.sorted(by: { $0.key < $1.key }) { result.addForced(from: from, to: to) }
        result.builtInEnabled = payload.builtIn ?? true
        for word in payload.suppressed ?? [] { result.suppress(word) }
        return result
    }

    private struct Payload: Codable {
        var words: [String]
        var forced: [String: String]
        var builtIn: Bool?
        var suppressed: [String]?
    }
}

enum LuskoWriterCase {
    /// Carry the case pattern of `source` onto `target`: ALLCAPS (2+ letters) -> upper,
    /// Capitalised -> first letter upper, otherwise `target` as given.
    static func transfer(from source: String, to target: String) -> String {
        let letters = source.unicodeScalars.filter(LuskoWriterText.isLetter)
        guard let first = letters.first else { return target }
        if letters.count >= 2, letters.allSatisfy(LuskoWriterText.isUpper) { return target.uppercased() }
        if LuskoWriterText.isUpper(first) {
            guard let head = target.first else { return target }
            return head.uppercased() + target.dropFirst()
        }
        return target
    }

    /// Case pattern used by G4: nothing may change it except the `capital` kind.
    enum Pattern: Equatable { case lower, capitalised, upper, mixed }

    static func pattern(of word: String) -> Pattern {
        let letters = word.unicodeScalars.filter(LuskoWriterText.isLetter)
        guard let first = letters.first else { return .lower }
        if letters.allSatisfy(LuskoWriterText.isLower) { return .lower }
        if letters.count >= 2, letters.allSatisfy(LuskoWriterText.isUpper) { return .upper }
        if LuskoWriterText.isUpper(first), letters.dropFirst().allSatisfy(LuskoWriterText.isLower) { return .capitalised }
        if letters.count == 1 { return .capitalised }
        return .mixed
    }
}
