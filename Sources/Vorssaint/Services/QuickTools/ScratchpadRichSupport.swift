// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Small, view-free rules the rich editor leans on, kept Foundation-only so the
// self-test runner covers them: the link colour, Markdown line-start shortcuts,
// list numbering, and the HTML scrubber that runs before any pasted markup
// reaches AppKit's HTML importer.

import Foundation

// MARK: - Link colour

extension ScratchpadRichSurface {
    /// Links are drawn in the palette's blue, never the system accent, which is
    /// a dark blue on a dark pad. The palette test holds every shade to 4.5:1 on
    /// every pad fill, so this does too.
    var link: LuskoPadRGB { ScratchpadTextColor.blue.rgb(on: self) }
}

// MARK: - Markdown shortcuts

enum ScratchpadRichShortcut {
    /// What typing a space after `prefix` at the start of a plain line turns the
    /// line into: `#`, `##`, `###`, `-`, `*`, `+`, `1.`, `[]`, `[ ]`, `[x]`, `>`.
    /// Nil when the prefix is anything else, so ordinary text is left alone.
    static func blockStyle(forLinePrefix prefix: String) -> ScratchpadRichText.BlockStyle? {
        typealias Style = ScratchpadRichText.BlockStyle
        switch prefix {
        case "#": return Style(kind: .h1)
        case "##": return Style(kind: .h2)
        case "###": return Style(kind: .h3)
        case "-", "*", "+": return Style(kind: .bullet)
        case "[]", "[ ]": return Style(kind: .task)
        case "[x]", "[X]": return Style(kind: .task, checked: true)
        case ">": return Style(kind: .quote, depth: 1)
        default: break
        }
        // Up to three digits, so a year at the start of a line stays a year.
        guard prefix.count >= 2, prefix.count <= 4, prefix.hasSuffix("."),
              prefix.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(prefix.dropLast()), number >= 1 else { return nil }
        return Style(kind: .numbered, ordinal: number == 1 ? nil : number)
    }
}

// MARK: - List numbering

extension ScratchpadRichText {
    /// The number each numbered line shows, nil for every other line. The same
    /// counting the Markdown mirror uses, so the editor and the mirror agree.
    static func numberLabels(for styles: [BlockStyle]) -> [Int?] {
        var runs = [Int: Int]()
        var labels: [Int?] = []
        labels.reserveCapacity(styles.count)
        for style in styles {
            switch style.kind {
            case .numbered:
                runs = runs.filter { $0.key <= style.depth }
                let number = runs[style.depth].map { $0 + 1 } ?? style.ordinal ?? 1
                runs[style.depth] = number
                labels.append(number)
            case .bullet, .task:
                runs = runs.filter { $0.key < style.depth }
                labels.append(nil)
            default:
                runs.removeAll()
                labels.append(nil)
            }
        }
        return labels
    }
}

// MARK: - HTML scrubbing

/// Rewrites pasted HTML to a small allow-list before AppKit's HTML importer
/// sees it. That importer fetches whatever the markup points at (an `<img>`, a
/// stylesheet `<link>`, a CSS `url(...)`), so a page copied from the web could
/// make the pad call out to a remote host. Only formatting tags survive, and
/// only the attributes that carry formatting, so nothing is left for it to load.
enum RichHTMLSanitizer {
    /// Beyond this the paste is treated as plain text.
    static let maximumBytes = 2_000_000

    private static let allowedTags: Set<String> = [
        "html", "body", "p", "div", "span", "br", "b", "strong", "i", "em", "u", "ins", "s", "strike", "del",
        "code", "pre", "tt", "kbd", "samp", "mark", "sub", "sup", "small", "big", "font",
        "a", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote",
        "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption", "hr"
    ]
    /// Tags whose contents are never wanted: scripts, styles, and anything that
    /// embeds or fetches another document.
    private static let droppedWithContent: Set<String> = [
        "script", "style", "iframe", "frame", "frameset", "object", "embed", "applet", "head", "title",
        "noscript", "template", "svg", "math", "video", "audio", "canvas", "textarea", "select", "button",
        "form", "noembed", "noframes", "xmp", "plaintext", "picture", "map"
    ]
    private static let voidTags: Set<String> = ["br", "hr"]
    private static let allowedStyleProperties: Set<String> = [
        "color", "background-color", "background", "font-weight", "font-style", "font-size",
        "font-family", "text-decoration", "text-decoration-line"
    ]
    private static let forbiddenValueWords = [
        "url", "image", "expression", "src", "var", "env", "attr", "javascript", "import", "behavior", "binding"
    ]

