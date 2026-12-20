// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W1. The pure half of dragging a float (docs/lusko/WPF-FLOAT-V2.md §1)
// and of the panel's Space-local traits (§2). Nothing here touches a window:
// the root view feeds these functions and applies their answers.

import AppKit
import CoreGraphics

/// Who gets a mouse-down inside a float. Points are in the overlay's own space:
/// origin top-left, y down, the same space SwiftUI reports button frames in.
enum LuskoFloatHitRegion: Equatable {
    /// A SwiftUI control: hand the click to the hosting view.
    case button
    /// Anywhere else (the strip's background, the picture, an error banner
    /// outside its buttons): the root runs the click-or-drag loop.
    case dragOrClick
    /// The thin border: leave it to the window's own edge resize.
    case resizeEdge

    static let stripHeight: CGFloat = 24
    static let edgeWidth: CGFloat = 4

    static func classify(point: CGPoint, size: CGSize, buttonRects: [CGRect]) -> LuskoFloatHitRegion {
        if buttonRects.contains(where: { $0.contains(point) }) { return .button }
        let nearEdge = point.x < edgeWidth || point.y < edgeWidth
            || point.x > size.width - edgeWidth || point.y > size.height - edgeWidth
        return nearEdge ? .resizeEdge : .dragOrClick
    }

    /// The title strip occupies the top `stripHeight` points.
    static func isInStrip(point: CGPoint) -> Bool { point.y >= 0 && point.y < stripHeight }
}

enum LuskoFloatDrag {
    /// Travel beyond this many points turns a press into a drag.
    static let threshold: CGFloat = 3
    /// How much of the strip must stay on a screen.
    static let keptOnScreen: CGFloat = 24

    /// True once the cursor has moved MORE than `threshold` from where it went down.
    static func isDrag(cursorStart: CGPoint, cursorNow: CGPoint) -> Bool {
        hypot(cursorNow.x - cursorStart.x, cursorNow.y - cursorStart.y) > threshold
    }

    /// The panel origin (AppKit space, y up) for a drag: the start origin plus the
    /// cursor's travel, then clamped so the strip keeps `keptOnScreen` points
    /// of width on, and sits wholly inside the height of, some visible frame.
    static func origin(start: CGPoint, size: CGSize, cursorStart: CGPoint, cursorNow: CGPoint,
                       visibleFrames: [CGRect]) -> CGPoint {
        let proposed = CGPoint(x: start.x + (cursorNow.x - cursorStart.x),
                               y: start.y + (cursorNow.y - cursorStart.y))
        var best = proposed
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for frame in visibleFrames {
            let keep = min(keptOnScreen, size.width)
            let strip = LuskoFloatHitRegion.stripHeight
            let clamped = CGPoint(
                x: min(max(proposed.x, frame.minX - size.width + keep), frame.maxX - keep),
                y: min(max(proposed.y, frame.minY + strip - size.height), frame.maxY - size.height))
            let distance = hypot(clamped.x - proposed.x, clamped.y - proposed.y)
            if distance < bestDistance { best = clamped; bestDistance = distance }
        }
        return best
    }
}

/// The traits that keep a float on ONE Space (V2 §2, R2). `.canJoinAllSpaces`
/// is what put v1's picture on every desktop and must never come back. A
/// constant so a refactor cannot drop that silently; that the panel really
/// stays put is only provable on a Mac.
enum LuskoFloatPanelTraits {
    static let collectionBehavior: NSWindow.CollectionBehavior =
        [.managed, .fullScreenAuxiliary, .ignoresCycle]
    /// Used for exactly one `orderFront` to move the panel to the Space the
    /// user is on (re-homing), then replaced by `collectionBehavior`.
    static let rehomingBehavior: NSWindow.CollectionBehavior =
        [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    /// Never above `.statusBar`; see LuskoFloatPanel.apply(level:).
    static let maximumLevel: NSWindow.Level = .statusBar
}
