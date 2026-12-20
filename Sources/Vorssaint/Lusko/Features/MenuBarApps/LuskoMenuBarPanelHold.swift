// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A menu bar tool panel closes when it loses key (`LuskoMenuBarAppItem.windowDidResignKey`). A section that shows
// a system dialog on purpose, such as One-time codes asking for Touch ID or the password (WPO-OTP §6.3), would
// lose its panel in the middle of the dialog. While a hold is in force, losing key keeps the panel open, and the
// panel takes key back when the last hold ends.
//
// A counter, not a flag: two overlapping holds stay held until both end. Foundation only, so the test binary
// drives the shipped code. The AppKit side (keeping the panel, making it key again) is in
// `Live/LuskoMenuBarAppsLive.swift`.

import Foundation

@MainActor
enum LuskoMenuBarPanelHold {
    private static var count = 0
    private static var waiting: [() -> Void] = []

    /// True while at least one hold is in force.
    static var isHeld: Bool { count > 0 }

    /// Starts a hold. Every `begin()` needs exactly one `end()`.
    static func begin() {
        count += 1
    }

    /// Ends a hold. When the last one ends, everything queued by `whenReleased` runs once, in order.
    static func end() {
        guard count > 0 else { return }
        count -= 1
        guard count == 0 else { return }
        let run = waiting
        waiting = []
        run.forEach { $0() }
    }

    /// Runs `action` when the hold ends, or right away if nothing is held.
    static func whenReleased(_ action: @escaping () -> Void) {
        guard isHeld else { action(); return }
        waiting.append(action)
    }

    /// Test seam: drops every hold and anything waiting, without running it.
    static func reset() {
        count = 0
        waiting = []
    }
}
