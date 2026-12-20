// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Per-reading menu bar indicator styles and the shared color: preferences,
/// sanitizing, the unchanged defaults, fixed widths and graph scaling. Uses
/// an isolated preferences domain; no status item is opened.
enum MenuBarIndicatorTests {
    static func run(_ suite: TestSuite) {
        let domain = "com.vorssaint.tests.menu-bar-indicators"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        // No register(defaults:) here: the registration domain is shared by
        // the whole test process, and later suites rely on unset keys.

        registeredDefaultsKeepTheOldLook(suite)
        sanitizing(suite, defaults: defaults)
        barsKeepTheirColorsByDefault(suite, defaults: defaults)
        historyIsPublishedOnlyForPinnedGraphs(suite, defaults: defaults)
        specs(suite)
        graphScaling(suite)
        fixedWidths(suite)
        paletteContrast(suite)
    }

    private static func registeredDefaultsKeepTheOldLook(_ suite: TestSuite) {
        let registered = Defaults.registeredDefaults
        suite.expect(registered[DefaultsKey.menuBarIndicatorColor] as? String == "byLoad",
                     "the shared indicator color starts as By load, the colors Bars always drew")
        suite.expect(registered[DefaultsKey.menuBarIndicatorLabels] as? Bool == true,
                     "labels beside graphics start on")
        for reading in MenuBarIndicatorReading.allCases {
            suite.expect(registered[reading.styleDefaultsKey] as? String == "automatic",
                         "\(reading.rawValue) starts on Default, which follows the shared Values/Bars choice")
        }
        suite.expect(Set(MenuBarIndicatorReading.allCases.map(\.styleDefaultsKey)).count
                     == MenuBarIndicatorReading.allCases.count,
                     "every reading stores its style under its own key")
        suite.expect(MenuBarIndicatorReading.allCases.allSatisfy { SettingsBackupSupport.exportKeys().contains($0.styleDefaultsKey) }
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.menuBarIndicatorColor)
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.menuBarIndicatorLabels),
                     "styles, the shared color and the label switch travel with a settings backup")
    }

    private static func sanitizing(_ suite: TestSuite, defaults: UserDefaults) {
        for color in MenuBarIndicatorColor.allCases {
            suite.expect(Defaults.sanitizedMenuBarIndicatorColor(color.rawValue) == color.rawValue,
                         "\(color.rawValue) is a valid stored color")
        }
        suite.expect(Defaults.sanitizedMenuBarIndicatorColor("teal") == "byLoad"
                     && Defaults.sanitizedMenuBarIndicatorColor("") == "byLoad",
                     "unknown or empty colors fall back to By load")

        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("graph", reading: .cpu) == "graph",
                     "a graph is a valid CPU style")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("graph", reading: .diskUsage) == "automatic",
                     "disk usage has no history to graph, so a stored graph falls back to Default")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("freeUsed", reading: .memory) == "automatic",
                     "free and used is a disk-only style")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("freeUsed", reading: .diskUsage) == "freeUsed",
                     "free and used is valid for disk usage")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("arrows", reading: .network) == "arrows"
                     && Defaults.sanitizedMenuBarIndicatorStyle("arrows", reading: .diskActivity) == "automatic",
                     "arrows are offered for network traffic only")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("pie", reading: .network) == "automatic"
                     && Defaults.sanitizedMenuBarIndicatorStyle("dots", reading: .gpu) == "automatic",
                     "usage and rate styles do not cross over")
        suite.expect(Defaults.sanitizedMenuBarIndicatorStyle("banana", reading: .gpu) == "automatic",
                     "corrupt styles fall back to Default")
        for reading in MenuBarIndicatorReading.allCases {
            suite.expect(reading.styles.first == .automatic && Set(reading.styles).count == reading.styles.count,
                         "\(reading.rawValue) offers Default first and no style twice")
        }

        defaults.set("pie", forKey: DefaultsKey.menuBarStyleGPU)
        defaults.set("line", forKey: DefaultsKey.menuBarStyleCPU)
        suite.expect(MenuBarIndicatorSupport.style(for: .gpu, in: defaults) == .pie,
                     "a stored valid style is read back")
        suite.expect(MenuBarIndicatorSupport.style(for: .cpu, in: defaults) == .automatic,
                     "a stored style the reading does not offer reads as Default")
        defaults.removeObject(forKey: DefaultsKey.menuBarStyleGPU)
        defaults.removeObject(forKey: DefaultsKey.menuBarStyleCPU)
        suite.expect(MenuBarIndicatorReading.allCases.allSatisfy { MenuBarIndicatorSupport.style(for: $0, in: defaults) == .automatic },
                     "with nothing stored every reading is on Default")

        suite.expect(MenuBarIndicatorSupport.resolved(.automatic, usesBars: false) == .value
                     && MenuBarIndicatorSupport.resolved(.automatic, usesBars: true) == .bar,
                     "Default follows the shared Values/Bars choice")
        suite.expect(MenuBarIndicatorSupport.resolved(.value, usesBars: true) == .value
                     && MenuBarIndicatorSupport.resolved(.gauge, usesBars: false) == .gauge,
                     "a picked style overrides the shared choice")

        defaults.set("purple", forKey: DefaultsKey.menuBarIndicatorColor)
        suite.expect(MenuBarIndicatorSupport.color(in: defaults) == .purple, "the stored shared color is read back")
        defaults.set("neon", forKey: DefaultsKey.menuBarIndicatorColor)
        suite.expect(MenuBarIndicatorSupport.color(in: defaults) == .byLoad, "a corrupt shared color reads as By load")
        defaults.removeObject(forKey: DefaultsKey.menuBarIndicatorColor)
        defaults.set(false, forKey: DefaultsKey.menuBarIndicatorLabels)
        suite.expect(!MenuBarIndicatorSupport.context(in: defaults).showsLabels, "labels can be turned off")
        defaults.removeObject(forKey: DefaultsKey.menuBarIndicatorLabels)
        suite.expect(MenuBarIndicatorSupport.context(in: defaults).showsLabels, "labels are on by default")
    }

    /// Bars must look exactly as before unless a color is picked.
    private static func barsKeepTheirColorsByDefault(_ suite: TestSuite, defaults: UserDefaults) {
        let thresholdPairs = [(70, 90), (40, 60), (1, 2), (99, 100)]
        for (medium, high) in thresholdPairs {
            defaults.set(medium, forKey: DefaultsKey.menuBarUsageBarMediumThreshold)
            defaults.set(high, forKey: DefaultsKey.menuBarUsageBarHighThreshold)
            defaults.set("#112233", forKey: DefaultsKey.menuBarUsageBarElevatedColor)
            var matches = true
            for step in 0...100 {
                let fraction = Double(step) / 100
                let before = MenuBarUsageBarSupport.currentColorHex(
                    for: MenuBarUsageBarSupport.currentLevel(for: fraction, defaults: defaults), defaults: defaults)
                if MenuBarIndicatorSupport.barTint(for: fraction, in: defaults) != .rgb(before) { matches = false }
                let paletteLevel = MenuBarIndicatorSupport.loadPalette(in: defaults).level(for: fraction)
                let oldLevel = MenuBarUsageBarSupport.level(for: fraction, mediumPercent: medium, highPercent: high)
                if String(describing: paletteLevel) != String(describing: oldLevel) { matches = false }
            }
            suite.expect(matches, "By load draws every bar fill Bars drew before (limits \(medium)/\(high))")
        }
        defaults.removeObject(forKey: DefaultsKey.menuBarUsageBarMediumThreshold)
        defaults.removeObject(forKey: DefaultsKey.menuBarUsageBarHighThreshold)
        defaults.removeObject(forKey: DefaultsKey.menuBarUsageBarElevatedColor)

        defaults.set("blue", forKey: DefaultsKey.menuBarIndicatorColor)
        suite.expect(MenuBarIndicatorSupport.barTint(for: 0.95, in: defaults) == .rgb("#3478F6"),
                     "a picked color fills bars at any load")
        defaults.set("monochrome", forKey: DefaultsKey.menuBarIndicatorColor)
        suite.expect(MenuBarIndicatorSupport.barTint(for: 0.2, in: defaults) == .label,
                     "monochrome bars follow the menu bar text color")
        defaults.removeObject(forKey: DefaultsKey.menuBarIndicatorColor)
    }

    private static func historyIsPublishedOnlyForPinnedGraphs(_ suite: TestSuite, defaults: UserDefaults) {
        suite.expect(MenuBarIndicatorSupport.historyReadings(in: defaults).isEmpty,
                     "with Default styles no history is published at rest")
        defaults.set("graph", forKey: DefaultsKey.menuBarStyleCPU)
        defaults.set("line", forKey: DefaultsKey.menuBarStyleNetwork)
        defaults.set("gauge", forKey: DefaultsKey.menuBarStyleGPU)
        defaults.set(true, forKey: DefaultsKey.menuBarCPU)
        defaults.set(true, forKey: DefaultsKey.menuBarGPU)
        defaults.set(false, forKey: DefaultsKey.menuBarNetwork)
        suite.expect(MenuBarIndicatorSupport.historyReadings(in: defaults) == [.cpu],
                     "only a pinned reading with a graph style asks for history")
        defaults.set(true, forKey: DefaultsKey.menuBarNetwork)
        suite.expect(MenuBarIndicatorSupport.historyReadings(in: defaults) == [.cpu, .network],
                     "pinning a graphed reading adds its history")
        for key in [DefaultsKey.menuBarStyleCPU, DefaultsKey.menuBarStyleNetwork, DefaultsKey.menuBarStyleGPU,
                    DefaultsKey.menuBarCPU, DefaultsKey.menuBarGPU, DefaultsKey.menuBarNetwork] {
            defaults.removeObject(forKey: key)
        }
    }

    private static func specs(_ suite: TestSuite) {
        let context = MenuBarIndicatorContext.standard
        for style in [MenuBarIndicatorStyle.automatic, .value, .bar] {
            suite.expect(MenuBarIndicatorModel.usageSpec(style: style, reading: .cpu, fraction: 0.5, history: [],
                                                         valueText: "50%", context: context) == nil,
                         "\(style.rawValue) is drawn by the classic blocks, not an indicator")
        }
        suite.expect(MenuBarIndicatorModel.usageSpec(style: .graph, reading: .diskUsage, fraction: 0.5, history: [],
                                                     valueText: "50%", context: context) == nil,
                     "a style the reading does not offer draws nothing new")
        let labelled = MenuBarIndicatorModel.usageSpec(style: .column, reading: .memory, fraction: 0.5, history: [],
                                                       valueText: "50%", context: context)
        var unlabelledContext = context
        unlabelledContext.showsLabels = false
        let unlabelled = MenuBarIndicatorModel.usageSpec(style: .column, reading: .memory, fraction: 0.5, history: [],
                                                         valueText: "50%", context: unlabelledContext)
        suite.expect(labelled?.label == "RAM" && unlabelled != nil && unlabelled?.label == nil,
                     "the label switch adds or drops the short name")
        if case let .column(level, _)? = labelled?.shape {
            suite.expect(level == MenuBarIndicatorGeometry.columnSteps / 2, "a half-full column fills half its steps")
        } else {
            suite.expect(false, "column style builds a column")
        }
        let missing = MenuBarIndicatorModel.usageSpec(style: .pie, reading: .gpu, fraction: nil, history: [],
                                                      valueText: "", context: context)
        if case let .pie(level, _)? = missing?.shape {
            suite.expect(level == nil, "a missing reading stays missing rather than drawing as zero")
        } else {
            suite.expect(false, "pie style builds a pie")
        }

        // Each history change is a different spec, so a graph redraws when
        // its samples move and reuses the cached image when they do not.
        let history = [0.1, 0.2, 0.3]
        func graph(_ samples: [Double]) -> MenuBarIndicatorSpec? {
            MenuBarIndicatorModel.usageSpec(style: .graph, reading: .cpu, fraction: samples.last, history: samples,
                                            valueText: "", context: context)
        }
        suite.expect(graph(history) == graph(history) && graph(history)?.cacheKey == graph(history)?.cacheKey,
                     "identical history gives an identical cache key")
        suite.expect(graph(history)?.cacheKey != graph(history + [0.9])?.cacheKey,
                     "a new sample gives a new cache key")
        suite.expect(graph(history)?.cacheKey == graph(history.map { $0 + 0.0001 })?.cacheKey,
                     "a change too small to see keeps the cached image")

        let gaugeHigh = MenuBarIndicatorModel.gaugeSegments(level: 72, steps: 72, color: .byLoad, load: .standard)
        suite.expect(gaugeHigh.map(\.from) == [0, 50, 65] && gaugeHigh.map(\.to) == [50, 65, 72]
                     && gaugeHigh.map(\.tint) == [.rgb("#64D2FF"), .rgb("#FFD60A"), .rgb("#FF453A")],
                     "a full By load gauge sweeps through the normal, medium and high zones")
        let gaugeLow = MenuBarIndicatorModel.gaugeSegments(level: 20, steps: 72, color: .byLoad, load: .standard)
        suite.expect(gaugeLow == [MenuBarGaugeSegment(from: 0, to: 20, tint: .rgb("#64D2FF"))],
                     "a light load fills only the normal zone")
        suite.expect(MenuBarIndicatorModel.gaugeSegments(level: 60, steps: 72, color: .green, load: .standard)
                     == [MenuBarGaugeSegment(from: 0, to: 60, tint: .rgb("#2F9A4C"))],
                     "a picked color fills a gauge in one piece")
        suite.expect(MenuBarIndicatorModel.gaugeSegments(level: 0, steps: 72, color: .byLoad, load: .standard).isEmpty,
                     "an idle gauge has no fill")

        func rates(_ style: MenuBarIndicatorStyle, color: MenuBarIndicatorColor, uploadFirst: Bool) -> [MenuBarIndicatorTextRow] {
            var rateContext = context
            rateContext.color = color
            let spec = MenuBarIndicatorModel.rateSpec(style: style, reading: .network, down: "18 KB/s", up: "1.0 KB/s",
                                                      downHistory: [], upHistory: [], uploadFirst: uploadFirst,
                                                      reserve: "1023 KB/s", context: rateContext)
            if case let .textPair(rows, _)? = spec?.shape { return rows }
            return []
        }
        let blueDots = rates(.dots, color: .blue, uploadFirst: false)
        suite.expect(blueDots.map(\.value) == ["18 KB/s", "1.0 KB/s"]
                     && blueDots.map(\.tint) == [.rgb("#3478F6"), .rgb("#E0443F")],
                     "blue puts download in blue and upload in its red partner, download first by default")
        suite.expect(rates(.dots, color: .blue, uploadFirst: true).map(\.value) == ["1.0 KB/s", "18 KB/s"],
                     "the upload-first option still orders the rows")
        suite.expect(rates(.dots, color: .monochrome, uploadFirst: false).map(\.marker) == [.dot, .ring],
                     "monochrome tells upload apart with a ring instead of a color")
        suite.expect(rates(.arrows, color: .orange, uploadFirst: false).map(\.marker) == [.downArrow, .upArrow],
                     "arrows mark the direction")
        suite.expect(MenuBarIndicatorModel.rateSpec(style: .automatic, reading: .network, down: "", up: "",
                                                    downHistory: [], upHistory: [], uploadFirst: false,
                                                    reserve: "", context: context) == nil,
                     "Default network keeps the classic block")
        for color in MenuBarIndicatorColor.allCases {
            let tints = MenuBarIndicatorModel.rateTints(color, load: .standard)
            suite.expect(color == .monochrome || tints.up != tints.down,
                         "\(color.rawValue) gives upload and download different colors")
        }
    }

    private static func graphScaling(_ suite: TestSuite) {
        suite.expect(MenuBarIndicatorModel.graphLevels([0, 0.5, 1, 2, -1, .nan], count: 6, steps: 30)
                     == [0, 15, 30, 30, 0, 0],
                     "graph samples quantize to steps and clamp out-of-range values")
        suite.expect(MenuBarIndicatorModel.graphLevels(Array(repeating: 0.5, count: 200), count: 29, steps: 30).count == 29,
                     "a graph keeps only as many samples as it has points")
        suite.expect(MenuBarIndicatorModel.graphLevels([0.2, 0.4], count: 29, steps: 30) == [6, 12],
                     "a short history stays short and fills in from the right")

        let busy = MenuBarIndicatorModel.rateGraphLevels(up: [0, 1_000_000], down: [500_000, 0], count: 28, halfSteps: 15)
        suite.expect(busy.up == [0, 15] && busy.down == [8, 0],
                     "both directions share one scale set by the busiest sample")
        let idle = MenuBarIndicatorModel.rateGraphLevels(up: [1024, 2048], down: [512, 0], count: 28, halfSteps: 15)
        suite.expect((idle.up + idle.down).allSatisfy { $0 <= 2 },
                     "an idle link draws near the middle line instead of filling the graph")
    }

    private static func fixedWidths(_ suite: TestSuite) {
        let context = MenuBarIndicatorContext.standard
        for reading in [MenuBarIndicatorReading.cpu, .gpu, .memory, .diskUsage] {
            for style in reading.styles {
                let widths = Set([0.0, 0.07, 0.5, 0.99, 1].map { fraction -> CGFloat in
                    let history = Array(repeating: fraction, count: Int(fraction * 40))
                    guard let spec = MenuBarIndicatorModel.usageSpec(style: style, reading: reading, fraction: fraction,
                                                                      history: history, valueText: "\(Int(fraction * 100))%",
                                                                      context: context) else { return -1 }
                    return MenuBarIndicatorDrawing.size(of: spec).width
                })
                suite.expect(widths.count == 1, "\(reading.rawValue) \(style.rawValue) keeps one width at any value")
            }
        }
        for style in MenuBarIndicatorReading.network.styles {
            let widths = Set([("0 B/s", "0 B/s"), ("1.0 KB/s", "18 KB/s"), ("1023 KB/s", "999 MB/s")].map { pair -> CGFloat in
                guard let spec = MenuBarIndicatorModel.rateSpec(style: style, reading: .network, down: pair.1, up: pair.0,
                                                                downHistory: [1, 2, 3], upHistory: [3], uploadFirst: false,
                                                                reserve: "1023 KB/s", context: context) else { return -1 }
                return MenuBarIndicatorDrawing.size(of: spec).width
            })
            suite.expect(widths.count == 1, "network \(style.rawValue) keeps one width at any rate")
        }

        let column = MenuBarIndicatorSpec(shape: .column(level: 3, tint: .label), label: "CPU")
        var bare = column
        bare.label = nil
        let labelColumn = MenuBarIndicatorGeometry.labelWidth + MenuBarIndicatorGeometry.labelGap
        suite.expect(MenuBarIndicatorDrawing.size(of: column).width - MenuBarIndicatorDrawing.size(of: bare).width
                     == CGFloat(labelColumn),
                     "a label adds exactly its column")
        suite.expect(MenuBarIndicatorDrawing.size(of: bare) == NSSize(width: 10, height: 20),
                     "a bare column is 10 by 20 points, the height of the other two-line blocks")
        let image = MenuBarIndicatorDrawing.image(for: column)
        suite.expect(image.size == MenuBarIndicatorDrawing.size(of: column) && !image.isTemplate,
                     "the drawn image has the measured size and keeps its colors")
        let raster = MenuBarIndicatorDrawing.rasterized(image, appearance: NSAppearance(named: .darkAqua)!)
        let rep = raster.representations.first as? NSBitmapImageRep
        suite.expect(rep?.pixelsWide == 36 && rep?.pixelsHigh == 40, "previews rasterize at 2x")
    }

    /// Fixed fills must read against light and dark menu bars alike.
    private static func paletteContrast(_ suite: TestSuite) {
        func luminance(_ hex: String) -> Double {
            let value = UInt64(hex.dropFirst(), radix: 16) ?? 0
            let channels = [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].map { channel -> Double in
                let c = Double(channel) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
        }
        func contrast(_ a: String, _ b: String) -> Double {
            let (la, lb) = (luminance(a), luminance(b))
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }
        let fills = MenuBarIndicatorColor.allCases.flatMap { [$0.hex, $0.partnerHex].compactMap { $0 } }
        suite.expect(fills.count == 10, "five presets, each with a partner color")
        for hex in fills {
            suite.expect(contrast(hex, "#FFFFFF") >= 3 && contrast(hex, "#000000") >= 3,
                         "\(hex) reaches 3:1 on both a white and a black menu bar")
        }
    }
}