    /// The scrubbed markup, or nil when it is too large to process.
    static func sanitize(_ html: String) -> String? {
        let bytes = Array(html.utf8)
        guard bytes.count <= maximumBytes else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var index = 0
        let count = bytes.count

        func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        func lower(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }
        func find(_ needle: [UInt8], from start: Int) -> Int? {
            guard !needle.isEmpty, start <= count - needle.count else { return nil }
            var position = start
            while position <= count - needle.count {
                var matched = true
                for offset in needle.indices where lower(bytes[position + offset]) != needle[offset] {
                    matched = false
                    break
                }
                if matched { return position }
                position += 1
            }
            return nil
        }

        while index < count {
            let byte = bytes[index]
            guard byte == UInt8(ascii: "<") else {
                out.append(byte)
                index += 1
                continue
            }
            // Comments, doctypes, processing instructions and CDATA.
            if index + 1 < count, bytes[index + 1] == UInt8(ascii: "!") || bytes[index + 1] == UInt8(ascii: "?") {
                if index + 3 < count, bytes[index + 1] == UInt8(ascii: "!"), bytes[index + 2] == UInt8(ascii: "-"),
                   bytes[index + 3] == UInt8(ascii: "-") {
                    guard let end = find(Array("-->".utf8), from: index + 4) else { break }
                    index = end + 3
                } else {
                    guard let end = bytes[index...].firstIndex(of: UInt8(ascii: ">")) else { break }
                    index = end + 1
                }
                continue
            }
            let closing = index + 1 < count && bytes[index + 1] == UInt8(ascii: "/")
            let nameStart = index + (closing ? 2 : 1)
            guard nameStart < count, isLetter(bytes[nameStart]) else {
                // A lone "<" is text.
                out.append(contentsOf: Array("&lt;".utf8))
                index += 1
                continue
            }
            var nameEnd = nameStart
            while nameEnd < count, isLetter(bytes[nameEnd]) || (48...57).contains(bytes[nameEnd]) { nameEnd += 1 }
            let name = String(decoding: bytes[nameStart..<nameEnd].map(lower), as: UTF8.self)

            // Attributes, to the closing ">" outside any quotes.
            var cursor = nameEnd
            var quote: UInt8?
            var attributeBytes = [UInt8]()
            var terminated = false
            while cursor < count {
                let current = bytes[cursor]
                if let open = quote {
                    if current == open { quote = nil }
                } else if current == UInt8(ascii: "\"") || current == UInt8(ascii: "'") {
                    quote = current
                } else if current == UInt8(ascii: ">") {
                    terminated = true
                    break
                }
                attributeBytes.append(current)
                cursor += 1
            }
            guard terminated else { break }  // an unfinished tag ends the document
            index = cursor + 1
            let selfClosing = attributeBytes.last == UInt8(ascii: "/")

            if !closing, droppedWithContent.contains(name) {
                // <embed> and <frame> have no closing tag, so there is no content to skip.
                if selfClosing || name == "embed" || name == "frame" { continue }
                if let end = find(Array("</\(name)".utf8), from: index),
                   let close = bytes[end...].firstIndex(of: UInt8(ascii: ">")) {
                    index = close + 1
                } else {
                    break  // never closed: the rest of the document is that element's
                }
                continue
            }
            guard allowedTags.contains(name) else { continue }
            if closing {
                if !voidTags.contains(name) { out.append(contentsOf: Array("</\(name)>".utf8)) }
                continue
            }
            out.append(contentsOf: Array("<\(name)".utf8))
            for (key, value) in attributes(in: attributeBytes) {
                guard let kept = allowedAttribute(tag: name, key: key, value: value) else { continue }
                out.append(contentsOf: Array(" \(key)=\"\(kept)\"".utf8))
            }
            out.append(UInt8(ascii: ">"))
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Attributes

    private static func attributes(in bytes: [UInt8]) -> [(key: String, value: String)] {
        var result: [(String, String)] = []
        var index = 0
        let count = bytes.count
        func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12 }
        while index < count {
            while index < count, isSpace(bytes[index]) || bytes[index] == UInt8(ascii: "/") { index += 1 }
            let keyStart = index
            while index < count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: "="),
                  bytes[index] != UInt8(ascii: "/") { index += 1 }
            let key = String(decoding: bytes[keyStart..<index], as: UTF8.self).lowercased()
            while index < count, isSpace(bytes[index]) { index += 1 }
            var value = ""
            if index < count, bytes[index] == UInt8(ascii: "=") {
                index += 1
                while index < count, isSpace(bytes[index]) { index += 1 }
                if index < count, bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") {
                    let open = bytes[index]
                    index += 1
                    let start = index
                    while index < count, bytes[index] != open { index += 1 }
                    value = String(decoding: bytes[start..<min(index, count)], as: UTF8.self)
                    index = min(index + 1, count)
                } else {
                    let start = index
                    while index < count, !isSpace(bytes[index]) { index += 1 }
                    value = String(decoding: bytes[start..<index], as: UTF8.self)
                }
            }
            if !key.isEmpty { result.append((key, value)) }
        }
        return result
    }

    /// The attribute value as it may be written back, or nil to drop it. Only
    /// `href` on links, `color` on `font`, and a filtered `style` survive: no
    /// `src`, `srcset`, `background`, `poster`, `data` or event handler does.
    private static func allowedAttribute(tag: String, key: String, value: String) -> String? {
        switch key {
        case "href":
            guard tag == "a", let link = ScratchpadRichText.sanitizedLink(value),
                  !link.contains("\""), !link.contains("<"), !link.contains(">") else { return nil }
            return link
        case "color":
            guard tag == "font" else { return nil }
            return safeValue(value)
        case "style":
            let kept = value.split(separator: ";").compactMap { declaration -> String? in
                guard let colon = declaration.firstIndex(of: ":") else { return nil }
                let property = declaration[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let rawValue = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard allowedStyleProperties.contains(property), let safe = safeValue(rawValue) else { return nil }
                return "\(property): \(safe)"
            }
            return kept.isEmpty ? nil : kept.joined(separator: "; ")
        default:
            return nil
        }
    }

    /// A CSS value that is plain words, numbers, a hex colour or a colour
    /// function, with nothing that could name a resource.
    static func safeValue(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 120,
              trimmed.unicodeScalars.allSatisfy({ scalar in
                  scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || " #%.,-()'".unicodeScalars.contains(scalar))
              }) else { return nil }
        let lowered = trimmed.lowercased()
        if forbiddenValueWords.contains(where: { lowered.contains($0) }) { return nil }
        // Parentheses only for colour functions.
        let withoutColourFunctions = lowered.replacingOccurrences(
            of: "(rgb|rgba|hsl|hsla)\\([0-9 ,.%]*\\)", with: "", options: .regularExpression)
        if withoutColourFunctions.contains("(") || withoutColourFunctions.contains(")") { return nil }
        return trimmed
    }
}

