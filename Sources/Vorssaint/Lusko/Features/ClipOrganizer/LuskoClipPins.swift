// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R6 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.5, gaps file §4.4, G20, G36, G39). What a list shows and how it is cut into table rows. Pure and
// TEST-LINKED, so `Surface/LuskoClipColumnList.swift` only draws the answer and the keys walk the same order the eye does.
//
//   * A TYPE COLUMN HAS A PINS BAND. Closed, it sits at the top and its pins are not shown, so the keys do not walk them. Open, the pins sit above it, the short ones
//     first, and the band separates them from the list.
//   * HISTORY HAS NO BAND (`paste-anywhere@0:02`). It is everything by when it was last copied, so a pin sits where its time puts it, and a copy of a pinned thing
//     comes to the top. A pin older than the last held row waits for the page that reaches it, so paging never moves a pin.
//   * A PIN OF ONE CHARACTER GOES IN THE STRIP (G39), and a strip wraps into table rows the way a grid does, so neither needs a height that depends on its contents.
//   * A GRID IS ROWS OF TILES. Sixty rows divide by every width from 1 to 6, so a dropped page never splits a row of tiles (§1.2).

import Foundation

/// How a column lays out its rows. Files, Media and Colors can switch.
enum LuskoClipViewMode: String, Equatable, Sendable {
    case list, grid

    /// The page's mix (`paste-anywhere@0:02`): Media is a grid out of the box.
    static func standard(_ column: LuskoClipBrowserColumn) -> LuskoClipViewMode { column == .media ? .grid : .list }

    static func switchable(_ column: LuskoClipBrowserColumn) -> Bool { column == .file || column == .media || column == .color }
}

/// A column with no pins has no band to drop on, so the top of its list stands in for one: a row let go within a band's height of the top of the visible list becomes the
/// first pin. History never has a band, and a grid, a collection or a column that already holds a pin shows its own.
func luskoClipFirstPinZone(listMode: Bool, column: LuskoClipBrowserColumn, pinCount: Int, inCollection: Bool, pointerBelowTop: Double, zoneHeight: Double) -> Bool {
    listMode && column != .history && pinCount == 0 && !inCollection && pointerBelowTop >= 0 && pointerBelowTop < zoneHeight
}

/// One row of the table. The numbers are positions in the list's `shown` entries.
enum LuskoClipListRow: Equatable, Sendable {
    case card(Int)
    case tiles([Int])
    case strip([Int])
    case band(open: Bool)
}

/// Which ends of its row of tiles the highlighted tile sits on (R7). ← on the first and → on the last go to the neighbouring column.
struct LuskoClipGridEdge: OptionSet, Equatable, Sendable {
    let rawValue: Int
    static let leading = LuskoClipGridEdge(rawValue: 1)
    static let trailing = LuskoClipGridEdge(rawValue: 2)
}

enum LuskoClipPins {
    /// Where the row `id` is sits in its line of tiles, cut exactly as the list cuts it (`rows`). A card, the band and a row that is not shown have no edge.
    static func edge(of id: String?, shown: [LuskoClipBrowserEntry], hasBand: Bool, pinsShown: Int, tilesPerRow: Int, stripPerRow: Int) -> LuskoClipGridEdge {
        guard let id, let at = shown.firstIndex(where: { $0.row.id == id }) else { return [] }
        let lines = rows(shown: shown, pinsShown: pinsShown, hasBand: hasBand, grid: true, tilesPerRow: tilesPerRow, stripPerRow: stripPerRow)
        for line in lines {
            switch line {
            case .tiles(let at2), .strip(let at2):
                guard let place = at2.firstIndex(of: at) else { continue }
                var out: LuskoClipGridEdge = []
                if place == 0 { out.insert(.leading) }
                if place == at2.count - 1 { out.insert(.trailing) }
                return out
            case .card, .band: continue
            }
        }
        return []
    }

    /// A pin the strip takes: one character of text, the page's `€` and `✅`.
    static func isShort(_ row: LuskoClipRow) -> Bool {
        row.kind == .text && row.column == LuskoClipColumn.text.rawValue && row.pinLabel == nil && row.preview.count == 1
    }

    /// What the list shows, top to bottom.
    static func shown(column: LuskoClipBrowserColumn, pins: [LuskoClipBrowserEntry], pages: [LuskoClipBrowserEntry], open: Bool, hasMoreBelow: Bool, droppedAbove: Bool) -> [LuskoClipBrowserEntry] {
        if pins.isEmpty { return pages }
        if column == .history { return merged(pins: pins, pages: pages, hasMoreBelow: hasMoreBelow, droppedAbove: droppedAbove) }
        guard open else { return pages }
        return pins.filter { isShort($0.row) } + pins.filter { !isShort($0.row) } + pages
    }

    /// Pins into a run that is newest first. Only those whose time falls inside what is held.
    static func merged(pins: [LuskoClipBrowserEntry], pages: [LuskoClipBrowserEntry], hasMoreBelow: Bool, droppedAbove: Bool) -> [LuskoClipBrowserEntry] {
        let newest = pages.first?.row.lastCopiedAt, oldest = pages.last?.row.lastCopiedAt
        let waiting = pins
            .filter { pin in
                if droppedAbove, let newest, pin.row.lastCopiedAt > newest { return false }
                if hasMoreBelow, let oldest, pin.row.lastCopiedAt < oldest { return false }
                return true
            }
            .sorted { $0.row.lastCopiedAt == $1.row.lastCopiedAt ? $0.row.id < $1.row.id : $0.row.lastCopiedAt > $1.row.lastCopiedAt }
        var out: [LuskoClipBrowserEntry] = []
        out.reserveCapacity(pages.count + waiting.count)
        var next = 0
        for entry in pages {
            while next < waiting.count, waiting[next].row.lastCopiedAt >= entry.row.lastCopiedAt {
                out.append(waiting[next])
                next += 1
            }
            out.append(entry)
        }
        out.append(contentsOf: waiting[next...])
        return out
    }

    /// `shown` cut into table rows. `pinsShown` is how many of its first entries are open pins, and `hasBand` is whether the list has a band at all.
    static func rows(shown: [LuskoClipBrowserEntry], pinsShown: Int, hasBand: Bool, grid: Bool, tilesPerRow: Int, stripPerRow: Int) -> [LuskoClipListRow] {
        var out: [LuskoClipListRow] = []
        func chunks(_ range: Range<Int>, _ size: Int) -> [[Int]] {
            stride(from: range.lowerBound, to: range.upperBound, by: max(size, 1)).map { Array($0..<min($0 + max(size, 1), range.upperBound)) }
        }
        func run(_ range: Range<Int>) {
            if grid {
                out += chunks(range, tilesPerRow).map { .tiles($0) }
            } else {
                out += range.map { .card($0) }
            }
        }
        if hasBand {
            let shorts = shown.prefix(pinsShown).prefix { isShort($0.row) }.count
            out += chunks(0..<shorts, stripPerRow).map { .strip($0) }
            run(shorts..<pinsShown)
            out.append(.band(open: pinsShown > 0))
        }
        run((hasBand ? pinsShown : 0)..<shown.count)
        return out
    }
}
