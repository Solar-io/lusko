// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Timed capture: a menu or dropdown closes the moment the capture overlay takes
// focus or the screen freezes, so it can never be photographed that way. With
// the timer the overlay leaves, a countdown runs over the live screen without
// taking focus, the person opens whatever they need, and at zero the screen is
// grabbed as it is. This file is the countdown's state machine and the little
// pure rules around it; `ScreenCaptureService` drives it with one-second ticks.
//
// TEST-LINKED: Foundation only.

import Foundation

struct LuskoCaptureTimer: Equatable {
    enum Phase: Equatable {
        case idle
        case counting(remaining: Int)
        case fired
        case cancelled
    }

    /// What one tick asks the caller to do.
    enum Event: Equatable {
        /// Show this many seconds and wait another second.
        case display(Int)
        /// The countdown ended: grab the screen now.
        case fire
        /// The timer was not counting, so the tick means nothing.
        case ignored
    }

    static let allowedDelays = [3, 5, 10]
    static let defaultDelay = 5
    static let defaultsKey = "mixer.capturePlus.timerDelay"

    private(set) var phase: Phase = .idle

    var isCounting: Bool {
        if case .counting = phase { return true }
        return false
    }

    /// Starts counting. Refused when a countdown is already running or the
    /// delay is not one of the offered ones.
    @discardableResult
    mutating func start(seconds: Int) -> Bool {
        guard !isCounting, Self.allowedDelays.contains(seconds) else { return false }
        phase = .counting(remaining: seconds)
        return true
    }

    /// One second has passed.
    mutating func tick() -> Event {
        guard case .counting(let remaining) = phase else { return .ignored }
        if remaining <= 1 {
            phase = .fired
            return .fire
        }
        phase = .counting(remaining: remaining - 1)
        return .display(remaining - 1)
    }

    /// Esc, or the capture shortcut pressed again. A countdown that already
    /// fired or never ran has nothing to cancel.
    @discardableResult
    mutating func cancel() -> Bool {
        guard isCounting else { return false }
        phase = .cancelled
        return true
    }

    // MARK: Remembered delay

    /// The delay the person used last, so the chip starts what they expect.
    static func lastDelay(defaults: UserDefaults = .standard) -> Int {
        let stored = defaults.integer(forKey: defaultsKey)
        return allowedDelays.contains(stored) ? stored : defaultDelay
    }

    static func remember(_ seconds: Int, defaults: UserDefaults = .standard) {
        guard allowedDelays.contains(seconds) else { return }
        defaults.set(seconds, forKey: defaultsKey)
    }

    /// The next offered delay after `seconds`, wrapping: what the chip's
    /// stepper shows on each click.
    static func nextDelay(after seconds: Int) -> Int {
        guard let index = allowedDelays.firstIndex(of: seconds) else { return defaultDelay }
        return allowedDelays[(index + 1) % allowedDelays.count]
    }

    // MARK: Exclusion

    /// The windows the grab at zero must leave out: everything the session
    /// already protects, plus the countdown's own window, which is still fading
    /// when the clock reaches zero.
    static func excludedWindows(protected: Set<UInt32>, countdownWindow: Int?) -> Set<UInt32> {
        guard let countdownWindow, countdownWindow > 0 else { return protected }
        return protected.union([UInt32(countdownWindow)])
    }
}
