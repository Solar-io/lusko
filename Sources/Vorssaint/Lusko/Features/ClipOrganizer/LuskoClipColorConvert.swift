// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, G46). A parsed colour written in any of the 24 families. PURE: nothing is stored, so the item menu computes every row from the
// parsed value when it opens, and a format added later needs no relabel.
//
// The text is for pasting, so it is POSIX-formatted whatever the region, and each spelling is one the parser reads back (a test round-trips every family). The sRGB family writers clip to the
// gamut, as a hex digit has to; the wide-gamut families (Display P3, A98, ProPhoto, Rec. 2020, XYZ, Lab, LCH, OKLab, OKLCH, `color(srgb)`) keep what sRGB cannot show.

import Foundation

enum LuskoClipColorConvert {
    static func string(_ color: LuskoClipColor, as family: LuskoClipColorFamily) -> String {
        let a = color.alpha
        let hasAlpha = a < 0.9995
        let slash = hasAlpha ? " / \(n(a, 3))" : ""
        let xyz = color.xyz
        func css(_ space: String, _ rgb: LuskoClipColorSpaces.RGB) -> String {
            let c = rgb.components(of: xyz)
            return "color(\(space) \(n(c.0, 4)) \(n(c.1, 4)) \(n(c.2, 4))\(slash))"
        }
        switch family {
        case .hex, .rgb, .hsl, .swiftUI:
            let s = family == .hsl ? quantized(color.swatch) : color.swatch
            let format: ColorCopyFormat = family == .hex ? .hex : family == .rgb ? .rgb : family == .hsl ? .hsl : .swiftui
            return ColorValue.string(red: s.red, green: s.green, blue: s.blue, alpha: hasAlpha ? a : nil, format: format)
        case .hsb:
            let s = quantized(color.swatch)
            let c = LuskoClipColorSpaces.hsb(red: s.red, green: s.green, blue: s.blue)
            let channels = "\(Int(c.hue.rounded()) % 360), \(Int((c.saturation * 100).rounded()))%, \(Int((c.brightness * 100).rounded()))%"
            return hasAlpha ? "hsba(\(channels), \(n(a, 3)))" : "hsb(\(channels))"
        case .hwb:
            let s = quantized(color.swatch)
            let c = LuskoClipColorSpaces.hsb(red: s.red, green: s.green, blue: s.blue)
            let white = (1 - c.saturation) * c.brightness, black = 1 - c.brightness
            return "hwb(\(Int(c.hue.rounded()) % 360) \(Int((white * 100).rounded()))% \(Int((black * 100).rounded()))%\(slash))"
        case .cmyk:
            let s = quantized(color.swatch)
            let k = 1 - max(s.red, s.green, s.blue)
            func part(_ v: Double) -> Int { k >= 1 ? 0 : Int(((1 - v - k) / (1 - k) * 100).rounded()) }
            return "cmyk(\(part(s.red))%, \(part(s.green))%, \(part(s.blue))%, \(Int((k * 100).rounded()))%)"
        case .lab:
            let c = LuskoClipColorSpaces.lab(fromXYZ: xyz)
            return "lab(\(n(c.0, 2))% \(n(c.1, 2)) \(n(c.2, 2))\(slash))"
        case .lch:
            let c = LuskoClipColorSpaces.lab(fromXYZ: xyz)
            let p = LuskoClipColorSpaces.polar(c.1, c.2)
            return "lch(\(n(c.0, 2))% \(n(p.chroma, 2)) \(n(p.hue, 2))\(slash))"
        case .oklab:
            let c = LuskoClipColorSpaces.okLab(fromXYZ: xyz)
            return "oklab(\(n(c.0, 4)) \(n(c.1, 4)) \(n(c.2, 4))\(slash))"
        case .oklch:
            let c = LuskoClipColorSpaces.okLab(fromXYZ: xyz)
            let p = LuskoClipColorSpaces.polar(c.1, c.2)
            return "oklch(\(n(c.0, 4)) \(n(p.chroma, 4)) \(n(p.hue, 2))\(slash))"
        case .srgb: return css("srgb", .srgb)
        case .srgbLinear: return css("srgb-linear", .srgbLinear)
        case .displayP3: return css("display-p3", .displayP3)
        case .a98: return css("a98-rgb", .a98)
        case .prophoto: return css("prophoto-rgb", .prophoto)
        case .rec2020: return css("rec2020", .rec2020)
        case .xyz: return "color(xyz \(n(xyz.0, 4)) \(n(xyz.1, 4)) \(n(xyz.2, 4))\(slash))"
        case .xyzD65: return "color(xyz-d65 \(n(xyz.0, 4)) \(n(xyz.1, 4)) \(n(xyz.2, 4))\(slash))"
        case .xyzD50:
            let d50 = LuskoClipColorSpaces.multiply(LuskoClipColorSpaces.d65ToD50, xyz)
            return "color(xyz-d50 \(n(d50.0, 4)) \(n(d50.1, 4)) \(n(d50.2, 4))\(slash))"
        case .android:
            let s = color.swatch
            let argb = UInt32(byte(hasAlpha ? a : 1)) << 24 | UInt32(byte(s.red)) << 16 | UInt32(byte(s.green)) << 8 | UInt32(byte(s.blue))
            return "Color(0x\(String(format: "%08X", argb)))"
        case .uiColor, .nsColor:
            let s = color.swatch
            let channels = String(format: "red: %.3f, green: %.3f, blue: %.3f, alpha: %.3f", locale: posix, s.red, s.green, s.blue, a)
            return family == .uiColor ? "UIColor(\(channels))" : "NSColor(srgbRed: \(channels.dropFirst(5)))"
        case .threeJS:
            // three.js has no alpha on a Color, so none is written.
            let s = color.swatch
            return "new THREE.Color(0x\(String(format: "%06x", UInt32(byte(s.red)) << 16 | UInt32(byte(s.green)) << 8 | UInt32(byte(s.blue)))))"
        }
    }

    /// The menu's rows for a colour: each enabled format with its value.
    static func rows(_ color: LuskoClipColor, formats: [LuskoClipColorFamily]) -> [(family: LuskoClipColorFamily, text: String)] {
        formats.map { ($0, string(color, as: $0)) }
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The swatch on the 8-bit grid a hex digit has, so hue and saturation are worked out from what the colour is and not from the noise below it (pure red must not read 359.99 degrees).
    private static func quantized(_ c: ColorValue) -> ColorValue {
        func snap(_ v: Double) -> Double { Double(byte(v)) / 255 }
        return ColorValue(red: snap(c.red), green: snap(c.green), blue: snap(c.blue), alpha: c.alpha)
    }

    private static func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }

    /// At most `places` decimals, with no trailing zeros and no negative zero.
    private static func n(_ v: Double, _ places: Int) -> String {
        var text = String(format: "%.\(places)f", locale: posix, v)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}
