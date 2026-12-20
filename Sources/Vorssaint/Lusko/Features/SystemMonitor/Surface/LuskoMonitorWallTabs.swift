// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor's window, one card wall per tab (docs/design/apps, option A, the maintainer 2026-11-20). APP-ONLY. Each tab
// opens with its name and one plain sentence, then a two-column grid: the number now on the left, its history or
// its breakdown on the right. A card whose reading this Mac does not have (no temperature sensor, no battery, no
// graphics figure) is left out rather than shown empty.
//
// The numbers are the monitor's own snapshot and history (`SystemMonitor`), so they match the menu bar and the
// dropdown. The few it does not keep come from `LuskoMonitorLive`. Words come from `LuskoMonitorSentence`.

import AppKit
import SwiftUI

// MARK: - Layout

/// The tab's name and sentence, with a note on the right.
struct LuskoMonitorWallHeader<Trailing: View>: View {
    let title: String
    let sentence: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(LuskoTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !sentence.isEmpty {
                    Text(sentence)
                        .font(.system(size: 13.5))
                        .foregroundStyle(LuskoTheme.ink2)
                        .lineLimit(2)
                        .accessibilityIdentifier("monitor.sentence")
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// One row of the wall: the narrow card on the left, the wide one on the right, both as tall as the taller. A card
/// that is left out (no reading on this Mac) leaves the other to run the full width.
struct LuskoMonitorWallRow: Layout {
    var leftWidth: CGFloat
    var spacing: CGFloat = 14

    private func widths(_ count: Int, total: CGFloat) -> [CGFloat] {
        switch count {
        case 0: return []
        case 1: return [total]
        default:
            let left = min(leftWidth, total * 0.5)
            return [left, max(0, total - left - spacing)]
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let total = proposal.width ?? 900
        let shown = Array(subviews.prefix(2))
        let height = zip(shown, widths(shown.count, total: total))
            .map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
            .max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = widths(min(2, subviews.count), total: bounds.width)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            guard index < widths.count else {
                subview.place(at: bounds.origin, proposal: .zero)
                continue
            }
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: widths[index], height: bounds.height))
            x += widths[index] + spacing
        }
    }
}

/// The scrolling page every wall tab sits on.
struct LuskoMonitorWallPage<Content: View>: View {
    @ViewBuilder let content: (_ leftWidth: CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 48
            let left = min(340, max(250, (width - 14) * 0.34))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content(left)
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
    }
}

/// "Updates every 2 seconds": the cadence the person chose, so the bars' pace is not a mystery.
struct LuskoMonitorCadence: View {
    @AppStorage(DefaultsKey.monitorInterval) private var interval = 2

    var body: some View {
        let seconds = Defaults.sanitizedMonitorInterval(interval)
        Text(seconds == 1 ? "Updates every second" : "Updates every \(seconds) seconds")
            .font(.system(size: 12))
            .foregroundStyle(LuskoTheme.muted)
            .padding(.bottom, 3)
    }
}

/// How many bars a wide history card draws, and how many a small one does.
enum LuskoMonitorSlots {
    static let wide = 60
    static let small = 12
}

private func percent(_ fraction: Double?) -> String {
    guard let fraction, fraction.isFinite else { return "–" }
    return String(Int((max(0, min(1, fraction)) * 100).rounded()))
}

// MARK: - CPU

struct LuskoMonitorCPUWall: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var live = LuskoMonitorLive.shared
    @AppStorage(DefaultsKey.temperatureUnit) private var temperatureUnit = TemperatureUnit.celsius.rawValue
    @FocusState private var linkFocused: Bool
    let openProcesses: (() -> Void)?

