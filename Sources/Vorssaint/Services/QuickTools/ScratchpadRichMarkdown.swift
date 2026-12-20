// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Markdown <-> rich text for the scratchpad.
//
// The rule that decides everything here: a note's characters are never lost.
// Markdown becomes rich text only when the converter can prove nothing visible
// disappeared. Otherwise (a table, an image, raw HTML, a setext heading, a
// heading deeper than 3 ...) the pad is imported as LITERAL text: its Markdown
// source, verbatim, with no formatting.
//
// The proof is one of two checks:
//   1. writing the rich text back to Markdown gives exactly the source, or
//   2. every character the import removed is Markdown syntax (marker
//      characters, digits, spaces) or part of a link address that is kept.
//
// The document is line oriented: each source line is one block, so a rich
// text and its Markdown mirror always have the same number of lines (fenced
// code blocks are the one block that spans lines).

import Foundation

extension ScratchpadRichText {
    /// Markdown (any line endings) to rich text. Never fails and never drops a
    /// character: what cannot be proven safe comes back as `literal`.
    init(markdown source: String) {
        let normalized = ScratchpadMarkdownImport.normalizedLineEndings(source)
        if let imported = ScratchpadMarkdownImport.convert(normalized),
           ScratchpadMarkdownImport.provesNoLoss(source: normalized, imported: imported) {
            self = imported.rich
        } else {
            self = ScratchpadRichText(string: normalized, literal: true)
        }
    }

    /// The Markdown mirror stored in the pad's `text`. Underline, colour and
    /// highlight have no Markdown form and are not in it.
    var markdown: String {
        literal ? string : ScratchpadMarkdownExport.markdown(for: self)
    }
}

// MARK: - Shared character classes

enum ScratchpadMarkdownChars {
    static func isASCIIPunctuation(_ u: UInt16) -> Bool {
        (0x21...0x2F).contains(u) || (0x3A...0x40).contains(u) || (0x5B...0x60).contains(u) || (0x7B...0x7E).contains(u)
    }

    static func isWhitespace(_ u: UInt16) -> Bool {
        u == 0x20 || u == 0x09 || u == 0x0A || u == 0xA0 || u == 0x1680 || (0x2000...0x200A).contains(u)
            || u == 0x202F || u == 0x205F || u == 0x3000
    }

    static func isPunctuation(_ u: UInt16) -> Bool {
        if u < 0x80 { return isASCIIPunctuation(u) }
        guard !(0xD800...0xDFFF).contains(u), let scalar = UnicodeScalar(u) else { return false }
        return Character(scalar).isPunctuation || Character(scalar).isSymbol
    }

    static func isAlphanumeric(_ u: UInt16) -> Bool {
        !isWhitespace(u) && !isPunctuation(u)
    }
}

// MARK: - Import

enum ScratchpadMarkdownImport {
    struct Imported {
        var rich: ScratchpadRichText
        /// Every link address kept in `rich`, concatenated.
        var linkURLs: [UInt16]
        var checkedTasks: Int
    }

