// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Capture+ editor window (docs/design/apps, Capture+): the screenshot fills
// the window, every tool runs across the title bar, the backdrop sits in a panel
// on the left and a floating bar holds zoom, drag-out and the sharing actions.
// The sizes and the rule for how many tools fit live here so the self-test runner
// covers them; the view is `ScreenshotEditorView`.

import Foundation

enum LuskoCaptureEditorLayout {
    /// The title bar: the traffic lights sit in its middle.
    static let barHeight: CGFloat = 52
    /// Space the traffic lights take at the bar's leading edge, with a gap after them (a toolbar
    /// window's lights end near 77 pt).
    static let lightsWidth: CGFloat = 90
    /// One tool button and the gap after it.
    static let toolSlot: CGFloat = 31
    /// The backdrop panel on the left: the picker's own width.
    static let panelWidth: CGFloat = 292
    /// The floating bar's row under the canvas, so a zoomed capture never slides under it.
    static let floatingBarHeight: CGFloat = 60
    /// Whether the backdrop panel is open (it opens with the window until the user closes it).
    static let panelShownKey = "mixerCaptureBackdropPanelShown"

    /// How many tools get their own button in a tool strip `width` wide; the rest go behind
    /// the overflow button, which takes one slot of its own once anything overflows. At least
    /// the first tool always shows, so the strip never turns into a bare overflow button.
    static func visibleTools(count: Int, width: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        let slots = Int((max(0, width) / toolSlot).rounded(.down))
        if slots >= count { return count }
        return max(1, slots - 1)
    }

    /// The window's first size: the editor's own size, wider by the panel while it is open,
    /// never past `maximumWidth` (the share of the screen the editor may take).
    static func contentWidth(base: CGFloat, panelShown: Bool, maximumWidth: CGFloat) -> CGFloat {
        guard panelShown else { return base }
        return max(base, min(base + panelWidth, maximumWidth))
    }

    /// The gradients the backdrop picker offers: Lusko's warm set and upstream's sunset, which is
    /// warm too. Upstream's cool and purple ones stay readable, so a capture or a Recorder preset
    /// that already uses one still renders; they are just no longer offered.
    static let backdropPresets: [ScreenshotSupport.BackdropID] = [
        .sand, .terracotta, .amber, .olive, .pine, .cream, .cocoa, .sunset,
    ]
}
