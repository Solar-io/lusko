// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The scratchpad's rich-text colours. A note stores a colour NAME ("red",
// "yellow"), never a hex value, and each name resolves to a light-surface shade
// and a dark-surface shade. Text then stays readable when the pad colour
// changes, and a black run pasted from a web page can never end up invisible on
// the charcoal pad. Foundation-only so the self-test runner covers it.
//
// The persisted field names are `color` and `highlight`. They never end in
// "token": the settings backup scrubs any JSON member whose name does.

import Foundation

/// Which shade table a colour resolves against.
enum ScratchpadRichSurface: Equatable {
    case light
    case dark

    /// The island is always black, so it always uses the dark shades.
    static let island = ScratchpadRichSurface.dark

    /// Follows the pad's own text-colour rule: a fill that wants light text is a
    /// dark surface.
    static func surface(forFill fill: LuskoPadRGB) -> ScratchpadRichSurface {
        LuskoPadColor.textColor(onFill: fill) == LuskoPadColor.lightText ? .dark : .light
    }

    /// The ink a pad of this surface draws plain text in.
    var ink: LuskoPadRGB {
        self == .dark ? LuskoPadColor.lightText : LuskoPadColor.darkText
    }
}

/// Text colours a note can carry.
enum ScratchpadTextColor: String, CaseIterable, Codable {
    case red, orange, yellow, green, blue, purple, pink, gray

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    func rgb(on surface: ScratchpadRichSurface) -> LuskoPadRGB {
        let pair: (light: Int, dark: Int)
        switch self {
        case .red: pair = (0xA6231C, 0xFF9A94)
        case .orange: pair = (0x8D4200, 0xFFB36B)
        case .yellow: pair = (0x705200, 0xF2D35E)
        case .green: pair = (0x19632A, 0x7FD99A)
        case .blue: pair = (0x1756A6, 0x8DBBFF)
        case .purple: pair = (0x723AA8, 0xC9A2F5)
        case .pink: pair = (0xA32158, 0xFF9CC4)
        case .gray: pair = (0x575757, 0xB4B4B4)
        }
        return LuskoPadRGB(hex: surface == .dark ? pair.dark : pair.light)
    }

    /// The nearest name for a colour from another app, or nil when it is
    /// really "no colour": near-black, near-white and grey text becomes the
    /// pad's own ink, so pasted black text follows the pad colour.
    static func nearest(red: Double, green: Double, blue: Double) -> ScratchpadTextColor? {
        guard let hsv = hueSaturationValue(red: red, green: green, blue: blue) else { return nil }
        if hsv.value < 0.25 || hsv.saturation < 0.18 { return nil }
        return named(hue: hsv.hue)
    }

    private static func named(hue: Double) -> ScratchpadTextColor {
        switch hue {
        case ..<15, 345...: return .red
        case ..<45: return .orange
        case ..<70: return .yellow
        case ..<165: return .green
        case ..<255: return .blue
        case ..<300: return .purple
        default: return .pink
        }
    }
}

/// Highlight (background) colours a note can carry.
enum ScratchpadHighlight: String, CaseIterable, Codable {
    case yellow, green, blue, pink, purple, orange

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    func rgb(on surface: ScratchpadRichSurface) -> LuskoPadRGB {
        let pair: (light: Int, dark: Int)
        switch self {
        case .yellow: pair = (0xFFE98A, 0x7A6200)
        case .green: pair = (0xB5E8C0, 0x25693A)
        case .blue: pair = (0xB3D4FF, 0x2A5A9A)
        case .pink: pair = (0xFFC2DA, 0x8A2B5A)
        case .purple: pair = (0xDCC8F7, 0x5E3A8C)
        case .orange: pair = (0xFFD0A1, 0x8A4A10)
        }
        return LuskoPadRGB(hex: surface == .dark ? pair.dark : pair.light)
    }

    /// The nearest highlight for a pasted background, or nil for white,
    /// transparent and any grey-ish fill (not a highlight at all).
    static func nearest(red: Double, green: Double, blue: Double) -> ScratchpadHighlight? {
        guard let hsv = hueSaturationValue(red: red, green: green, blue: blue) else { return nil }
        if hsv.saturation < 0.12 { return nil }
        switch hsv.hue {
        case ..<20, 345...: return .pink
        case ..<45: return .orange
        case ..<75: return .yellow
        case ..<165: return .green
        case ..<255: return .blue
        case ..<300: return .purple
        default: return .pink
        }
    }
}

/// Hue in degrees, saturation and value 0...1; nil for non-finite input.
private func hueSaturationValue(red: Double, green: Double, blue: Double)
    -> (hue: Double, saturation: Double, value: Double)? {
    guard red.isFinite, green.isFinite, blue.isFinite else { return nil }
    let r = min(max(red, 0), 1), g = min(max(green, 0), 1), b = min(max(blue, 0), 1)
    let high = max(r, g, b), low = min(r, g, b), delta = high - low
    var hue = 0.0
    if delta > 0 {
        if high == r { hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = 60 * ((b - r) / delta + 2) }
        else { hue = 60 * ((r - g) / delta + 4) }
    }
    if hue < 0 { hue += 360 }
    return (hue, high == 0 ? 0 : delta / high, high)
}
