// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §7: the window's lifecycle rules, the shape of `FilerWindowRules`. PURE and TEST-LINKED.
//
//   * `LuskoProcessesWindowHold`: the window's claim on `WindowActivationPolicy`, retained once and released
//     once however it was closed.
//   * `LuskoProcessesWindowRules`: sizes, the frame-autosave name, and the clamp every frame passes through.

import Foundation

struct LuskoProcessesWindowHold: Equatable {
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

enum LuskoProcessesWindowRules {
    static let frameName = "MixerProcessesWindow"
    static let defaultSize = CGSize(width: 1_040, height: 720)
    static let minimumSize = CGSize(width: 760, height: 480)
    /// Below this window width the inspector opens over the table instead of beside it.
    static let inspectorColumnMinimumWidth: CGFloat = 980
    static let inspectorWidth: CGFloat = 320

    static func inspectorIsOverlay(windowWidth: CGFloat) -> Bool { windowWidth < inspectorColumnMinimumWidth }

    /// Below this width the full set of fixed columns (bar, Share, User) leaves the name less than ~180 points.
    static let fullTableMinimumWidth: CGFloat = 1_000

    /// The table drops its bar, Share and User columns when the inspector sits beside it or the page is narrow,
    /// so a process is always identifiable by its name (evaluator item ztj6x4rswx7v: "L…" at 1024 points).
    static func tableIsCompact(pageWidth: CGFloat, inspectorBeside: Bool) -> Bool {
        inspectorBeside || pageWidth < fullTableMinimumWidth
    }

    /// `frame` grown to at least `minimum`, keeping its top-left corner (AppKit frames grow upward from the
    /// origin). Applied to every frame, since `minSize` binds the user's drag but not a program's `setFrame`.
    static func clamped(_ frame: CGRect, minimum: CGSize = minimumSize) -> CGRect {
        var next = frame
        if next.width < minimum.width { next.size.width = minimum.width }
        if next.height < minimum.height {
            next.origin.y -= minimum.height - next.height
            next.size.height = minimum.height
        }
        return next
    }

    /// `frame` shrunk to fit inside `visible` and moved back on screen if it was saved off it. Never grows it.
    static func fitted(_ frame: CGRect, into visible: CGRect) -> CGRect {
        var next = frame
        next.size.width = min(frame.width, max(visible.width, 1))
        next.size.height = min(frame.height, max(visible.height, 1))
        next.origin.x = min(max(frame.minX, visible.minX), visible.maxX - next.width)
        next.origin.y = min(max(frame.minY, visible.minY), visible.maxY - next.height)
        return next
    }
}
