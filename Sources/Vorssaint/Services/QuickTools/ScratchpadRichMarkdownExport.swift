// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Rich text -> the Markdown mirror stored in a pad's `text`. One line of the
// string is one line of Markdown, so the two never drift apart. Characters the
// importer would read as syntax are backslash-escaped, so the mirror reads back
// to the same rich text (the "stable after the first pass" rule).

import Foundation

enum ScratchpadMarkdownExport {
    private typealias C = ScratchpadMarkdownChars
    private typealias Inline = ScratchpadRichText.Inline

    private enum Mark: Equatable {
        case link(String), strike, bold, italic, code
    }

    static func markdown(for input: ScratchpadRichText) -> String {
        if input.literal { return input.string }
        let rich = input.sanitized()
        let units = Array(rich.string.utf16)
        let count = units.count

        var attributes = [Inline](repeating: .plain, count: count)
        for span in rich.spans {
            let markdownOnly = span.inline.markdownOnly
            for index in span.start..<span.end { attributes[index] = markdownOnly }
        }
        var blockAt = [Int: ScratchpadRichText.Block]()
        for block in rich.blocks { blockAt[block.start] = block }

        var lines: [String] = []
        var runs = [Int: Int]()
        var previousWasText = false
        var position = 0
        while position <= count {
            if let block = blockAt[position], block.kind == .code {
                lines.append(contentsOf: fencedLines(Array(units[block.start..<block.end])))
                runs.removeAll()
                previousWasText = false
                position = block.end + 1
                continue
            }
            var end = position
            while end < count, units[end] != 10 { end += 1 }
            let style = blockAt[position]?.style ?? .paragraph
            let text = Array(units[position..<end])
            let slice = Array(attributes[position..<end])

            // A plain line the importer keeps literal is written back as typed.
            if style.kind == .paragraph, !text.isEmpty, slice.allSatisfy({ $0 == .plain }) {
                let line = String(decoding: text, as: UTF16.self)
                var next: String?
                if end < count {
                    var nextEnd = end + 1
                    while nextEnd < count, units[nextEnd] != 10 { nextEnd += 1 }
                    next = String(decoding: units[(end + 1)..<nextEnd], as: UTF16.self)
                }
                if ScratchpadMarkdownImport.literalLine(line, next: next, previousWasText: previousWasText) {
                    runs.removeAll()
                    lines.append(line)
                    previousWasText = false
                    position = end + 1
                    continue
                }
            }

            switch style.kind {
            case .numbered:
                runs = runs.filter { $0.key <= style.depth }
            case .bullet, .task:
                runs = runs.filter { $0.key < style.depth }
            default:
                runs.removeAll()
            }

            var prefix = ""
            var escapeStart = false
            switch style.kind {
            case .paragraph, .code: escapeStart = true
            case .h1: prefix = text.isEmpty ? "#" : "# "
            case .h2: prefix = text.isEmpty ? "##" : "## "
            case .h3: prefix = text.isEmpty ? "###" : "### "
            case .bullet: prefix = String(repeating: " ", count: style.depth * 2) + "- "
            case .task: prefix = String(repeating: " ", count: style.depth * 2) + (style.checked ? "- [x] " : "- [ ] ")
            case .numbered:
                let number = runs[style.depth].map { $0 + 1 } ?? style.ordinal ?? 1
                runs[style.depth] = number
                prefix = String(repeating: " ", count: style.depth * 2) + "\(number). "
            case .quote:
                prefix = String(repeating: "> ", count: max(style.depth, 1))
                escapeStart = true
            }

            let body = inline(text, slice, escapeLineStart: escapeStart,
                              afterText: previousWasText && style.kind == .paragraph,
                              bulletBox: style.kind == .bullet)
            lines.append(prefix + body)
            previousWasText = style.kind == .paragraph && text.contains(where: { !C.isWhitespace($0) })
                && !ScratchpadMarkdownImport.matches(ScratchpadMarkdownImport.thematic, String(decoding: text, as: UTF16.self))
            position = end + 1
        }
        return lines.joined(separator: "\n")
    }

    private static func fencedLines(_ content: [UInt16]) -> [String] {
        var longest = 2
        var runLength = 0
        var atLineStart = true
        for unit in content {
            if unit == 0x60, atLineStart || runLength > 0 {
                runLength += 1
                longest = max(longest, runLength)
            } else {
                runLength = 0
            }
            atLineStart = unit == 10
        }
        let fence = String(repeating: "`", count: longest + 1)
        var lines = [fence]
        if !content.isEmpty {
            lines.append(contentsOf: String(decoding: content, as: UTF16.self).components(separatedBy: "\n"))
        }
        lines.append(fence)
        return lines
    }

