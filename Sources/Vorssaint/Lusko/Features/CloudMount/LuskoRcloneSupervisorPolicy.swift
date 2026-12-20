// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The supervisor's DECISIONS, with no process in them: crash
// backoff, the park rule, and the orphan rule (docs/lusko/WPH-CLOUD-MOUNT.md §5,
// §6.4.4; port of Stash `rclone-daemon.ts` `BACKOFF` and `#exited`, and its orphan
// check at `:68`). H2 owns the `Process` code that calls these functions.
//
// TEST-LINKED and PURE. Time is passed in, never read from the clock.

import Foundation

enum LuskoRcloneSupervisorPolicy {
    /// Restart delays in seconds, indexed by crash count, with the last one repeating.
    static let backoff: [TimeInterval] = [1, 2, 4, 8, 16, 30]
    /// This many crashes inside `crashWindow` park the supervisor (no more restarts).
    static let parkThreshold = 5
    static let crashWindow: TimeInterval = 300
    /// Health ping interval while the rcd runs.
    static let healthInterval: TimeInterval = 30
    /// The start probe. A process that has not answered by then is killed (H2).
    static let startDeadline: TimeInterval = 1.9

    /// The crash log after one more crash at `now`: crashes older than the window are dropped.
    static func recordCrash(previous: [Date], now: Date) -> [Date] {
        previous.filter { now.timeIntervalSince($0) <= crashWindow } + [now]
    }

    enum NextStep: Equatable {
        case restart(after: TimeInterval)
        case park
    }

    /// What follows a crash, given the crash log INCLUDING that crash.
    static func nextStep(crashes: [Date]) -> NextStep {
        guard crashes.count < parkThreshold else { return .park }
        let index = min(max(crashes.count - 1, 0), backoff.count - 1)
        return .restart(after: backoff[index])
    }

    /// The facts about a live process that the orphan rule looks at. Taken from
    /// `proc_pidinfo`/`sysctl` in H2. Nothing is read in this file.
    struct ProcessFacts: Equatable, Sendable {
        let pid: Int32
        let uid: UInt32
        let argv: [String]
        /// The resolved executable path.
        let executablePath: String
    }

    /// What we expect our own rcd to look like.
    struct OrphanExpectation: Equatable, Sendable {
        /// The pid recorded in `state.json`. A process that is not that pid is not ours.
        let recordedPID: Int32
        let ourUID: UInt32
        /// Our exact rc socket path. Matched as one whole argv element, never by prefix.
        let socketPath: String
        /// Our bundled helper (`Contents/Helpers/lusko-rclone`), resolved.
        let helperPath: String
    }

    enum OrphanDecision: Equatable, Sendable {
        /// All four facts match: this is our rcd, left behind by a crashed Lusko.
        case adopt
        /// Any fact differs. Not ours: never signalled, never adopted.
        case ignore
    }

    /// The orphan rule. Every condition must hold. Stash's rcd and any other
    /// process fail at least one of them, so they are left alone.
    static func decideOrphan(_ process: ProcessFacts, expecting expected: OrphanExpectation) -> OrphanDecision {
        let samePID = process.pid == expected.recordedPID
        let sameUser = process.uid == expected.ourUID
        let exactSocket = process.argv.contains(expected.socketPath)
        let ourExecutable = process.executablePath == expected.helperPath
        return (samePID && sameUser && exactSocket && ourExecutable) ? .adopt : .ignore
    }
}
