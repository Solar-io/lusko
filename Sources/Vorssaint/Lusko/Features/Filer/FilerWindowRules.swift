// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The Filer window's lifecycle rules (docs/lusko/WPN-FILER-REBUILD.md §8). PURE and TEST-LINKED: Foundation only.
//
//   * `FilerWindowHold`: the window's claim on `WindowActivationPolicy`, retained once and released once however it was closed
//     (the same shape as `LuskoWriterWindowHold`).
//   * `FilerWindowRules`: sizes, the frame-autosave name, and the rect arithmetic that keeps a saved frame on a smaller screen.

import Foundation

struct FilerWindowHold: Equatable {
    private(set) var holding = false

    /// True the first time only: retain then.
    mutating func windowOpened() -> Bool {
        guard !holding else { return false }
        holding = true
        return true
    }

    /// True once for each open: release then.
    mutating func windowClosed() -> Bool {
        guard holding else { return false }
        holding = false
        return true
    }
}

enum FilerWindowRules {
    static let frameName = "MixerFilerWindow"
    static let defaultSize = CGSize(width: 1_180, height: 760)
    static let minimumSize = CGSize(width: 960, height: 640)
    static let sidebarWidth: CGFloat = 188
    static let sidebarInset: CGFloat = 8
    /// Below this window width the Inbox's inspector stops being a column and becomes an overlay you open (Inbox-Min.dc.html), so the list keeps its columns.
    static let inspectorColumnMinimumWidth: CGFloat = 1_080
    /// Below this width Rules drops its right-hand pane, for the same reason.
    static let rulesPaneMinimumWidth: CGFloat = 1_060
    /// Below this width Workbench's detail pane stops being a column and opens over the results, the way the Inbox's inspector does.
    static let benchDetailMinimumWidth: CGFloat = 1_320
    /// Below this width Preview's tree and notes open over the rows, so a file's two columns keep their room.
    static let previewPaneMinimumWidth: CGFloat = 1_120

    static func inspectorIsOverlay(windowWidth: CGFloat) -> Bool { windowWidth < inspectorColumnMinimumWidth }
    static func rulesPaneHidden(windowWidth: CGFloat) -> Bool { windowWidth < rulesPaneMinimumWidth }
    static func benchDetailIsOverlay(windowWidth: CGFloat) -> Bool { windowWidth < benchDetailMinimumWidth }
    static func previewPaneIsOverlay(windowWidth: CGFloat) -> Bool { windowWidth < previewPaneMinimumWidth }

    /// `frame` grown to at least `minimumSize`, keeping its top-left corner where it was (AppKit frames grow upward from the origin, so
    /// a taller window moves the origin down by the difference). Applied to every frame the window is given, not only to a drag, because
    /// `NSWindow.minSize` binds the user's resizing but not a program's `setFrame` (the accessibility API sets size that way).
    static func clamped(_ frame: CGRect, minimum: CGSize = FilerWindowRules.minimumSize) -> CGRect {
        var next = frame
        if next.width < minimum.width { next.size.width = minimum.width }
        if next.height < minimum.height {
            next.origin.y -= minimum.height - next.height
            next.size.height = minimum.height
        }
        return next
    }

    /// `frame` shrunk to fit inside `visible` (a screen's visible frame, menu bar and Dock excluded) and moved back on screen if it was
    /// saved off it. Never grows it. Moved here from the Organizer window so the Strike and Filer windows share one rule.
    static func fitted(_ frame: CGRect, into visible: CGRect) -> CGRect {
        var next = frame
        next.size.width = min(frame.width, max(visible.width, 1))
        next.size.height = min(frame.height, max(visible.height, 1))
        next.origin.x = min(max(frame.minX, visible.minX), visible.maxX - next.width)
        next.origin.y = min(max(frame.minY, visible.minY), visible.maxY - next.height)
        return next
    }
}
