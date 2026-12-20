// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, WP-NL1 (docs/lusko/WPN-NL-RULES.md D-NL4). Text the model reads must never name a folder. These pure helpers find
// a folder path inside a sentence, and replace each one with FOLDER_1, FOLDER_2 before anything is sent (Suggest structure).
// PURE, TEST-LINKED.

import Foundation

enum LuskoOrganizerRuleText {
    /// A path found in a text: where it is and what it says.
    struct Found: Equatable, Sendable {
        var range: Range<String.Index>
        var path: String
    }

    /// Every folder path in `text`, left to right. A path starts at `~/`, at `/Users/`, or at an absolute path of two or more
    /// levels (`/Volumes/A/B`), and only at the start of a word: `1/2`, `and/or` and `https://x.com/a` are not paths. It runs to
    /// the end of the sentence (folder names hold spaces), or to the closing quote when it was opened by one, and a trailing
    /// `.,;:!?` or bracket is trimmed.
    static func paths(in text: String) -> [Found] {
        var found: [Found] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard startsPath(in: text, at: i) else { i = text.index(after: i); continue }
            let opener: Character? = i > text.startIndex ? text[text.index(before: i)] : nil
            let closer = opener.flatMap { closers[$0] }
            var end = i
            while end < text.endIndex, text[end] != "\n", text[end] != closer { end = text.index(after: end) }
            var trimmed = end
            while trimmed > i {
                let last = text[text.index(before: trimmed)]
                guard last.isWhitespace || trailingPunctuation.contains(last) else { break }
                trimmed = text.index(before: trimmed)
            }
            found.append(Found(range: i..<trimmed, path: String(text[i..<trimmed])))
            i = max(end, text.index(after: i))
        }
        return found
    }

    static func containsPath(_ text: String) -> Bool { !paths(in: text).isEmpty }

    static func firstPath(in text: String) -> String? { paths(in: text).first?.path }

    /// `text` with each path replaced by `FOLDER_n` (numbered from 1 in order), and the paths in that order.
    static func redactPaths(_ text: String) -> (text: String, folders: [String]) {
        var result = text
        let all = paths(in: text)
        for (offset, item) in all.enumerated().reversed() {
            result.replaceSubrange(item.range, with: "FOLDER_\(offset + 1)")
        }
        return (result, all.map(\.path))
    }

    private static let closers: [Character: Character] = ["\"": "\"", "\u{201C}": "\u{201D}", "'": "'", "\u{2018}": "\u{2019}"]
    private static let trailingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}"]

    /// A path begins here: `~/x`, `/Users/`, or `/a/b`, at the start of a word.
    private static func startsPath(in text: String, at i: String.Index) -> Bool {
        let c = text[i]
        guard c == "~" || c == "/" || c == "f" || c == "F" else { return false }
        if i > text.startIndex {
            let previous = text[text.index(before: i)]
            if previous.isLetter || previous.isNumber || "/~._-".contains(previous) { return false }
        }
        let rest = text[i...]
        // A file:// URL is a path too.
        if c == "f" || c == "F" { return rest.lowercased().hasPrefix("file://") && rest.dropFirst(7).first.map { !$0.isWhitespace } ?? false }
        if c == "~" {
            guard rest.hasPrefix("~/") else { return false }
            return rest.dropFirst(2).first.map { !$0.isWhitespace } ?? false
        }
        if rest.hasPrefix("/Users/") { return true }
        // Two or more levels: /name/more
        let afterSlash = rest.dropFirst()
        guard let nameEnd = afterSlash.firstIndex(where: { $0 == "/" || $0.isWhitespace }), nameEnd > afterSlash.startIndex,
              afterSlash[nameEnd] == "/" else { return false }
        return afterSlash[afterSlash.index(after: nameEnd)...].first.map { !$0.isWhitespace } ?? false
    }
}
