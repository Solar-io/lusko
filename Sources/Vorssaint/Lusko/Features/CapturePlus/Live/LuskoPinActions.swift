// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G5. Two additions to a pinned picture (matrix row O5,
// docs/lusko/WPG-SHOTTR.md section 22): scroll over it to resize it, and an
// "Edit" menu item that reopens the picture in the editor. APP-ONLY.
//
// Upstream's pin window is a private class in `ScreenshotPinController.swift`;
// it calls these two functions from one marked line each and hands over plain
// values (the window as an `NSWindow`, the image and its scale). Both do nothing
// while Capture+ is uninstalled. The size maths is `LuskoPinResize` (tested).

import AppKit

@MainActor
final class LuskoPinActions: NSObject {
    static let shared = LuskoPinActions()

    /// One entry of the pin's context menu.
    private final class EditPayload: NSObject {
        let image: CGImage
        let scale: CGFloat
        init(image: CGImage, scale: CGFloat) {
            self.image = image
            self.scale = scale
        }
    }

    /// Resizes the pin around its centre for a scroll. True when the event was
    /// used (the caller must not pass it on). Momentum events are swallowed
    /// without effect, so a swipe does not keep growing the picture after the
    /// fingers lift.
    @discardableResult
    static func scrollResize(window: NSWindow, event: NSEvent) -> Bool {
        MainActor.assumeIsolated {
            guard LuskoCapturePlusService.shared.isInstalled else { return false }
            guard event.momentumPhase.isEmpty else { return true }
            let units = event.hasPreciseScrollingDeltas ? Double(event.scrollingDeltaY)
                                                        : Double(event.scrollingDeltaY) * 5
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 4000, height: 3000)
            let size = LuskoPinResize.newSize(current: window.frame.size, delta: units,
                                              minimum: window.minSize, maximum: visible)
            guard size != window.frame.size else { return true }
            window.setFrame(LuskoPinResize.frame(window.frame, resizedTo: size), display: true)
            return true
        }
    }

    /// Adds "Edit" (after a separator) to the pin's menu.
    static func addEditItem(to menu: NSMenu, image: CGImage, scale: CGFloat) {
        MainActor.assumeIsolated {
            guard LuskoCapturePlusService.shared.isInstalled else { return }
            let item = NSMenuItem(title: LuskoCapturePlusStrings.pinEdit,
                                  action: #selector(LuskoPinActions.edit(_:)), keyEquivalent: "")
            item.target = LuskoPinActions.shared
            item.representedObject = EditPayload(image: image, scale: scale)
            menu.insertItem(item, at: min(2, menu.numberOfItems))
        }
    }

    @objc private func edit(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? EditPayload else { return }
        ScreenshotService.shared.openEditor(
            with: ScreenshotSelectionController.Capture(image: payload.image, scale: payload.scale, anchorRect: .zero))
    }
}
