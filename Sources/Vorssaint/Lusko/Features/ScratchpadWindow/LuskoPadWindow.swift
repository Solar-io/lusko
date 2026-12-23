// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the floating scratchpad remembers between openings and launches: the
// size the user gave it and whether it is pinned. Foundation-only so the
// self-test runner covers it; `ScratchpadService` holds the window.

import Foundation

/// The saved size is a request, not a promise: a bad value falls back to the
/// starting size, and a smaller display than the one it was chosen on wins.
enum LuskoPadWindowSizing {
    /// A small page, taller than wide (docs/design/apps, Scratchpad).
    static let defaultSize = NSSize(width: 420, height: 520)
    static let minimumSize = NSSize(width: 280, height: 220)
    /// The same 16 pt on each side that `ScratchpadService.center` keeps.
    private static let screenMargin: CGFloat = 32

    static func contentSize(savedWidth: Double, savedHeight: Double, visibleFrame: NSRect) -> NSSize {
        let width = savedWidth.isFinite && savedWidth >= minimumSize.width
            ? CGFloat(savedWidth) : defaultSize.width
        let height = savedHeight.isFinite && savedHeight >= minimumSize.height
            ? CGFloat(savedHeight) : defaultSize.height
        return NSSize(width: min(width, max(minimumSize.width, visibleFrame.width - screenMargin)),
                      height: min(height, max(minimumSize.height, visibleFrame.height - screenMargin)))
    }

    /// The frame an undocked pad goes back to: the one it floated at. Nil when
    /// it has not floated since launch, or no screen shows that spot any more;
    /// it then opens at its saved size in the middle.
    static func returnFrame(floatedAt frame: NSRect?, visibleFrames: [NSRect]) -> NSRect? {
        frame.flatMap { frame in visibleFrames.contains { $0.intersects(frame) } ? frame : nil }
    }
}

/// A floating pad's tab when the tabs scroll. At the pad's narrowest there is
/// room for about one name, so the open note keeps its name and its close
/// button gives way: Command-W, the tab's menu and "…" close it too.
enum LuskoPadTabFit {
    static let widest: CGFloat = 140
    private static let roomForClose: CGFloat = 120

    /// No tab is wider than the strip, or its name would run under a button.
    /// Zero is a strip not measured yet.
    static func width(room: CGFloat) -> CGFloat { room > 0 ? min(widest, max(46, room)) : widest }
    static func showsClose(room: CGFloat) -> Bool { room <= 0 || room >= roomForClose }
}

/// The pin is the opposite of "Close when I click outside", which every
/// opening already reads, so that one preference holds both.
enum LuskoPadPin {
    static func toggled(_ isPinned: Bool, in defaults: UserDefaults) -> Bool {
        let pinned = !isPinned
        defaults.set(!pinned, forKey: DefaultsKey.scratchpadCloseOnClickOutside)
        return pinned
    }
}
