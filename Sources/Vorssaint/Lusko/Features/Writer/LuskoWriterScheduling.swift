// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike input-layer restructure. TEST-LINKED. The flow's work queues behind a seam, so the SAME flow code runs on real dispatch queues
// in the app and on a deterministic virtual-time executor in the simulated host (Tests/LuskoWriterHostSim.swift). A queue is serial unless
// stated; `asyncAfter` takes seconds from now (the live queue adds them to `DispatchTime.now()`).

import Foundation

protocol LuskoWriterWorkQueue: AnyObject {
    func async(_ work: @escaping () -> Void)
    func asyncAfter(_ seconds: TimeInterval, _ work: @escaping () -> Void)
}

/// The live queue: a plain DispatchQueue.
final class LuskoWriterDispatchWorkQueue: LuskoWriterWorkQueue {
    let queue: DispatchQueue

    init(label: String, qos: DispatchQoS = .userInteractive, concurrent: Bool = false) {
        queue = DispatchQueue(label: label, qos: qos, attributes: concurrent ? .concurrent : [])
    }

    func async(_ work: @escaping () -> Void) { queue.async(execute: work) }
    func asyncAfter(_ seconds: TimeInterval, _ work: @escaping () -> Void) { queue.asyncAfter(deadline: .now() + seconds, execute: work) }
}

/// The queues the flow runs on. T1 (the held Return) has a queue of its own (I-L): a word job or a sentence-end write that is already
/// running on `flow` must never sit in front of a Return that is being held. The two cannot interleave their key posts: a write opens the
/// hold machine (`beginWrite`) and a held Return opens it too, and only one can own it.
struct LuskoWriterFlowQueues {
    var hold: LuskoWriterWorkQueue
    /// The pop-up question runs here, alongside the hold's Accessibility calls (concurrent in the app).
    var probe: LuskoWriterWorkQueue
    /// One worker for T2, the word jobs and Cmd-Z: they must not interleave their key posts.
    var flow: LuskoWriterWorkQueue
    var watchdog: LuskoWriterWorkQueue
    var t3: LuskoWriterWorkQueue
    /// J1 picks run here, so the engine (up to a second) never holds the key worker.
    var model: LuskoWriterWorkQueue

    static func live() -> LuskoWriterFlowQueues {
        LuskoWriterFlowQueues(
            hold: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.hold"),
            probe: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.probe", concurrent: true),
            flow: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.flow"),
            watchdog: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.watchdog", concurrent: true),
            t3: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.t3", qos: .utility),
            model: LuskoWriterDispatchWorkQueue(label: "cloud.noet.lusko.writer.model", qos: .userInitiated))
    }
}
