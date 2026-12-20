// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R15 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R15; gaps file §4.6, G19, G66). How the panel moves, in one place: the durations of §4.6 and the rule for what a change
// of rows does. Pure and TEST-LINKED; `Surface/LuskoClipColumnList.swift` and the views only carry the answer out.
//
//   * MOTION NEVER COSTS THE UPDATE PATH. A card draws itself and is not asked to draw again for any of this: a hover fades one layer property, a new row is the table's own animation of
//     views it already has, and a load (a search, a page, a burst) does not animate at all, because no one is following forty rows arriving.
//   * REDUCE MOTION FADES EVERYTHING. A slide becomes a fade; nothing stops changing softly, so a change still reads as a change.
//   * ONLY WHAT A PERSON CAN SEE MOVES. A closed panel, and a list scrolled away from its top, take new rows without any of it, so a row never slides in under someone reading.

import Foundation

enum LuskoClipMotion {
    static let hover: TimeInterval = 0.12
    static let rowLeaves: TimeInterval = 0.12
    static let rowArrives: TimeInterval = 0.16
    static let column: TimeInterval = 0.18
    static let panelOpens: TimeInterval = 0.10
    /// How many rows may change in one list and still move. A pin moved is one out and one in, and two lists' worth of a quick copy is not a load.
    static let mostRowsMoved = 4

    enum RowEffect: Equatable, Sendable {
        case none, fade, slide
    }

    /// What rows entering a list do.
    static func arrival(rows: Int, atTop: Bool, onScreen: Bool, reduceMotion: Bool) -> RowEffect {
        guard onScreen, atTop, rows > 0, rows <= mostRowsMoved else { return .none }
        return reduceMotion ? .fade : .slide
    }

    /// What rows leaving a list do. They only ever fade, and it does not matter where the list is scrolled: a person who deleted a row is looking at it. A dropped page is
    /// far over `mostRowsMoved`, so paging never reaches this.
    static func departure(rows: Int, onScreen: Bool) -> RowEffect {
        onScreen && rows > 0 && rows <= mostRowsMoved ? .fade : .none
    }
}
