// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window's colours. APP-ONLY. Every token is one of Lusko's (`LuskoTheme`), so Filer sits on the same warm cream and warm near-black as
// every other Lusko window and takes the one amber accent (Lusko app windows, docs/design/apps, "Filer"). The names stay the boards' own
// (`win`, `side`, `t1` ...) so the pages that draw with them did not change; only what they point at did.

import AppKit
import SwiftUI

enum FilerTheme {
    /// The window's ground.
    static let win = LuskoTheme.window
    /// The sidebar: one step below the ground.
    static let side = LuskoTheme.sunk
    /// Side panes and popovers.
    static let pane = LuskoTheme.sunk
    /// Cards, fields and the row that is chosen.
    static let card = LuskoTheme.surface
    static let line = LuskoTheme.line
    static let hair = LuskoTheme.hairline
    static let t1 = LuskoTheme.ink
    static let t2 = LuskoTheme.ink2
    static let t3 = LuskoTheme.muted
    static let hov = LuskoTheme.well
    static let sel = LuskoTheme.accentSoft
    static let ctl = LuskoTheme.well
    static let ctl2 = LuskoTheme.hairline
    static let acc = LuskoTheme.accent
    static let acct = LuskoTheme.accentInk
    /// Text and marks on an `acc` fill.
    static let onAcc = LuskoTheme.onAccent
    static let warn = LuskoTheme.warn
    static let warnbg = LuskoTheme.warn.opacity(0.13)
    static let ok = LuskoTheme.ok
    static let bad = LuskoTheme.bad
    /// Danger text (a delete, a refused piece).
    static let dngt = LuskoTheme.bad
    /// A switch that is off.
    static let off = LuskoTheme.line
}
