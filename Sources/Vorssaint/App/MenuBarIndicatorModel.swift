// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The readings whose menu bar indicator style can be picked one by one.
/// Raw values match `MenuBarMetric`, so a metric maps straight across.
enum MenuBarIndicatorReading: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, diskUsage, diskActivity, network

    var id: String { rawValue }

    /// The short name drawn beside a graphic, matching the menu bar's own
    /// abbreviations for the same readings.
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "RAM"
        case .diskUsage, .diskActivity: return "DSK"
        case .network: return "NET"
        }
    }

    /// Throughput readings (two rates) rather than one 0...100 value.
    var isRate: Bool { self == .network || self == .diskActivity }

    /// The styles offered for this reading, in menu order. Disk usage has no
    /// history to graph and barely moves, so it gets the free/used pair
    /// instead. Disk activity reads and writes have no direction arrows.
    var styles: [MenuBarIndicatorStyle] {
        switch self {
        case .cpu, .gpu, .memory:
            return [.automatic, .value, .bar, .column, .graph, .meter, .gauge, .pie]
        case .diskUsage:
            return [.automatic, .value, .bar, .column, .meter, .gauge, .pie, .freeUsed]
        case .network:
            return [.automatic, .dots, .arrows, .graph, .line]
        case .diskActivity:
            return [.automatic, .graph, .line]
        }
    }
}

/// How one reading looks in the menu bar. `automatic` keeps whatever the
/// shared Values/Bars choice draws, which is how every reading looked before
/// per-reading styles existed.
enum MenuBarIndicatorStyle: String, CaseIterable {
    case automatic, value, bar, column, graph, meter, gauge, pie, freeUsed, dots, arrows, line

    /// Whether this style draws a history graph and needs the monitor to
    /// keep publishing history while the panel is closed.
    var drawsHistory: Bool { self == .graph || self == .line }
}

/// The one color every menu bar indicator shares. Fixed mid-tone fills read
/// at 3:1 or better against both light and dark menu bars, so a single value
/// serves either appearance. `byLoad` keeps the threshold colors Bars always
/// used; `monochrome` follows the menu bar's own text color.
enum MenuBarIndicatorColor: String, CaseIterable {
    case monochrome, blue, green, orange, pink, purple, byLoad

    static let defaultValue = MenuBarIndicatorColor.byLoad

    /// The fill for single-color presets.
    var hex: String? {
        switch self {
        case .blue: return "#3478F6"
        case .green: return "#2F9A4C"
        case .orange: return "#D9690F"
        case .pink: return "#DB3E78"
        case .purple: return "#9156E6"
        case .monochrome, .byLoad: return nil
        }
    }

    /// Upload or write traffic needs a second color that still matches. Each
    /// preset pairs with a hue far enough away to tell the two apart.
    var partnerHex: String? {
        switch self {
        case .blue: return "#E0443F"
        case .green, .purple: return "#D9690F"
        case .orange: return "#3478F6"
        case .pink: return "#1593A3"
        case .monochrome, .byLoad: return nil
        }
    }
}

/// A fill color: the menu bar's adaptive text color, or a fixed sRGB value.
enum MenuBarIndicatorTint: Hashable {
    case label
    case rgb(String)
}

/// What `byLoad` resolves against: the three threshold colors and limits
/// from the Bars settings, already sanitized.
struct MenuBarLoadPalette: Hashable {
    var normal: String
    var elevated: String
    var critical: String
    var mediumPercent: Int
    var highPercent: Int

    static let standard = MenuBarLoadPalette(normal: "#64D2FF", elevated: "#FFD60A", critical: "#FF453A",
                                             mediumPercent: 70, highPercent: 90)

    enum Level { case normal, elevated, critical }

    func level(for fraction: Double) -> Level {
        let percent = MenuBarIndicatorModel.clamped(fraction) * 100
        if percent >= Double(highPercent) { return .critical }
        if percent >= Double(mediumPercent) { return .elevated }
        return .normal
    }

    func hex(for level: Level) -> String {
        switch level {
        case .normal: return normal
        case .elevated: return elevated
        case .critical: return critical
        }
    }
}