    var body: some View {
        let snapshot = monitor.snapshot
        let top = live.top(.cpu)
        let lead = top.first
        LuskoMonitorWallPage { leftWidth in
            LuskoMonitorWallHeader(title: "CPU",
                                   sentence: LuskoMonitorSentence.cpu(usage: snapshot.cpuUsage, topApp: lead?.name,
                                                                      topShare: lead.map { $0.value / 100 })) {
                LuskoMonitorCadence()
            }
            let history = histories(snapshot)
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                loadCard(snapshot, history: history)
                historyCard(history)
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                temperatureCard(snapshot)
                coresCard
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                graphicsCard(snapshot)
                topCard(top)
            }
            footer
        }
    }

    /// The monitor keeps total load; the window adds the system share of each reading since it opened, newest
    /// last. Older readings have no split and draw as one colour.
    private func histories(_ snapshot: SystemSnapshot) -> (user: [Double], system: [Double]) {
        let total = snapshot.cpuHistory.map { $0 * 100 }
        let known = Array(live.systemHistory.values.suffix(total.count)).map { $0 * 100 }
        let pad = total.count - known.count
        let system = Array(repeating: 0, count: pad) + known
        let user = zip(total, system).map { max(0, $0 - $1) }
        return (user, system)
    }

    private func loadCard(_ snapshot: SystemSnapshot, history: (user: [Double], system: [Double])) -> some View {
        LuskoWallCard(title: "Processor load", symbol: "cpu", minHeight: 168) {
            LuskoMonitorKPI(value: percent(snapshot.cpuUsage), unit: "%")
            if let split = live.split {
                LuskoMonitorLegend(items: [(LuskoTheme.seriesAmber, "User \(percent(split.user))%"),
                                           (LuskoTheme.seriesCoral, "System \(percent(split.system))%")])
                    .padding(.top, 6)
            }
            Spacer(minLength: 10)
            LuskoBarHistory(values: LuskoMonitorHistory.bars(history.user, count: LuskoMonitorSlots.small),
                            stacked: LuskoMonitorHistory.bars(history.system, count: LuskoMonitorSlots.small),
                            slots: LuskoMonitorSlots.small, maxValue: 100, gap: 4)
        }
        .accessibilityIdentifier("monitor.cpu.load")
    }

    private func historyCard(_ history: (user: [Double], system: [Double])) -> some View {
        let user = LuskoMonitorHistory.bars(history.user, count: LuskoMonitorSlots.wide)
        let system = LuskoMonitorHistory.bars(history.system, count: LuskoMonitorSlots.wide)
        let totals = zip(history.user, history.system).map { $0 + $1 }
        return LuskoWallCard(title: "Processor load, recent", symbol: "cpu", minHeight: 168) {
            if let peak = LuskoMonitorHistory.peak(totals), !totals.isEmpty {
                LuskoMonitorNote(text: "Peak \(Int(peak.rounded()))%")
            }
        } content: {
            Spacer(minLength: 12)
            LuskoBarHistory(values: user, stacked: system, slots: LuskoMonitorSlots.wide, maxValue: 100,
                            height: 118)
        }
        .accessibilityIdentifier("monitor.cpu.history")
    }

    @ViewBuilder
    private func temperatureCard(_ snapshot: SystemSnapshot) -> some View {
        if let celsius = snapshot.cpuTemperature {
            let unit = TemperatureUnit(rawValue: temperatureUnit) ?? .celsius
            let shown = unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
            LuskoWallCard(title: "Processor temperature", symbol: "thermometer.medium", minHeight: 168) {
                HStack(alignment: .top) {
                    LuskoMonitorKPI(value: String(Int(shown.rounded())), unit: unit == .fahrenheit ? "°F" : "°C")
                    Spacer(minLength: 8)
                    LuskoThermometer(fraction: (celsius - 30) / 70)
                        .padding(.top, 4)
                }
                Spacer(minLength: 10)
                HStack(spacing: 6) {
                    LuskoMonitorPill(label: "Range", value: Self.thermalWord)
                    if let fan = snapshot.fanSpeeds.max(), fan > 0 {
                        LuskoMonitorPill(label: "Fans", value: "\(Int(fan).formatted()) rpm")
                    }
                }
            }
            .accessibilityIdentifier("monitor.cpu.temperature")
        }
    }

    /// The system's own thermal state, in a word.
    private static var thermalWord: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Too hot"
        @unknown default: return "Normal"
        }
    }

    @ViewBuilder
    private var coresCard: some View {
        let usage = live.cores
        if !usage.isEmpty {
            let groups = CPUCoreTopology.groups(for: usage.count).map { (name: $0.name, indices: $0.indices) }
            let rows = LuskoMonitorCores.bars(usage: usage, groups: groups)
            LuskoWallCard(title: "Each core now", symbol: "square.grid.2x2", minHeight: 168) {
                LuskoMonitorNote(text: LuskoMonitorCores.summary(groups: groups))
            } content: {
                Spacer(minLength: 12)
                HStack(alignment: .bottom, spacing: usage.count > 14 ? 5 : 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { position, row in
                        if position > 0 {
                            Rectangle().fill(LuskoTheme.hairline).frame(width: 1, height: 100)
                                .padding(.bottom, 20)
                        }
                        ForEach(Array(row.enumerated()), id: \.offset) { _, core in
                            // Performance cores amber, efficiency cores blue; one unnamed group stays CPU amber.
                            LuskoCoreColumn(core: core, compact: usage.count > 14,
                                            color: rows.count > 1 && !core.isFast
                                                ? LuskoTheme.seriesBlue : LuskoTheme.seriesAmber)
                        }
                    }
                }
            }
            .accessibilityIdentifier("monitor.cpu.cores")
        }
    }

    @ViewBuilder
    private func graphicsCard(_ snapshot: SystemSnapshot) -> some View {
        if let gpu = snapshot.gpuUsage {
            LuskoWallCard(title: "Graphics", symbol: "rectangle.on.rectangle", minHeight: 168) {
                LuskoMonitorKPI(value: percent(gpu), unit: "%")
                Spacer(minLength: 10)
                LuskoBarHistory(values: LuskoMonitorHistory.bars(snapshot.gpuHistory.map { $0 * 100 }, count: 20),
                                slots: 20, maxValue: 100, color: LuskoTheme.seriesBlue)
            }
            .accessibilityIdentifier("monitor.cpu.graphics")
        }
    }

    private func topCard(_ rows: [ProcessUsage]) -> some View {
        LuskoWallCard(title: "Using the most CPU", symbol: "list.bullet.rectangle", minHeight: rows.isEmpty ? 0 : 168) {
            if let openProcesses {
                Button(action: openProcesses) {
                    HStack(spacing: 2) {
                        Text("Processes tab")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    // Keyboard focus sits on the amber wash, not the system's blue ring.
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(linkFocused ? LuskoTheme.accentSoft : Color.clear))
                    .padding(.horizontal, -6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($linkFocused)
                .focusEffectDisabled()
                .accessibilityIdentifier("monitor.cpu.openProcesses")
            }
        } content: {
            LuskoTopUsageList(rows: rows, loading: live.isLoading(.cpu), scale: nil) {
                String(format: "%.1f%%", locale: MetricFormat.locale, $0.value)
            }
        }
        .accessibilityIdentifier("monitor.cpu.top")
    }

    private var footer: some View {
        HStack(spacing: 22) {
            fact("Up", LuskoMonitorSentence.uptime(SystemInfo.wallClockUptimeSeconds()
                                                    ?? Int(ProcessInfo.processInfo.systemUptime)))
            if let load = LuskoMonitorSentence.loadAverage(live.loadAverage) { fact("Load average", load) }
            let cores = ProcessInfo.processInfo.activeProcessorCount
            if let chip = LuskoMonitorLive.chipName {
                fact(chip + " ·", "\(cores) cores")
            } else {
                fact("", "\(cores) cores")
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            if !label.isEmpty { Text(label).foregroundStyle(LuskoTheme.muted) }
            Text(value).foregroundStyle(LuskoTheme.ink2).fontWeight(.medium)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// One core: its load over a tall column, the figure above and the label below.
private struct LuskoCoreColumn: View {
    let core: LuskoMonitorCoreBar
    let compact: Bool
    let color: Color

    var body: some View {
        let fraction = max(0, min(1, core.usage ?? 0))
        VStack(spacing: 6) {
            Text(core.usage.map { "\(Int(($0 * 100).rounded()))%" } ?? " ")
                .font(.system(size: compact ? 9.5 : 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(LuskoTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            GeometryReader { proxy in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LuskoTheme.chartTrack)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(color)
                        .frame(height: max(4, proxy.size.height * CGFloat(fraction)))
                }
            }
            .frame(height: 86)
            Text(core.label)
                .font(.system(size: 11))
                .foregroundStyle(LuskoTheme.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Core \(core.label)")
        .accessibilityValue(core.usage.map { "\(Int(($0 * 100).rounded())) percent" } ?? "Measuring")
    }
}

/// A thermometer filled to `fraction`, in coral.
private struct LuskoThermometer: View {
    let fraction: Double

    var body: some View {
        let f = CGFloat(max(0.08, min(1, fraction)))
        ZStack(alignment: .bottom) {
            Capsule().fill(LuskoTheme.chartTrackStrong).frame(width: 10, height: 74).padding(.bottom, 14)
            Capsule().fill(LuskoTheme.seriesCoral).frame(width: 10, height: 74 * f + 10).padding(.bottom, 8)
            Circle().fill(LuskoTheme.seriesCoral).frame(width: 20, height: 20)
        }
        .frame(width: 22, height: 92)
        .accessibilityHidden(true)
    }
}

// MARK: - Memory

struct LuskoMonitorMemoryWall: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var live = LuskoMonitorLive.shared

    var body: some View {
        let snapshot = monitor.snapshot
        let fraction = Self.usedFraction(snapshot)
        LuskoMonitorWallPage { leftWidth in
            LuskoMonitorWallHeader(title: "Memory",
                                   sentence: LuskoMonitorSentence.memory(usedFraction: fraction,
                                                                         state: Self.state(snapshot.memoryPressure))) {
                LuskoMonitorCadence()
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                usedCard(snapshot, fraction: fraction)
                historyCard(snapshot)
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                pressureCard(snapshot)
                splitCard
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                topCard
            }
        }
    }

    static func usedFraction(_ snapshot: SystemSnapshot) -> Double? {
        guard let used = snapshot.memoryUsed, let total = snapshot.memoryTotal, total > 0 else { return nil }
        return Double(used) / Double(total)
    }

    static func state(_ pressure: MemoryPressure) -> LuskoMemoryState {
        switch pressure {
        case .normal: return .normal
        case .warning: return .warning
        case .critical: return .critical
        case .unknown: return .unknown
        }
    }

    private func usedCard(_ snapshot: SystemSnapshot, fraction: Double?) -> some View {
        LuskoWallCard(title: "Memory used", symbol: "memorychip", minHeight: 168) {
            pressureTag(snapshot.memoryPressure)
        } content: {
            LuskoMonitorKPI(value: percent(fraction), unit: "%")
            if let used = snapshot.memoryUsed, let total = snapshot.memoryTotal {
                LuskoMonitorSub(text: "\(MetricFormat.bytes(used)) of \(MetricFormat.bytes(total))")
            }
            Spacer(minLength: 10)
            LuskoBarHistory(values: LuskoMonitorHistory.bars(snapshot.memoryHistory.map { $0 * 100 },
                                                             count: LuskoMonitorSlots.small),
                            slots: LuskoMonitorSlots.small, maxValue: 100, color: LuskoTheme.seriesBlue, gap: 4)
        }
        .accessibilityIdentifier("monitor.memory.used")
    }

    @ViewBuilder
    private func pressureTag(_ pressure: MemoryPressure) -> some View {
        switch pressure {
        case .normal: LuskoStatusTag(text: "No pressure", tone: .ok)
        case .warning: LuskoStatusTag(text: "Pressure", tone: .warn)
        case .critical: LuskoStatusTag(text: "Short", tone: .bad)
        case .unknown: EmptyView()
        }
    }

    private func historyCard(_ snapshot: SystemSnapshot) -> some View {
        let total = snapshot.memoryHistory.map { $0 * 100 }
        let apps = Array(snapshot.memoryAppHistory.map { $0 * 100 }.suffix(total.count))
        let padded = Array(repeating: 0, count: max(0, total.count - apps.count)) + apps
        let rest = zip(total, padded).map { max(0, $0 - $1) }
        return LuskoWallCard(title: "Memory used, recent", symbol: "memorychip", minHeight: 168) {
            LuskoMonitorLegend(items: [(LuskoTheme.seriesBlue, "Apps"), (LuskoTheme.seriesAmber, "Wired and compressed")])
        } content: {
            Spacer(minLength: 12)
            LuskoBarHistory(values: LuskoMonitorHistory.bars(padded, count: LuskoMonitorSlots.wide),
                            stacked: LuskoMonitorHistory.bars(rest, count: LuskoMonitorSlots.wide),
                            slots: LuskoMonitorSlots.wide, maxValue: 100, color: LuskoTheme.seriesBlue,
                            stackColor: LuskoTheme.seriesAmber, height: 118)
        }
        .accessibilityIdentifier("monitor.memory.history")
    }

    private func pressureCard(_ snapshot: SystemSnapshot) -> some View {
        LuskoWallCard(title: "Compressed", symbol: "arrow.down.right.and.arrow.up.left", minHeight: 150) {
            let compressed = live.ledger?.compressedBytes ?? snapshot.memoryCompressed
            let (value, unit) = LuskoMonitorFormat.split(compressed.map(MetricFormat.bytes) ?? "–")
            LuskoMonitorKPI(value: value, unit: unit.isEmpty ? "" : " " + unit)
            LuskoMonitorSub(text: "Squeezed to make room before swapping to disk")
            Spacer(minLength: 10)
            HStack(spacing: 6) {
                if let swap = live.ledger?.swapUsedBytes ?? snapshot.memorySwapUsed {
                    LuskoMonitorPill(label: "Swap", value: MetricFormat.bytes(swap))
                }
                if let cached = live.ledger?.cachedBytes ?? snapshot.memoryCached {
                    LuskoMonitorPill(label: "Cached files", value: MetricFormat.bytes(cached))
                }
            }
        }
        .accessibilityIdentifier("monitor.memory.compressed")
    }

    @ViewBuilder
    private var splitCard: some View {
        if let ledger = live.ledger, ledger.totalBytes > 0 {
            let total = Double(ledger.totalBytes)
            let free = ledger.totalBytes > ledger.usedBytes &+ ledger.cachedBytes
                ? ledger.totalBytes - ledger.usedBytes - ledger.cachedBytes : 0
            let parts: [(String, UInt64, Color)] = [
                ("Apps", ledger.appBytes, LuskoTheme.seriesBlue),
                ("Wired", ledger.wiredBytes, LuskoTheme.seriesAmber),
                ("Compressed", ledger.compressedBytes, LuskoTheme.seriesCoral),
                ("Cached files", ledger.cachedBytes, LuskoTheme.seriesTeal),
            ]
            LuskoWallCard(title: "Where it goes", symbol: "chart.bar.xaxis", minHeight: 150) {
                LuskoMonitorNote(text: "\(MetricFormat.bytes(ledger.totalBytes)) installed")
            } content: {
                Spacer(minLength: 14)
                LuskoSplitMeter(parts: parts.map { (Double($0.1) / total, $0.2) }, height: 14)
                Spacer(minLength: 14)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        legendColumn(part.0, part.1, part.2)
                    }
                    legendColumn("Free", free, nil)
                }
            }
            .accessibilityIdentifier("monitor.memory.split")
        }
    }

    private func legendColumn(_ title: String, _ bytes: UInt64, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Group {
                    if let color {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(color)
                    } else {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 1)
                    }
                }
                .frame(width: 9, height: 9)
                Text(title).font(.system(size: 11.5)).foregroundStyle(LuskoTheme.muted).lineLimit(1)
            }
            Text(MetricFormat.bytes(bytes))
                .font(.system(size: 15, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(LuskoTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var topCard: some View {
        LuskoWallCard(title: "Using the most memory", symbol: "list.bullet.rectangle") {
            LuskoTopUsageList(rows: live.top(.memory), loading: live.isLoading(.memory), limit: 5,
                              color: LuskoTheme.seriesBlue) {
                MetricFormat.bytes(UInt64(max(0, $0.value)))
            }
        }
        .accessibilityIdentifier("monitor.memory.top")
    }
}

// MARK: - Disk

struct LuskoMonitorDiskWall: View {
    @ObservedObject private var monitor = SystemMonitor.shared

    var body: some View {
        let snapshot = monitor.snapshot
        let devices = snapshot.disk?.devices ?? []
        let startup = devices.first(where: { $0.mountPath == "/" }) ?? devices.first
        LuskoMonitorWallPage { leftWidth in
            LuskoMonitorWallHeader(title: "Disk",
                                   sentence: LuskoMonitorSentence.disk(freeBytes: startup?.freeBytes,
                                                                       totalBytes: startup?.totalBytes)) {
                LuskoMonitorCadence()
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                startupCard(startup)
                activityCard(snapshot)
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                healthCard(startup)
                volumesCard(devices)
            }
        }
    }

    private func startupCard(_ disk: DiskDeviceReading?) -> some View {
        LuskoWallCard(title: disk?.name ?? "Startup disk", symbol: "internaldrive", minHeight: 168) {
            if let disk {
                LuskoMonitorKPI(value: percent(disk.usedFraction), unit: "% full")
                LuskoMonitorSub(text: "\(MetricFormat.diskBytes(disk.freeBytes)) free of \(MetricFormat.diskBytes(disk.totalBytes))")
                Spacer(minLength: 12)
                LuskoMeter(fraction: disk.usedFraction, color: LuskoTheme.seriesTeal, height: 10)
            } else {
                LuskoMonitorSub(text: LuskoMonitorSentence.measuring)
            }
        }
        .accessibilityIdentifier("monitor.disk.startup")
    }

    private func activityCard(_ snapshot: SystemSnapshot) -> some View {
        let read = snapshot.diskReadHistory
        let write = snapshot.diskWriteHistory
        let scale = LuskoMonitorHistory.scale(read + write, floor: 1_000_000)
        let nowRead = read.last ?? 0
        let nowWrite = write.last ?? 0
        return LuskoWallCard(title: "Reading above the line, writing below", symbol: "arrow.up.arrow.down",
                                minHeight: 168) {
            LuskoMonitorNote(text: "Read \(MetricFormat.networkRate(nowRead, inBits: false)) · Write \(MetricFormat.networkRate(nowWrite, inBits: false))")
        } content: {
            Spacer(minLength: 12)
            LuskoMirrorHistory(above: LuskoMonitorHistory.bars(read, count: LuskoMonitorSlots.wide),
                               below: LuskoMonitorHistory.bars(write, count: LuskoMonitorSlots.wide),
                               slots: LuskoMonitorSlots.wide, aboveMax: scale, belowMax: scale,
                               aboveColor: LuskoTheme.seriesTeal, belowColor: LuskoTheme.seriesAmber, height: 118)
        }
        .accessibilityIdentifier("monitor.disk.activity")
    }

    @ViewBuilder
    private func healthCard(_ disk: DiskDeviceReading?) -> some View {
        if let smart = disk?.smart,
           LuskoMonitorDiskHealth.isWorthShowing(status: smart.status, healthPercent: smart.healthPercent,
                                                 writtenBytes: smart.totalWrittenBytes,
                                                 powerOnHours: smart.powerOnHours) {
            LuskoWallCard(title: "Health", symbol: "checkmark.shield", minHeight: 150) {
                if let status = smart.status { tag(status) }
            } content: {
                if let health = smart.healthPercent {
                    LuskoMonitorKPI(value: String(health), unit: "%")
                    LuskoMonitorSub(text: "Of its rated life left")
                } else if let status = smart.status {
                    LuskoMonitorKPI(value: status.capitalized, size: 30)
                }
                Spacer(minLength: 10)
                HStack(spacing: 6) {
                    if let written = smart.totalWrittenBytes {
                        LuskoMonitorPill(label: "Written", value: MetricFormat.diskBytes(written))
                    }
                    if let hours = smart.powerOnHours {
                        LuskoMonitorPill(label: "On for", value: "\(hours.formatted()) h")
                    }
                }
            }
            .accessibilityIdentifier("monitor.disk.health")
        }
    }

    @ViewBuilder
    private func tag(_ status: String) -> some View {
        let lower = status.lowercased()
        if lower.contains("verified") || lower == "ok" || lower.contains("pass") {
            LuskoStatusTag(text: "Good", tone: .ok)
        } else if lower.contains("fail") {
            LuskoStatusTag(text: "Failing", tone: .bad)
        } else {
            LuskoStatusTag(text: status, tone: .muted)
        }
    }

    @ViewBuilder
    private func volumesCard(_ devices: [DiskDeviceReading]) -> some View {
        if !devices.isEmpty {
            // No minimum of its own: beside Health the row matches their heights, and alone it hugs its volumes.
            LuskoWallCard(title: devices.count == 1 ? "Volume" : "Volumes", symbol: "externaldrive") {
                VStack(spacing: 12) {
                    ForEach(devices) { device in
                        HStack(spacing: 12) {
                            Image(systemName: device.isInternal ? "internaldrive" : "externaldrive")
                                .font(.system(size: 13))
                                .foregroundStyle(LuskoTheme.muted)
                                .frame(width: 18)
                                .accessibilityHidden(true)
                            Text(device.name)
                                .font(.system(size: 12.5))
                                .foregroundStyle(LuskoTheme.ink)
                                .lineLimit(1)
                                .frame(width: 140, alignment: .leading)
                            LuskoMeter(fraction: device.usedFraction, color: LuskoTheme.seriesTeal, height: 7)
                            Text("\(MetricFormat.diskBytes(device.freeBytes)) free")
                                .font(.system(size: 12.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(LuskoTheme.ink)
                                .lineLimit(1)
                                .frame(minWidth: 90, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 12)
            }
            .accessibilityIdentifier("monitor.disk.volumes")
        }
    }
}

// MARK: - Network

struct LuskoMonitorNetworkWall: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var live = LuskoMonitorLive.shared
    @AppStorage(DefaultsKey.networkSpeedUnit) private var speedUnit = NetworkSpeedUnit.bytes

    var body: some View {
        let snapshot = monitor.snapshot
        let top = live.top(.network)
        LuskoMonitorWallPage { leftWidth in
            LuskoMonitorWallHeader(title: "Network",
                                   sentence: LuskoMonitorSentence.network(down: snapshot.netDownBytesPerSec,
                                                                          up: snapshot.netUpBytesPerSec,
                                                                          topApp: top.first?.name)) {
                LuskoMonitorCadence()
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                nowCard(snapshot)
                historyCard(snapshot)
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                sessionCard(snapshot)
                appsCard(top)
            }
        }
    }

    private var inBits: Bool { speedUnit == .bits }

    private func rate(_ value: Double?) -> (String, String) {
        LuskoMonitorFormat.split(MetricFormat.networkRate(value ?? 0, inBits: inBits))
    }

    private func nowCard(_ snapshot: SystemSnapshot) -> some View {
        let down = rate(snapshot.netDownBytesPerSec)
        let up = rate(snapshot.netUpBytesPerSec)
        return LuskoWallCard(title: "Right now", symbol: "arrow.up.arrow.down", minHeight: 168) {
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    LuskoMonitorLegend(items: [(LuskoTheme.seriesTeal, "Download")]).padding(.top, 8)
                    LuskoMonitorKPI(value: down.0, unit: " " + down.1, size: 36).padding(.top, -4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    LuskoMonitorLegend(items: [(LuskoTheme.seriesAmber, "Upload")]).padding(.top, 8)
                    LuskoMonitorKPI(value: up.0, unit: " " + up.1, size: 36).padding(.top, -4)
                }
            }
            Spacer(minLength: 10)
            if let address = live.localAddresses.first {
                LuskoMonitorPill(label: "This Mac", value: address)
            }
        }
        .accessibilityIdentifier("monitor.network.now")
    }

    private func historyCard(_ snapshot: SystemSnapshot) -> some View {
        let down = snapshot.netDownHistory
        let up = snapshot.netUpHistory
        let downMax = LuskoMonitorHistory.scale(down, floor: 50_000)
        let upMax = LuskoMonitorHistory.scale(up, floor: 20_000)
        return LuskoWallCard(title: "Download above the line, upload below", symbol: "chart.bar", minHeight: 168) {
            if let peak = LuskoMonitorHistory.peak(down), peak > 0 {
                LuskoMonitorNote(text: "Peak \(MetricFormat.networkRate(peak, inBits: inBits))")
            }
        } content: {
            Spacer(minLength: 12)
            LuskoMirrorHistory(above: LuskoMonitorHistory.bars(down, count: LuskoMonitorSlots.wide),
                               below: LuskoMonitorHistory.bars(up, count: LuskoMonitorSlots.wide),
                               slots: LuskoMonitorSlots.wide, aboveMax: downMax, belowMax: upMax, height: 140)
        }
        .accessibilityIdentifier("monitor.network.history")
    }

    private func sessionCard(_ snapshot: SystemSnapshot) -> some View {
        LuskoWallCard(title: "Since Lusko started watching", symbol: "clock", minHeight: 150) {
            HStack(alignment: .top, spacing: 22) {
                total("Down", snapshot.netTotalDown)
                total("Up", snapshot.netTotalUp)
            }
            Spacer(minLength: 10)
            if live.localAddresses.count > 1 {
                LuskoMonitorSub(text: live.localAddresses.dropFirst().joined(separator: " · "))
            }
        }
        .accessibilityIdentifier("monitor.network.session")
    }

    private func total(_ label: String, _ bytes: UInt64?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let (value, unit) = LuskoMonitorFormat.split(bytes.map(MetricFormat.bytes) ?? "–")
            LuskoMonitorKPI(value: value, unit: unit.isEmpty ? "" : " " + unit, size: 28)
            Text(label).font(.system(size: 12)).foregroundStyle(LuskoTheme.muted)
        }
    }

    private func appsCard(_ rows: [ProcessUsage]) -> some View {
        LuskoWallCard(title: "Using the network now", symbol: "app.connected.to.app.below.fill", minHeight: 150) {
            HStack(spacing: 0) {
                Text("Down").frame(width: 90, alignment: .trailing)
                Text("Up").frame(width: 90, alignment: .trailing)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.muted)
        } content: {
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text(live.isLoading(.network) ? "Measuring." : "Nothing is using the network right now.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                }
                ForEach(Array(rows.prefix(5).enumerated()), id: \.element.id) { index, row in
                    if index > 0 { LuskoHairline(inset: 30) }
                    HStack(spacing: 10) {
                        LuskoProcessGlyph(pid: row.pid)
                        Text(row.name).font(.system(size: 12.5)).foregroundStyle(LuskoTheme.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(MetricFormat.networkRate(row.networkDownBytesPerSec ?? 0, inBits: inBits))
                            .frame(width: 90, alignment: .trailing)
                        Text(MetricFormat.networkRate(row.networkUpBytesPerSec ?? 0, inBits: inBits))
                            .frame(width: 90, alignment: .trailing)
                    }
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(LuskoTheme.ink2)
                    .frame(height: 32)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        }
        .accessibilityIdentifier("monitor.network.apps")
    }
}

// MARK: - Battery

struct LuskoMonitorBatteryWall: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    @ObservedObject private var live = LuskoMonitorLive.shared

    var body: some View {
        let snapshot = monitor.snapshot
        let power = snapshot.power
        let hasBattery = PowerSampler.hasInternalBattery
        let state = LuskoBatteryState(hasBattery: hasBattery, percent: power?.chargePercent,
                                      isCharging: power?.isCharging ?? false,
                                      onAdapter: power?.externalConnected ?? false,
                                      timeRemainingSeconds: power?.timeRemainingSeconds)
        LuskoMonitorWallPage { leftWidth in
            LuskoMonitorWallHeader(title: hasBattery ? "Battery" : "Power",
                                   sentence: LuskoMonitorSentence.battery(state)) {
                LuskoMonitorCadence()
            }
            if hasBattery {
                LuskoMonitorWallRow(leftWidth: leftWidth) {
                    chargeCard(power)
                        chargeHistoryCard(snapshot)
                }
                LuskoMonitorWallRow(leftWidth: leftWidth) {
                    healthCard(power)
                        drawCard(snapshot)
                }
            } else {
                LuskoMonitorWallRow(leftWidth: leftWidth) {
                    adapterCard(power)
                        drawCard(snapshot)
                }
            }
            LuskoMonitorWallRow(leftWidth: leftWidth) {
                energyCard
            }
        }
    }

    private func chargeCard(_ power: PowerReading?) -> some View {
        LuskoWallCard(title: "Charge", symbol: "battery.75percent", minHeight: 168) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    LuskoMonitorKPI(value: power?.chargePercent.map(String.init) ?? "–", unit: "%")
                    if let line = chargeLine(power) { LuskoMonitorSub(text: line) }
                }
                Spacer(minLength: 8)
                LuskoBatteryGlyph(fraction: Double(power?.chargePercent ?? 0) / 100,
                                  charging: power?.isCharging ?? false)
            }
            Spacer(minLength: 10)
            HStack(spacing: 6) {
                if let rated = power?.adapterMaxWatts, power?.externalConnected == true {
                    LuskoMonitorPill(label: "Adapter", value: "\(Int(rated.rounded())) W")
                }
                if let watts = power?.batteryWatts, abs(watts) >= 0.5 {
                    LuskoMonitorPill(label: watts > 0 ? "In" : "Out", value: "\(Int(abs(watts).rounded())) W")
                }
            }
        }
        .accessibilityIdentifier("monitor.battery.charge")
    }

    private func chargeLine(_ power: PowerReading?) -> String? {
        guard let power else { return nil }
        if power.isCharging { return "Charging" }
        if power.externalConnected { return "On the power adapter" }
        if let left = power.timeRemainingSeconds.flatMap(LuskoMonitorSentence.duration) { return "About \(left) left" }
        return "On battery"
    }

    private func chargeHistoryCard(_ snapshot: SystemSnapshot) -> some View {
        let values = snapshot.batteryHistory.map { $0 * 100 }
        let low = LuskoMonitorHistory.peak(values.map { -$0 }).map { -$0 }
        return LuskoWallCard(title: "Charge, recent", symbol: "battery.75percent", minHeight: 168) {
            if let low, !values.isEmpty { LuskoMonitorNote(text: "Lowest \(Int(low.rounded()))%") }
        } content: {
            Spacer(minLength: 12)
            LuskoBarHistory(values: LuskoMonitorHistory.bars(values, count: 48), slots: 48, maxValue: 100,
                            color: LuskoTheme.seriesTeal, height: 118)
        }
        .accessibilityIdentifier("monitor.battery.history")
    }

    @ViewBuilder
    private func healthCard(_ power: PowerReading?) -> some View {
        if let health = power?.healthPercent {
            LuskoWallCard(title: "Health", symbol: "checkmark.shield", minHeight: 150) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        LuskoMonitorKPI(value: String(Int(health.rounded())), unit: "%")
                        LuskoMonitorSub(text: "Of the charge it held when new")
                    }
                    Spacer(minLength: 8)
                    LuskoRing(fraction: health / 100, color: LuskoTheme.seriesBlue, size: 80, stroke: 11)
                }
                Spacer(minLength: 10)
                HStack(spacing: 8) {
                    if let cycles = power?.cycleCount {
                        LuskoMonitorPill(symbol: "arrow.clockwise", label: "cycles", value: cycles.formatted(),
                                         valueFirst: true)
                    }
                    if health >= 80 {
                        LuskoStatusTag(text: "Good", tone: .ok)
                    } else if health >= 60 {
                        LuskoStatusTag(text: "Worn", tone: .warn)
                    } else {
                        LuskoStatusTag(text: "Service", tone: .bad)
                    }
                }
            }
            .accessibilityIdentifier("monitor.battery.health")
        }
    }

    @ViewBuilder
    private func adapterCard(_ power: PowerReading?) -> some View {
        if let watts = power?.systemWatts {
            LuskoWallCard(title: "Using now", symbol: "bolt", minHeight: 168) {
                LuskoMonitorKPI(value: String(Int(watts.rounded())), unit: " W")
                if let rated = power?.adapterMaxWatts {
                    LuskoMonitorSub(text: "From a \(Int(rated.rounded())) W adapter")
                }
            }
            .accessibilityIdentifier("monitor.power.now")
        }
    }

    @ViewBuilder
    private func drawCard(_ snapshot: SystemSnapshot) -> some View {
        let values = snapshot.systemPowerHistory
        if !values.isEmpty || snapshot.power?.systemWatts != nil {
            let now = snapshot.power?.systemWatts ?? values.last
            let average = LuskoMonitorHistory.mean(values)
            let note = [now.map { "Now \(Int($0.rounded())) W" }, average.map { "average \(Int($0.rounded())) W" }]
                .compactMap { $0 }.joined(separator: " · ")
            LuskoWallCard(title: "Power draw", symbol: "bolt", minHeight: 150) {
                if !note.isEmpty { LuskoMonitorNote(text: note) }
            } content: {
                Spacer(minLength: 12)
                LuskoBarHistory(values: LuskoMonitorHistory.bars(values, count: 48), slots: 48,
                                maxValue: LuskoMonitorHistory.scale(values, floor: 20),
                                color: LuskoTheme.seriesAmber, height: 96)
            }
            .accessibilityIdentifier("monitor.battery.draw")
        }
    }

    private var energyCard: some View {
        LuskoWallCard(title: "Using the most energy", symbol: "list.bullet.rectangle") {
            LuskoTopUsageList(rows: live.top(.energy), loading: live.isLoading(.energy), limit: 5,
                              color: LuskoTheme.seriesAmber) {
                String(format: "%.1f", locale: MetricFormat.locale, $0.value)
            }
        }
        .accessibilityIdentifier("monitor.battery.energy")
    }
}

/// A battery standing up, filled to its charge in teal, with a bolt while charging.
private struct LuskoBatteryGlyph: View {
    let fraction: Double
    let charging: Bool

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(LuskoTheme.line).frame(width: 16, height: 5)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LuskoTheme.line, lineWidth: 2)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LuskoTheme.seriesTeal)
                    .frame(height: max(8, 84 * CGFloat(min(1, max(0, fraction)))))
                    .overlay {
                        if charging {
                            Image(systemName: "bolt.fill").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(LuskoTheme.surface)
                        }
                    }
                    .padding(5)
            }
            .frame(width: 54, height: 94)
        }
        .accessibilityHidden(true)
    }
}
