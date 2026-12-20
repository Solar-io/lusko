// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor, the one item that replaced the CPU, network, disk, power,
// fan and processes icons of the old dropdown: its tabs, which of them are
// installed, where a menu bar readout lands, and how the six numbers on its
// dropdown row are written. Foundation-only, so the test binary drives the
// shipped code (`LuskoMonitorTests`).
//
// TABS. the maintainer's six are CPU, Memory, Disk, Network, Battery and Processes. GPU,
// Fans and Devices are optional tabs that come with their own install. The
// window shows every installed tab. The dropdown's strip holds the six: GPU
// usage and the Connected devices row are already on the CPU tab's System
// card there, and Fans joins that tab when installed.

import Foundation

enum LuskoMonitorTab: String, CaseIterable, Identifiable, Equatable {
    case cpu, memory, disk, network, battery, processes
    case gpu, fans, devices

    var id: String { rawValue }

    static let core: [LuskoMonitorTab] = [.cpu, .memory, .disk, .network, .battery, .processes]
    static let optional: [LuskoMonitorTab] = [.gpu, .fans, .devices]

    var isCore: Bool { Self.core.contains(self) }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .disk: return "Disk"
        case .network: return "Network"
        case .battery: return "Battery"
        case .processes: return "Processes"
        case .gpu: return "GPU"
        case .fans: return "Fans"
        case .devices: return "Devices"
        }
    }

    var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .network: return "arrow.up.arrow.down"
        case .battery: return "battery.75percent"
        case .processes: return "list.bullet.rectangle"
        case .gpu: return "rectangle.connected.to.line.below"
        case .fans: return "fanblades"
        case .devices: return "cable.connector"
        }
    }

    /// The `AppFeature` raw value that installs the tab.
    var feature: String {
        switch self {
        case .cpu: return "monitorCPU"
        case .memory: return "monitorMemory"
        case .disk: return "monitorDisk"
        case .network: return "monitorNetwork"
        case .battery: return "monitorPower"
        case .processes: return "processes"
        case .gpu: return "monitorGPU"
        case .fans: return "fanControl"
        case .devices: return "connectedDevices"
        }
    }
}

enum LuskoMonitorTabs {
    enum Surface: Equatable { case window, menu }

    /// The installed tabs, in order. The menu strip holds only the six.
    static func tabs(for surface: Surface, isInstalled: (String) -> Bool) -> [LuskoMonitorTab] {
        let candidates = surface == .menu ? LuskoMonitorTab.core : LuskoMonitorTab.core + LuskoMonitorTab.optional
        return candidates.filter { isInstalled($0.feature) }
    }

    /// Whether System Monitor has anything to show at all.
    static func hasAnyTab(isInstalled: (String) -> Bool) -> Bool {
        !tabs(for: .window, isInstalled: isInstalled).isEmpty
    }

    /// The saved tab when it is still installed, otherwise the first one.
    static func resolve(_ saved: String?, in tabs: [LuskoMonitorTab]) -> LuskoMonitorTab? {
        if let saved, let tab = LuskoMonitorTab(rawValue: saved), tabs.contains(tab) { return tab }
        return tabs.first
    }

    /// The tab a menu bar readout opens. `metric` is a `MetricDetailKind` raw
    /// value (cpu, gpu, memory, network, disk, battery, power, fan,
    /// connectedDevices). A readout whose own tab is not in `tabs` lands on CPU,
    /// whose System card carries GPU, devices and fans in the dropdown.
    static func tab(forMetric metric: String, in tabs: [LuskoMonitorTab]) -> LuskoMonitorTab? {
        let wanted: [LuskoMonitorTab]
        switch metric {
        case "cpu": wanted = [.cpu]
        case "memory": wanted = [.memory]
        case "disk": wanted = [.disk]
        case "network": wanted = [.network]
        case "battery", "power": wanted = [.battery]
        case "gpu": wanted = [.gpu, .cpu]
        case "fan": wanted = [.fans, .cpu]
        case "connectedDevices": wanted = [.devices, .cpu]
        default: wanted = []
        }
        return wanted.first(where: tabs.contains) ?? tabs.first
    }

