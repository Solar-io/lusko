// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R11 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, S13, G48). The Code card's syntax colour: a native, table-driven scanner. No JavaScript
// engine, no dependency, no vendored highlighter (S13). Pure and Foundation-only, TEST-LINKED.
//
//   * WHAT IT READS. A row's `excerpt`, cut to `maxCharacters` (500), so a row never carries more than that however long its body is. A line holding only the
//     excerpt's gap marker is a gap: scanning starts again after it, and it has no tokens.
//   * WHAT IT SAYS. Per line, runs of UTF-16 offsets tagged comment, string, number, keyword, type or call. Whatever is not a run is plain. Colours are not
//     here (`LuskoClipCodeThemes`), so one scan serves every theme.
//   * THE LANGUAGE. 17 tables, the ones the page shows: CSS, Swift, HTML, Python, TypeScript, Go, Rust, Java, C#, C++, Ruby, PHP, Kotlin, SQL, Bash, YAML, JSON.
//     `guess` names one from the same kind of signals `LuskoClipCodeScore` uses, and answers nil under three points. Nil scans with a generic C-like table.
//   * HONEST LIMITS. It is a scanner, not a parser: it does not know a function from a method, and odd code (heredocs, regex literals, nested templates) gets rougher
//     colour than a grammar-driven highlighter would give. It covers 17 languages, not the site's claimed 50.

import Foundation

enum LuskoClipCodeKind: UInt8, CaseIterable, Sendable {
    case comment, string, number, keyword, type, call
}

struct LuskoClipCodeToken: Equatable, Sendable {
    var kind: LuskoClipCodeKind
    /// UTF-16 offset into its line, and length, so `NSRange(location: start, length: length)` addresses the line as an `NSString`.
    var start: Int
    var length: Int
}

enum LuskoClipCodeTokens {
    static let maxCharacters = 500

    /// Tokens for every line of `excerpt` (split on newlines, gap lines included, as `LuskoClipCardFace` splits it). `language` is a `LuskoClipCodeLanguages` id.
    static func lines(excerpt: String, language: String?) -> [[LuskoClipCodeToken]] {
        let table = LuskoClipCodeLanguages.table(for: language)
        var state = Scan.State.none
        var out: [[LuskoClipCodeToken]] = []
        for line in String(excerpt.prefix(maxCharacters)).split(separator: "\n", omittingEmptySubsequences: false) {
            if line == LuskoClipExcerpt.gapMarker {
                state = .none
                out.append([])
                continue
            }
            out.append(Scan.line(Array(line.utf16), table, &state))
        }
        return out
    }

    /// The language id the signals favour, nil under three points.
    static func guess(_ text: String) -> String? { LuskoClipCodeGuess.language(of: text) }

    // MARK: The scanner

    enum Scan {
        enum State: Equatable { case none, block, triple(Int), tag }