/// One colored stretch of a gauge, in the gauge's own steps.
struct MenuBarGaugeSegment: Hashable {
    var from: Int
    var to: Int
    var tint: MenuBarIndicatorTint
}

/// One line of a two-line text indicator: an optional marker or title on the
/// left, the value right-aligned.
struct MenuBarIndicatorTextRow: Hashable {
    enum Marker: Hashable { case none, dot, ring, upArrow, downArrow }

    var marker: Marker
    var title: String
    var value: String
    var tint: MenuBarIndicatorTint
}

/// Everything needed to draw one indicator, already quantized to drawable
/// steps. Being plain values, it doubles as the image cache key: equal specs
/// draw identical images, and any visible change produces a different spec.
struct MenuBarIndicatorSpec: Hashable {
    enum Shape: Hashable {
        case column(level: Int?, tint: MenuBarIndicatorTint)
        case meter(level: Int?, text: String, tint: MenuBarIndicatorTint)
        case gauge(level: Int?, segments: [MenuBarGaugeSegment])
        case pie(level: Int?, tint: MenuBarIndicatorTint)
        case graph(levels: [Int], tint: MenuBarIndicatorTint)
        case textPair(rows: [MenuBarIndicatorTextRow], reserve: String)
        case rateGraph(up: [Int], down: [Int], upTint: MenuBarIndicatorTint,
                       downTint: MenuBarIndicatorTint, framed: Bool)
    }

    var shape: Shape
    /// The stacked short name beside the graphic; nil hides it.
    var label: String?

    var cacheKey: String { "indicator|\(self)" }
}

/// Sizes and steps for every indicator shape, in points. Each width is fixed
/// per shape, never per value, so the status item keeps one width while the
/// readings move.
enum MenuBarIndicatorGeometry {
    static let height: Double = 20
    static let bodyHeight: Double = 18
    static let labelWidth: Double = 6
    static let labelGap: Double = 2

    static let columnWidth: Double = 10
    static let columnSteps = 36

    static let graphWidth: Double = 32
    static let graphInset: Double = 1.5
    static var graphSteps: Int { Int(((bodyHeight - graphInset * 2) * 2).rounded()) }
    /// One sample per point of the graph's inner width.
    static var graphSamples: Int { Int(graphWidth - graphInset * 2) }

    static let meterWidth: Double = 30
    static let meterSteps = 60

    static let gaugeWidth: Double = 22
    static let gaugeSteps = 72

    static let pieDiameter: Double = 16
    static let pieSteps = 72

    static let rateGraphWidth: Double = 30
    static let rateLineWidth: Double = 26
    /// Steps for each half of a mirrored rate graph.
    static var rateGraphHalfSteps: Int { Int(((bodyHeight - graphInset * 2)).rounded()) }
    static var rateGraphSamples: Int { Int(rateGraphWidth - graphInset * 2) }
    static var rateLineSamples: Int { Int(rateLineWidth) }

    static func labelColumn(_ label: String?) -> Double {
        label == nil ? 0 : labelWidth + labelGap
    }

    /// The width of a shape with a fixed body; text shapes are measured by
    /// the drawing code from their reserve string instead.
    static func bodyWidth(of shape: MenuBarIndicatorSpec.Shape) -> Double? {
        switch shape {
        case .column: return columnWidth
        case .meter: return meterWidth
        case .gauge: return gaugeWidth
        case .pie: return pieDiameter
        case .graph: return graphWidth
        case let .rateGraph(_, _, _, _, framed): return framed ? rateGraphWidth : rateLineWidth
        case .textPair: return nil
        }
    }
}

