// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Network Analyzer's poll loop, kept apart from the view so a fake clock can test it. The rules:
//
//   - one snapshot every `every` seconds, ONLY while `visible()` is true; a hidden view schedules nothing;
//   - a snapshot never starts while the previous one is still running (a slow `netstat` is waited for);
//   - traffic (Top Talkers) is asked on the first tick and every `trafficEvery`-th after it, OFF the poll path:
//     nettop takes about 5 s on a real Mac, so it runs beside the snapshots (never two at once) and its answer arrives
//     through `onTraffic`, never holding a snapshot back;
//   - `stop()` cancels the pending tick and discards an answer that is still on its way; `start()` resumes;
//   - after `dispose()` nothing ever runs again.
//
// Everything runs on one thread (the main thread in the app): `snapshot` and `traffic` start their work elsewhere and
// call their completion back on that thread.

import Foundation

final class LuskoNetPoller<Snapshot, Traffic> {
    struct Hooks {
        var visible: () -> Bool
        var snapshot: (@escaping (Snapshot?) -> Void) -> Void
        var traffic: ((@escaping (Traffic?) -> Void) -> Void)?
        var onData: (Snapshot, Int) -> Void
        var onTraffic: (Traffic) -> Void
        var onError: () -> Void
        /// Run `fn` after `delay` seconds; the returned closure cancels it.
        var schedule: (TimeInterval, @escaping () -> Void) -> () -> Void
    }

    private let hooks: Hooks
    private let every: TimeInterval
    private let trafficEvery: Int
    private var cancelTimer: (() -> Void)?
    private var timerSet = false
    private var busy = false
    private var trafficBusy = false
    private var ticks = 0
    private var epoch = 0
    private var disposed = false
    private var wanted = false

    init(every: TimeInterval = 1, trafficEvery: Int = 5, hooks: Hooks) {
        self.every = every
        self.trafficEvery = trafficEvery
        self.hooks = hooks
    }

    var state: (pending: Bool, busy: Bool, ticks: Int) { (timerSet, busy, ticks) }

    private func arm(_ delay: TimeInterval) {
        guard !disposed, !timerSet, hooks.visible() else { return }
        timerSet = true
        cancelTimer = hooks.schedule(delay) { [weak self] in self?.run() }
    }

    private func clearTimer() {
        cancelTimer?()
        cancelTimer = nil
        timerSet = false
    }

    private func run() {
        timerSet = false
        cancelTimer = nil
        guard !disposed, hooks.visible() else { return }   // hidden: stop; start() resumes
        if busy { arm(every); return }
        busy = true
        let mine = epoch
        let tick = ticks
        if let traffic = hooks.traffic, tick % trafficEvery == 0, !trafficBusy {
            trafficBusy = true
            traffic { [weak self] t in
                guard let self else { return }
                self.trafficBusy = false
                if !self.disposed, mine == self.epoch, let t { self.hooks.onTraffic(t) }
            }
        }
        hooks.snapshot { [weak self] snap in
            guard let self else { return }
            self.busy = false
            if !self.disposed, mine == self.epoch {
                self.ticks += 1
                if let snap { self.hooks.onData(snap, tick) } else { self.hooks.onError() }
            }
            if self.wanted { self.arm(mine == self.epoch ? self.every : 0) }
        }
    }

    /// Start (or resume) polling: the first snapshot is asked for at once.
    func start() {
        wanted = true
        if !disposed, !timerSet, !busy, hooks.visible() {
            timerSet = true
            cancelTimer = hooks.schedule(0) { [weak self] in self?.run() }
        }
    }

    /// Stop: cancel the pending tick and drop any answer still in flight.
    func stop() {
        wanted = false
        epoch += 1
        clearTimer()
    }

    func dispose() {
        disposed = true
        wanted = false
        epoch += 1
        clearTimer()
    }
}
