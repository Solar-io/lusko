// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The AppKit side of the rich model: rendering it to an NSAttributedString for
// an editor, reading an editor's text back, and normalising text pasted from
// other apps (RTF, HTML) down to what the model can hold.
//
// The persisted model keeps meaning, never looks. `attributedString(style:)`
// stamps two semantic attributes (`.scratchpadInline` per run, `.scratchpadBlock`
// per line) plus plain display attributes drawn from the user's font and the pad
// colour; display attributes are never read back.

import AppKit
import Foundation

extension NSAttributedString.Key {
    /// A `ScratchpadInlineBox` on every run that is not plain.
    static let scratchpadInline = NSAttributedString.Key("cloud.noet.lusko.scratchpad.inline")
    /// A `ScratchpadBlockBox` on every character of a line (its newline too)
    /// that is not a plain paragraph.
    static let scratchpadBlock = NSAttributedString.Key("cloud.noet.lusko.scratchpad.block")
}

/// NSObject boxes so NSAttributedString can compare and coalesce the values.
final class ScratchpadInlineBox: NSObject {
    let inline: ScratchpadRichText.Inline
    init(_ inline: ScratchpadRichText.Inline) { self.inline = inline }
    override func isEqual(_ object: Any?) -> Bool { (object as? ScratchpadInlineBox)?.inline == inline }
    override var hash: Int { inline.hashValue }
}

final class ScratchpadBlockBox: NSObject {
    let style: ScratchpadRichText.BlockStyle
    init(_ style: ScratchpadRichText.BlockStyle) { self.style = style }
    override func isEqual(_ object: Any?) -> Bool { (object as? ScratchpadBlockBox)?.style == style }
    override var hash: Int { style.hashValue }
}

/// What the editor draws with. The note itself carries none of this.
struct ScratchpadRichStyle {
    var font: NSFont
    var surface: ScratchpadRichSurface
    /// Plain text colour; defaults to the surface's ink.
    var ink: NSColor?
    /// Heading size relative to the body font for h1, h2, h3.
    var headingScales: [CGFloat] = [1.6, 1.3, 1.12]

    init(font: NSFont, surface: ScratchpadRichSurface, ink: NSColor? = nil) {
        self.font = font
        self.surface = surface
        self.ink = ink
    }

    func color(_ rgb: LuskoPadRGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255, blue: CGFloat(rgb.b) / 255, alpha: 1)
    }

    var inkColor: NSColor { ink ?? color(surface.ink) }
}

// MARK: - Rendering

extension ScratchpadRichText {
    /// The note as an attributed string: semantic attributes plus basic display
    /// attributes. List indents and markers are the editor's job.
    func attributedString(style: ScratchpadRichStyle) -> NSAttributedString {
        let rich = sanitized()
        let result = NSMutableAttributedString(string: rich.string)
        let full = NSRange(location: 0, length: result.length)
        result.addAttribute(.font, value: style.font, range: full)
        result.addAttribute(.foregroundColor, value: style.inkColor, range: full)

        let unitCount = rich.string.utf16.count

        for block in rich.blocks {
            var end = block.end
            if end < unitCount { end += 1 }  // the newline belongs to its line
            let range = NSRange(location: block.start, length: end - block.start)
            result.addAttribute(.scratchpadBlock, value: ScratchpadBlockBox(block.style), range: range)
            if let level = block.kind.headingLevel {
                result.addAttribute(.font, value: Self.font(style.font, bold: true, italic: false, scale: style.headingScales[level - 1]),
                                    range: range)
            } else if block.kind == .code {
                result.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: style.font.pointSize, weight: .regular),
                                    range: range)
            }
        }

        for span in rich.spans {
            let range = NSRange(location: span.start, length: span.length)
            let inline = span.inline
            result.addAttribute(.scratchpadInline, value: ScratchpadInlineBox(inline), range: range)
            var scale: CGFloat = 1
            if let level = Self.headingLevel(containing: span.start, blocks: rich.blocks) {
                scale = style.headingScales[level - 1]
            }
            if inline.bold || inline.italic || inline.code {
                let base: NSFont = inline.code
                    ? NSFont.monospacedSystemFont(ofSize: style.font.pointSize, weight: .regular)
                    : style.font
                let wasHeading = scale != 1
                result.addAttribute(.font, value: Self.font(base, bold: inline.bold || wasHeading, italic: inline.italic, scale: scale),
                                    range: range)
            }
            if inline.underline { result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if inline.strike { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if let link = inline.link, let url = URL(string: link) { result.addAttribute(.link, value: url, range: range) }
            if let color = inline.color {
                result.addAttribute(.foregroundColor, value: style.color(color.rgb(on: style.surface)), range: range)
            }
            if let highlight = inline.highlight {
                result.addAttribute(.backgroundColor, value: style.color(highlight.rgb(on: style.surface)), range: range)
            }
        }
        return result
    }

    private static func headingLevel(containing offset: Int, blocks: [Block]) -> Int? {
        var low = 0, high = blocks.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let block = blocks[mid]
            if offset < block.start { high = mid - 1 }
            else if offset > block.end { low = mid + 1 }
            else { return block.kind.headingLevel }
        }
        return nil
    }

    private static func font(_ base: NSFont, bold: Bool, italic: Bool, scale: CGFloat) -> NSFont {
        var traits = base.fontDescriptor.symbolicTraits
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: base.pointSize * scale) ?? base
    }
}