    // MARK: One line

    private static func inline(_ units: [UInt16], _ input: [Inline], escapeLineStart: Bool,
                               afterText: Bool, bulletBox: Bool) -> String {
        var attributes = input
        trim(&attributes, units, on: { $0.bold }, same: { _, _ in true }, clear: { $0.bold = false })
        trim(&attributes, units, on: { $0.italic }, same: { _, _ in true }, clear: { $0.italic = false })
        trim(&attributes, units, on: { $0.strike }, same: { _, _ in true }, clear: { $0.strike = false })
        trim(&attributes, units, on: { $0.code }, same: { _, _ in true }, clear: { $0.code = false })
        trim(&attributes, units, on: { $0.link != nil }, same: { $0.link == $1.link }, clear: { $0.link = nil })

        var escape = escapeFlags(units, attributes)
        if lineStartEscapes(units, attributes, &escape, enabled: escapeLineStart,
                            afterText: afterText, bulletBox: bulletBox) {
            return String(decoding: units, as: UTF16.self)
        }

        var out: [UInt16] = []
        var open: [Mark] = []
        var codeClosers: [[UInt16]] = []
        var index = 0
        while index < units.count {
            let needed = marks(attributes[index])
            var common = 0
            while common < open.count, common < needed.count, open[common] == needed[common] { common += 1 }
            while open.count > common {
                close(open.removeLast(), into: &out, codeClosers: &codeClosers)
            }
            for mark in needed[common...] {
                if mark == .code {
                    var end = index
                    while end < units.count, marks(attributes[end]) == needed { end += 1 }
                    let content = Array(units[index..<end])
                    let fence = fenceLength(for: content)
                    let pad = content.first == 0x60 || content.last == 0x60
                        || (content.first == 0x20 && content.last == 0x20 && content.contains(where: { $0 != 0x20 }))
                    out.append(contentsOf: Array(repeating: 0x60, count: fence))
                    if pad { out.append(0x20) }
                    codeClosers.append((pad ? [0x20] : []) + Array(repeating: 0x60, count: fence))
                } else {
                    out.append(contentsOf: opening(mark))
                }
                open.append(mark)
            }
            if escape[index] { out.append(0x5C) }
            out.append(units[index])
            index += 1
        }
        while let last = open.popLast() { close(last, into: &out, codeClosers: &codeClosers) }
        return String(decoding: out, as: UTF16.self)
    }

    private static func marks(_ inline: Inline) -> [Mark] {
        var result: [Mark] = []
        if let link = inline.link { result.append(.link(link)) }
        if inline.strike { result.append(.strike) }
        if inline.bold { result.append(.bold) }
        if inline.italic { result.append(.italic) }
        if inline.code { result.append(.code) }
        return result
    }

    private static func opening(_ mark: Mark) -> [UInt16] {
        switch mark {
        case .link: return [0x5B]
        case .strike: return [0x7E, 0x7E]
        case .bold: return [0x2A, 0x2A]
        case .italic: return [0x2A]
        case .code: return []
        }
    }

    private static func close(_ mark: Mark, into out: inout [UInt16], codeClosers: inout [[UInt16]]) {
        switch mark {
        case .link(let url): out.append(contentsOf: Array("](\(encoded(url)))".utf16))
        case .code: out.append(contentsOf: codeClosers.popLast() ?? [])
        default: out.append(contentsOf: opening(mark))
        }
    }

    private static func fenceLength(for content: [UInt16]) -> Int {
        var longest = 0
        var run = 0
        for unit in content {
            run = unit == 0x60 ? run + 1 : 0
            longest = max(longest, run)
        }
        // A one-backtick fence unless the content has backticks of its own.
        return longest == 0 ? 1 : longest + 1
    }

