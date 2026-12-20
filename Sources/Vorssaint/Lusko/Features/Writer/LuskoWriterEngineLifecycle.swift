// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-2 (docs/lusko/WPW-WRITER.md §3.2). The engine's lifecycle as a PURE state machine with
// an injected clock, so every rule in it is testable without a process:
//
//   noModel -> stopped -> starting -> ready -> (idle 120 s) -> stopping -> stopped
//
//   * prewarm: the first key in a Writer-active app asks for the engine (`want`).
//   * unload: 120 s (configurable) with no request -> SIGTERM, then SIGKILL after 2 s.
//   * crash: the first restart waits 1 s, the second 5 s, and the third crash in 10 minutes -> faulted (rules-only).
//     (The plan lists 1 s / 5 s / 30 s; with "three crashes -> faulted" a 30 s step could never be reached.)
//   * a start that never becomes healthy within the start timeout counts as a crash.
//
// The machine never launches anything itself; it returns an Action and the process owner
// (Live/LuskoWriterEngineProcess.swift) performs it and reports back.

import Foundation

struct LuskoWriterEngineLifecycle: Equatable {
    enum State: Equatable {
        case noModel
        case stopped
        case starting(since: TimeInterval)
        case ready(lastUse: TimeInterval)
        case stopping(since: TimeInterval)
        case faulted
    }

    enum Action: Equatable {
        case none
        case launch
        case terminate     // SIGTERM
        case kill          // SIGKILL
    }

    static let defaultIdleSeconds: TimeInterval = 120
    static let startTimeout: TimeInterval = 20
    static let terminateGrace: TimeInterval = 2
    static let backoff: [TimeInterval] = [1, 5]
    static let crashLimit = 3
    static let crashWindow: TimeInterval = 600

    private(set) var state: State
    /// nil = "keep loaded".
    var idleSeconds: TimeInterval?
    private(set) var crashes: [TimeInterval] = []
    private var restartNotBefore: TimeInterval = 0
    /// Why the engine gave up, for the settings page.
    private(set) var faultReason: String?

    init(modelPresent: Bool, idleSeconds: TimeInterval? = LuskoWriterEngineLifecycle.defaultIdleSeconds) {
        state = modelPresent ? .stopped : .noModel
        self.idleSeconds = idleSeconds
    }

    var canServe: Bool { if case .ready = state { return true }; return false }

    // MARK: inputs

    mutating func modelAvailabilityChanged(present: Bool, now: TimeInterval) -> Action {
        switch (present, state) {
        case (true, .noModel):
            state = .stopped
            return .none
        case (false, .noModel):
            return .none
        case (false, .starting), (false, .ready):
            state = .stopping(since: now)
            return .terminate
        case (false, _):
            state = .noModel
            return .none
        default:
            return .none
        }
    }

    /// Someone wants the engine (first key in an active app, a Manual fix, the CLI). Never blocks.
    mutating func want(now: TimeInterval) -> Action {
        switch state {
        case .stopped:
            guard now >= restartNotBefore else { return .none }
            state = .starting(since: now)
            return .launch
        case .ready:
            state = .ready(lastUse: now)
            return .none
        default:
            return .none
        }
    }

    /// A request was served (or is about to be): resets the idle clock.
    mutating func used(now: TimeInterval) {
        if case .ready = state { state = .ready(lastUse: now) }
    }

    /// `/health` answered.
    mutating func becameHealthy(now: TimeInterval) {
        if case .starting = state { state = .ready(lastUse: now) }
    }

    /// The process is gone. `now` is when we noticed.
    /// Leaving while we were stopping it is an ordinary stop; leaving while starting or ready is a crash.
    mutating func processExited(now: TimeInterval) {
        switch state {
        case .stopping:
            state = .stopped
        case .starting, .ready:
            recordCrash(now: now)
        default:
            break
        }
    }

    /// Sleep, session resign, lock, quit, feature uninstalled: stop now regardless of idle time.
    mutating func stopNow(now: TimeInterval) -> Action {
        switch state {
        case .starting, .ready:
            state = .stopping(since: now)
            return .terminate
        default:
            return .none
        }
    }

    /// The user turned Writer back on or pressed Retry after a fault.
    mutating func clearFault(now: TimeInterval, modelPresent: Bool) {
        crashes.removeAll()
        restartNotBefore = 0
        faultReason = nil
        if case .faulted = state { state = modelPresent ? .stopped : .noModel }
    }

    /// Call every few seconds. Idle unload, the SIGKILL escalation and the start timeout live here.
    mutating func tick(now: TimeInterval) -> Action {
        switch state {
        case .ready(let lastUse):
            if let idle = idleSeconds, now - lastUse >= idle {
                state = .stopping(since: now)
                return .terminate
            }
            return .none
        case .stopping(let since):
            return now - since >= Self.terminateGrace ? .kill : .none
        case .starting(let since):
            if now - since >= Self.startTimeout {
                recordCrash(now: now)             // a hung start is a failure, not a polite stop
                return .kill
            }
            return .none
        default:
            return .none
        }
    }

    // MARK: crashes

    private mutating func recordCrash(now: TimeInterval) {
        crashes = crashes.filter { now - $0 < Self.crashWindow }
        crashes.append(now)
        if crashes.count >= Self.crashLimit {
            state = .faulted
            faultReason = "The language engine stopped \(crashes.count) times in 10 minutes."
            return
        }
        restartNotBefore = now + Self.backoff[min(crashes.count - 1, Self.backoff.count - 1)]
        state = .stopped
    }
}
