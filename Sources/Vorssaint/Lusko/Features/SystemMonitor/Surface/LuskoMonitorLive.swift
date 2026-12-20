// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The extra readings System Monitor's window shows beside the monitor's own snapshot: the user and system split of
// CPU, each core's load, the apps using the most of something, the load average and the memory split. APP-ONLY.
//
// Nothing here runs unless the window is open, and each reading only for the tab that shows it. It ticks on the
// monitor's own snapshot, so it samples at the interval the person chose and never on a clock of its own. The
// apps lists come from upstream's `ProcessUsageService`, refreshed as often as the menu panel refreshes them.

import AppKit
import Combine
import Darwin
import Foundation

@MainActor
final class LuskoMonitorLive: ObservableObject {
    static let shared = LuskoMonitorLive()

    struct CPUSplit: Equatable {
        /// 0...1 of the whole machine.
        let user: Double
        let system: Double
    }

    @Published private(set) var split: CPUSplit?
    /// The system share of each CPU reading since the window opened, oldest first, aligned with the newest end of
    /// the monitor's CPU history.
    @Published private(set) var systemHistory = LuskoMonitorRing(capacity: 120)
    @Published private(set) var cores: [Double?] = []
    @Published private(set) var loadAverage: [Double] = []
    @Published private(set) var ledger: LuskoMemoryLedger?
    @Published private(set) var localAddresses: [String] = []
    @Published private(set) var top: [String: [ProcessUsage]] = [:]
    @Published private(set) var topLoading: Set<String> = []

    private var tab: LuskoMonitorTab?
    private var snapshotObserver: AnyCancellable?
    private var lastCPUReadAt: TimeInterval?
    private var lastTopRefresh: [String: Date] = [:]
    private var topSerial = 0
    private var holdsNetwork = false
    private let queue = DispatchQueue(label: "mixer.monitor.window", qos: .utility)
    /// Touched only on `queue`.
    private nonisolated(unsafe) let coreSampler = CPUCoreSampler()
    private nonisolated(unsafe) var previousTicks: [UInt32]?

    private init() {}

    // MARK: Lifecycle

    /// The window is showing `tab` (nil: closed).
    func show(_ tab: LuskoMonitorTab?) {
        guard tab != self.tab else { return }
        let wasOpen = self.tab != nil
        self.tab = tab
        if tab == nil {
            snapshotObserver = nil
            releaseNetwork()
            lastCPUReadAt = nil
            queue.async { [weak self] in self?.coreSampler.reset() }
            return
        }
        if !wasOpen {
            snapshotObserver = SystemMonitor.shared.$snapshot
                .receive(on: RunLoop.main)
                .sink { [weak self] snapshot in self?.tick(snapshot) }
        }
        if tab == .network { holdNetwork() } else { releaseNetwork() }
        if tab != .cpu { cores = [] }
        tick(SystemMonitor.shared.snapshot, force: true)
    }

    private func holdNetwork() {
        guard !holdsNetwork else { return }
        holdsNetwork = true
        ProcessUsageService.shared.startNetworkMonitoring()
    }

    private func releaseNetwork() {
        guard holdsNetwork else { return }
        holdsNetwork = false
        ProcessUsageService.shared.stopNetworkMonitoring()
    }

    // MARK: Tick

    private func tick(_ snapshot: SystemSnapshot, force: Bool = false) {
        guard let tab else { return }
        let fresh = snapshot.cpuUsageReadAt != lastCPUReadAt
        lastCPUReadAt = snapshot.cpuUsageReadAt
        if fresh || force { sampleCPU(cores: tab == .cpu, appendHistory: fresh && snapshot.cpuUsage != nil) }
        switch tab {
        case .cpu:
            refreshTop(.cpu, every: interval, snapshot: snapshot, force: force)
        case .memory:
            ledger = LuskoProcessSampler.readLedger()
            refreshTop(.memory, every: 4, snapshot: snapshot, force: force)
        case .network:
            if force || localAddresses.isEmpty { localAddresses = NetworkAddressService.readLocalAddresses() }
            refreshTop(.network, every: 2, snapshot: snapshot, force: force)
        case .battery:
            refreshTop(.energy, every: interval, snapshot: snapshot, force: force)
        default:
            break
        }
    }