// MARK: - Reading back

extension ScratchpadRichText {
    /// Reads the note back from an editor's text storage. Only the semantic
    /// attributes count, so the editor's fonts and colours never leak in.
    /// `lastLine` styles an empty final line, which has no character to carry it.
    init(reading attributed: NSAttributedString, lastLine: BlockStyle? = nil) {
        let string = attributed.string
        let ns = string as NSString
        var spans: [Span] = []
        let full = NSRange(location: 0, length: ns.length)
        attributed.enumerateAttribute(.scratchpadInline, in: full, options: []) { value, range, _ in
            guard let box = value as? ScratchpadInlineBox, !box.inline.isPlain else { return }
            spans.append(Span(start: range.location, length: range.length, inline: box.inline))
        }

        var blocks: [Block] = []
        var start = 0
        while start <= ns.length {
            var lineEnd = start
            while lineEnd < ns.length, ns.character(at: lineEnd) != 10 { lineEnd += 1 }
            var style: BlockStyle?
            if lineEnd < ns.length {
                style = (attributed.attribute(.scratchpadBlock, at: lineEnd, effectiveRange: nil) as? ScratchpadBlockBox)?.style
            } else if lineEnd > start {
                style = (attributed.attribute(.scratchpadBlock, at: start, effectiveRange: nil) as? ScratchpadBlockBox)?.style
            } else {
                style = lastLine
            }
            if let style, style.kind != .paragraph {
                if style.kind == .code, let last = blocks.last, last.kind == .code, last.end + 1 == start {
                    blocks[blocks.count - 1].length = lineEnd - last.start
                } else {
                    blocks.append(Block(start: start, length: lineEnd - start, style: style))
                }
            }
            start = lineEnd + 1
        }
        self = ScratchpadRichText(string: string, spans: spans, blocks: blocks).sanitized()
    }
}

// MARK: - Normalising pasted text