/// Pure decisions behind the indicators: quantizing, scaling and coloring.
enum MenuBarIndicatorModel {
    static func clamped(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return 0 }
        return min(1, max(0, fraction))
    }

    static func level(_ fraction: Double?, steps: Int) -> Int? {
        guard let fraction else { return nil }
        return Int((clamped(fraction) * Double(max(0, steps))).rounded())
    }

    /// The newest `count` samples as steps, oldest first. Fewer samples than
    /// `count` stay fewer: the graph fills in from the right as history grows.
    static func graphLevels(_ history: [Double], count: Int, steps: Int) -> [Int] {
        guard count > 0 else { return [] }
        return history.suffix(count).map { level($0, steps: steps) ?? 0 }
    }

    /// Below this a rate graph does not scale up, so a near-idle link draws as
    /// a flat line instead of noise blown up to full height.
    static let rateGraphFloor: Double = 16 * 1024

    /// Both directions share one scale, set by the busiest sample in view, so
    /// the two halves compare honestly.
    static func rateGraphLevels(up: [Double], down: [Double], count: Int,
                                halfSteps: Int) -> (up: [Int], down: [Int]) {
        let upWindow = Array(up.suffix(count))
        let downWindow = Array(down.suffix(count))
        let peak = (upWindow + downWindow).filter(\.isFinite).max() ?? 0
        let ceiling = max(rateGraphFloor, peak)
        func scaled(_ values: [Double]) -> [Int] {
            values.map { level(($0.isFinite ? max(0, $0) : 0) / ceiling, steps: halfSteps) ?? 0 }
        }
        return (scaled(upWindow), scaled(downWindow))
    }

    /// The fill for a 0...1 reading. Monochrome follows the menu bar text;
    /// by load picks the threshold color the current value falls in.
    static func fillTint(_ color: MenuBarIndicatorColor, fraction: Double?,
                         load: MenuBarLoadPalette) -> MenuBarIndicatorTint {
        switch color {
        case .monochrome: return .label
        case .byLoad: return .rgb(load.hex(for: load.level(for: fraction ?? 0)))
        default: return color.hex.map(MenuBarIndicatorTint.rgb) ?? .label
        }
    }

    /// Download/read and upload/write colors for the shared choice.
    static func rateTints(_ color: MenuBarIndicatorColor,
                          load: MenuBarLoadPalette) -> (down: MenuBarIndicatorTint, up: MenuBarIndicatorTint) {
        switch color {
        case .monochrome: return (.label, .label)
        case .byLoad: return (.rgb(load.normal), .rgb(load.critical))
        default:
            return (color.hex.map(MenuBarIndicatorTint.rgb) ?? .label,
                    color.partnerHex.map(MenuBarIndicatorTint.rgb) ?? .label)
        }
    }

    /// A gauge filled to `level`. By load, the sweep passes through the
    /// threshold colors the way a speedometer's zones do; any other color
    /// fills in one piece.
    static func gaugeSegments(level: Int?, steps: Int, color: MenuBarIndicatorColor,
                              load: MenuBarLoadPalette) -> [MenuBarGaugeSegment] {
        guard let level, level > 0, steps > 0 else { return [] }
        let filled = min(level, steps)
        guard color == .byLoad else {
            return [MenuBarGaugeSegment(from: 0, to: filled, tint: fillTint(color, fraction: nil, load: load))]
        }
        let medium = Int((Double(load.mediumPercent) / 100 * Double(steps)).rounded())
        let high = Int((Double(load.highPercent) / 100 * Double(steps)).rounded())
        let zones: [(Int, Int, String)] = [
            (0, medium, load.normal),
            (medium, high, load.elevated),
            (high, steps, load.critical),
        ]
        return zones.compactMap { start, end, hex in
            let upper = min(end, filled)
            guard upper > start else { return nil }
            return MenuBarGaugeSegment(from: start, to: upper, tint: .rgb(hex))
        }
    }
}

/// The shared choices every indicator is drawn with.
struct MenuBarIndicatorContext: Hashable {
    var color: MenuBarIndicatorColor
    var load: MenuBarLoadPalette
    var showsLabels: Bool

    static let standard = MenuBarIndicatorContext(color: .defaultValue, load: .standard, showsLabels: true)
}

