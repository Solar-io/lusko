// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The scratchpad's colour choice: a small preset table, the text colour that
// stays readable on each fill, and the rule for what the opacity slider does.
// Foundation-only so the self-test runner covers it; the SwiftUI half lives in
// `Surface/LuskoPadColorSurface.swift`.

import Foundation

/// An sRGB colour as 0...255 channels, so every number in the table is the
/// number a person would type as a hex code.
struct LuskoPadRGB: Equatable {
    let r: Int
    let g: Int
    let b: Int

    init(_ r: Int, _ g: Int, _ b: Int) { self.r = r; self.g = g; self.b = b }

    init(hex: Int) { self.init((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF) }

    var hex: Int { (r << 16) | (g << 8) | b }

    /// WCAG 2.x relative luminance.
    var luminance: Double {
        func channel(_ value: Int) -> Double {
            let c = Double(value) / 255.0
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    /// WCAG contrast ratio against `other`, 1...21.
    func contrast(with other: LuskoPadRGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `self` blended toward `other` by `fraction` (0 = self, 1 = other).
    func mixed(with other: LuskoPadRGB, fraction: Double) -> LuskoPadRGB {
        func lerp(_ x: Int, _ y: Int) -> Int { Int((Double(x) + (Double(y) - Double(x)) * fraction).rounded()) }
        return LuskoPadRGB(lerp(r, other.r), lerp(g, other.g), lerp(b, other.b))
    }
}

enum LuskoPadColor: String, CaseIterable {
    /// The original look: the system window colour over the pad material,
    /// following the system appearance and the opacity slider.
    case standard = "default"
    case white
    case paper
    case sand
    case sage
    case mist
    case rose
    case lavender
    case slate
    case charcoal
    case graphite
    // Brighter colours and two coloured darks (solar.io, 2026-12-11: "add some
    // additional color options for the scratchpad"). New cases go at the end so
    // the stored raw values above never move.
    case coral
    case apricot
    case butter
    case mint
    case teal
    case sky
    case navy
    case forest

    static let defaultsValue = LuskoPadColor.standard.rawValue

    /// Lusko's warm ink and cream (`LuskoTheme.ink`), not the system's cool black and white.
    static let lightText = LuskoPadRGB(hex: 0xF3EEE5)
    static let darkText = LuskoPadRGB(hex: 0x1B1A16)

    /// The colour grid, one row per tone, each running warm to cool: the soft
    /// papers, the brighter colours, the darks. Every preset except Default is in
    /// exactly one row; Default has its own line under the grid, because it
    /// follows the system rather than being one colour.
    static let menuRows: [[LuskoPadColor]] = [
        [.white, .paper, .sand, .rose, .sage, .mist, .lavender],
        [.coral, .apricot, .butter, .mint, .teal, .sky],
        [.charcoal, .graphite, .slate, .navy, .forest],
    ]

    /// Every chosen colour in grid order: the pad's menu and Settings show them all.
    static var menu: [LuskoPadColor] { menuRows.flatMap { $0 } }

    /// A stored value that is missing, hand-edited or from a future build
    /// falls back to the standard look rather than to nothing.
    static func sanitized(_ raw: String?) -> LuskoPadColor {
        guard let raw, let color = LuskoPadColor(rawValue: raw) else { return .standard }
        return color
    }

    var title: String {
        switch self {
        case .standard: return "Default"
        case .white: return "White"
        case .paper: return "Paper"
        case .sand: return "Sand"
        case .sage: return "Sage"
        case .mist: return "Mist"
        case .rose: return "Dusty rose"
        case .lavender: return "Lavender"
        case .slate: return "Slate"
        case .charcoal: return "Charcoal"
        case .graphite: return "Graphite"
        case .coral: return "Coral"
        case .apricot: return "Apricot"
        case .butter: return "Butter"
        case .mint: return "Mint"
        case .teal: return "Teal"
        case .sky: return "Sky"
        case .navy: return "Navy"
        case .forest: return "Forest"
        }
    }

    /// The solid fill, or nil for the standard look, which has no fixed colour.
    var fill: LuskoPadRGB? {
        switch self {
        case .standard: return nil
        case .white: return LuskoPadRGB(hex: 0xFFFFFF)
        // Paper, sand, sage, mist, rose and charcoal are the apps design's papers (docs/design/apps, Scratchpad).
        case .paper: return LuskoPadRGB(hex: 0xFBF8F1)
        case .sand: return LuskoPadRGB(hex: 0xF4EAD5)
        case .sage: return LuskoPadRGB(hex: 0xE3EAD8)
        case .mist: return LuskoPadRGB(hex: 0xE2E9EC)
        case .rose: return LuskoPadRGB(hex: 0xF1DCD8)
        case .lavender: return LuskoPadRGB(hex: 0xE1DEEA)
        case .slate: return LuskoPadRGB(hex: 0x3C4654)
        case .charcoal: return LuskoPadRGB(hex: 0x24201B)
        case .graphite: return LuskoPadRGB(hex: 0x1D1E21)
        // The brighter row: more colour than the papers, still light enough for
        // ink at 10:1 or better and for the amber pin and green tick at 3:1.
        case .coral: return LuskoPadRGB(hex: 0xFAC4B0)
        case .apricot: return LuskoPadRGB(hex: 0xF9D2A4)
        case .butter: return LuskoPadRGB(hex: 0xF6E39C)
        case .mint: return LuskoPadRGB(hex: 0xC2ECD3)
        case .teal: return LuskoPadRGB(hex: 0xA6DBD5)
        case .sky: return LuskoPadRGB(hex: 0xBFDCF5)
        // Coloured darks beside the grey ones; cream text.
        case .navy: return LuskoPadRGB(hex: 0x1E2B45)
        case .forest: return LuskoPadRGB(hex: 0x1F3A2E)
        }
    }

    /// Whichever of the two text colours reads better on `fill`.
    static func textColor(onFill fill: LuskoPadRGB) -> LuskoPadRGB {
        fill.contrast(with: darkText) >= fill.contrast(with: lightText) ? darkText : lightText
    }

    /// Nil for the standard look, which keeps the system's own text colours.
    var textColor: LuskoPadRGB? { fill.map(Self.textColor(onFill:)) }

    /// Dimmer text for icons and hints: the text colour 30% toward the fill.
    var secondaryTextColor: LuskoPadRGB? {
        guard let fill, let text = textColor else { return nil }
        return text.mixed(with: fill, fraction: 0.30)
    }

    /// Whether the pad should be drawn in the dark appearance. Nil leaves the
    /// system appearance alone (the standard look).
    var forcesDarkAppearance: Bool? {
        guard let text = textColor else { return nil }
        return text == Self.lightText
    }

    /// Opacity of the fill. A chosen colour is always solid, so the colour
    /// shows even with the slider at zero and the text contrast above holds on
    /// any wallpaper; the slider keeps its original job on the standard look.
    func fillOpacity(slider: Double) -> Double {
        self == .standard ? slider : 1
    }
}
