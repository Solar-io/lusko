// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M4: live (unfrozen) mode's re-capture schedule (docs/lusko/MEASURE.md §2 row 15).
// TEST-LINKED: no AppKit, no clock, no timers. `Live/LuskoMeasureController` owns the one
// delayed call and the capture; this struct only says when.
//
// The rule that makes live mode free when idle: nothing here ever asks for a repeating
// timer. Activity (the pointer moving, a key) schedules ONE capture a short while later and
// each new activity replaces it, so a still pointer costs one capture and then nothing.

import Foundation

struct LuskoMeasureLiveRefresh: Equatable {
    /// How long the pointer must rest before the screen is photographed again. The
    /// capture itself takes the rest of the 250 ms budget.
    static let settleSeconds = 0.15

    enum Action: Equatable {
        case none
        /// Call `settled(token:)` after `after` seconds.
        case schedule(token: Int, after: Double)
        /// Photograph the display now; call `finished()` when the answer is in.
        case capture
    }

    /// False is the frozen default: nothing ever refreshes.
    let live: Bool
    private(set) var token = 0
    private(set) var capturing = false
    private(set) var pending = false

    init(live: Bool) { self.live = live }

    /// A user action that may have changed what is under the pointer.
    mutating func activity() -> Action {
        guard live else { return .none }
        token += 1
        return .schedule(token: token, after: Self.settleSeconds)
    }

    /// The delayed call for `token` came due. Only the newest one captures, and never
    /// while another capture is still in flight (it is picked up when that one ends).
    mutating func settled(token t: Int) -> Action {
        guard live, t == token else { return .none }
        if capturing {
            pending = true
            return .none
        }
        capturing = true
        return .capture
    }

    /// The capture asked for by `.capture` is done (or failed).
    mutating func finished() -> Action {
        capturing = false
        guard live, pending else { return .none }
        pending = false
        token += 1
        return .schedule(token: token, after: Self.settleSeconds)
    }

    /// Which inputs count as activity: the ones a person causes. The answers of the
    /// background snap and object work and the refresh's own `.contentRefreshed` do not,
    /// or every capture would schedule the next.
    static func isActivity(_ input: LuskoMeasureInput) -> Bool {
        switch input {
        case .snapResolved, .objectResolved, .contentRefreshed:
            return false
        default:
            return true
        }
    }
}
