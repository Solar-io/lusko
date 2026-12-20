// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The scratchpad's rich-text model, stored beside each pad's Markdown `text`.
//
//   "rich": { "v": 1, "string": "...",
//             "spans":  [ { "start", "length", "bold", "italic", "underline", "strike",
//                           "code", "link", "color", "highlight" } ],
//             "blocks": [ { "start", "length", "kind", "depth", "checked", "ordinal" } ] }
//
// Ranges are UTF-16 offsets, the units NSTextView uses. The STRING is the
// truth: spans and blocks are decoration over it, so no attribute problem can
// ever remove a character. Both lists are sparse: a character with no span is
// plain, and a line with no block is a plain paragraph.
//
// Field names never end in "token" (the settings backup scrubs those).
// Foundation-only; the NSAttributedString bridge lives in
// `ScratchpadRichBridge.swift`.

import Foundation

struct ScratchpadRichText: Codable, Equatable {
    static let currentVersion = 1
    static let maximumDepth = 8

    /// What a run of characters looks like.
    struct Inline: Equatable, Hashable {
        var bold = false
        var italic = false
        var underline = false
        var strike = false
        var code = false
        /// Only http, https and mailto links are ever kept.
        var link: String?
        var color: ScratchpadTextColor?
        var highlight: ScratchpadHighlight?

        static let plain = Inline()
        var isPlain: Bool { self == Inline.plain }

        /// Everything that Markdown can say, which is what the `text` mirror keeps.
        var markdownOnly: Inline {
            Inline(bold: bold, italic: italic, strike: strike, code: code, link: link)
        }
    }

    struct Span: Equatable {
        var start: Int
        var length: Int
        var inline: Inline
        var end: Int { start + length }
    }

    enum Kind: String, CaseIterable, Codable {
        case paragraph, h1, h2, h3, bullet, numbered, task, quote, code

        var isList: Bool { self == .bullet || self == .numbered || self == .task }
        var headingLevel: Int? {
            switch self {
            case .h1: return 1
            case .h2: return 2
            case .h3: return 3
            default: return nil
            }
        }
    }

    /// What a line is. Applied to the whole line (a code block covers several).
    struct BlockStyle: Equatable, Hashable {
        var kind: Kind = .paragraph
        /// List nesting 0...8, or quote depth 1...8. Zero for everything else.
        var depth = 0
        var checked = false
        /// The number the first item of a numbered run starts at (nil = 1).
        var ordinal: Int?

        static let paragraph = BlockStyle()
    }

    struct Block: Equatable {
        var start: Int
        var length: Int
        var style: BlockStyle
        var kind: Kind { style.kind }
        var end: Int { start + length }
    }

    var string: String
    var spans: [Span]
    var blocks: [Block]
    /// The pad could not be converted from Markdown without risk, so it is its
    /// Markdown source verbatim: no formatting, and `markdown` is the string.
    var literal: Bool

    init(string: String = "", spans: [Span] = [], blocks: [Block] = [], literal: Bool = false) {
        self.string = string
        self.spans = spans
        self.blocks = blocks
        self.literal = literal
    }

    var utf16Count: Int { string.utf16.count }
    var isEmpty: Bool { string.isEmpty }
    var hasFormatting: Bool { !spans.isEmpty || !blocks.isEmpty }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case v, string, spans, blocks, literal }

    /// Throws when the field cannot be read at all, which makes the pad fall
    /// back to its `text`. Single bad spans and blocks are skipped instead.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Int.self, forKey: .v) == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: container,
                                                   debugDescription: "unknown rich version")
        }
        let string = try container.decode(String.self, forKey: .string)
        let spans = (try? container.decodeIfPresent([Lenient<Span>].self, forKey: .spans)) ?? nil
        let blocks = (try? container.decodeIfPresent([Lenient<Block>].self, forKey: .blocks)) ?? nil
        let literal = (try? container.decodeIfPresent(Bool.self, forKey: .literal)) ?? nil
        self = ScratchpadRichText(string: string,
                                  spans: (spans ?? []).compactMap(\.value),
                                  blocks: (blocks ?? []).compactMap(\.value),
                                  literal: literal ?? false).sanitized()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .v)
        try container.encode(string, forKey: .string)
        if !spans.isEmpty { try container.encode(spans, forKey: .spans) }
        if !blocks.isEmpty { try container.encode(blocks, forKey: .blocks) }
        if literal { try container.encode(true, forKey: .literal) }
    }

    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
}

// MARK: - Span and block coding

