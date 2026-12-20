// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R3 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.5, gaps file §4.4). How tall a card is: a pure function of the row's type and, for code, the
// number of lines in its excerpt. It reads no width. Text cannot grow past two lines, and code lines never wrap, so a row's height is known before it is
// drawn, and the column's `NSTableView` answers `heightOfRow` from this and nothing else (§0.1). The numbers are the designer's to set; the rule is not.
// TEST-LINKED.

import Foundation

enum LuskoClipCardMode: Equatable, Sendable {
    /// `strip` is one pin of the short-pin strip.
    case list, grid, compact, strip
}

enum LuskoClipCardMetrics {
    /// A text, link or colour card: a 32 point tile and two 13 point lines with their padding.
    static let textCard = 50.0
    /// A file, several files or an image in a list: a 32 point thumbnail and one line.
    static let fileCard = 48.0
    static let compact = 32.0
    /// A tile of a grid: padding 6, a 40 point thumbnail, a 4 point gap, a two-line caption.
    static let tile = 88.0
    static let tileThumbnail = 40.0
    static let tileMinimumWidth = 64.0
    static let tileGap = 4.0
    /// §1.2: every width up to six divides a page of sixty.
    static let tilesAtMost = 6
    /// One row of the short-pin strip: 17 point glyphs with 12 between them (gaps file §4.4).
    static let strip = 30.0
    static let stripCell = 29.0
    /// The PINS band.
    static let band = 24.0
    /// A pin label, a snippet name or a proposal sits above the row.
    static let caption = 18.0
    static let codePadding = 8.0
    static let codeLine = 17.0
    static let codeMinimum = 48.0
    static let codeMaxLines = 6

    /// The height of one row's card in points. `scale` is the font-size setting. `captioned` is a caption the row cannot say itself (a snippet's name, a
    /// proposal); a pin label is read from the row. `width` is accepted so a caller can pass what it has and is IGNORED: if height depended on it, a column
    /// resized by the person would change the heights `NSTableView` has already been told, and a row's height could not be trusted
    /// (RM18). The same row at any width has the same height.
    static func height(_ row: LuskoClipRow, mode: LuskoClipCardMode = .list, scale: Double = 1, captioned: Bool = false, width: Double? = nil) -> Double {
        _ = width
        var base: Double
        switch mode {
        case .compact:
            return (compact * scale).rounded()
        case .strip:
            return (strip * scale).rounded()
        case .grid:
            base = tile
        case .list:
            switch row.column {
            case LuskoClipColumn.code.rawValue: base = max(codeMinimum, 2 * codePadding + codeLine * Double(codeLines(row)))
            case LuskoClipColumn.file.rawValue, LuskoClipColumn.media.rawValue: base = fileCard
            default: base = row.kind == .text ? textCard : fileCard
            }
        }
        if mode == .list, captioned || row.pinLabel != nil { base += caption }
        return (base * scale).rounded()
    }

    /// Lines of a code row's excerpt, at least one and at most six: three head lines, an ellipsis line and two tail lines is the longest an excerpt gets.
    static func codeLines(_ row: LuskoClipRow) -> Int {
        guard let excerpt = row.excerpt, !excerpt.isEmpty else { return 1 }
        let lines = excerpt.split(separator: "\n", omittingEmptySubsequences: false).count
        return min(max(lines, 1), codeMaxLines)
    }

    /// The height of an entry's card as the panel draws it: the caption is whatever `LuskoClipCardFace` puts there, so the two cannot disagree.
    static func height(_ entry: LuskoClipBrowserEntry, mode: LuskoClipCardMode = .list, scale: Double = 1, proposal: String?) -> Double {
        height(entry.row, mode: mode, scale: scale, captioned: LuskoClipCardFace.caption(of: entry, proposal: proposal) != nil)
    }

    /// How many tiles a row of the grid holds at this list width.
    static func tilesPerRow(width: Double) -> Int {
        min(tilesAtMost, max(1, Int((width + tileGap) / (tileMinimumWidth + tileGap))))
    }

    /// How many short pins a row of the strip holds at this list width.
    static func stripPerRow(width: Double) -> Int {
        max(1, Int(width / stripCell))
    }

    /// The sum of a run of rows, for a test.
    static func total(_ rows: [LuskoClipRow], mode: LuskoClipCardMode = .list, scale: Double = 1) -> Double {
        rows.reduce(0) { $0 + height($1, mode: mode, scale: scale) }
    }
}
