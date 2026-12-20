// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F v2 W4 and W5. The portal: a click on an idle float switches it into the
// real window, and a click elsewhere switches it back
// (docs/lusko/WPF-FLOAT-V2.md §3.3). Pure: the decisions only. The live driver
// raises, activates and posts events.

import CoreGraphics
import Foundation

enum LuskoFloatPortal {
    // MARK: Engage

    /// Why a click does not hand the float over to the real window.
    enum Refusal: String, Equatable {
        case pictureOnly
        case sensitive
        case fullScreen
        case minimized
        case offSpace
        case noAccessibility
        /// The window will not follow the float (refused move or resize), so the
        /// real window is not under the float and a click would land elsewhere.
        case notGlued
    }

    struct Context: Equatable {
        var pictureOnly = false
        var sourceBundleID = ""
        var sourceFullScreen = false
        var sourceMinimized = false
        var sourceOnActiveSpace = true
        var accessibilityGranted = true
        var glued = true

        init(pictureOnly: Bool = false, sourceBundleID: String = "", sourceFullScreen: Bool = false,
             sourceMinimized: Bool = false, sourceOnActiveSpace: Bool = true,
             accessibilityGranted: Bool = true, glued: Bool = true) {
            self.pictureOnly = pictureOnly
            self.sourceBundleID = sourceBundleID
            self.sourceFullScreen = sourceFullScreen
            self.sourceMinimized = sourceMinimized
            self.sourceOnActiveSpace = sourceOnActiveSpace
            self.accessibilityGranted = accessibilityGranted
            self.glued = glued
        }
    }

    enum Plan: Equatable {
        case go
        case refuse(Refusal)
    }

    /// Credential apps never hand a click to a hidden window: the float of one
    /// is opt-in to LOOK at (v1 §4.7), and engaging it is not part of that.
    static func isSensitive(_ bundleID: String) -> Bool {
        LuskoFloatPolicy.defaultDeniedBundleIDs.contains(bundleID)
    }

    static func engagePlan(_ context: Context) -> Plan {
        if context.pictureOnly { return .refuse(.pictureOnly) }
        if isSensitive(context.sourceBundleID) { return .refuse(.sensitive) }
        if context.sourceFullScreen { return .refuse(.fullScreen) }
        if context.sourceMinimized { return .refuse(.minimized) }
        if !context.sourceOnActiveSpace { return .refuse(.offSpace) }
        if !context.accessibilityGranted { return .refuse(.noAccessibility) }
        if !context.glued { return .refuse(.notGlued) }
        return .go
    }

    // MARK: Disengage

    enum DisengageReason: String, Equatable {
        case otherAppActivated
        case sourceClosed
        case sourceMinimized
        case sourceFullScreen
        case sourceLeftSpace
        case featureOff
        case pictureOnly
        case accessibilityLost
        /// Re-picked: a different window is being bound.
        case rebound
    }

    /// An application activated. The float returns to a picture only when it is
    /// some OTHER app: the source (the user is in it), or Lusko itself (our own
    /// cooperative handoff activates us on the way, and our settings windows are
    /// ours), keep it engaged.
    static func shouldDisengage(activatedPID: pid_t, sourcePID: pid_t, ownPID: pid_t) -> Bool {
        activatedPID != sourcePID && activatedPID != ownPID
    }

    /// A change in the source itself that ends engagement.
    static func disengageReason(sourceExists: Bool, minimized: Bool, fullScreen: Bool,
                                onActiveSpace: Bool) -> DisengageReason? {
        if !sourceExists { return .sourceClosed }
        if minimized { return .sourceMinimized }
        if fullScreen { return .sourceFullScreen }
        if !onActiveSpace { return .sourceLeftSpace }
        return nil
    }

    // MARK: First-click replay (W5)

    /// One row of the on-screen window list, front to back.
    struct WindowEntry: Equatable {
        var id: UInt32
        var pid: pid_t
        /// CG top-left global bounds.
        var bounds: CGRect
        var layer: Int
        var alpha: Double

        init(id: UInt32, pid: pid_t, bounds: CGRect, layer: Int = 0, alpha: Double = 1) {
            self.id = id
            self.pid = pid
            self.bounds = bounds
            self.layer = layer
            self.alpha = alpha
        }
    }

    /// The window a click at `point` would reach. Our own windows are skipped
    /// (the float is click-through by then), and so are fully transparent ones.
    static func topmostWindowID(at point: CGPoint, frontToBack: [WindowEntry], ignoringPID: pid_t) -> UInt32? {
        frontToBack.first { entry in
            entry.pid != ignoringPID && entry.alpha > 0.01 && entry.bounds.contains(point)
        }?.id
    }

    /// The first click is replayed only if the source is what the click would hit.
    /// Anything else on top (another app's window, a panel, a menu) would take a
    /// click the user never aimed at it.
    static func shouldReplay(topmost: UInt32?, source: UInt32) -> Bool {
        topmost == source
    }

    /// How long after the click a replay is still the user's click, and how far
    /// the cursor may have travelled since.
    static let replayWindow: TimeInterval = 0.6
    static let replayCursorSlop: CGFloat = 6

    enum ReplaySkip: String, Equatable {
        case tooLate
        case cursorMoved
        /// Another window is still on top: the source may yet come forward, so
        /// the caller looks again until `replayWindow` runs out.
        case sourceNotOnTop
    }

    enum ReplayDecision: Equatable {
        case post
        case skip(ReplaySkip)
    }

    /// The whole replay decision, evaluated when the real window is (or is not
    /// yet) frontmost.
    static func replayDecision(clickPoint: CGPoint, cursorNow: CGPoint, elapsed: TimeInterval,
                               topmost: UInt32?, source: UInt32) -> ReplayDecision {
        if elapsed > replayWindow { return .skip(.tooLate) }
        if hypot(cursorNow.x - clickPoint.x, cursorNow.y - clickPoint.y) > replayCursorSlop {
            return .skip(.cursorMoved)
        }
        if !shouldReplay(topmost: topmost, source: source) { return .skip(.sourceNotOnTop) }
        return .post
    }
}