        private static let space: UInt16 = 0x20, tab: UInt16 = 0x09, backslash: UInt16 = 0x5C
        private static func ascii(_ c: Character) -> UInt16 { c.utf16.first ?? 0 }
        private static func isDigit(_ c: UInt16) -> Bool { c >= 0x30 && c <= 0x39 }
        private static func isLetter(_ c: UInt16) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c >= 0x80 }
        private static func isIdentStart(_ c: UInt16) -> Bool { isLetter(c) || c == 0x5F }
        private static func isIdent(_ c: UInt16) -> Bool { isIdentStart(c) || isDigit(c) }
        private static func isUpper(_ c: UInt16) -> Bool { c >= 0x41 && c <= 0x5A }
        private static func isHex(_ c: UInt16) -> Bool { isDigit(c) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66) }

        private static func matches(_ pattern: [UInt16], in u: [UInt16], at i: Int) -> Bool {
            guard !pattern.isEmpty, i + pattern.count <= u.count else { return false }
            for k in 0..<pattern.count where u[i + k] != pattern[k] { return false }
            return true
        }

        private static func find(_ pattern: [UInt16], in u: [UInt16], from i: Int) -> Int? {
            guard !pattern.isEmpty else { return nil }
            var j = i
            while j + pattern.count <= u.count {
                if u[j] == pattern[0], matches(pattern, in: u, at: j) { return j }
                j += 1
            }
            return nil
        }

        private static func nextNonSpace(_ u: [UInt16], from i: Int) -> UInt16? {
            var j = i
            while j < u.count { if u[j] != space && u[j] != tab { return u[j] }; j += 1 }
            return nil
        }

        /// One line. `state` carries an open block comment, triple-quoted string or HTML tag onto the next.
        static func line(_ u: [UInt16], _ lang: LuskoClipCodeLanguages.Table, _ state: inout State) -> [LuskoClipCodeToken] {
            var out: [LuskoClipCodeToken] = []
            let n = u.count
            var i = 0
            var atCommand = true
            func add(_ kind: LuskoClipCodeKind, _ from: Int, _ to: Int) { if to > from { out.append(LuskoClipCodeToken(kind: kind, start: from, length: to - from)) } }

            if lang.mode == .yaml, state == .none, let key = yamlKey(u) { add(.type, key.start, key.end); i = key.end + 1 }

            scanning: while i < n {
                switch state {
                case .block:
                    if let end = find(lang.blockClose, in: u, from: i) { add(.comment, i, end + lang.blockClose.count); i = end + lang.blockClose.count; state = .none } else { add(.comment, i, n); i = n }
                    continue scanning
                case .triple(let index):
                    let closer = lang.triples[index]
                    if let end = find(closer, in: u, from: i) { add(.string, i, end + closer.count); i = end + closer.count; state = .none } else { add(.string, i, n); i = n }
                    continue scanning
                case .tag:
                    i = tagBody(u, from: i, lang, &state, &out)
                    continue scanning
                case .none:
                    break
                }
                let c = u[i]
                if c == space || c == tab { i += 1; continue }

                for comment in lang.lineComments where matches(comment, in: u, at: i) {
                    // A `#` opens a comment at the start of a word only, so `$#`, `a#b` and a colour like `#fff` are not comments.
                    if comment == [0x23], i > 0, u[i - 1] != space, u[i - 1] != tab { continue }
                    add(.comment, i, n)
                    break scanning
                }
                if !lang.blockOpen.isEmpty, matches(lang.blockOpen, in: u, at: i) {
                    let body = i + lang.blockOpen.count
                    if let end = find(lang.blockClose, in: u, from: body) {
                        add(.comment, i, end + lang.blockClose.count)
                        i = end + lang.blockClose.count
                    } else {
                        state = .block
                        add(.comment, i, n)
                        i = n
                    }
                    continue
                }
                if lang.mode == .markup {
                    if c == ascii("<") { i = openTag(u, at: i, lang, &state, &out) } else { i += 1 }
                    continue
                }
                for (index, opener) in lang.triples.enumerated() where matches(opener, in: u, at: i) {
                    let body = i + opener.count
                    if let end = find(opener, in: u, from: body) {
                        add(.string, i, end + opener.count)
                        i = end + opener.count
                    } else {
                        state = .triple(index)
                        add(.string, i, n)
                        i = n
                    }
                    atCommand = false
                    continue scanning
                }
                if lang.quotes.contains(c) {
                    if lang.mode == .yaml, !yamlValueStart(u, before: i) { i += 1; continue }
                    if lang.id == "rust", c == 0x27, !(i + 2 < n && (u[i + 2] == 0x27 || u[i + 1] == backslash)) {
                        // A lifetime, `'a`, and not a character.
                        var j = i + 1
                        while j < n, isIdent(u[j]) { j += 1 }
                        add(.type, i, j)
                        i = max(j, i + 1)
                        continue
                    }
                    var j = i + 1
                    while j < n, u[j] != c { j += u[j] == backslash ? 2 : 1 }
                    let end = min(j + 1, n)
                    let isKey = (lang.mode == .json || lang.mode == .yaml) && nextNonSpace(u, from: end) == ascii(":")
                    add(isKey ? .type : .string, i, end)
                    i = end
                    atCommand = false
                    continue
                }
                if isDigit(c) || (c == ascii(".") && i + 1 < n && isDigit(u[i + 1]) && (i == 0 || !isIdent(u[i - 1]))) {
                    var j = i + 1
                    while j < n, isIdent(u[j]) || (u[j] == ascii(".") && j + 1 < n && isDigit(u[j + 1])) || (lang.mode == .css && u[j] == ascii("%")) { j += 1 }
                    add(.number, i, j)
                    i = j
                    atCommand = false
                    continue
                }
                if lang.sigils.contains(c), i + 1 < n, isIdentStart(u[i + 1]) || u[i + 1] == ascii("{") {
                    var j = i + 1
                    while j < n, isIdent(u[j]) { j += 1 }
                    i = max(j, i + 1)
                    atCommand = false
                    continue
                }
                if let prefix = lang.prefix, c == prefix, i + 1 < n, isIdentStart(u[i + 1]) {
                    var j = i + 1
                    while j < n, isIdent(u[j]) || (lang.dashIdents && u[j] == ascii("-")) { j += 1 }
                    add(.keyword, i, j)
                    i = j
                    continue
                }
                if lang.mode == .css, c == ascii(".") || c == ascii("#"), i + 1 < n, isIdentStart(u[i + 1]) {
                    var j = i + 1
                    while j < n, isIdent(u[j]) || u[j] == ascii("-") { j += 1 }
                    let hex = c == ascii("#") && [4, 5, 7, 9].contains(j - i) && u[(i + 1)..<j].allSatisfy(isHex)
                    add(hex ? .number : .type, i, j)
                    i = j
                    continue
                }
                if lang.mode == .shell, c == ascii("-"), !atCommand, i + 1 < n, isLetter(u[i + 1]) || u[i + 1] == ascii("-"), i == 0 || u[i - 1] == space {
                    var j = i + 1
                    while j < n, u[j] != space, u[j] != tab, u[j] != ascii("="), u[j] != ascii(";") { j += 1 }
                    add(.type, i, j)
                    i = j
                    continue
                }
                if isIdentStart(c) {
                    var j = i + 1
                    while j < n, isIdent(u[j]) || (lang.dashIdents && u[j] == ascii("-") && j + 1 < n && isIdent(u[j + 1])) { j += 1 }
                    let raw = String(decoding: u[i..<j], as: UTF16.self)
                    let word = lang.ignoresCase ? raw.lowercased() : raw
                    let after = nextNonSpace(u, from: j)
                    if lang.keywords.contains(word) {
                        add(.keyword, i, j)
                        atCommand = lang.mode == .shell && ["then", "do", "else", "if", "while", "elif", "until", "time"].contains(word)
                    } else if lang.types.contains(word) {
                        add(.type, i, j)
                        atCommand = false
                    } else if after == ascii("("), lang.mode != .css { add(.call, i, j); atCommand = false }
                    else if after == ascii("!"), lang.id == "rust" { add(.call, i, j); atCommand = false }
                    else if lang.mode == .shell, atCommand { add(.call, i, j); atCommand = false }
                    else if lang.mode == .css, after == ascii(":"), cssProperty(u, after: j) { add(.call, i, j); atCommand = false }
                    else if lang.mode == .css, after == ascii("{") { add(.type, i, j) }
                    else if lang.capitalisedTypes, isUpper(u[i]) { add(.type, i, j); atCommand = false }
                    else { atCommand = false }
                    i = j
                    continue
                }
                if lang.mode == .shell { atCommand = [0x7C, 0x3B, 0x26, 0x28].contains(c) }
                i += 1
            }
            return out
        }

        // MARK: CSS

        /// `name:` followed by a space or the end of the line is a declaration; `a:hover` is a selector.
        private static func cssProperty(_ u: [UInt16], after j: Int) -> Bool {
            var k = j
            while k < u.count, u[k] == space || u[k] == tab { k += 1 }
            return k + 1 >= u.count || u[k + 1] == space
        }

        // MARK: HTML

        /// At `<`. A tag name is a keyword; the attributes that follow are scanned by `tagBody`.
        private static func openTag(_ u: [UInt16], at i: Int, _ lang: LuskoClipCodeLanguages.Table, _ state: inout State, _ out: inout [LuskoClipCodeToken]) -> Int {
            var j = i + 1
            if j < u.count, u[j] == ascii("/") { j += 1 }
            let nameStart = j
            guard j < u.count, isLetter(u[j]) || u[j] == ascii("!") || u[j] == ascii("?") else { return i + 1 }
            while j < u.count, isIdent(u[j]) || u[j] == ascii("-") || u[j] == ascii(":") || u[j] == ascii("!") || u[j] == ascii("?") { j += 1 }
            out.append(LuskoClipCodeToken(kind: .keyword, start: nameStart, length: j - nameStart))
            state = .tag
            return j
        }

        /// Inside a tag: attribute names are types, quoted values are strings, and `>` closes it.
        private static func tagBody(_ u: [UInt16], from start: Int, _ lang: LuskoClipCodeLanguages.Table, _ state: inout State, _ out: inout [LuskoClipCodeToken]) -> Int {
            var i = start
            while i < u.count {
                let c = u[i]
                if c == ascii(">") { state = .none; return i + 1 }
                if c == 0x22 || c == 0x27 {
                    var j = i + 1
                    while j < u.count, u[j] != c { j += 1 }
                    let end = min(j + 1, u.count)
                    out.append(LuskoClipCodeToken(kind: .string, start: i, length: end - i))
                    i = end
                } else if isIdentStart(c) {
                    var j = i + 1
                    while j < u.count, isIdent(u[j]) || u[j] == ascii("-") || u[j] == ascii(":") || u[j] == ascii("@") { j += 1 }
                    out.append(LuskoClipCodeToken(kind: .type, start: i, length: j - i))
                    i = j
                } else {
                    i += 1
                }
            }
            return i
        }

        // MARK: YAML

        /// `key:` at the start of a line, after any `- `. Returns the key's offsets, trimmed.
        private static func yamlKey(_ u: [UInt16]) -> (start: Int, end: Int)? {
            var i = 0
            while i < u.count, u[i] == space { i += 1 }
            while i + 1 < u.count, u[i] == ascii("-"), u[i + 1] == space { i += 2; while i < u.count, u[i] == space { i += 1 } }
            let start = i
            guard start < u.count, u[start] != ascii("#"), u[start] != 0x22, u[start] != 0x27 else { return nil }
            while i < u.count {
                if u[i] == ascii(":") { return (i + 1 == u.count || u[i + 1] == space) && i > start ? (start, i) : nil }
                if u[i] == ascii("#") || u[i] == ascii("{") || u[i] == ascii("[") { return nil }
                i += 1
            }
            return nil
        }

        /// A YAML quote opens a string only where a value can start, so the apostrophe in `don't` stays plain.
        private static func yamlValueStart(_ u: [UInt16], before i: Int) -> Bool {
            var j = i - 1
            while j >= 0, u[j] == space { j -= 1 }
            return j < 0 || [ascii(":"), ascii("-"), ascii(","), ascii("["), ascii("{")].contains(u[j])
        }
    }
}
