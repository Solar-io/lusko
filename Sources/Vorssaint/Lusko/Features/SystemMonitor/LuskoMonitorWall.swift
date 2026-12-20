// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// System Monitor's card wall (docs/design/apps, option A): what each tab says in words, how a history becomes a
// row of bars, how the cores are labelled. Foundation-only, so the test binary runs these exactly as they ship
// (`LuskoMonitorWallTests`). The views are in `Surface/`.
//
// Every tab opens with one plain sentence about how the Mac is doing (the style guide: the most important thing
// readable in two seconds), then the big numbers. The sentences never guess: a reading that is not there yet says
// "Measuring." and a fact that is not known is left out rather than filled in.

import Foundation

// MARK: - History as bars

enum LuskoMonitorHistory {
    /// At most `count` bars from `values` (oldest first). Fewer readings than bars come back as they are and the
    /// chart leaves the older slots empty; more are averaged in runs, counted back from the newest reading so the
    /// right-hand bar is always the latest moment.
    static func bars(_ values: [Double], count: Int) -> [Double] {
        let finite = values.map { $0.isFinite ? $0 : 0 }
        guard count > 0 else { return [] }
        guard finite.count > count else { return finite }
        let run = Int((Double(finite.count) / Double(count)).rounded(.up))
        var out: [Double] = []
        var end = finite.count
        while end > 0, out.count < count {
            let start = max(0, end - run)
            let slice = finite[start..<end]
            out.append(slice.reduce(0, +) / Double(slice.count))
            end = start
        }
        return out.reversed()
    }

    /// The highest reading, or nil when there is none.
    static func peak(_ values: [Double]) -> Double? {
        values.filter(\.isFinite).max()
    }

    static func mean(_ values: [Double]) -> Double? {
        let finite = values.filter(\.isFinite)
        guard !finite.isEmpty else { return nil }
        return finite.reduce(0, +) / Double(finite.count)
    }

    /// The scale for a chart of rates: the busiest reading, never below `floor`, so a quiet minute does not fill
    /// the card with tall bars.
    static func scale(_ values: [Double], floor: Double) -> Double {
        max(floor, peak(values) ?? 0)
    }
}

/// A short history kept by the window itself, for numbers the monitor does not keep (the user and system split of
/// CPU, the process count). Oldest first.
struct LuskoMonitorRing: Equatable {
    let capacity: Int
    private(set) var values: [Double] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    mutating func append(_ value: Double) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
}

// MARK: - Cores

/// One bar of the "Each core now" card.
struct LuskoMonitorCoreBar: Equatable {
    let label: String
    let usage: Double?
    /// The faster class: drawn in amber, the others in blue.
    let isFast: Bool
}

enum LuskoMonitorCores {
    /// Labels each core by its class's initial and its place in that class ("P1", "E3"), fastest class first, as
    /// the core groups list them. One group with no real class ("CPU") is numbered plainly.
    static func bars(usage: [Double?], groups: [(name: String, indices: [Int])]) -> [[LuskoMonitorCoreBar]] {
        let classes = groups.filter { !$0.indices.isEmpty }
        let plain = classes.count == 1 && classes[0].name.uppercased() == "CPU"
        return classes.enumerated().map { position, group in
            let initial = plain ? "" : String(group.name.prefix(1)).uppercased()
            return group.indices.enumerated().map { number, index in
                LuskoMonitorCoreBar(label: "\(initial)\(number + 1)",
                                    usage: index < usage.count ? usage[index] : nil,
                                    isFast: position == 0 && classes.count > 1)
            }
        }
    }

    /// "4 performance · 6 efficiency", or "10 cores" when the classes are not known.
    static func summary(groups: [(name: String, indices: [Int])]) -> String {
        let classes = groups.filter { !$0.indices.isEmpty }
        let total = classes.reduce(0) { $0 + $1.indices.count }
        guard classes.count > 1 else { return total == 1 ? "1 core" : "\(total) cores" }
        return classes.map { "\($0.indices.count) \($0.name.lowercased())" }.joined(separator: " · ")
    }
}

// MARK: - Sentences

enum LuskoMemoryState: Equatable {
    case normal, warning, critical, unknown
}

/// The battery's state, as the power reading has it.
struct LuskoBatteryState: Equatable {
    var hasBattery: Bool
    var percent: Int?
    var isCharging = false
    var onAdapter = false
    /// The system's estimate while running on battery.
    var timeRemainingSeconds: Double?
}

enum LuskoMonitorSentence {
    static let measuring = "Measuring."

    /// "Busy but fine. Xcode is doing most of the work." `usage` and the top app's share are 0...1 of the
    /// whole machine.
    static func cpu(usage: Double?, topApp: String?, topShare: Double?) -> String {
        guard let usage, usage.isFinite else { return measuring }
        let mood: String
        switch usage {
        case ..<0.15: return "Quiet. Nothing is working hard."
        case ..<0.5: mood = "Busy but fine."
        case ..<0.8: mood = "Working hard."
        default: mood = "Flat out."
        }
        guard let topApp, !topApp.isEmpty, let topShare, topShare > 0 else { return mood }
        if topShare >= usage * 0.5 { return "\(mood) \(topApp) is doing most of the work." }
        return "\(mood) \(topApp) is using the most."
    }

    static func memory(usedFraction: Double?, state: LuskoMemoryState) -> String {
        switch state {
        case .critical: return "Memory is short. Quitting an app you are not using will help."
        case .warning: return "Getting tight. macOS is compressing memory to make room."
        case .normal, .unknown: break
        }
        guard let usedFraction, usedFraction.isFinite else { return measuring }
        switch usedFraction {
        case ..<0.5: return "Plenty of room."
        case ..<0.85: return "Comfortable. No memory pressure."
        default: return "Nearly full, but no pressure yet."
        }
    }