    static func normalizedLineEndings(_ source: String) -> String {
        guard source.utf16.contains(13) else { return source }
        return source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Proof

    static func provesNoLoss(source: String, imported: Imported) -> Bool {
        let rich = imported.rich
        if ScratchpadMarkdownExport.markdown(for: rich) == source { return true }
        // Count what the import removed and require it to be syntax.
        var removed = [UInt16: Int]()
        for unit in source.utf16 where unit != 10 { removed[unit, default: 0] += 1 }
        for unit in rich.string.utf16 where unit != 10 {
            guard let have = removed[unit], have > 0 else { return false }
            removed[unit] = have - 1
        }
        for unit in imported.linkURLs {
            guard let have = removed[unit], have > 0 else { return false }
            removed[unit] = have - 1
        }
        var boxes = imported.checkedTasks
        let syntax = Set("#*_~`>[]()!\\-+.: \t".utf16)
        for (unit, count) in removed where count > 0 {
            if syntax.contains(unit) || (0x30...0x39).contains(unit) { continue }
            if unit == 0x78 || unit == 0x58 {  // the x of a checked task box
                boxes -= count
                if boxes < 0 { return false }
                continue
            }
            return false
        }
        return true
    }

    // MARK: Lines

    static let htmlLike = try! NSRegularExpression(pattern: "(?<!\\\\)<[A-Za-z/!?][^>]*>")
    static let imageLike = try! NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\(")
    static let definitionLike = try! NSRegularExpression(pattern: "^ {0,3}\\[[^\\]]+\\]:")
    static let tableRule = try! NSRegularExpression(
        pattern: "^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)+\\|?\\s*$|^\\s*\\|\\s*:?-+:?\\s*\\|?\\s*$")
    static let thematic = try! NSRegularExpression(pattern: "^ {0,3}([-*_])( *\\1){2,} *$")
    static let setext = try! NSRegularExpression(pattern: "^ {0,3}(=+|-{2,}) *$")

    static func matches(_ expression: NSRegularExpression, _ line: String) -> Bool {
        expression.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// More markup characters than this on one line and the pad stays literal.
    /// Matching brackets, backticks and emphasis on a line is quadratic in the
    /// number of them; real prose has a handful, a hostile line has thousands.
    static let maximumMarkupPerLine = 200

    static func markupCount(_ units: [UInt16]) -> Int {
        var count = 0
        for unit in units where unit == 0x5B || unit == 0x60 || unit == 0x2A || unit == 0x5F
            || unit == 0x7E || unit == 0x3C || unit == 0x21 || unit == 0x7C { count += 1 }
        return count
    }

    /// nil when the source holds something the converter does not model.
    static func convert(_ source: String) -> Imported? {
        let lines = source.components(separatedBy: "\n")
        var out = [UInt16]()
        var spans = [ScratchpadRichText.Span]()
        var blocks = [ScratchpadRichText.Block]()
        var urls = [UInt16]()
        var checkedTasks = 0
        var numberedRuns = Set<Int>()
        var previousWasText = false
        var emitted = 0

        func separator() {
            if emitted > 0 { out.append(10) }
            emitted += 1
        }
        func finishBlock(_ kind: ScratchpadRichText.Kind, depth: Int = 0, checked: Bool = false,
                         ordinal: Int? = nil, start: Int, inline: InlineResult) {
            for span in inline.spans {
                spans.append(.init(start: start + span.start, length: span.length, inline: span.inline))
            }
            urls.append(contentsOf: inline.urls)
            if kind != .paragraph {
                blocks.append(.init(start: start, length: out.count - start,
                                    style: .init(kind: kind, depth: depth, checked: checked, ordinal: ordinal)))
            }
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let units = Array(line.utf16)
            defer { index += 1 }

            // Fenced code.
            let firstNonSpace = units.firstIndex(where: { $0 != 0x20 }) ?? units.count
            if firstNonSpace < units.count, units[firstNonSpace] == 0x60 || units[firstNonSpace] == 0x7E {
                let fence = units[firstNonSpace]
                var run = 0
                while firstNonSpace + run < units.count, units[firstNonSpace + run] == fence { run += 1 }
                if run >= 3 {
                    // An info string, an indented fence or an inline ```code``` is not modelled.
                    if firstNonSpace == 0, units[run...].allSatisfy({ $0 == 0x20 || $0 == 0x09 }) {
                    var content: [[UInt16]] = []
                    var cursor = index + 1
                    var closed = false
                    while cursor < lines.count {
                        let candidate = Array(lines[cursor].utf16)
                        let trimmed = candidate.drop(while: { $0 == 0x20 })
                        let closing = trimmed.prefix(while: { $0 == fence })
                        if candidate.count - trimmed.count <= 3, closing.count >= run,
                           trimmed.dropFirst(closing.count).allSatisfy({ $0 == 0x20 || $0 == 0x09 }) {
                            closed = true
                            break
                        }
                        content.append(candidate)
                        cursor += 1
                    }
                    separator()
                    let start = out.count
                    for (row, text) in content.enumerated() {
                        if row > 0 { out.append(10) }
                        out.append(contentsOf: text)
                    }
                    blocks.append(.init(start: start, length: out.count - start, style: .init(kind: .code)))
                    numberedRuns.removeAll()
                    previousWasText = false
                    index = closed ? cursor : cursor - 1
                    continue
                    }
                    // An info string, an indented fence or an inline ```code``` spans
                    // lines in ways a line-by-line fallback cannot keep: the pad stays literal.
                    return nil
                }
            }

            // A line the importer does not model (a table row, a heading deeper
            // than 3, HTML, an image ...) stays as typed, a plain paragraph;
            // the rest of the pad converts around it.
            if literalLine(line, next: index + 1 < lines.count ? lines[index + 1] : nil,
                           previousWasText: previousWasText) {
                separator()
                out.append(contentsOf: units)
                numberedRuns.removeAll()
                previousWasText = false
                continue
            }

            separator()
            let start = out.count

            // Blank lines and thematic breaks stay as typed.
            if matches(thematic, line) || line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                out.append(contentsOf: units)
                numberedRuns.removeAll()
                previousWasText = false
                continue
            }

            // Headings.
            if units.first == 0x23 {
                var level = 0
                while level < units.count, units[level] == 0x23 { level += 1 }
                if level <= 6, level == units.count || units[level] == 0x20 {
                    guard level <= 3 else { return nil }
                    let text = level == units.count ? [] : Array(units[(level + 1)...])
                    guard let inline = parseInline(text) else { return nil }
                    out.append(contentsOf: inline.units)
                    finishBlock(level == 1 ? .h1 : level == 2 ? .h2 : .h3, start: start, inline: inline)
                    numberedRuns.removeAll()
                    previousWasText = false
                    continue
                }
            }

            // Quotes.
            if let quote = quotePrefix(units) {
                let rest = Array(units[quote.length...])
                if listMarker(rest) != nil || rest.first == 0x23 && headingLike(rest) { return nil }
                guard let inline = parseInline(rest) else { return nil }
                out.append(contentsOf: inline.units)
                finishBlock(.quote, depth: min(quote.depth, ScratchpadRichText.maximumDepth), start: start, inline: inline)
                numberedRuns.removeAll()
                previousWasText = false
                continue
            }

            // Lists and tasks.
            if let marker = listMarker(units) {
                let depth = min(marker.indent / 2, ScratchpadRichText.maximumDepth)
                var body = marker.contentStart <= units.count ? Array(units[marker.contentStart...]) : []
                var kind = marker.ordinal == nil ? ScratchpadRichText.Kind.bullet : .numbered
                var checked = false
                if kind == .bullet, body.count >= 3, body[0] == 0x5B, body[2] == 0x5D,
                   [0x20, 0x78, 0x58].contains(body[1]), body.count == 3 || body[3] == 0x20 {
                    kind = .task
                    checked = body[1] != 0x20
                    if checked { checkedTasks += 1 }
                    body = body.count == 3 ? [] : Array(body[4...])
                }
                guard let inline = parseInline(body) else { return nil }
                out.append(contentsOf: inline.units)
                var ordinal: Int?
                numberedRuns = numberedRuns.filter { $0 <= depth }
                if kind == .numbered {
                    if !numberedRuns.contains(depth), let number = marker.ordinal, number != 1 { ordinal = number }
                    numberedRuns.insert(depth)
                } else {
                    numberedRuns.remove(depth)
                }
                finishBlock(kind, depth: depth, checked: checked, ordinal: ordinal, start: start, inline: inline)
                previousWasText = false
                continue
            }

            // Plain paragraph.
            guard let inline = parseInline(units) else { return nil }
            out.append(contentsOf: inline.units)
            finishBlock(.paragraph, start: start, inline: inline)
            numberedRuns.removeAll()
            previousWasText = true
        }

        let rich = ScratchpadRichText(string: String(decoding: out, as: UTF16.self), spans: spans, blocks: blocks)
            .sanitized()
        return Imported(rich: rich, linkURLs: urls, checkedTasks: checkedTasks)
    }

    /// Whether the importer keeps this line exactly as typed, as a plain
    /// paragraph: what it does not model, so a table row or a deep heading does
    /// not turn the rest of the pad into raw Markdown. The export uses the same
    /// test, so such a line is written back verbatim, never backslash-escaped.
    static func literalLine(_ line: String, next: String?, previousWasText: Bool) -> Bool {
        let units = Array(line.utf16)
        let firstNonSpace = units.firstIndex(where: { $0 != 0x20 }) ?? units.count
        if firstNonSpace < units.count, units[firstNonSpace] == 0x60 || units[firstNonSpace] == 0x7E {
            let fence = units[firstNonSpace]
            var run = 0
            while firstNonSpace + run < units.count, units[firstNonSpace + run] == fence { run += 1 }
            if run >= 3 {
                // Only a bare fence in the first column opens a code block.
                return !(firstNonSpace == 0 && units[run...].allSatisfy({ $0 == 0x20 || $0 == 0x09 }))
            }
        }
        if markupCount(units) > maximumMarkupPerLine { return true }
        if matches(htmlLike, line) || matches(imageLike, line) || matches(definitionLike, line) { return true }
        if let next, line.contains("|"), matches(tableRule, next) { return true }
        if previousWasText, matches(setext, line) { return true }
        if matches(thematic, line) || line.allSatisfy({ $0 == " " || $0 == "\t" }) { return false }
        if units.first == 0x23 {
            var level = 0
            while level < units.count, units[level] == 0x23 { level += 1 }
            if level <= 6, level == units.count || units[level] == 0x20 {
                if level > 3 { return true }
                return parseInline(level == units.count ? [] : Array(units[(level + 1)...])) == nil
            }
        }
        if let quote = quotePrefix(units) {
            let rest = Array(units[quote.length...])
            if listMarker(rest) != nil || rest.first == 0x23 && headingLike(rest) { return true }
            return parseInline(rest) == nil
        }
        if let marker = listMarker(units) {
            var body = marker.contentStart <= units.count ? Array(units[marker.contentStart...]) : []
            if marker.ordinal == nil, body.count >= 3, body[0] == 0x5B, body[2] == 0x5D,
               [0x20, 0x78, 0x58].contains(body[1]), body.count == 3 || body[3] == 0x20 {
                body = body.count == 3 ? [] : Array(body[4...])
            }
            return parseInline(body) == nil
        }
        return parseInline(units) == nil
    }

    private static func headingLike(_ units: [UInt16]) -> Bool {
        var level = 0
        while level < units.count, units[level] == 0x23 { level += 1 }
        return level >= 1 && level <= 6 && (level == units.count || units[level] == 0x20)
    }

    private static func quotePrefix(_ units: [UInt16]) -> (depth: Int, length: Int)? {
        var cursor = 0
        var depth = 0
        while true {
            var look = cursor
            var spaces = 0
            while look < units.count, units[look] == 0x20, spaces < 3 { look += 1; spaces += 1 }
            guard look < units.count, units[look] == 0x3E else { break }
            depth += 1
            cursor = look + 1
            if cursor < units.count, units[cursor] == 0x20 { cursor += 1 }
        }
        return depth > 0 ? (depth, cursor) : nil
    }

    /// `indent` leading spaces, then `- `, `+ `, `* ` or `12. `, `12) `, or the
    /// marker alone on the line.
    static func listMarker(_ units: [UInt16]) -> (indent: Int, ordinal: Int?, contentStart: Int)? {
        var cursor = 0
        var indent = 0
        while cursor < units.count, units[cursor] == 0x20 || units[cursor] == 0x09 {
            indent += units[cursor] == 0x09 ? 2 : 1
            cursor += 1
        }
        guard cursor < units.count else { return nil }
        var ordinal: Int?
        if [0x2D, 0x2B, 0x2A].contains(units[cursor]) {
            cursor += 1
        } else if (0x30...0x39).contains(units[cursor]) {
            var number = 0
            let begin = cursor
            while cursor < units.count, (0x30...0x39).contains(units[cursor]), cursor - begin < 9 {
                number = number * 10 + Int(units[cursor] - 0x30)
                cursor += 1
            }
            guard cursor < units.count, units[cursor] == 0x2E || units[cursor] == 0x29 else { return nil }
            ordinal = number
            cursor += 1
        } else {
            return nil
        }
        guard cursor == units.count || units[cursor] == 0x20 else { return nil }
        return (indent, ordinal, min(cursor + 1, units.count))
    }

    // MARK: Inline

    struct InlineResult {
        var units: [UInt16] = []
        var spans: [ScratchpadRichText.Span] = []
        var urls: [UInt16] = []
    }

    private enum Token {
        case text([UInt16])
        case atom(InlineResult)
        case delimiter(Delimiter)
    }

    private struct Delimiter {
        var char: UInt16
        var original: Int
        var count: Int
        var canOpen: Bool
        var canClose: Bool
        var closerUsed = 0
        var openerUsed = 0
    }

    private struct Match {
        var opener: Int
        var closer: Int
        var used: Int
        var char: UInt16
    }

    static func parseInline(_ s: [UInt16], allowLinks: Bool = true) -> InlineResult? {
        typealias C = ScratchpadMarkdownChars
        var tokens: [Token] = []
        var text: [UInt16] = []
        func flush() {
            if !text.isEmpty { tokens.append(.text(text)); text = [] }
        }
        var i = 0
        while i < s.count {
            let u = s[i]
            switch u {
            case 0x5C where i + 1 < s.count && C.isASCIIPunctuation(s[i + 1]):
                text.append(s[i + 1])
                i += 2
            case 0x60:
                var run = 0
                while i + run < s.count, s[i + run] == 0x60 { run += 1 }
                if let close = closingBackticks(s, from: i + run, length: run) {
                    flush()
                    var content = Array(s[(i + run)..<close])
                    if content.count >= 2, content.first == 0x20, content.last == 0x20,
                       content.contains(where: { $0 != 0x20 }) {
                        content = Array(content[1..<(content.count - 1)])
                    }
                    guard !content.isEmpty else { return nil }
                    var atom = InlineResult()
                    atom.units = content
                    atom.spans = [.init(start: 0, length: content.count, inline: .init(code: true))]
                    tokens.append(.atom(atom))
                    i = close + run
                } else {
                    text.append(contentsOf: s[i..<(i + run)])
                    i += run
                }
            case 0x5B where allowLinks:
                if let link = parseLink(s, at: i) {
                    flush()
                    tokens.append(.atom(link.atom))
                    i = link.end
                } else {
                    text.append(u)
                    i += 1
                }
            case 0x2A, 0x5F, 0x7E:
                var run = 0
                while i + run < s.count, s[i + run] == u { run += 1 }
                if u == 0x7E, run != 2 {
                    text.append(contentsOf: s[i..<(i + run)])
                    i += run
                    continue
                }
                let before: UInt16? = i > 0 ? s[i - 1] : nil
                let after: UInt16? = i + run < s.count ? s[i + run] : nil
                let beforeSpace = before.map(C.isWhitespace) ?? true
                let afterSpace = after.map(C.isWhitespace) ?? true
                let beforePunct = before.map(C.isPunctuation) ?? false
                let afterPunct = after.map(C.isPunctuation) ?? false
                let left = !afterSpace && (!afterPunct || beforeSpace || beforePunct)
                let right = !beforeSpace && (!beforePunct || afterSpace || afterPunct)
                let opens = u == 0x5F ? left && (!right || beforePunct) : left
                let closes = u == 0x5F ? right && (!left || afterPunct) : right
                flush()
                tokens.append(.delimiter(.init(char: u, original: run, count: run, canOpen: opens, canClose: closes)))
                i += run
            default:
                text.append(u)
                i += 1
            }
        }
        flush()
        return resolve(tokens)
    }

    private static func closingBackticks(_ s: [UInt16], from: Int, length: Int) -> Int? {
        var i = from
        while i < s.count {
            if s[i] == 0x60 {
                var run = 0
                while i + run < s.count, s[i + run] == 0x60 { run += 1 }
                if run == length { return i }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    /// `[label](address)` at `index`, or nil (the bracket stays literal text).
    private static func parseLink(_ s: [UInt16], at index: Int) -> (atom: InlineResult, end: Int)? {
        var depth = 0
        var i = index
        var close: Int?
        while i < s.count {
            if s[i] == 0x5C, i + 1 < s.count { i += 2; continue }
            if s[i] == 0x5B { depth += 1 }
            if s[i] == 0x5D {
                depth -= 1
                if depth == 0 { close = i; break }
            }
            i += 1
        }
        guard let close, close > index + 1, close + 1 < s.count, s[close + 1] == 0x28 else { return nil }
        var parens = 1
        var j = close + 2
        var address: [UInt16] = []
        while j < s.count {
            if s[j] == 0x28 { parens += 1 }
            if s[j] == 0x29 {
                parens -= 1
                if parens == 0 { break }
            }
            address.append(s[j])
            j += 1
        }
        guard parens == 0, !address.isEmpty,
              !address.contains(where: { ScratchpadMarkdownChars.isWhitespace($0) || $0 < 0x20 }),
              let link = ScratchpadRichText.sanitizedLink(String(decoding: address, as: UTF16.self)),
              link.utf16.elementsEqual(address),
              let label = parseInline(Array(s[(index + 1)..<close]), allowLinks: false),
              !label.units.isEmpty
        else { return nil }
        var atom = label
        atom.spans.append(.init(start: 0, length: label.units.count, inline: .init(link: link)))
        atom.urls.append(contentsOf: address)
        return (atom, j + 1)
    }

    /// The CommonMark delimiter-stack pass: pairs openers with closers, then
    /// lays the text out with spans over the paired ranges.
    private static func resolve(_ input: [Token]) -> InlineResult? {
        var tokens = input
        var stack: [Int] = []
        var matches: [Match] = []

        for t in tokens.indices {
            guard case .delimiter(var closer) = tokens[t] else { continue }
            if closer.canClose {
                search: while closer.count > 0 {
                    var found: Int?
                    var depth = stack.count - 1
                    while depth >= 0 {
                        let candidate = stack[depth]
                        if case .delimiter(let opener) = tokens[candidate], opener.char == closer.char,
                           opener.canOpen, opener.count > 0 {
                            let oddMatch = (opener.canClose || closer.canOpen)
                                && (opener.original + closer.original) % 3 == 0
                                && !(opener.original % 3 == 0 && closer.original % 3 == 0)
                            if !oddMatch, closer.char != 0x7E || (opener.count >= 2 && closer.count >= 2) {
                                found = depth
                                break
                            }
                        }
                        depth -= 1
                    }
                    guard let found, case .delimiter(var opener) = tokens[stack[found]] else { break search }
                    let used = (opener.count >= 2 && closer.count >= 2) ? 2 : 1
                    matches.append(.init(opener: stack[found], closer: t, used: used, char: closer.char))
                    opener.count -= used
                    opener.openerUsed += used
                    closer.count -= used
                    closer.closerUsed += used
                    tokens[stack[found]] = .delimiter(opener)
                    stack.removeSubrange((found + 1)...)
                    if opener.count == 0 { stack.removeLast() }
                }
            }
            tokens[t] = .delimiter(closer)
            if closer.canOpen, closer.count > 0 { stack.append(t) }
        }

        // Lay out. A delimiter run reads, left to right: characters used as a
        // closer, the leftover as literal text, characters used as an opener.
        var result = InlineResult()
        var closeAt = [Int: Int]()
        var openAt = [Int: Int]()
        for (t, token) in tokens.enumerated() {
            switch token {
            case .text(let units):
                result.units.append(contentsOf: units)
            case .atom(let atom):
                let base = result.units.count
                result.units.append(contentsOf: atom.units)
                for span in atom.spans {
                    result.spans.append(.init(start: base + span.start, length: span.length, inline: span.inline))
                }
                result.urls.append(contentsOf: atom.urls)
            case .delimiter(let delimiter):
                closeAt[t] = result.units.count
                let leftover = delimiter.original - delimiter.closerUsed - delimiter.openerUsed
                result.units.append(contentsOf: Array(repeating: delimiter.char, count: leftover))
                openAt[t] = result.units.count
            }
        }
        for match in matches {
            guard let start = openAt[match.opener], let end = closeAt[match.closer], end > start else { continue }
            var inline = ScratchpadRichText.Inline()
            if match.char == 0x7E { inline.strike = true } else if match.used == 2 { inline.bold = true } else { inline.italic = true }
            result.spans.append(.init(start: start, length: end - start, inline: inline))
        }
        return result
    }
}
