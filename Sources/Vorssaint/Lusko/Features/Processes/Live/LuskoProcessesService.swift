// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §4: owns the sampling lifecycle and publishes the snapshot. APP-ONLY.
//
// ONLY WHILE LOOKED AT. The loop runs while the Processes window is open and not otherwise (acceptance
// criterion 7: no `top`, `ps` or `launchctl` children with the window closed). The menu panel never starts it:
// it reads the last snapshot, or takes one cheap libproc-only sample when it opens. Samples never overlap: the
// loop awaits one before sleeping for the next.

import AppKit
import Combine
import Foundation

extension LuskoProcessesFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoProcessesService.shared.sync() }
    }
}

/// The sampler is touched only from the service's serial queue.
extension LuskoProcessSampler: @unchecked Sendable {}

@MainActor
final class LuskoProcessesService: ObservableObject {
    static let shared = LuskoProcessesService()

    @Published private(set) var snapshot: LuskoProcessesSnapshot = .empty
    @Published private(set) var launchItems: [LuskoLaunchItem] = []
    @Published private(set) var launchItemsRead = false
    @Published private(set) var isSampling = false

    private let sampler = LuskoProcessSampler()
    private let queue = DispatchQueue(label: "mixer.processes.sampler", qos: .utility)
    private var loop: Task<Void, Never>?
    private var viewers = 0
    private var lastLaunchItemRead = Date.distantPast
    private var panelSampleInFlight = false

    var isRunning: Bool { loop != nil }

    // MARK: Lifecycle

    /// The window is open: start sampling. Safe to call twice; each `begin` needs one `end`.
    func begin() {
        viewers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sampleOnce(useTop: true, readLaunchItems: true)
                let seconds = LuskoProcessesDefaults.refreshSeconds()
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            }
        }
    }

    func end() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        loop?.cancel()
        loop = nil
        isSampling = false
    }

    /// The feature was installed or removed. Nothing runs while it is removed.
    func sync() {
        guard !(AppFeature.processes.isAvailable) else { return }
        viewers = 0
        loop?.cancel()
        loop = nil
        isSampling = false
        LuskoSystemMonitorWindowModel.shared.processesStopped()
    }

    /// The panel opened: one libproc-only sample if the last one is stale and nothing is sampling.
    func sampleForPanel() {
        guard loop == nil, !panelSampleInFlight, Date().timeIntervalSince(snapshot.takenAt) > 5 else { return }
        panelSampleInFlight = true
        Task { [weak self] in
            await self?.sampleOnce(useTop: false, readLaunchItems: false)
            self?.panelSampleInFlight = false
        }
    }

    /// The Refresh button: sample now, with `top`, without waiting for the next tick.
    func refreshNow() {
        guard loop != nil else { return }
        Task { [weak self] in await self?.sampleOnce(useTop: true, readLaunchItems: true, forceLaunchItems: true) }
    }

    // MARK: Sampling

    private func sampleOnce(useTop: Bool, readLaunchItems: Bool, forceLaunchItems: Bool = false) async {
        isSampling = true
        let sampler = self.sampler
        let wantsItems = readLaunchItems
            && (forceLaunchItems || Date().timeIntervalSince(lastLaunchItemRead) > LuskoProcessSampler.launchdInterval)
        let result: (LuskoProcessesSnapshot, [LuskoLaunchItem]?) = await withCheckedContinuation { continuation in
            queue.async {
                let snapshot = sampler.sample(useTop: useTop)
                let items = wantsItems ? LuskoLaunchItemScanner.scan(loaded: sampler.loadedJobs) : nil
                continuation.resume(returning: (snapshot, items))
            }
        }
        // The window may have closed while the sample ran: publish nothing then.
        guard loop != nil || !useTop else { isSampling = false; return }
        snapshot = result.0
        if let items = result.1 {
            launchItems = items
            launchItemsRead = true
            lastLaunchItemRead = Date()
        }
        isSampling = false
    }
}
