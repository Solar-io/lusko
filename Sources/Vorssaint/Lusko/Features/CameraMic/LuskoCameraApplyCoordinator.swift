// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Re-apply the active preset, then PROVE it stuck
// (docs/lusko/WPE-CAMERA-MIC.md §4.3).
//
// One coordinator, three real triggers (USB arrival, wake, stream start) plus
// launch and manual. Per camera:
//
//   trigger → settle → plan → SET_CUR each step → wait 150 ms → GET_CUR each
//   step and compare within ±GET_RES → verified, or back off 0.5/1/2/4/8 s and
//   re-run the whole plan, at most 5 retries (6 attempts, ~15.5 s of backoff)
//
// A successful SET is NOT a verified one (T5, mutation M-E5): some cameras
// accept a write right after enumeration and keep their old value.
//
// COALESCING (T6, M-E6). A trigger that lands while a run is still SETTLING is
// absorbed: that run has not read anything yet, so it will apply whatever is
// current when it starts. A trigger that lands while a run is IN FLIGHT
// (applying, verifying or backing off) sets `rerunAfter`, and exactly one more
// run follows the current one's result.
//
// Notification-driven and timer-free at rest: every scheduled block is a
// one-shot through `LuskoClock`, and a camera with nothing pending owns none.

import Foundation

// MARK: - Clock

protocol LuskoCancellable: AnyObject {
    func cancel()
}

/// Time and one-shot scheduling, injected so the coordinator runs on fake time
/// in tests. The live clock schedules on the main queue.
protocol LuskoClock: AnyObject {
    var now: TimeInterval { get }
    @discardableResult
    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> LuskoCancellable
}

// MARK: - Triggers and results

enum LuskoCameraTrigger: String, Equatable, Sendable {
    case usbArrival = "usb-arrival"
    case wake
    case streamStarted = "stream-start"
    case launch
    case manual

    /// How long the camera is left alone before the first write (§4.3 step 4).
    var settleDelay: TimeInterval {
        switch self {
        case .usbArrival: return 1.0
        case .wake: return 2.0
        case .streamStarted: return 0.5
        case .launch, .manual: return 0
        }
    }
}

enum LuskoCameraApplyOutcome: Equatable, Sendable {
    case verified
    /// Every write succeeded but these controls read back different values.
    case drifted([String])
    /// A transport error on the last attempt.
    case failed(String)
    case skipped(SkipReason)

    enum SkipReason: String, Equatable, Sendable {
        case noPreset = "no-preset"
        case noCamera = "no-camera"
        case nothingToApply = "nothing-to-apply"
    }

    var logName: String {
        switch self {
        case .verified: return "verified"
        case let .drifted(names): return "drifted(\(names.joined(separator: ",")))"
        case let .failed(detail): return "failed(\(detail))"
        case let .skipped(reason): return "skipped(\(reason.rawValue))"
        }
    }
}

struct LuskoCameraApplyResult: Equatable, Sendable {
    let trigger: LuskoCameraTrigger
    let camera: LuskoCameraIdentity
    let outcome: LuskoCameraApplyOutcome
    let attempts: Int
    /// From the trigger to the result.
    let elapsed: TimeInterval
    /// The clock's time when the result was published, for "2 min ago".
    var finishedAt: TimeInterval = 0
    /// Controls in the plan, and what was written, for the UI.
    let applied: [LuskoCameraPlanStep]

    /// The §4.3 step-9 log line.
    var logLine: String {
        "reapply trigger=\(trigger.rawValue) camera=\(camera.key) result=\(outcome.logName) "
            + "attempts=\(attempts) elapsed=" + String(format: "%.2fs", locale: Locale(identifier: "en_US_POSIX"), elapsed)
    }
}

/// What a run needs, looked up when it STARTS (after settle), so a preset the
/// user picked during the settle window is the one applied.
struct LuskoCameraApplyTarget {
    let transport: LuskoUVCTransport
    /// The active preset's values, or nil when none is active.
    let presetValues: [String: LuskoUVCValue]?
}

// MARK: - Coordinator

final class LuskoCameraApplyCoordinator {
    /// Backoff before retry n (1-based). Five retries: 6 attempts in all.
    static let backoff: [TimeInterval] = [0.5, 1, 2, 4, 8]
    static let verifyDelay: TimeInterval = 0.15

    private let clock: LuskoClock
    private let resolve: (LuskoCameraIdentity) -> LuskoCameraApplyTarget?
    private let log: (String) -> Void

    /// Called with every final result (never with intermediate attempts).
    var onResult: ((LuskoCameraApplyResult) -> Void)?

    private enum Phase {
        case settling
        case running
    }

    private final class Run {
        let camera: LuskoCameraIdentity
        let trigger: LuskoCameraTrigger
        let startedAt: TimeInterval
        var phase: Phase = .settling
        var attempts = 0
        var rerunAfter: LuskoCameraTrigger?
        var pending: LuskoCancellable?
        var ranges: [String: LuskoUVCControlRange]?

        init(camera: LuskoCameraIdentity, trigger: LuskoCameraTrigger, startedAt: TimeInterval) {
            self.camera = camera
            self.trigger = trigger
            self.startedAt = startedAt
        }
    }

