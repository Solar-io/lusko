// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R1 and R7 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.7, S10). What a click on a row means, as one table, so the AppKit view only reports the
// gesture and a test can press every one. The rules are S10's: ONE click pastes, Command-click starts or changes a selection, Shift-click with no selection pastes
// the other version, and with one it extends. Pure and TEST-LINKED.

import Foundation

struct LuskoClipPointerModifiers: OptionSet, Equatable, Sendable {
    let rawValue: Int
    static let shift = LuskoClipPointerModifiers(rawValue: 1)
    static let command = LuskoClipPointerModifiers(rawValue: 2)
    static let option = LuskoClipPointerModifiers(rawValue: 4)
    static let control = LuskoClipPointerModifiers(rawValue: 8)
}

enum LuskoClipPointerAction: Equatable, Sendable {
    case paste, toggleBatch, extendRange
    /// Paste the version the setting did not choose: plain text instead of formatted, or the original link instead of the cleaned one (Option-Return's meaning).
    case pasteOther
}

enum LuskoClipPointer {
    /// `batchCount` is how many rows are batched when the click lands. A stray click pastes, so anything that could be a selection gesture never does: Command always
    /// selects (Command-Shift extends once there is something to extend), and Shift alone pastes the other version only while nothing is selected. Option and the click
    /// count change nothing: a second click of a double click is one more paste while the panel is kept open.
    static func action(modifiers: LuskoClipPointerModifiers, batchCount: Int) -> LuskoClipPointerAction {
        if modifiers.contains(.command) { return modifiers.contains(.shift) && batchCount > 0 ? .extendRange : .toggleBatch }
        if modifiers.contains(.shift) { return batchCount > 0 ? .extendRange : .pasteOther }
        return .paste
    }
}