// MARK: - What the format bar shows pressed

/// The bar's pressed state for a selection: which marks every selected
/// character has, the line kind, and the colour and highlight in force.
struct ScratchpadRichFormatState: Equatable {
    var bold = false, italic = false, underline = false, strike = false, code = false, link = false
    var heading = false, bullet = false, numbered = false, task = false, quote = false
    var color: ScratchpadTextColor?
    var highlight: ScratchpadHighlight?

    static let empty = ScratchpadRichFormatState()
    /// Beyond this the state is not worked out per keystroke.
    static let maximumUnits = 60_000

    init() {}

    init(rich: ScratchpadRichText, selection: NSRange, typing: ScratchpadRichText.Inline?) {
        guard rich.utf16Count <= Self.maximumUnits else { return }
        let inline = (selection.length == 0 ? typing : nil) ?? rich.inline(over: selection)
        bold = inline.bold; italic = inline.italic; underline = inline.underline
        strike = inline.strike; code = inline.code; link = inline.link != nil
        color = inline.color; highlight = inline.highlight
        let styles = rich.lineStyles
        let lines = rich.lineIndexes(for: selection)
        func all(_ kind: ScratchpadRichText.Kind) -> Bool { lines.allSatisfy { styles[$0].kind == kind } }
        heading = lines.allSatisfy { styles[$0].kind.headingLevel != nil }
        bullet = all(.bullet); numbered = all(.numbered); task = all(.task); quote = all(.quote)
    }
}
