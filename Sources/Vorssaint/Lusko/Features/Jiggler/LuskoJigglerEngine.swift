// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The jiggler's scheduling decisions, Foundation-only so the tests drive the shipped code with a fake poster,
// idle clock and wall clock. `Live/LuskoJigglerService.swift` owns the real timer and the real event posting.
//
// One `tick()` decides, for the mouse and for the key, whether a jiggle is due:
//   - the jiggler must be on;
//   - one interval must have passed since it was switched on or last fired;
//   - with "only while idle", the user must also have been idle for a whole interval, so a person who is
//     typing or moving the mouse is never nudged;
//   - macOS must have granted Accessibility. Without it nothing is posted, and `needsAccessibility` says so.

import Foundation

enum LuskoJigglerKind: CaseIterable, Hashable {
    case mouse, key
}

/// What the live side does; the tests record calls instead.
protocol LuskoJigglerPosting {
    /// Moves the pointer a pixel and back. False when no event could be posted.
    func nudgeMouse() -> Bool
    /// Presses and releases `key`. False when no event could be posted.
    func tap(_ key: LuskoJigglerKey) -> Bool
}

final class LuskoJigglerEngine {
    /// How often the live timer calls `tick()`: the worst-case lateness of a jiggle. The finest interval is 15 s.
    static let tickSeconds: TimeInterval = 5

    private let settings: () -> LuskoJigglerSettings
    private let poster: LuskoJigglerPosting
    private let idleSeconds: () -> TimeInterval
    private let accessibilityGranted: () -> Bool
    private let now: () -> Date

    /// When each jiggler was switched on, or last fired: the start of its current interval.
    private var intervalStart: [LuskoJigglerKind: Date] = [:]
    private(set) var lastFired: [LuskoJigglerKind: Date] = [:]
    /// A jiggler is switched on but Accessibility is missing. Refreshed by every `tick()`.
    private(set) var needsAccessibility = false

    init(settings: @escaping () -> LuskoJigglerSettings,
         poster: LuskoJigglerPosting,
         idleSeconds: @escaping () -> TimeInterval,
         accessibilityGranted: @escaping () -> Bool,
         now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.poster = poster
        self.idleSeconds = idleSeconds
        self.accessibilityGranted = accessibilityGranted
        self.now = now
    }

    /// Forget every running interval, so the next switch-on starts a fresh one.
    func reset() {
        intervalStart.removeAll()
        needsAccessibility = false
    }

    /// The kinds that fired this tick.
    @discardableResult
    func tick() -> [LuskoJigglerKind] {
        let chosen = settings()
        let current = now()
        let granted = accessibilityGranted()
        needsAccessibility = chosen.anyEnabled && !granted
        var fired: [LuskoJigglerKind] = []
        for kind in LuskoJigglerKind.allCases {
            let enabled = kind == .mouse ? chosen.mouseEnabled : chosen.keyEnabled
            guard enabled else {
                // Switched off: forget it, so switching back on starts a fresh interval.
                intervalStart[kind] = nil
                continue
            }
            let interval = TimeInterval(kind == .mouse ? chosen.mouseInterval : chosen.keyInterval)
            let start = intervalStart[kind] ?? current
            intervalStart[kind] = start
            guard current.timeIntervalSince(start) >= interval else { continue }
            if chosen.onlyWhileIdle, idleSeconds() < interval { continue }
            guard granted else { continue }
            let posted = kind == .mouse ? poster.nudgeMouse() : poster.tap(chosen.key)
            if posted {
                intervalStart[kind] = current
                lastFired[kind] = current
                fired.append(kind)
            }
        }
        return fired
    }
}
