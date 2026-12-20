// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M2: the overlay's colours and whether labels carry a unit
// (docs/lusko/MEASURE.md §6). TEST-LINKED: no AppKit; the view turns the plain
// numbers into NSColors.

import Foundation

struct LuskoMeasureColor: Equatable {
    /// sRGB, 0...1.
    let r: Double
    let g: Double
    let b: Double

    /// `#RRGGBB`, upper case, each channel rounded to the nearest of 0...255.
    var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

struct LuskoMeasureAppearance: Equatable {
    static let defaultLineHex = "#FF375F"
    static let defaultLabelHex = "#1C1C1E"

    var line: LuskoMeasureColor
    var label: LuskoMeasureColor
    var showUnits: Bool

    static let standard = LuskoMeasureAppearance(
        line: color(hex: defaultLineHex, fallback: defaultLineHex),
        label: color(hex: defaultLabelHex, fallback: defaultLabelHex),
        showUnits: true)

    /// A colour from text (any form upstream's `ColorValue` reads; the alpha is
    /// ignored), or the colour of `fallback` when the text is nil or garbage.
    static func color(hex: String?, fallback: String) -> LuskoMeasureColor {
        if let hex, let v = ColorValue(text: hex) {
            return LuskoMeasureColor(r: v.red, g: v.green, b: v.blue)
        }
        // The fallbacks are constants of this file, always valid.
        let v = ColorValue(text: fallback) ?? ColorValue(red: 0, green: 0, blue: 0)
        return LuskoMeasureColor(r: v.red, g: v.green, b: v.blue)
    }

    /// Light text on `background` when white has the higher WCAG contrast
    /// against it than black does, dark text otherwise.
    static func labelTextIsLight(on background: LuskoMeasureColor) -> Bool {
        let bg = LuskoRGB(r: background.r, g: background.g, b: background.b)
        let white = LuskoColorMath.wcagRatio(bg, LuskoRGB(r: 1, g: 1, b: 1))
        let black = LuskoColorMath.wcagRatio(bg, LuskoRGB(r: 0, g: 0, b: 0))
        return white >= black
    }

    /// `20 pt` -> `20`, `20 × 10 px` -> `20 × 10`. Text that does not end in the
    /// unit is returned as it is.
    static func withoutUnit(_ text: String, units: LuskoRulerUnits) -> String {
        let suffix = " " + units.suffix
        return text.hasSuffix(suffix) ? String(text.dropLast(suffix.count)) : text
    }
}