    /// Where the dropdown's Open (nil) or a card or link for `tab` lands in the System Monitor window: that tab when
    /// the window has it, otherwise nil, which opens the window on its remembered tab.
    static func landing(for tab: LuskoMonitorTab?, in windowTabs: [LuskoMonitorTab]) -> LuskoMonitorTab? {
        guard let tab, windowTabs.contains(tab) else { return nil }
        return tab
    }

    // MARK: Remembered tab

    static func savedTab(_ surface: Surface, in defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: key(surface))
    }

    static func save(_ tab: LuskoMonitorTab, for surface: Surface, in defaults: UserDefaults = .standard) {
        defaults.set(tab.rawValue, forKey: key(surface))
    }

    private static func key(_ surface: Surface) -> String {
        surface == .menu ? LuskoNavDefaults.monitorMenuTab : LuskoNavDefaults.monitorTab
    }
}

/// One of the six numbers: a big value, a small unit beside it, and how full
/// its bar is (nil: no bar).
struct LuskoMonitorReadout: Equatable {
    let value: String
    let unit: String
    let fraction: Double?

    init(_ value: String, _ unit: String = "", fraction: Double? = nil) {
        self.value = value
        self.unit = unit
        self.fraction = fraction.map { max(0, min(1, $0)) }
    }

    /// What VoiceOver reads.
    var spoken: String { unit.isEmpty ? value : "\(value) \(unit)" }
}

/// How the six numbers on System Monitor's dropdown row are written. Units
/// follow the rest of the panel (`MetricFormat`), split so the number can be
/// large and the unit small. A reading that is not there yet is nil, and the
/// tile says "Measuring" rather than showing a dash.
enum LuskoMonitorFormat {
    static func cpu(usage: Double?) -> LuskoMonitorReadout? {
        usage.map { LuskoMonitorReadout(MetricFormat.percent($0), fraction: $0) }
    }

    static func memory(used: UInt64?, total: UInt64?) -> LuskoMonitorReadout? {
        guard let used, let total, total > 0 else { return nil }
        let fraction = Double(used) / Double(total)
        return LuskoMonitorReadout(MetricFormat.percent(fraction), fraction: fraction)
    }

    /// Free space, "412 GB free". The bar is how full the disk is.
    static func disk(freeBytes: UInt64?, totalBytes: UInt64?) -> LuskoMonitorReadout? {
        guard let freeBytes else { return nil }
        let (number, unit) = split(MetricFormat.diskBytes(freeBytes))
        let used = totalBytes.flatMap { $0 > 0 ? 1 - Double(min(freeBytes, $0)) / Double($0) : nil }
        return LuskoMonitorReadout(number, "\(unit) free", fraction: used)
    }

    /// Download speed in the unit chosen for the panel. The bar is the speed
    /// against the busiest moment in the recent history.
    static func network(downBytesPerSec: Double?, recentPeak: Double, inBits: Bool) -> LuskoMonitorReadout? {
        guard let down = downBytesPerSec, down.isFinite else { return nil }
        let (number, unit) = split(MetricFormat.networkRate(down, inBits: inBits))
        let peak = max(recentPeak, down)
        return LuskoMonitorReadout(number, unit, fraction: peak > 0 ? down / peak : 0)
    }

    /// Charge. A Mac with no battery says so instead of showing a gap.
    static func battery(percent: Int?, hasBattery: Bool) -> LuskoMonitorReadout? {
        guard hasBattery else { return LuskoMonitorReadout("AC", "power") }
        guard let percent else { return nil }
        let clamped = max(0, min(100, percent))
        return LuskoMonitorReadout("\(clamped)%", fraction: Double(clamped) / 100)
    }

    /// The app using the most memory, "Safari", "2.1 GB".
    static func topProcess(name: String?, footprintBytes: UInt64?) -> LuskoMonitorReadout? {
        guard let name, !name.isEmpty else { return nil }
        return LuskoMonitorReadout(name, footprintBytes.map(MetricFormat.bytes) ?? "")
    }

    /// "412 GB" -> ("412", "GB"). A string with no space is all number.
    static func split(_ formatted: String) -> (String, String) {
        guard let space = formatted.lastIndex(of: " ") else { return (formatted, "") }
        return (String(formatted[..<space]), String(formatted[formatted.index(after: space)...]))
    }
}
