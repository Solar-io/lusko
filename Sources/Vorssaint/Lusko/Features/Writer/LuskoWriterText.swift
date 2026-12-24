// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W (docs/lusko/WPW-WRITER.md §3.3, §6.1). Segmentation and protected spans.
//
// PURE and TEST-LINKED: Foundation only. Every range is a UTF-16 offset range, the unit
// NSSpellChecker, AX and NSString use, so a range found here can be handed to them unchanged.

import Foundation

/// A UTF-16 range inside a string that Writer must never edit.
struct LuskoWriterSpan: Equatable {
    enum Kind: String, CaseIterable {
        case code, fence, url, email, path, mention, hashtag, emoji
        case mixedToken      // contains a digit, or `.` `_` `/` `-` between alphanumerics
        case camelCase, allCaps, quoted, dictionary
    }
    var range: Range<Int>
    var kind: Kind
}

struct LuskoWriterWord: Equatable {
    var range: Range<Int>
    var text: String
}

struct LuskoWriterSentence: Equatable {
    /// Trimmed of surrounding whitespace, terminal punctuation included.
    var range: Range<Int>
    var text: String
}

enum LuskoWriterText {
    // MARK: scalar scan

    /// Scalars plus the UTF-16 offset of each, so scalar indexes map to UTF-16 ranges.
    struct Scan {
        let scalars: [Unicode.Scalar]
        let offsets: [Int]   // offsets.count == scalars.count + 1

        init(_ text: String) {
            scalars = Array(text.unicodeScalars)
            var running = 0
            var table = [Int]()
            table.reserveCapacity(scalars.count + 1)
            for scalar in scalars {
                table.append(running)
                running += scalar.value > 0xFFFF ? 2 : 1
            }
            table.append(running)
            offsets = table
        }

        func range(_ lower: Int, _ upper: Int) -> Range<Int> { offsets[lower]..<offsets[upper] }
    }

    static func substring(_ text: String, _ range: Range<Int>) -> String {
        let ns = text as NSString
        guard range.lowerBound >= 0, range.upperBound <= ns.length, range.lowerBound <= range.upperBound else { return "" }
        return ns.substring(with: NSRange(location: range.lowerBound, length: range.count))
    }

