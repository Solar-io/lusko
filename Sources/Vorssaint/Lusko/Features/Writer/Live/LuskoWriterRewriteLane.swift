// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (the Strike design notes section 6 L3, section 7). APP-ONLY scheduling for the automatic sentence rewrite.
// The rules live in `LuskoWriterRewriteJob` (pure, unit-tested); this file only decides WHEN the job runs:
//
//   * Every buffered key restarts the idle timer (a generation token). The job runs on a serial queue after `rewriteIdle` seconds
//     with no key. A key typed after it has started supersedes it (`isCurrent` turns false, the rewriter drops the answer).
//   * One job at a time: the queue is serial. One model, one slot (decision 7): no ready engine means rules only, silently.
//
// Decision 9: a profile without 'apply without a key' (every profile by default) gets an OFFER instead of a write; the job stores
// it and `onOffered` tells the flow to show it.
//
// Nothing here logs or stores text. Counts and codes go to the flow through the callbacks.

import Foundation

final class LuskoWriterRewriteLane {
    /// What the flow needs to show a landed rewrite (the red line, the last-fix row, the HUD).
    struct Applied {
        let bundleID: String
        let pid: pid_t
        /// The whole buffer after the rewrite (the text the red line is read against).
        let bufferAfter: String
        /// The rewritten sentence's UTF-16 range inside `bufferAfter`.
        let sentenceAfter: Range<Int>
        /// The sentence as typed, before the rewrite (last-fix row).
        let sentenceBefore: String
        let sentenceAfterText: String
        let settings: LuskoWriterSettings
    }

    /// The seams the flow supplies. All are called on the lane's queue.
    struct Hooks {
        /// The ready engine, or nil (rules only).
        var engine: () -> LuskoWriterCompleting?
        /// The profile the app's rewrites aim at, or nil when none is usable.
        var profile: (_ bundleID: String) -> LuskoWriterProfile?
        /// Whether the profile may land without a key (the per-profile switch; OFF for every profile by default, decision 9).
        var autoApply: (_ profile: LuskoWriterProfile) -> Bool
        /// Why an offer may not be made right now (excluded app, secure field, IME composition), or nil. Runs on the lane's queue.
        var offerBlock: (_ bundleID: String, _ pid: pid_t) -> String?
        /// The person's dictionary words (G9: protected in the rewrite).
        var dictionaryWords: () -> Set<String>
        /// A sentence review is scheduled or running: the one engine slot is the review's first (guard audit F11).
        var reviewDue: () -> Bool = { false }
    }

    private let tap: LuskoWriterRewriteTapping
    private let job: LuskoWriterRewriteJob
    private let hooks: Hooks
    private let queue = DispatchQueue(label: "cloud.noet.lusko.writer.rewrite", qos: .userInitiated)
    private let lock = NSLock()
    /// Bumped by every key; a job whose token is no longer current has been superseded by typing.
    private var generation = 0

    var onApplied: ((Applied) -> Void)?
    var onSkip: ((String) -> Void)?
    /// A rewrite was stored as the pending offer (nothing was written). The flow shows the pill and arms the accept key.
    var onOffered: ((LuskoWriterPendingOffer, LuskoWriterSettings) -> Void)?

    init(tap: LuskoWriterRewriteTapping, job: LuskoWriterRewriteJob, hooks: Hooks) {
        self.tap = tap
        self.job = job
        self.hooks = hooks
    }

    /// A buffered key. Restarts the idle timer; the job decides whether there is a finished sentence to rewrite.
    func typed(_ typed: LuskoWriterTap.Typed) {
        guard typed.settings.rewriteAuto else { return }
        let token = lock.withLock { () -> Int in
            generation += 1
            return generation
        }
        let idle = typed.settings.rewriteIdle
        queue.asyncAfter(deadline: .now() + idle) { [weak self] in
            self?.fire(token: token, settings: typed.settings, bundleID: typed.bundleID, pid: typed.pid, idle: idle)
        }
    }

    private func isCurrent(_ token: Int) -> Bool { lock.withLock { generation == token } }

    private func fire(token: Int, settings: LuskoWriterSettings, bundleID: String, pid: pid_t, idle: TimeInterval, yields: Int = 0) {
        guard isCurrent(token) else { return }
        // A key the tap did not buffer (an arrow, a click) still counts as activity: wait for quiet, then go.
        let quietFor = ProcessInfo.processInfo.systemUptime - tap.lastKeyAt
        if quietFor < idle {
            queue.asyncAfter(deadline: .now() + (idle - quietFor)) { [weak self] in
                self?.fire(token: token, settings: settings, bundleID: bundleID, pid: pid, idle: idle, yields: yields)
            }
            return
        }
        // One engine slot: a rewrite job never starts while a sentence review is due or running (it would time the review out).
        if LuskoWriterReviewYield.shouldWait(reviewDue: hooks.reviewDue(), attempts: yields) {
            queue.asyncAfter(deadline: .now() + LuskoWriterReviewYield.pollSeconds) { [weak self] in
                self?.fire(token: token, settings: settings, bundleID: bundleID, pid: pid, idle: idle, yields: yields + 1)
            }
            return
        }
        let profile = hooks.profile(bundleID)
        let autoApply = profile.map { hooks.autoApply($0) } ?? false
        let input = LuskoWriterRewriteJobInput(
            line: tap.currentLine(), bundleID: bundleID, pid: pid, profile: profile,
            autoApply: autoApply, dictionaryWords: hooks.dictionaryWords(),
            offerBlock: autoApply ? nil : hooks.offerBlock(bundleID, pid), noteSeconds: settings.waitingSeconds)
        switch job.run(input, engine: hooks.engine(), isCurrent: { [weak self] in self?.isCurrent(token) ?? false }) {
        case .landed(let line, let sentence, let before, let after):
            onApplied?(Applied(bundleID: bundleID, pid: pid, bufferAfter: line, sentenceAfter: sentence, sentenceBefore: before,
                               sentenceAfterText: after, settings: settings))
        case .offered(let offer):
            onOffered?(offer, settings)
        case .skipped(let code):
            onSkip?(code)
        case .silent:
            break
        }
    }
}