extension ScratchpadRichText {
    /// Text from another app (RTF or HTML read into an attributed string),
    /// reduced to what a note can hold: bold, italic, underline, strike, code,
    /// safe links, named colours, headings, lists and tab-separated tables.
    /// Fonts, sizes, shadows, baselines and attachments are dropped.
    /// `bodySize` is the size of ordinary text; when nil the most common size.
    init(normalizing source: NSAttributedString, bodySize: CGFloat? = nil) {
        let ns = source.string as NSString
        let reference = bodySize ?? Self.commonFontSize(in: source)
        var out = [UInt16]()
        var spans: [Span] = []
        var blocks: [Block] = []
        var lastTableRow: (table: ObjectIdentifier, row: Int)?
        var lastLineWasEmptyFirst = true

        func appendNewlineSeparator() {
            if !lastLineWasEmptyFirst { out.append(10) }
            lastLineWasEmptyFirst = false
        }

        var paragraphStart = 0
        while paragraphStart < ns.length {
            var start = 0, end = 0, contentsEnd = 0
            ns.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd,
                                 for: NSRange(location: paragraphStart, length: 0))
            paragraphStart = end

            let paragraphStyle = source.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
            var contentStart = start

            // Table cells share a row: join them with a tab instead of a new line.
            var joinedToRow = false
            if let cell = paragraphStyle?.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first {
                let key = (ObjectIdentifier(cell.table), cell.startingRow)
                if let last = lastTableRow, last.table == key.0, last.row == key.1 {
                    joinedToRow = true
                }
                lastTableRow = key
            } else {
                lastTableRow = nil
            }

            // List markers arrive as text ("\t•\t"); the block says it instead.
            var blockStyle = BlockStyle()
            if let lists = paragraphStyle?.textLists, let list = lists.last {
                let depth = min(lists.count - 1, Self.maximumDepth)
                let format = list.markerFormat.rawValue
                if format.contains("check") { blockStyle = BlockStyle(kind: .task, depth: depth) }
                else if format.contains("decimal") || format.contains("alpha") || format.contains("roman") {
                    blockStyle = BlockStyle(kind: .numbered, depth: depth)
                } else { blockStyle = BlockStyle(kind: .bullet, depth: depth) }
                contentStart = Self.skipListMarker(in: ns, from: start, to: contentsEnd)
            } else if contentsEnd > start {
                blockStyle.kind = Self.headingKind(source, range: NSRange(location: start, length: contentsEnd - start),
                                                   reference: reference)
            }

            if joinedToRow, !out.isEmpty, out.last == 10 { out.removeLast(); out.append(9) }
            else if joinedToRow { out.append(9) }
            else { appendNewlineSeparator() }

            let lineStart = out.count
            var cursor = contentStart
            while cursor < contentsEnd {
                var runRange = NSRange(location: 0, length: 0)
                let attributes = source.attributes(at: cursor, longestEffectiveRange: &runRange,
                                                   in: NSRange(location: cursor, length: contentsEnd - cursor))
                cursor = runRange.location + runRange.length
                let piece = Self.cleanedUnits(ns.substring(with: runRange))
                guard !piece.isEmpty else { continue }
                let inline = Self.inline(from: attributes, isHeading: blockStyle.kind.headingLevel != nil)
                if !inline.isPlain {
                    spans.append(Span(start: out.count, length: piece.count, inline: inline))
                }
                out.append(contentsOf: piece)
            }
            if blockStyle.kind != .paragraph, !joinedToRow {
                blocks.append(Block(start: lineStart, length: out.count - lineStart, style: blockStyle))
            }
        }
        // A trailing newline in the source is the end of its last paragraph.
        let result = ScratchpadRichText(string: String(decoding: out, as: UTF16.self), spans: spans, blocks: blocks)
        self = result.sanitized()
    }

    private static func cleanedUnits(_ text: String) -> [UInt16] {
        var units: [UInt16] = []
        for unit in text.utf16 {
            switch unit {
            case 0xFFFC, 0x0000: continue            // attachments, NUL
            case 0x0B, 0x0C, 0x2028, 0x2029, 0x0D: units.append(10)  // soft breaks become lines
            default: units.append(unit)
            }
        }
        return units
    }

    private static func commonFontSize(in source: NSAttributedString) -> CGFloat {
        var weight = [CGFloat: Int]()
        source.enumerateAttribute(.font, in: NSRange(location: 0, length: source.length), options: []) { value, range, _ in
            if let font = value as? NSFont { weight[(font.pointSize * 2).rounded() / 2, default: 0] += range.length }
        }
        return weight.max(by: { $0.value < $1.value })?.key ?? 13
    }

    private static func headingKind(_ source: NSAttributedString, range: NSRange, reference: CGFloat) -> Kind {
        guard reference > 0 else { return .paragraph }
        var smallest = CGFloat.greatestFiniteMagnitude
        source.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let text = (source.string as NSString).substring(with: subrange)
            guard text.contains(where: { !$0.isWhitespace }) else { return }
            smallest = min(smallest, (value as? NSFont)?.pointSize ?? 0)
        }
        guard smallest.isFinite, smallest > 0 else { return .paragraph }
        let ratio = smallest / reference
        if ratio >= 1.6 { return .h1 }
        if ratio >= 1.3 { return .h2 }
        if ratio >= 1.12 { return .h3 }
        return .paragraph
    }

    /// Drops the "\t•\t" or "\t1.\t" a list item starts with.
    private static func skipListMarker(in ns: NSString, from start: Int, to end: Int) -> Int {
        var index = start
        while index < end, ns.character(at: index) == 9 { index += 1 }
        var scan = index
        while scan < end, scan - index <= 10, ns.character(at: scan) != 9 { scan += 1 }
        guard scan < end, ns.character(at: scan) == 9, scan > index else { return start }
        let marker = ns.substring(with: NSRange(location: index, length: scan - index))
        let pattern = "^(\\p{P}|\\p{S}|\\d{1,4}[.)]|[A-Za-z]{1,4}[.)]|\\[.\\]|\\u2610|\\u2611|\\u2612)$"
        guard marker.range(of: pattern, options: .regularExpression) != nil else { return start }
        return scan + 1
    }

    private static func inline(from attributes: [NSAttributedString.Key: Any], isHeading: Bool) -> Inline {
        var inline = Inline()
        if let font = attributes[.font] as? NSFont {
            let traits = font.fontDescriptor.symbolicTraits
            inline.bold = traits.contains(.bold)
            inline.italic = traits.contains(.italic)
            inline.code = traits.contains(.monoSpace) || font.isFixedPitch
        }
        if isHeading { inline.bold = true }
        if let value = attributes[.link] {
            let raw = (value as? URL)?.absoluteString ?? (value as? String)
            inline.link = sanitizedLink(raw)
        }
        if let underline = attributes[.underlineStyle] as? Int, underline != 0, inline.link == nil { inline.underline = true }
        if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 { inline.strike = true }
        if inline.link == nil, let color = attributes[.foregroundColor] as? NSColor,
           let rgb = color.usingColorSpace(.sRGB), rgb.alphaComponent > 0.5 {
            inline.color = ScratchpadTextColor.nearest(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        }
        if let color = attributes[.backgroundColor] as? NSColor,
           let rgb = color.usingColorSpace(.sRGB), rgb.alphaComponent > 0.3 {
            inline.highlight = ScratchpadHighlight.nearest(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        }
        return inline
    }
}