    private var interval: TimeInterval {
        TimeInterval(Defaults.sanitizedMonitorInterval(UserDefaults.standard.integer(forKey: DefaultsKey.monitorInterval)))
    }

    /// The split from the host's tick counters, the load average, and each core when the CPU tab shows.
    private func sampleCPU(cores wantsCores: Bool, appendHistory: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            let split = self.readSplit()
            let cores = wantsCores ? self.coreSampler.sample(now: ProcessInfo.processInfo.systemUptime) : []
            var load = [Double](repeating: 0, count: 3)
            let loaded = getloadavg(&load, 3) == 3
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.tab != nil else { return }
                    if let split {
                        self.split = split
                        if appendHistory { self.systemHistory.append(split.system) }
                    }
                    if wantsCores { self.cores = cores }
                    self.loadAverage = loaded ? load : []
                }
            }
        }
    }

    /// User and system time over the last interval, from HOST_CPU_LOAD_INFO. Nil on the first call and after a
    /// counter reset. Runs on `queue`.
    private nonisolated func readSplit() -> CPUSplit? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
        defer { previousTicks = ticks }
        guard let previous = previousTicks else { return nil }
        let deltas = zip(ticks, previous).map { UInt64($0 &- $1) }
        let total = deltas.reduce(0, +)
        guard total > 0, deltas.allSatisfy({ $0 < UInt64(UInt32.max / 2) }) else { return nil }
        // CPU_STATE_USER 0, SYSTEM 1, IDLE 2, NICE 3.
        let user = Double(deltas[0] + deltas[3]) / Double(total)
        let system = Double(deltas[1]) / Double(total)
        return CPUSplit(user: user, system: system)
    }

    // MARK: Apps using the most

    private func refreshTop(_ kind: BreakdownKind, every seconds: TimeInterval, snapshot: SystemSnapshot, force: Bool) {
        let key = Self.key(kind)
        if force, top[key] == nil, let cached = ProcessUsageService.shared.cachedTop(kind, limit: 8) {
            top[key] = cached
        }
        if let last = lastTopRefresh[key], !force, Date().timeIntervalSince(last) < seconds * 0.8 { return }
        lastTopRefresh[key] = Date()
        if top[key]?.isEmpty ?? true { topLoading.insert(key) }
        topSerial &+= 1
        let serial = topSerial
        let sample = interval
        let cpu = snapshot.cpuUsage.map { $0 * 100 }
        let gpu = snapshot.gpuUsage.map { $0 * 100 }
        DispatchQueue.global(qos: .utility).async {
            let rows = ProcessUsageService.shared.top(kind, limit: 8, sampleInterval: sample,
                                                      cpuPercentage: cpu, gpuPercentage: gpu)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard serial == self.topSerial || self.top[key] == nil else { return }
                    if !rows.isEmpty || self.top[key] == nil { self.top[key] = rows }
                    self.topLoading.remove(key)
                }
            }
        }
    }

    func top(_ kind: BreakdownKind) -> [ProcessUsage] { top[Self.key(kind)] ?? [] }
    func isLoading(_ kind: BreakdownKind) -> Bool { topLoading.contains(Self.key(kind)) }

    private static func key(_ kind: BreakdownKind) -> String {
        switch kind {
        case .cpu: return "cpu"
        case .gpu: return "gpu"
        case .memory: return "memory"
        case .energy: return "energy"
        case .network: return "network"
        }
    }

    // MARK: Facts that do not change

    /// "Apple M4 Pro".
    static let chipName: String? = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return nil }
        let name = String(cString: bytes).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }()

    /// The running app behind a pid, for its icon.
    static func icon(for pid: pid_t) -> NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }
}
