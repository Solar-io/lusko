// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Capture focus (2026-10-12): "With other screenshot tools the screen
// remains locked so other apps don't lose focus ... I can't capture that with
// Capture+ because as soon as I try to select an area ... the toolbar app loses
// focus and closes."
//
// What the code does today (read, not assumed): the selection overlay is already
// a `.nonactivatingPanel` and nothing in the hotkey -> selection -> grab path
// calls `NSApp.activate` or changes the activation policy. A transient popover
// (a menu-bar app's window) still closes the moment the overlay takes the first
// click, because AppKit's click-away monitors treat a mouse-down in ANY other
// window as "outside". So a capture that grabs its pixels AFTER the person
// starts interacting with the overlay (the live, non-frozen mode) photographs
// the desktop with the popover already gone.
//
// The fix is therefore ordering, not window flags: take the pixels BEFORE the
// overlay appears whenever another app is in front. This file is the pure
// decision. `Live/LuskoCaptureFocusLive.swift` supplies the facts it needs.
//
// TEST-LINKED: Foundation only.

import Foundation

enum LuskoCaptureFocus {
    static let keepFocusedAppOpenKey = "mixer.capturePlus.keepFocusedAppOpen"

    /// On unless the person switched it off with `defaults write`.
    static func keepFocusedAppOpen(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: keepFocusedAppOpenKey) as? Bool ?? true
    }

    /// Whether a selection session must grab the screen before it shows its
    /// overlay. `isImageSelection` is false for geometry-only sessions (scrolling
    /// capture, recording): those need the live screen under the overlay and have
    /// no popover to preserve.
    static func shouldGrabBeforeOverlay(freezePreference: Bool,
                                        isImageSelection: Bool,
                                        otherAppIsFrontmost: Bool,
                                        keepFocusedAppOpen: Bool) -> Bool {
        if freezePreference { return true }
        return keepFocusedAppOpen && isImageSelection && otherAppIsFrontmost
    }
}
