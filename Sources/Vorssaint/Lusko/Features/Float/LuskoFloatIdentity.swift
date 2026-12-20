// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. Which window a float is a picture of, and how that is re-found after a
// relaunch (docs/lusko/WPF-FLOAT.md §4.6).
//
// PURE and TEST-LINKED. The rule that matters: a float that re-attaches itself
// to the WRONG window of the right app is worse than one that admits it does
// not know. So an unstable title never guesses.

import CoreGraphics
import Foundation

/// What the enumerator reports about one window, reduced to what matching needs.
struct LuskoFloatCandidate: Equatable, Sendable {
    var windowID: UInt32
    var bundleID: String
    var title: String
    var frame: CGRect
    var displayID: UInt32 = 0
}

struct LuskoFloatIdentity: Equatable, Sendable {
    var bundleID: String
    var windowTitle: String
    /// False for tabs, unsaved documents, chats with unread counts: titles that
    /// change on their own.
    var titleIsStable: Bool
    var displayID: UInt32
    var frameAtCapture: CGRect

    enum Reason: Equatable, Sendable {
        case unstableTitle
        case noMatch
    }

    enum Resolution: Equatable, Sendable {
        /// Index into the candidate list that was passed in.
        case matched(Int)
        case unresolved(Reason)
    }

    /// Same app AND same stable title. A bundle-only match is not a match.
    func matches(_ candidate: LuskoFloatCandidate) -> Bool {
        titleIsStable
            && candidate.bundleID == bundleID
            && candidate.title == windowTitle
    }

    /// Finds the window again.
    ///
    /// 1. In-session fast path: the recorded `CGWindowID` still names a window of
    ///    the same app. IDs die with their window and are never persisted, so this
    ///    is only ever offered within one launch.
    /// 2. An unstable title stops here: `.unresolved`, never a guess.
    /// 3. A stable title matches by bundle + exact title; among several, the one
    ///    whose frame is nearest the recorded one wins (lowest index on a tie).
    func resolve(in candidates: [LuskoFloatCandidate], sessionWindowID: UInt32? = nil) -> Resolution {
        if let sessionWindowID,
           let index = candidates.firstIndex(where: {
               $0.windowID == sessionWindowID && $0.bundleID == bundleID
           }) {
            return .matched(index)
        }
        guard titleIsStable else { return .unresolved(.unstableTitle) }

        let hits = candidates.indices.filter { matches(candidates[$0]) }
        guard !hits.isEmpty else { return .unresolved(.noMatch) }
        let best = hits.min { lhs, rhs in
            let l = distance(candidates[lhs].frame), r = distance(candidates[rhs].frame)
            return l == r ? lhs < rhs : l < r
        }
        return .matched(best ?? hits[0])
    }

    private func distance(_ frame: CGRect) -> CGFloat {
        let dx = frame.midX - frameAtCapture.midX
        let dy = frame.midY - frameAtCapture.midY
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Whether a title looked stable across observations taken a moment apart.
    /// One observation proves nothing, so fewer than two is "not stable".
    static func titleLooksStable(observations: [String]) -> Bool {
        guard observations.count >= 2, let first = observations.first, !first.isEmpty else {
            return false
        }
        return observations.allSatisfy { $0 == first }
    }
}
