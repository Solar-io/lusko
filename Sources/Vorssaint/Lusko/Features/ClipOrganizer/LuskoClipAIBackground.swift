// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §8.5). The `background` run: if AI is on and the person chose it, one run 60 seconds after the LAST
// copy. A burst of copies is one run, and a copy landing while a run is in flight arms exactly one more. TEST-LINKED.
//
// It decides only WHEN. Whether anything may be sent stays with the gate, inside `LuskoClipAIBatch.run`, and this asks for that run with `manual: false`,
// so three failures in a row keep it paused until a manual run succeeds. With the choice off no timer is ever armed, so the feature has nothing running
// (§12.1 `energy: .idle`).

import Foundation

final class LuskoClipAIBackground: @unchecked Sendable {
    /// §8.5: "60 seconds after the last copy".
    static let quietDelay: TimeInterval = 60

    private let delay: TimeInterval
    private let queue: DispatchQueue
    private let chosen: () -> Bool
    private let batch: () -> LuskoClipAIBatch?
    private let finished: (LuskoClipAIOutcome) -> Void
    private let lock = NSLock()
    private var pending: DispatchWorkItem?
    private var running = false
    private var again = false

    /// `chosen` is `LuskoClipAIConfig.runsInBackground` as it stands right now; `batch` builds a run with today's settings; `finished` hears how it went.
    init(delay: TimeInterval = LuskoClipAIBackground.quietDelay, queue: DispatchQueue = .main, chosen: @escaping () -> Bool, batch: @escaping () -> LuskoClipAIBatch?,
         finished: @escaping (LuskoClipAIOutcome) -> Void = { _ in }) {
        self.delay = delay
        self.queue = queue
        self.chosen = chosen
        self.batch = batch
        self.finished = finished
    }

    /// True while a run is waiting for the quiet period to end.
    var isArmed: Bool {
        lock.lock(); defer { lock.unlock() }
        return pending != nil
    }

    /// A copy landed: the wait starts again from now.
    func noteCopy() {
        guard chosen() else { cancel(); return }
        let work = DispatchWorkItem { [weak self] in self?.fire() }
        lock.lock()
        pending?.cancel()
        pending = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        pending?.cancel()
        pending = nil
    }

    private func fire() {
        lock.lock()
        pending = nil
        if running {
            again = true
            lock.unlock()
            return
        }
        lock.unlock()
        // Read again here: the choice can change during the wait.
        guard chosen(), let run = batch() else { return }
        lock.lock()
        running = true
        lock.unlock()
        Task.detached { [queue] in
            let outcome = await run.run(manual: false)
            queue.async { self.ended(outcome) }
        }
    }

    private func ended(_ outcome: LuskoClipAIOutcome) {
        lock.lock()
        running = false
        let rerun = again
        again = false
        lock.unlock()
        finished(outcome)
        if rerun { noteCopy() }
    }
}