    private static func encoded(_ url: String) -> String {
        var depth = 0
        var balanced = true
        for unit in url.utf16 {
            if unit == 0x28 { depth += 1 }
            if unit == 0x29 { depth -= 1; if depth < 0 { balanced = false } }
        }
        if depth != 0 { balanced = false }
        guard !balanced else { return url }
        return url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    /// Markers hug their text in Markdown: `** a**` is not bold. A mark's
    /// leading and trailing white space moves outside it.
    private static func trim(_ attributes: inout [Inline], _ units: [UInt16],
                             on: (Inline) -> Bool, same: (Inline, Inline) -> Bool,
                             clear: (inout Inline) -> Void) {
        var index = 0
        while index < attributes.count {
            guard on(attributes[index]) else { index += 1; continue }
            var end = index + 1
            while end < attributes.count, on(attributes[end]), same(attributes[index], attributes[end]) { end += 1 }
            var low = index
            while low < end, C.isWhitespace(units[low]) { clear(&attributes[low]); low += 1 }
            var high = end
            while high > low, C.isWhitespace(units[high - 1]) { clear(&attributes[high - 1]); high -= 1 }
            index = end
        }
    }

    // MARK: Escaping

    private static func escapeFlags(_ u: [UInt16], _ attributes: [Inline]) -> [Bool] {
        var flags = [Bool](repeating: false, count: u.count)
        // Where the last "](" and the last ">" are, found once, so a line of
        // thousands of brackets is not rescanned for each of them.
        var lastTail = -1
        var lastAngle = -1
        for index in u.indices {
            if u[index] == 0x3E { lastAngle = index }
            if u[index] == 0x5D, index + 1 < u.count, u[index + 1] == 0x28 { lastTail = index }
        }
        for i in u.indices where !attributes[i].code {
            let previous: UInt16? = i > 0 ? u[i - 1] : nil
            let next: UInt16? = i + 1 < u.count ? u[i + 1] : nil
            let inLink = attributes[i].link != nil
            switch u[i] {
            case 0x5C:
                flags[i] = next.map(C.isASCIIPunctuation) ?? false
            case 0x2A:
                let alone = (previous.map(C.isWhitespace) ?? true) && (next.map(C.isWhitespace) ?? true)
                flags[i] = !alone
            case 0x5F:
                let inWord = (previous.map(C.isAlphanumeric) ?? false) && (next.map(C.isAlphanumeric) ?? false)
                let alone = (previous.map(C.isWhitespace) ?? true) && (next.map(C.isWhitespace) ?? true)
                flags[i] = !(inWord || alone)
            case 0x7E:
                flags[i] = previous == 0x7E || next == 0x7E
            case 0x60:
                flags[i] = true
            case 0x5B:
                flags[i] = inLink || lastTail > i
            case 0x5D:
                flags[i] = inLink
            case 0x3C:
                if let next, (0x41...0x5A).contains(next) || (0x61...0x7A).contains(next) || [0x2F, 0x21, 0x3F].contains(next),
                   lastAngle > i {
                    flags[i] = true
                }
            default:
                break
            }
        }
        return flags
    }

    /// Escapes that depend on where a line starts. Returns true when the whole
    /// line is a break that is to be written exactly as it is.
    private static func lineStartEscapes(_ u: [UInt16], _ attributes: [Inline], _ flags: inout [Bool],
                                         enabled: Bool, afterText: Bool, bulletBox: Bool) -> Bool {
        let line = String(decoding: u, as: UTF16.self)
        if bulletBox, u.count >= 3, u[0] == 0x5B, u[2] == 0x5D, [0x20, 0x78, 0x58].contains(u[1]),
           u.count == 3 || u[3] == 0x20 {
            flags[0] = true
        }
        guard enabled else { return false }
        let isSetext = ScratchpadMarkdownImport.matches(ScratchpadMarkdownImport.setext, line)
        if ScratchpadMarkdownImport.matches(ScratchpadMarkdownImport.thematic, line) || isSetext {
            // Directly under a text line, `---` or `===` would make it a heading.
            if afterText, isSetext, let first = u.firstIndex(where: { $0 != 0x20 }) {
                flags[first] = true
                return false
            }
            return true
        }
        guard let first = u.firstIndex(where: { $0 != 0x20 && $0 != 0x09 }), !attributes[first].code else { return false }
        if first == 0, u[0] == 0x23 {
            var level = 0
            while level < u.count, u[level] == 0x23 { level += 1 }
            if level <= 6, level == u.count || u[level] == 0x20 { flags[0] = true }
        }
        if first <= 3, u[first] == 0x3E { flags[first] = true }
        if let marker = ScratchpadMarkdownImport.listMarker(u) {
            var at = first
            if marker.ordinal != nil {
                while at < u.count, (0x30...0x39).contains(u[at]) { at += 1 }
            }
            if at < u.count { flags[at] = true }
        }
        if ScratchpadMarkdownImport.matches(ScratchpadMarkdownImport.definitionLike, line) { flags[first] = true }
        return false
    }
}
