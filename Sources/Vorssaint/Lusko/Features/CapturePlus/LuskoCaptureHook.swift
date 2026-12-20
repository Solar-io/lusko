// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4. The two seams upstream's screenshot code calls into
// (docs/lusko/WPG-SHOTTR.md section 21). Each upstream edit is one line that
// delegates here, so the upstream files never name an app-only type.
//
// TEST-LINKED: Foundation and CoreGraphics only. The closure is installed by
// `Live/LuskoCaptureAutomation.swift`; with nothing installed (Capture+ not
// installed, or no scripted capture pending) both seams do nothing.

import CoreGraphics
import Foundation

enum LuskoCaptureHook {
    /// Offered every capture `ScreenshotService.route` is about to handle. Returns
    /// true when the automation took the capture over (it ran the caller's
    /// `then` actions itself, so the default action must not run as well).
    nonisolated(unsafe) static var onCapture: ((CGImage, CGFloat, CGRect) -> Bool)?

    /// Set by `capture last area`; consumed by the next selection session.
    nonisolated(unsafe) static var repeatRequested = false

    /// G6 (Add Capture, Before/after GIF): takes the NEXT capture for the editor
    /// that asked for it, once, ahead of the scripted-capture hook. The caller owns
    /// clearing it if the person cancels; `takeNext` clears itself when it fires.
    nonisolated(unsafe) static var takeNext: ((CGImage, CGFloat) -> Void)?

    static func intercepts(_ image: CGImage, scale: CGFloat, anchor: CGRect) -> Bool {
        if let take = takeNext {
            takeNext = nil
            take(image, scale)
            return true
        }
        return onCapture?(image, scale, anchor) ?? false
    }

    /// True once per request. The session that reads it repeats the last area
    /// instead of waiting for a drag.
    static func takeRepeatRequest() -> Bool {
        let wanted = repeatRequested
        repeatRequested = false
        return wanted
    }
}
