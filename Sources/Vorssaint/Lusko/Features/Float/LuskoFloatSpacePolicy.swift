// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W1. Where a float's panel lives (docs/lusko/WPF-FLOAT-V2.md §2). The
// float is Space-local: it exists only on the Space that holds its source
// window. This is the decision; the controller applies it. Pure.

enum LuskoFloatSpacePolicy {
    enum Action: Equatable {
        /// Order the panel in on the active Space (it is not on screen yet).
        case create
        /// The source moved here and the panel is elsewhere: bring it here.
        case rehome
        /// The source is not on this Space: take the panel off screen.
        case hide
        case keep
    }

    /// - sourceOnActive: the source window is in the active Space's on-screen list.
    /// - panelOnActive: the panel is ordered in AND on the active Space.
    /// - panelExists: the panel is ordered in (on any Space).
    static func action(sourceOnActive: Bool, panelOnActive: Bool, panelExists: Bool) -> Action {
        if sourceOnActive {
            if !panelExists { return .create }
            return panelOnActive ? .keep : .rehome
        }
        // Never create off-Space; a panel that is out there comes down.
        return panelExists ? .hide : .keep
    }
}
