// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Supplies the live facts for `LuskoCaptureFocus` (the pure decision). One upstream
// seam calls `effectiveFreeze` from `ScreenshotSelectionController.init`.

import AppKit

enum LuskoCaptureFocusLive {
    static func effectiveFreeze(_ preference: Bool, isImageSelection: Bool) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        let other = front != nil && front?.processIdentifier != ProcessInfo.processInfo.processIdentifier
        return LuskoCaptureFocus.shouldGrabBeforeOverlay(
            freezePreference: preference,
            isImageSelection: isImageSelection,
            otherAppIsFrontmost: other,
            keepFocusedAppOpen: LuskoCaptureFocus.keepFocusedAppOpen())
    }
}