extension ScratchpadRichText.Span: Codable {
    private enum CodingKeys: String, CodingKey {
        case start, length, bold, italic, underline, strike, code, link, color, highlight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(Int.self, forKey: .start)
        length = try c.decode(Int.self, forKey: .length)
        var inline = ScratchpadRichText.Inline()
        inline.bold = (try? c.decodeIfPresent(Bool.self, forKey: .bold)) == true
        inline.italic = (try? c.decodeIfPresent(Bool.self, forKey: .italic)) == true
        inline.underline = (try? c.decodeIfPresent(Bool.self, forKey: .underline)) == true
        inline.strike = (try? c.decodeIfPresent(Bool.self, forKey: .strike)) == true
        inline.code = (try? c.decodeIfPresent(Bool.self, forKey: .code)) == true
        // An unknown colour name degrades to "no colour", never to an error.
        inline.link = (try? c.decodeIfPresent(String.self, forKey: .link)) ?? nil
        inline.color = ((try? c.decodeIfPresent(String.self, forKey: .color)) ?? nil)
            .flatMap(ScratchpadTextColor.init(rawValue:))
        inline.highlight = ((try? c.decodeIfPresent(String.self, forKey: .highlight)) ?? nil)
            .flatMap(ScratchpadHighlight.init(rawValue:))
        self.inline = inline
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start)
        try c.encode(length, forKey: .length)
        if inline.bold { try c.encode(true, forKey: .bold) }
        if inline.italic { try c.encode(true, forKey: .italic) }
        if inline.underline { try c.encode(true, forKey: .underline) }
        if inline.strike { try c.encode(true, forKey: .strike) }
        if inline.code { try c.encode(true, forKey: .code) }
        try c.encodeIfPresent(inline.link, forKey: .link)
        try c.encodeIfPresent(inline.color?.rawValue, forKey: .color)
        try c.encodeIfPresent(inline.highlight?.rawValue, forKey: .highlight)
    }
}

extension ScratchpadRichText.Block: Codable {
    private enum CodingKeys: String, CodingKey { case start, length, kind, depth, checked, ordinal }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(Int.self, forKey: .start)
        length = try c.decode(Int.self, forKey: .length)
        // An unknown kind from a newer build is a plain paragraph.
        let raw = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        var style = ScratchpadRichText.BlockStyle()
        style.kind = raw.flatMap(ScratchpadRichText.Kind.init(rawValue:)) ?? .paragraph
        style.depth = ((try? c.decodeIfPresent(Int.self, forKey: .depth)) ?? nil) ?? 0
        style.checked = ((try? c.decodeIfPresent(Bool.self, forKey: .checked)) ?? nil) ?? false
        style.ordinal = (try? c.decodeIfPresent(Int.self, forKey: .ordinal)) ?? nil
        self.style = style
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(start, forKey: .start)
        try c.encode(length, forKey: .length)
        try c.encode(style.kind.rawValue, forKey: .kind)
        if style.depth != 0 { try c.encode(style.depth, forKey: .depth) }
        if style.checked { try c.encode(true, forKey: .checked) }
        try c.encodeIfPresent(style.ordinal, forKey: .ordinal)
    }
}

// MARK: - Sanitizing

extension ScratchpadRichText {
    static let allowedLinkSchemes: Set<String> = ["http", "https", "mailto"]

