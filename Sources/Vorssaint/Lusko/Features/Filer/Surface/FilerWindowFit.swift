// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Fits a window to its screen. APP-ONLY. Lived on `LuskoOrganizerWindowController`; it is shared by the Filer, Strike and Organizer
// windows, so it lives here, and the arithmetic is `FilerWindowRules.fitted` (tested).

import AppKit

enum FilerWindowFit {
    /// Shrinks the window to the visible frame of the screen it is on (menu bar and Dock excluded) and moves it back on screen if it was
    /// saved off-screen. Never grows it past the default size.
    @MainActor
    static func fitToVisibleScreen(_ window: NSWindow) {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = FilerWindowRules.fitted(window.frame, into: visible)
        if frame != window.frame { window.setFrame(frame, display: false) }
    }
}
