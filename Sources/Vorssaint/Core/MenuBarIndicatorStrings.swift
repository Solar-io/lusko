// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Settings copy for the per-reading menu bar indicator styles and their
/// shared color. English only for now; every other language shows English
/// until it is translated.
struct MenuBarIndicatorStrings {
    let title: String
    let caption: String
    let color: String
    let colorCaption: String
    let labels: String
    let labelsCaption: String
    let loadColors: String
    let defaultStyle: String
    let freeShort: String
    let usedShort: String

    func styleName(_ style: MenuBarIndicatorStyle) -> String {
        switch style {
        case .automatic: return defaultStyle
        case .value: return value
        case .bar: return bar
        case .column: return column
        case .graph: return graph
        case .meter: return meter
        case .gauge: return gauge
        case .pie: return pie
        case .freeUsed: return freeUsed
        case .dots: return dots
        case .arrows: return arrows
        case .line: return line
        }
    }

    func colorName(_ color: MenuBarIndicatorColor) -> String {
        switch color {
        case .monochrome: return monochrome
        case .blue: return blue
        case .green: return green
        case .orange: return orange
        case .pink: return pink
        case .purple: return purple
        case .byLoad: return byLoad
        }
    }

    let value: String
    let bar: String
    let column: String
    let graph: String
    let meter: String
    let gauge: String
    let pie: String
    let freeUsed: String
    let dots: String
    let arrows: String
    let line: String

    let monochrome: String
    let blue: String
    let green: String
    let orange: String
    let pink: String
    let purple: String
    let byLoad: String
}

extension FeatureStrings {
    static func menuBarIndicators(_ language: AppLanguage) -> MenuBarIndicatorStrings {
        .enUS
    }
}

extension MenuBarIndicatorStrings {
    static let enUS = MenuBarIndicatorStrings(
        title: "Indicator styles",
        caption: "Pick how each reading looks. All indicators share one color so they match.",
        color: "Color",
        colorCaption: "Fills, graphs and rate markers use it. Numbers stay in the menu bar’s text color.",
        labels: "Show labels",
        labelsCaption: "Short names such as CPU beside graphs, gauges and columns.",
        loadColors: "Load colors and limits",
        defaultStyle: "Default",
        freeShort: "F:",
        usedShort: "U:",
        value: "Value",
        bar: "Bar",
        column: "Column",
        graph: "Graph",
        meter: "Meter",
        gauge: "Gauge",
        pie: "Pie",
        freeUsed: "Free and used",
        dots: "Dots",
        arrows: "Arrows",
        line: "Line",
        monochrome: "Monochrome",
        blue: "Blue",
        green: "Green",
        orange: "Orange",
        pink: "Pink",
        purple: "Purple",
        byLoad: "By load"
    )
}