    /// The link, or nil when its scheme is not http, https or mailto (so a
    /// `javascript:` or `file:` link in a pasted page is never stored).
    static func sanitizedLink(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0)
                                                        || CharacterSet.whitespacesAndNewlines.contains($0) }),
              let colon = trimmed.firstIndex(of: ":")
        else { return nil }
        let scheme = trimmed[..<colon].lowercased()
        guard allowedLinkSchemes.contains(scheme), trimmed.index(after: colon) < trimmed.endIndex else { return nil }
        return trimmed
    }

    /// Clamps every range to the string, degrades what it cannot trust and
    /// puts spans and blocks in canonical form. The string is never touched.
    func sanitized() -> ScratchpadRichText {
        let units = Array(string.utf16)
        if literal { return ScratchpadRichText(string: string, literal: true) }
        return ScratchpadRichText(string: string,
                                  spans: Self.canonicalSpans(spans, units: units),
                                  blocks: Self.canonicalBlocks(blocks, units: units),
                                  literal: false)
    }

    /// `start + length` clamped to `0...count`, without trapping on overflow.
    private static func clampedEnd(start: Int, length: Int, count: Int) -> Int {
        let (sum, overflow) = start.addingReportingOverflow(length)
        if overflow { return length > 0 ? count : 0 }
        return min(max(sum, 0), count)
    }

    /// Spans clamped, snapped to whole characters, cleaned, overlap-merged
    /// (attributes union, a later span's link/colour/highlight wins) and with
    /// equal neighbours joined.
    static func canonicalSpans(_ input: [Span], units: [UInt16]) -> [Span] {
        let count = units.count
        var cleaned: [Span] = []
        cleaned.reserveCapacity(input.count)
        for span in input {
            var inline = span.inline
            inline.link = sanitizedLink(inline.link)
            guard !inline.isPlain else { continue }
            let start = snapToBoundary(min(max(span.start, 0), count), units: units, forward: false)
            let end = snapToBoundary(clampedEnd(start: span.start, length: span.length, count: count),
                                     units: units, forward: true)
            guard end > start else { continue }
            cleaned.append(Span(start: start, length: end - start, inline: inline))
        }
        guard !cleaned.isEmpty else { return [] }

        var tidy = true
        for index in cleaned.indices {
            if index > 0 {
                let previous = cleaned[index - 1]
                if cleaned[index].start < previous.end
                    || (cleaned[index].start == previous.end && cleaned[index].inline == previous.inline) {
                    tidy = false
                    break
                }
            }
        }
        if tidy { return cleaned }

        // Slow path: sweep the breakpoints, giving each elementary interval
        // the union of the spans covering it.
        var points = Set<Int>()
        for span in cleaned { points.insert(span.start); points.insert(span.end) }
        let sortedPoints = points.sorted()
        let order = cleaned.indices.sorted { cleaned[$0].start < cleaned[$1].start }
        var next = 0
        var active: [Int] = []
        var result: [Span] = []
        for (position, point) in sortedPoints.enumerated() {
            active.removeAll { cleaned[$0].end <= point }
            while next < order.count, cleaned[order[next]].start <= point {
                if cleaned[order[next]].end > point { active.append(order[next]) }
                next += 1
            }
            guard position + 1 < sortedPoints.count, !active.isEmpty else { continue }
            var merged = Inline()
            for index in active.sorted() {
                let inline = cleaned[index].inline
                merged.bold = merged.bold || inline.bold
                merged.italic = merged.italic || inline.italic
                merged.underline = merged.underline || inline.underline
                merged.strike = merged.strike || inline.strike
                merged.code = merged.code || inline.code
                merged.link = inline.link ?? merged.link
                merged.color = inline.color ?? merged.color
                merged.highlight = inline.highlight ?? merged.highlight
            }
            let end = sortedPoints[position + 1]
            if var last = result.last, last.end == point, last.inline == merged {
                last.length = end - last.start
                result[result.count - 1] = last
            } else {
                result.append(Span(start: point, length: end - point, inline: merged))
            }
        }
        return result
    }

    /// Moves `index` off the middle of a surrogate pair or combining sequence.
    private static func snapToBoundary(_ index: Int, units: [UInt16], forward: Bool) -> Int {
        guard index > 0, index < units.count else { return index }
        var result = index
        if (0xDC00...0xDFFF).contains(units[result]), (0xD800...0xDBFF).contains(units[result - 1]) {
            result += forward ? 1 : -1
        }
        return result
    }

    /// Blocks clamped to whole lines, sorted, one per line, fields cleaned.
    /// Anything that is not a styled line is dropped (a plain paragraph needs
    /// no block).
    static func canonicalBlocks(_ input: [Block], units: [UInt16]) -> [Block] {
        guard !input.isEmpty else { return [] }
        let count = units.count
        var lineStarts = [0]
        for (index, unit) in units.enumerated() where unit == 10 { lineStarts.append(index + 1) }
        func lineStart(of offset: Int) -> Int {
            var low = 0, high = lineStarts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
            }
            return lineStarts[low]
        }
        func lineEnd(from start: Int) -> Int {
            var index = start
            while index < count, units[index] != 10 { index += 1 }
            return index
        }

        var result: [Block] = []
        var nextFree = 0
        for block in input.sorted(by: { $0.start < $1.start }) {
            var style = block.style
            let start = lineStart(of: min(max(block.start, 0), count))
            guard start >= nextFree else { continue }
            var end = clampedEnd(start: block.start, length: block.length, count: count)
            if style.kind == .code {
                if end > start, units[end - 1] == 10 { end -= 1 }
                end = lineEnd(from: max(end, start))
            } else {
                end = lineEnd(from: start)
            }
            switch style.kind {
            case .paragraph, .code:
                style.depth = 0; style.checked = false; style.ordinal = nil
                if style.kind == .paragraph { continue }
            case .h1, .h2, .h3:
                style.depth = 0; style.checked = false; style.ordinal = nil
            case .bullet:
                style.depth = min(max(style.depth, 0), maximumDepth); style.checked = false; style.ordinal = nil
            case .task:
                style.depth = min(max(style.depth, 0), maximumDepth); style.ordinal = nil
            case .numbered:
                style.depth = min(max(style.depth, 0), maximumDepth); style.checked = false
                if let ordinal = style.ordinal, !(1...999_999_999).contains(ordinal) || ordinal == 1 { style.ordinal = nil }
            case .quote:
                style.depth = min(max(style.depth, 1), maximumDepth); style.checked = false; style.ordinal = nil
            }
            result.append(Block(start: start, length: end - start, style: style))
            nextFree = end + 1
        }
        return result
    }
}
