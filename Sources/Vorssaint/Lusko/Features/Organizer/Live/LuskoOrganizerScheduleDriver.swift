// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, Phase 4 (docs/lusko/PLAN-AI-ORGANIZER.md §5). The clock behind scheduled runs. APP-ONLY, compile-checked only (a
// background activity cannot be observed from a test; the decision it triggers, `LuskoOrganizerWatchEngine.tick()`, is tested).
//
// `NSBackgroundActivityScheduler` is the energy-friendly timer: the system picks the moment inside the tolerance, defers it on
// battery or under load, and it runs only while Lusko runs. It fires every 5 minutes with a 2.5 minute tolerance, so a run is
// started within about 15 minutes of its time (the acceptance criterion) while the Mac is awake. It does nothing else: whether a
// run is due, whether Organizer is paused, and every limit on the run are decided by the engine.
//
// It exists only while the engine does, and only when at least one watch folder has a schedule, so a person who schedules
// nothing has no timer at all.

import Foundation

@MainActor
final class LuskoOrganizerScheduleDriver {
    static let shared = LuskoOrganizerScheduleDriver()

    private var activity: NSBackgroundActivityScheduler?

    /// Starts or stops the timer so it matches whether anything is scheduled.
    func sync(anyScheduled: Bool, tick: @escaping @Sendable () -> Void) {
        guard anyScheduled else { stop(); return }
        guard activity == nil else { return }
        let scheduler = NSBackgroundActivityScheduler(identifier: "cloud.noet.lusko.organizer.schedule")
        scheduler.repeats = true
        scheduler.interval = 5 * 60
        scheduler.tolerance = 2.5 * 60
        scheduler.qualityOfService = .utility
        scheduler.schedule { completion in
            if scheduler.shouldDefer { completion(.deferred); return }
            tick()
            completion(.finished)
        }
        activity = scheduler
    }

    func stop() {
        activity?.invalidate()
        activity = nil
    }
}