    /// The startup disk's space, in the units the rest of the panel uses.
    static func disk(freeBytes: UInt64?, totalBytes: UInt64?) -> String {
        guard let freeBytes, let totalBytes, totalBytes > 0 else { return measuring }
        let free = MetricFormat.diskBytes(freeBytes)
        let fraction = Double(min(freeBytes, totalBytes)) / Double(totalBytes)
        switch fraction {
        case ..<0.1: return "Almost full. Only \(free) left."
        case ..<0.2: return "Getting full. \(free) free."
        default: return "Plenty of space. \(free) free."
        }
    }

    /// Bytes per second each way.
    static func network(down: Double?, up: Double?, topApp: String?) -> String {
        guard let down, let up, down.isFinite, up.isFinite else { return measuring }
        guard down + up >= 10_000 else { return "Quiet. Almost nothing is moving." }
        let mood = down >= up ? "Mostly downloading." : "Mostly uploading."
        guard let topApp, !topApp.isEmpty else { return mood }
        return "\(mood) \(topApp) is using the most."
    }

    static func battery(_ state: LuskoBatteryState) -> String {
        guard state.hasBattery else { return "No battery. This Mac runs on its power adapter." }
        guard let percent = state.percent else { return measuring }
        if state.isCharging { return "Charging." }
        if state.onAdapter {
            return percent >= 95 ? "Full, and on the power adapter." : "On the power adapter, holding the charge."
        }
        let left = state.timeRemainingSeconds.flatMap(duration)
        if percent <= 20 {
            return left.map { "Low. About \($0) left, so plug in soon." } ?? "Low. Plug in soon."
        }
        return left.map { "On battery. About \($0) left." } ?? "On battery."
    }

    /// "1 hour 12 minutes", "45 minutes". Nil for nothing to say.
    static func duration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 60 else { return nil }
        let minutes = Int(seconds / 60)
        let hours = minutes / 60
        let rest = minutes % 60
        let h = hours == 1 ? "1 hour" : "\(hours) hours"
        let m = rest == 1 ? "1 minute" : "\(rest) minutes"
        if hours == 0 { return m }
        return rest == 0 ? h : "\(h) \(m)"
    }

    /// "3 days, 4 hours", "4 hours, 12 minutes", "12 minutes".
    static func uptime(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        func unit(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        if days > 0 { return "\(unit(days, "day")), \(unit(hours, "hour"))" }
        if hours > 0 { return "\(unit(hours, "hour")), \(unit(minutes, "minute"))" }
        return unit(minutes, "minute")
    }

    /// "2.41 · 2.10 · 1.88".
    static func loadAverage(_ values: [Double]) -> String? {
        let shown = values.prefix(3).filter(\.isFinite)
        guard shown.count == 3 else { return nil }
        return shown.map { String(format: "%.2f", locale: MetricFormat.locale, $0) }.joined(separator: " · ")
    }

    /// The Processes tab's title: "412 running".
    static func running(_ count: Int) -> String { "\(count.formatted()) running" }
}

// MARK: - The title bar's tabs

/// How much of each tab the title bar has room for: a glyph and a word, the word alone, or the glyph alone. The tabs
/// sit centred, so each side must leave room for the widest neighbour (the traffic lights with the app's name on the
/// left). Widths are the bar as drawn, per tab, measured in the window.
enum LuskoMonitorTabStyle: Equatable {
    case full, words, glyphs

    static let sideRoom: Double = 480
    static func perTab(_ style: Self) -> Double {
        switch style {
        case .full: return 92
        case .words: return 70
        case .glyphs: return 38
        }
    }

    static func fitting(tabCount: Int, windowWidth: Double) -> Self {
        for style in [Self.full, .words] where windowWidth >= Double(tabCount) * perTab(style) + sideRoom {
            return style
        }
        return .glyphs
    }
}

// MARK: - Disk health

enum LuskoMonitorDiskHealth {
    /// The Health card shows only when it has something to say: a figure, or a status the disk actually reports.
    /// "Not Supported" (a virtual or external disk with no SMART) with nothing else leaves the card out, so the
    /// volumes take the row instead of a card that repeats "not supported" twice.
    static func isWorthShowing(status: String?, healthPercent: Int?, writtenBytes: UInt64?,
                               powerOnHours: UInt64?) -> Bool {
        if healthPercent != nil || writtenBytes != nil || powerOnHours != nil { return true }
        guard let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty else {
            return false
        }
        return !status.lowercased().contains("not supported")
    }
}

// MARK: - The dropdown's numbers

extension LuskoMonitorFormat {
    /// How full the startup disk is, "48 %". The bar is the same fraction.
    static func diskFull(freeBytes: UInt64?, totalBytes: UInt64?) -> LuskoMonitorReadout? {
        guard let freeBytes, let totalBytes, totalBytes > 0 else { return nil }
        let used = 1 - Double(min(freeBytes, totalBytes)) / Double(totalBytes)
        return LuskoMonitorReadout(String(Int((used * 100).rounded())), "%", fraction: used)
    }

    /// A percentage split so the number is large and the sign small, "23" "%".
    static func percentSplit(_ fraction: Double?) -> LuskoMonitorReadout? {
        guard let fraction, fraction.isFinite else { return nil }
        let clamped = max(0, min(1, fraction))
        return LuskoMonitorReadout(String(Int((clamped * 100).rounded())), "%", fraction: clamped)
    }

    /// How many processes are running, "412".
    static func processCount(_ count: Int?) -> LuskoMonitorReadout? {
        guard let count, count > 0 else { return nil }
        return LuskoMonitorReadout(count.formatted())
    }
}
