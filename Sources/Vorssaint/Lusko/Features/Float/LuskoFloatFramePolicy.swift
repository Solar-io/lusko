// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Frame rate and frame-delivery decisions (docs/lusko/WPF-FLOAT.md
// §1.1.5, §4.9, R2).
//
// PURE and TEST-LINKED.

import Foundation

/// A per-float frame-rate CEILING. Not a duty cycle: ScreenCaptureKit does not
/// deliver a frame whose contents have not changed, so a static window costs the
/// same at every rate.
enum LuskoFloatRate: String, Codable, CaseIterable, Sendable {
    case economy
    case standard
    case smooth

    var framesPerSecond: Int {
        switch self {
        case .economy: return 10
        case .standard: return 30
        case .smooth: return 60
        }
    }

    /// `SCStreamConfiguration.minimumFrameInterval` as seconds.
    var minimumFrameInterval: Double { 1.0 / Double(framesPerSecond) }

    static let `default`: LuskoFloatRate = .standard
}

enum LuskoFloatFramePolicy {
    /// Whether a delivered frame should be painted. A hidden panel has no one to
    /// show it to, and the paint is the expensive part.
    static func shouldDeliver(panelVisible: Bool, state: LuskoFloatState) -> Bool {
        guard panelVisible else { return false }
        return state == .resolving || state == .live || state == .protected
    }

    /// Consecutive protected frames before a float commits to `.protected`.
    /// One blanked frame during a window transition is not a verdict.
    static let protectedStreakThreshold = 3

    /// Debounces the ProtectedContent attachment into a sustained verdict.
    struct ProtectedStreak: Equatable, Sendable {
        private(set) var count = 0

        /// Feed one frame's flag; returns the flag to pass to the state machine.
        /// Unprotected frames reset immediately: recovery is never delayed.
        mutating func observe(protectedContent: Bool) -> Bool {
            if protectedContent {
                count += 1
                return count >= LuskoFloatFramePolicy.protectedStreakThreshold
            }
            count = 0
            return false
        }

        mutating func reset() { count = 0 }
    }
}