    static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || (scalar.properties.numericType != nil)
    }

    static func isApostrophe(_ scalar: Unicode.Scalar) -> Bool { scalar == "'" || scalar == "\u{2019}" }

    static func isLetter(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isAlphabetic }

    static func isUpper(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isUppercase }

    static func isLower(_ scalar: Unicode.Scalar) -> Bool { scalar.properties.isLowercase }

    static func hasLetters(_ text: String) -> Bool { text.unicodeScalars.contains(where: isLetter) }

    // MARK: words

    /// Maximal runs of letters and digits, with an apostrophe allowed between two letters
    /// (`don't`, `it's`). Digits-only runs are returned too; callers decide what to do with them.
    static func words(in text: String) -> [LuskoWriterWord] {
        let scan = Scan(text)
        var result = [LuskoWriterWord]()
        var i = 0
        let n = scan.scalars.count
        while i < n {
            guard isWordScalar(scan.scalars[i]) else { i += 1; continue }
            var j = i + 1
            while j < n {
                let s = scan.scalars[j]
                if isWordScalar(s) { j += 1; continue }
                if isApostrophe(s), j + 1 < n, isLetter(scan.scalars[j - 1]), isLetter(scan.scalars[j + 1]) { j += 1; continue }
                break
            }
            let range = scan.range(i, j)
            result.append(LuskoWriterWord(range: range, text: substring(text, range)))
            i = j
        }
        return result
    }

    // MARK: protected spans (§6.1)

    /// Every span Writer must leave byte-identical. Sorted by start, non-overlapping.
    /// - Parameters:
    ///   - dictionaryWords: the personal dictionary, compared case-insensitively on whole words.
    ///   - protectQuotes: also protect `"…"` / `“…”` text (Manual on a whole field).
    ///   - codeLike: also protect tokens that merely LOOK like code (a digit or `. _ -` inside a word, camelCase, ALLCAPS). The model
    ///     paths turn this off (2026-10-27: apps that hold code are excluded by the app exclusions, so ordinary text with numbers and
    ///     hyphens is reviewed normally); the deterministic rules keep it. Always protected: code, URLs, emails, @mentions, #tags, paths.
    static func protectedSpans(in text: String, dictionaryWords: Set<String> = [],
                               protectQuotes: Bool = false, codeLike: Bool = true) -> [LuskoWriterSpan] {
        let scan = Scan(text)
        let n = scan.scalars.count
        var spans = [LuskoWriterSpan]()
        var masked = [Bool](repeating: false, count: n)

        func add(_ lower: Int, _ upper: Int, _ kind: LuskoWriterSpan.Kind, mask: Bool) {
            guard upper > lower else { return }
            spans.append(LuskoWriterSpan(range: scan.range(lower, upper), kind: kind))
            if mask { for k in lower..<upper { masked[k] = true } }
        }

        // 1. fenced blocks and inline code. A run of N backticks closes at the next run of N.
        var i = 0
        while i < n {
            guard scan.scalars[i] == "`" else { i += 1; continue }
            var j = i
            while j < n, scan.scalars[j] == "`" { j += 1 }
            let runLength = j - i
            var k = j
            var close: Int?
            while k < n {
                if scan.scalars[k] == "`" {
                    var m = k
                    while m < n, scan.scalars[m] == "`" { m += 1 }
                    if m - k == runLength { close = m; break }
                    k = m
                } else { k += 1 }
            }
            if let close {
                add(i, close, runLength >= 3 ? .fence : .code, mask: true)
                i = close
            } else if runLength >= 3 {
                add(i, n, .fence, mask: true)   // unclosed fence: protect to the end
                i = n
            } else {
                var end = j
                while end < n, scan.scalars[end] != "\n" { end += 1 }
                add(i, end, .code, mask: true)  // unclosed inline code: protect to end of line
                i = end
            }
        }

        // 2. quoted text (optional)
        if protectQuotes {
            var q = 0
            while q < n {
                if masked[q] { q += 1; continue }
                let open = scan.scalars[q]
                let closer: Unicode.Scalar?
                if open == "\"" { closer = "\"" } else if open == "\u{201C}" { closer = "\u{201D}" } else { closer = nil }
                if let closer, let end = ((q + 1)..<max(n, q + 1)).first(where: { !masked[$0] && scan.scalars[$0] == closer }) {
                    add(q, end + 1, .quoted, mask: true)
                    q = end + 1
                } else { q += 1 }
            }
        }

        // 3. whitespace-delimited chunks, outside code
        var start = 0
        while start < n {
            if masked[start] || isWhitespace(scan.scalars[start]) { start += 1; continue }
            var end = start
            while end < n, !masked[end], !isWhitespace(scan.scalars[end]) { end += 1 }
            classifyChunk(scan, start, end, codeLike: codeLike, add: add)
            start = end
        }

        // 4. dictionary words
        if !dictionaryWords.isEmpty {
            let lowered = Set(dictionaryWords.map { $0.lowercased() })
            for word in words(in: text) where lowered.contains(word.text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")) {
                spans.append(LuskoWriterSpan(range: word.range, kind: .dictionary))
            }
        }
        return normalise(spans)
    }

    private static func isWhitespace(_ s: Unicode.Scalar) -> Bool { s.properties.isWhitespace }

    // MARK: tokens cut in two

    // What is checked is not always the whole token: the typing buffer can start after the `@`, `#`, `:`, `/` or backtick (a chat app's
    // suggestion menu takes focus), and a selection can start after it (a double-click selects `sam` of `@sam`). The field's own text tells.

    private static func head(_ text: String) -> [Unicode.Scalar] {
        var scalars = Array(text.unicodeScalars.prefix(while: { !isWhitespace($0) }))
        while let last = scalars.last, trailingTrim.contains(last) { scalars.removeLast() }
        return scalars
    }

    /// True when `text`, which follows `prefix` in the field, is the rest of a token that must not change: a mention, a `#channel`, an
    /// emoji code, a command, a path, a URL or code.
    static func continuesProtectedToken(after prefix: String, into text: String) -> Bool {
        let tail = String(String.UnicodeScalarView(prefix.unicodeScalars.reversed().prefix(while: { !isWhitespace($0) }).reversed()))
        if tail.contains("@") { return true }
        guard !tail.isEmpty else { return false }
        let cut = tail.utf16.count
        return protectedSpans(in: tail + String(String.UnicodeScalarView(head(text))), codeLike: false)
            .contains { $0.range.lowerBound < cut && $0.range.upperBound > cut }
    }

    /// True when writing `new` over `old`, which follows `prefix` in the field, would change a protected token that began in `prefix`.
    /// Punctuation added or removed after the token is not a change to it.
    static func altersProtectedToken(prefix: String, old: String, new: String) -> Bool {
        head(old) != head(new) && continuesProtectedToken(after: prefix, into: head(old).isEmpty ? new : old)
    }

    private static let leadingTrim: Set<Unicode.Scalar> = ["(", "[", "{", "<", "\"", "'", "\u{201C}", "\u{2018}", "*", "_"]
    private static let trailingTrim: Set<Unicode.Scalar> = [".", ",", ";", ":", "!", "?", ")", "]", "}", ">", "\"", "'", "\u{201D}", "\u{2019}", "*", "_", "~", "\u{2026}"]

    private static func classifyChunk(_ scan: Scan, _ start: Int, _ end: Int, codeLike: Bool,
                                      add: (Int, Int, LuskoWriterSpan.Kind, Bool) -> Void) {
        // :emoji: is checked before trimming, because the colons ARE the token
        var lo = start, hi = end
        var tail = hi
        while tail > lo, [".", ",", "!", "?", ")"].contains(scan.scalars[tail - 1]) { tail -= 1 }
        if tail - lo >= 3, scan.scalars[lo] == ":", scan.scalars[tail - 1] == ":",
           scan.scalars[(lo + 1)..<(tail - 1)].allSatisfy({ $0 == "_" || $0 == "+" || $0 == "-" || (isWordScalar($0) && $0.isASCII) }) {
            add(lo, tail, .emoji, false); return
        }
        while lo < hi, leadingTrim.contains(scan.scalars[lo]) { lo += 1 }
        while hi > lo, trailingTrim.contains(scan.scalars[hi - 1]) { hi -= 1 }
        guard hi > lo else { return }
        let core = Array(scan.scalars[lo..<hi])
        let coreString = String(String.UnicodeScalarView(core))
        let lower = coreString.lowercased()

        if lower.contains("://") || lower.hasPrefix("www.") || lower.hasPrefix("mailto:") { add(lo, hi, .url, false); return }
        if let at = core.firstIndex(of: "@"), at > 0, at < core.count - 1,
           core[(at + 1)...].contains("."), core[0...(at - 1)].allSatisfy({ isWordScalar($0) || ".+-_".unicodeScalars.contains($0) }) {
            add(lo, hi, .email, false); return
        }
        // Any other `@` before a letter is a mention, whatever is glued in front of it (`hi,@sam`, an invisible U+FEFF from a chat app).
        if core.indices.dropLast().contains(where: { core[$0] == "@" && isWordScalar(core[$0 + 1]) }) { add(lo, hi, .mention, false); return }
        // A `#channel`, also when glued to what is in front of it (`hi,#general`).
        if core[0] == "#" && core.dropFirst().contains(where: isWordScalar)
            || core.indices.dropLast().contains(where: { core[$0] == "#" && isWordScalar(core[$0 + 1]) }) { add(lo, hi, .hashtag, false); return }
        if lower.hasPrefix("/") && core.count > 1 || lower.hasPrefix("~/") || lower.hasPrefix("./") || lower.hasPrefix("../") || core.contains("/") {
            add(lo, hi, .path, false); return
        }
        // A Windows or network path.
        if core.contains("\\") && core.contains(where: isLetter) { add(lo, hi, .path, false); return }
        // An emoji code still being typed, or one the whole-token check above cannot see (`(:smile:)`, `hi:smile:`).
        if core.indices.dropLast().contains(where: { core[$0] == ":" && (isLetter(core[$0 + 1]) || core[$0 + 1] == "_" || core[$0 + 1] == "+") }) {
            add(lo, hi, .emoji, false); return
        }
        guard codeLike else { return }
        if core.contains(where: { $0.properties.numericType != nil }) { add(lo, hi, .mixedToken, false); return }
        // `.` `_` `-` between two word characters
        if core.count >= 3 {
            for k in 1..<(core.count - 1) where ".-_".unicodeScalars.contains(core[k]) && isWordScalar(core[k - 1]) && isWordScalar(core[k + 1]) {
                add(lo, hi, .mixedToken, false); return
            }
        }
        // camelCase / PascalCase: a lower-case letter directly followed by an upper-case one
        for k in 1..<max(core.count, 1) where isLower(core[k - 1]) && isUpper(core[k]) {
            add(lo, hi, .camelCase, false); return
        }
        // ALLCAPS of 2+ letters
        let letters = core.filter(isLetter)
        if letters.count >= 2, letters.allSatisfy(isUpper) { add(lo, hi, .allCaps, false); return }
    }

    /// Sort, and drop spans fully inside an earlier one; partially overlapping spans are merged.
    static func normalise(_ input: [LuskoWriterSpan]) -> [LuskoWriterSpan] {
        var result = [LuskoWriterSpan]()
        for span in input.sorted(by: { ($0.range.lowerBound, $0.range.upperBound) < ($1.range.lowerBound, $1.range.upperBound) }) {
            if let last = result.last, span.range.lowerBound < last.range.upperBound {
                if span.range.upperBound > last.range.upperBound {
                    result[result.count - 1].range = last.range.lowerBound..<span.range.upperBound
                }
            } else {
                result.append(span)
            }
        }
        return result
    }

    static func overlaps(_ range: Range<Int>, _ spans: [LuskoWriterSpan]) -> Bool {
        spans.contains { span in
            if range.isEmpty {
                // an insertion strictly inside a protected span splits it
                return range.lowerBound > span.range.lowerBound && range.lowerBound < span.range.upperBound
            }
            return range.lowerBound < span.range.upperBound && span.range.lowerBound < range.upperBound
        }
    }

    /// Fraction of letters/digits covered by protected spans (the "looks like code" skip rule).
    static func protectedFraction(of text: String, spans: [LuskoWriterSpan]) -> Double {
        let ns = text as NSString
        let total = ns.length
        guard total > 0 else { return 0 }
        let nonSpace = text.unicodeScalars.filter { !isWhitespace($0) }.count
        guard nonSpace > 0 else { return 0 }
        var covered = 0
        for span in spans {
            covered += substring(text, span.range).unicodeScalars.filter { !isWhitespace($0) }.count
        }
        return Double(covered) / Double(nonSpace)
    }

    // MARK: sentences

    private static let abbreviations: Set<String> = ["e.g", "i.e", "etc", "vs", "mr", "mrs", "ms", "dr", "st", "approx", "cf"]

    /// Sentences, split at `.`/`?`/`!`/`…` runs followed by whitespace or the end, and at every
    /// newline. Code and protected tokens never split a sentence. An abbreviation followed by a
    /// lower-case word does not end one.
    static func sentences(in text: String) -> [LuskoWriterSentence] {
        let scan = Scan(text)
        let n = scan.scalars.count
        let code = codeMask(scan)
        var result = [LuskoWriterSentence]()
        var begin = 0
        var i = 0

        func emit(_ lo: Int, _ hi: Int) {
            var a = lo, b = hi
            while a < b, isWhitespace(scan.scalars[a]) { a += 1 }
            while b > a, isWhitespace(scan.scalars[b - 1]) { b -= 1 }
            guard b > a else { return }
            let range = scan.range(a, b)
            result.append(LuskoWriterSentence(range: range, text: substring(text, range)))
        }

        while i < n {
            let s = scan.scalars[i]
            if code[i] { i += 1; continue }
            if s == "\n" || s == "\r" {
                emit(begin, i); begin = i + 1; i += 1; continue
            }
            if s == "." || s == "?" || s == "!" || s == "\u{2026}" {
                var j = i
                while j < n, !code[j], [".", "?", "!", "\u{2026}"].contains(scan.scalars[j]) { j += 1 }
                // allow closing quotes / brackets after the mark
                var k = j
                while k < n, !code[k], [")", "]", "\"", "\u{201D}", "'", "\u{2019}"].contains(scan.scalars[k]) { k += 1 }
                if k >= n || isWhitespace(scan.scalars[k]) {
                    if scan.scalars[i] == ".", j - i == 1, isAbbreviation(scan, before: i, afterIndex: k) {
                        i = j; continue
                    }
                    emit(begin, k); begin = k; i = k; continue
                }
                i = j; continue
            }
            i += 1
        }
        emit(begin, n)
        return result
    }

    private static func codeMask(_ scan: Scan) -> [Bool] {
        var mask = [Bool](repeating: false, count: scan.scalars.count)
        let text = String(String.UnicodeScalarView(scan.scalars))
        for span in protectedSpans(in: text) where span.kind == .code || span.kind == .fence {
            // convert the UTF-16 span back to scalar indexes
            guard let lo = scan.offsets.firstIndex(of: span.range.lowerBound),
                  let hi = scan.offsets.firstIndex(of: span.range.upperBound) else { continue }
            for k in lo..<hi { mask[k] = true }
        }
        return mask
    }

    private static func isAbbreviation(_ scan: Scan, before dot: Int, afterIndex: Int) -> Bool {
        var s = dot
        while s > 0, !isWhitespace(scan.scalars[s - 1]) { s -= 1 }
        let token = String(String.UnicodeScalarView(scan.scalars[s..<dot])).lowercased()
        guard abbreviations.contains(token) else { return false }
        var next = afterIndex
        while next < scan.scalars.count, isWhitespace(scan.scalars[next]) { next += 1 }
        guard next < scan.scalars.count else { return false }
        return isLower(scan.scalars[next])
    }

    /// The last sentence that contains a letter, or nil.
    static func finalSentence(of text: String) -> LuskoWriterSentence? {
        sentences(in: text).last(where: { hasLetters($0.text) })
    }

    // MARK: ending

    /// The trailing punctuation run of `text` (after trimming whitespace) and where it starts.
    static func trailingMark(of text: String) -> (mark: String, range: Range<Int>) {
        let scan = Scan(text)
        var end = scan.scalars.count
        while end > 0, isWhitespace(scan.scalars[end - 1]) { end -= 1 }
        var lo = end
        while lo > 0, [".", "?", "!", "\u{2026}"].contains(scan.scalars[lo - 1]) { lo -= 1 }
        let mark = String(String.UnicodeScalarView(scan.scalars[lo..<end]))
        return (mark, scan.range(lo, end))
    }

    /// UTF-16 offset just past the last non-whitespace character.
    static func contentEnd(of text: String) -> Int {
        let scan = Scan(text)
        var end = scan.scalars.count
        while end > 0, isWhitespace(scan.scalars[end - 1]) { end -= 1 }
        return scan.offsets[end]
    }
}
