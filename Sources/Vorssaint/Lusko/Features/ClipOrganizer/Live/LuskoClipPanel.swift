// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R4 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.2, option A). The borderless panel, in the shape of `LuskoFloatPanel`: no system frame, so the
// 26 pt corners are ours on every macOS, and no title bar, so moving is by `LuskoClipDragRegion`. APP-ONLY.
//
// It keeps the three lessons of upstream's `ensurePanel` (§10.1): the hosting view is made with `sizingOptions = []` by the controller, the panel is never
// movable by its background, and the controller's delegate enforces the minimum size. Level, collection behaviour and the dismiss monitors are the
// controller's and are the same as the titled window's.

import AppKit

final class LuskoClipPanel: OverlayPanel {
    let backdrop: LuskoClipBackdropView

    init(contentRect: NSRect, minimumSize: CGSize, frosted: Bool = true) {
        backdrop = LuskoClipBackdropView(frostedWanted: frosted)
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        // The system's own order-in and order-out animation takes about 255 ms each way and cannot be cut short, so a pinned paste's step aside blinked for that long
        // whatever gap it used (R9, measured). The panel fades itself in on `show()`, so nothing is lost.
        animationBehavior = .none
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Never movable by its background: that swallows ⌘-click, which the list needs.
        isMovableByWindowBackground = false
        appearance = NSAppearance(named: .darkAqua)
        minSize = minimumSize
        contentView = backdrop
        backdrop.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// Pinned, the pointer arriving over the panel takes the keys, so hover and Space preview without a click (2026-11-15: yes, typing goes to the panel
    /// while the pointer rests on it). Lusko still does not activate.
    var takesKeysOnHover: () -> Bool = { false }

    override func mouseEntered(with event: NSEvent) {
        if isVisible, !isKeyWindow, takesKeysOnHover() { makeKey() }
    }

    /// The search field must take the keys although the panel never activates Lusko.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A nonactivating panel does not become key from a click by itself, so after the person has typed in another app a click on a row left the keys with that
    /// app and Space or Esc reached it instead (2026-11-15). A click takes the keys back; Lusko still does not activate.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }
}
