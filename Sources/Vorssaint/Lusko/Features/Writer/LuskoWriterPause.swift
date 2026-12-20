// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §8 "Pause 1 h / Resume"). PURE and TEST-LINKED. WPW-4 kept the pause in memory
// only; from WPW-6 it is a stored deadline, so Raycast, AppleScript, the panel (WPW-8) and the tap all read ONE value:
// the moment pausing ends. Nothing stored means not paused. An old deadline means not paused either, so a pause that
// ran out while Lusko was closed simply never comes back.

import Foundation

enum LuskoWriterPause {
    static let untilKey = "mixer.writer.pausedUntil"
    static let defaultMinutes = 60
    static let maxMinutes = 24 * 60

    /// `writer pause` with no number is an hour; anything else is kept between one minute and a day.
    static func clampMinutes(_ requested: Int?) -> Int {
        guard let requested else { return defaultMinutes }
        return min(max(requested, 1), maxMinutes)
    }

    static func until(minutes requested: Int?, now: Date) -> Date {
        now.addingTimeInterval(TimeInterval(clampMinutes(requested)) * 60)
    }

    static func isPaused(until: Date?, now: Date) -> Bool {
        guard let until else { return false }
        return until > now
    }

    /// Whole minutes left, rounded up, so "1 minute left" is never shown as 0 while still paused.
    static func minutesLeft(until: Date?, now: Date) -> Int {
        guard isPaused(until: until, now: now), let until else { return 0 }
        return Int((until.timeIntervalSince(now) / 60).rounded(.up))
    }

    static func load(from defaults: UserDefaults = .standard) -> Date? {
        guard let seconds = defaults.object(forKey: untilKey) as? Double, seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func store(_ until: Date?, in defaults: UserDefaults = .standard) {
        if let until {
            defaults.set(until.timeIntervalSince1970, forKey: untilKey)
        } else {
            defaults.removeObject(forKey: untilKey)
        }
    }
}

/// What the tap's status file and disable counters may claim (live-check I-N and I-G).
enum LuskoWriterTapStatus {
    /// `stop()` writes the status before the tap thread has unwound and cleared `tap`, then stops the status timer, so a
    /// write that only looked at `tap` left `running: true` on disk after the tap was stopped. A stop request means not running.
    static func running(tapHeld: Bool, stopRequested: Bool) -> Bool { tapHeld && !stopRequested }

    /// A disable that arrives after `stop()` is Strike's own doing (pause, Strike off), not the system taking the tap away.
    static func countsAsSystemDisable(tapHeld: Bool) -> Bool { tapHeld }
}