/// Builds specs from plain readings. Kept free of preferences and snapshots,
/// so the status item, the Settings previews and tests share one path.
extension MenuBarIndicatorModel {
    /// The graphic for a 0...1 reading, or nil when the style is one the
    /// classic blocks draw (Default, Value, Bar) or does not fit the reading.
    static func usageSpec(style: MenuBarIndicatorStyle,
                          reading: MenuBarIndicatorReading,
                          fraction: Double?,
                          history: [Double],
                          valueText: String,
                          context: MenuBarIndicatorContext) -> MenuBarIndicatorSpec? {
        guard reading.styles.contains(style) else { return nil }
        let label = context.showsLabels ? reading.label : nil
        let tint = fillTint(context.color, fraction: fraction, load: context.load)
        let shape: MenuBarIndicatorSpec.Shape
        switch style {
        case .column:
            shape = .column(level: level(fraction, steps: MenuBarIndicatorGeometry.columnSteps), tint: tint)
        case .meter:
            shape = .meter(level: level(fraction, steps: MenuBarIndicatorGeometry.meterSteps),
                           text: fraction == nil ? "" : valueText, tint: tint)
        case .gauge:
            let steps = MenuBarIndicatorGeometry.gaugeSteps
            let filled = level(fraction, steps: steps)
            shape = .gauge(level: filled,
                           segments: gaugeSegments(level: filled, steps: steps, color: context.color, load: context.load))
        case .pie:
            shape = .pie(level: level(fraction, steps: MenuBarIndicatorGeometry.pieSteps), tint: tint)
        case .graph:
            // An empty history still shows the newest reading as one point.
            let samples = history.isEmpty ? (fraction.map { [$0] } ?? []) : history
            shape = .graph(levels: graphLevels(samples, count: MenuBarIndicatorGeometry.graphSamples,
                                               steps: MenuBarIndicatorGeometry.graphSteps),
                           tint: tint)
        default:
            return nil
        }
        return MenuBarIndicatorSpec(shape: shape, label: label)
    }

    /// Free above used, each with its short title, sized for `reserve`.
    static func freeUsedSpec(free: String, used: String, freeTitle: String, usedTitle: String,
                             reserve: String) -> MenuBarIndicatorSpec {
        MenuBarIndicatorSpec(shape: .textPair(rows: [
            MenuBarIndicatorTextRow(marker: .none, title: freeTitle, value: free, tint: .label),
            MenuBarIndicatorTextRow(marker: .none, title: usedTitle, value: used, tint: .label),
        ], reserve: reserve), label: nil)
    }

    /// Network or disk throughput as colored text or a mirrored graph, or nil
    /// for the classic text block. `down`/`up` stand for read/write on disks.
    static func rateSpec(style: MenuBarIndicatorStyle,
                         reading: MenuBarIndicatorReading,
                         down: String, up: String,
                         downHistory: [Double], upHistory: [Double],
                         uploadFirst: Bool,
                         reserve: String,
                         context: MenuBarIndicatorContext) -> MenuBarIndicatorSpec? {
        guard reading.styles.contains(style) else { return nil }
        let tints = rateTints(context.color, load: context.load)
        switch style {
        case .dots, .arrows:
            let arrows = style == .arrows
            // In monochrome the two dots would match; a ring marks upload.
            let upMarker: MenuBarIndicatorTextRow.Marker = arrows ? .upArrow
                : (context.color == .monochrome ? .ring : .dot)
            let upRow = MenuBarIndicatorTextRow(marker: upMarker, title: "", value: up, tint: tints.up)
            let downRow = MenuBarIndicatorTextRow(marker: arrows ? .downArrow : .dot, title: "",
                                                  value: down, tint: tints.down)
            return MenuBarIndicatorSpec(shape: .textPair(rows: uploadFirst ? [upRow, downRow] : [downRow, upRow],
                                                         reserve: reserve),
                                        label: nil)
        case .graph, .line:
            let framed = style == .graph
            let count = framed ? MenuBarIndicatorGeometry.rateGraphSamples : MenuBarIndicatorGeometry.rateLineSamples
            let levels = rateGraphLevels(up: upHistory, down: downHistory, count: count,
                                         halfSteps: MenuBarIndicatorGeometry.rateGraphHalfSteps)
            return MenuBarIndicatorSpec(shape: .rateGraph(up: levels.up, down: levels.down,
                                                          upTint: tints.up, downTint: tints.down, framed: framed),
                                        label: context.showsLabels ? reading.label : nil)
        default:
            return nil
        }
    }
}