    private var runs: [LuskoCameraIdentity: Run] = [:]

    init(clock: LuskoClock,
         resolve: @escaping (LuskoCameraIdentity) -> LuskoCameraApplyTarget?,
         log: @escaping (String) -> Void = { _ in }) {
        self.clock = clock
        self.resolve = resolve
        self.log = log
    }

    /// Cameras with a run settling, in flight or backing off.
    var activeCameras: Set<LuskoCameraIdentity> { Set(runs.keys) }

    func trigger(_ trigger: LuskoCameraTrigger, camera: LuskoCameraIdentity) {
        if let run = runs[camera] {
            switch run.phase {
            case .settling:
                return // absorbed: the pending run reads current state when it starts
            case .running:
                run.rerunAfter = run.rerunAfter ?? trigger
                return
            }
        }
        start(trigger, camera: camera)
    }

    /// The camera went away: drop its run without a result. A retry against a
    /// vanished device is noise (§4.4).
    func cancel(camera: LuskoCameraIdentity) {
        runs.removeValue(forKey: camera)?.pending?.cancel()
    }

    func cancelAll() {
        for run in runs.values { run.pending?.cancel() }
        runs.removeAll()
    }

    // MARK: Run machinery

    private func start(_ trigger: LuskoCameraTrigger, camera: LuskoCameraIdentity) {
        let run = Run(camera: camera, trigger: trigger, startedAt: clock.now)
        runs[camera] = run
        run.pending = clock.schedule(after: trigger.settleDelay) { [weak self, weak run] in
            guard let self, let run, self.runs[camera] === run else { return }
            run.phase = .running
            self.attempt(run)
        }
    }

    private func attempt(_ run: Run) {
        run.attempts += 1
        guard let target = resolve(run.camera) else {
            finish(run, .skipped(.noCamera), applied: [])
            return
        }
        guard let values = target.presetValues else {
            finish(run, .skipped(.noPreset), applied: [])
            return
        }
        let supported = target.transport.supportedControlNames
            ?? Set(LuskoUVCControlCatalog.all.map(\.name))
        if run.ranges == nil {
            // Ranges for the manual controls in the preset, once per run. A
            // control without one (or whose lookup fails) is written unclamped;
            // read-back still catches a value the camera refused.
            var ranges: [String: LuskoUVCControlRange] = [:]
            for name in values.keys {
                guard let control = LuskoUVCControlCatalog.control(named: name),
                      supported.contains(name),
                      let range = try? target.transport.rangeIfNumeric(control) else { continue }
                ranges[name] = range
            }
            run.ranges = ranges
        }
        let ranges = run.ranges ?? [:]
        let plan = LuskoCameraPreset.plan(values: values, supported: supported, ranges: ranges)
        guard !plan.steps.isEmpty else {
            finish(run, .skipped(.nothingToApply), applied: [])
            return
        }
        for step in plan.steps {
            do {
                try target.transport.set(step.control, step.value)
            } catch {
                retryOrFinish(run, .failed("SET_CUR \(step.control.name): \(error)"), applied: plan.steps)
                return
            }
        }
        run.pending = clock.schedule(after: Self.verifyDelay) { [weak self, weak run] in
            guard let self, let run, self.runs[run.camera] === run else { return }
            self.verify(run, target: target, plan: plan, ranges: ranges)
        }
    }

    private func verify(_ run: Run, target: LuskoCameraApplyTarget, plan: LuskoCameraPlan,
                        ranges: [String: LuskoUVCControlRange]) {
        var drifted: [String] = []
        for step in plan.steps {
            do {
                let read = try target.transport.get(step.control)
                if !LuskoCameraPreset.readBackMatches(step.control, wrote: step.value, read: read,
                                                      range: ranges[step.control.name]) {
                    drifted.append(step.control.name)
                }
            } catch {
                retryOrFinish(run, .failed("GET_CUR \(step.control.name): \(error)"), applied: plan.steps)
                return
            }
        }
        if drifted.isEmpty {
            finish(run, .verified, applied: plan.steps)
        } else {
            retryOrFinish(run, .drifted(drifted), applied: plan.steps)
        }
    }

    private func retryOrFinish(_ run: Run, _ outcome: LuskoCameraApplyOutcome,
                               applied: [LuskoCameraPlanStep]) {
        guard run.attempts <= Self.backoff.count else {
            finish(run, outcome, applied: applied)
            return
        }
        let delay = Self.backoff[run.attempts - 1]
        run.pending = clock.schedule(after: delay) { [weak self, weak run] in
            guard let self, let run, self.runs[run.camera] === run else { return }
            self.attempt(run)
        }
    }

    private func finish(_ run: Run, _ outcome: LuskoCameraApplyOutcome,
                        applied: [LuskoCameraPlanStep]) {
        run.pending = nil
        runs.removeValue(forKey: run.camera)
        let result = LuskoCameraApplyResult(trigger: run.trigger, camera: run.camera,
                                            outcome: outcome, attempts: run.attempts,
                                            elapsed: clock.now - run.startedAt, finishedAt: clock.now,
                                            applied: applied)
        log(result.logLine)
        onResult?(result)
        if let next = run.rerunAfter {
            start(next, camera: run.camera)
        }
    }
}
