// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G2. Pure colour maths for the inspector
// (docs/lusko/WPG-SHOTTR.md §3, §4.4, M6, M7). TEST-LINKED: no AppKit.
//
// Sources, all public:
// * sRGB transfer function and relative luminance: WCAG 2.x, "Relative
//   luminance" definition (0.2126 R + 0.7152 G + 0.0722 B on linearised
//   components; threshold 0.04045 as in the current WCAG 2.2 text).
// * Contrast ratio (L1 + 0.05) / (L2 + 0.05), L1 the lighter: WCAG 2.x,
//   "Contrast ratio" definition. Success criteria 1.4.3 (AA 4.5, large 3) and
//   1.4.6 (AAA 7, large 4.5), 1.4.11 (non-text 3).
// * OKLab / OKLCH: Bjorn Ottosson, "A perceptual color space for image
//   processing" (2020), public-domain matrices; CSS Color Module Level 4 §9.
//
// APCA is deliberately NOT here: its reference terms restrict use to web
// content, forbid commercial use without a licence, and say "patents pending"
// (apca-w3 LICENSE.md, read 2026-10-11), so GPL-3.0 compatibility cannot be
// assumed (design decision D6; as-built notes in §19).

import Foundation

/// An sRGB colour, components 0...1 in the sRGB-ENCODED (gamma) domain.
struct LuskoRGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// From 8-bit components.
    init(r8: UInt8, g8: UInt8, b8: UInt8) {
        self.init(r: Double(r8) / 255, g: Double(g8) / 255, b: Double(b8) / 255)
    }

    /// Nearest 8-bit components (rounded, clamped).
    var bytes: (r: UInt8, g: UInt8, b: UInt8) {
        func q(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return (q(r), q(g), q(b))
    }
}

/// OKLCH: L 0...1, chroma >= 0, hue in degrees [0, 360). `hue` is nil when the
/// colour is achromatic (CSS Color 4: hue is "powerless").
struct LuskoOKLCH: Equatable {
    var l: Double
    var c: Double
    var h: Double?
}

/// WCAG 2.x pass marks for one contrast ratio. Compared against the UNROUNDED
/// ratio: 4.499 does not pass 4.5.
struct LuskoWCAGGrade: Equatable {
    let ratio: Double
    var aa: Bool { ratio >= 4.5 }
    var aaLarge: Bool { ratio >= 3 }
    var aaa: Bool { ratio >= 7 }
    var aaaLarge: Bool { ratio >= 4.5 }
    var nonText: Bool { ratio >= 3 }
}

enum LuskoColorMath {
    // MARK: sRGB transfer

    /// Encoded -> linear light (WCAG 2.x; IEC 61966-2-1).
    static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Linear light -> encoded.
    static func fromLinear(_ c: Double) -> Double {
        c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    // MARK: WCAG 2.x

    static func relativeLuminance(_ c: LuskoRGB) -> Double {
        0.2126 * toLinear(c.r) + 0.7152 * toLinear(c.g) + 0.0722 * toLinear(c.b)
    }

    static func wcagRatio(_ a: LuskoRGB, _ b: LuskoRGB) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func wcagGrade(_ a: LuskoRGB, _ b: LuskoRGB) -> LuskoWCAGGrade {
        LuskoWCAGGrade(ratio: wcagRatio(a, b))
    }

    /// "4.54:1". Truncated, never rounded up, so the text can never show a
    /// passing-looking number for a ratio that fails (4.499 reads 4.49).
    static func ratioText(_ ratio: Double) -> String {
        let floored = (ratio * 100 + 1e-9).rounded(.down) / 100
        return String(format: "%.2f:1", locale: Locale(identifier: "en_US_POSIX"), floored)
    }

    // MARK: OKLab / OKLCH

    static func oklab(_ c: LuskoRGB) -> (l: Double, a: Double, b: Double) {
        let r = toLinear(c.r), g = toLinear(c.g), b = toLinear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// Chroma below this is treated as achromatic (hue powerless). The pure
    /// greys come out at ~4e-8 with these matrices, a one-step 8-bit chroma at
    /// full lightness is ~1e-3, so this separates them with room on both sides.
    static let achromaticChroma = 2e-4

    static func oklch(_ c: LuskoRGB) -> LuskoOKLCH {
        let lab = oklab(c)
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        guard chroma >= achromaticChroma else { return LuskoOKLCH(l: lab.l, c: chroma, h: nil) }
        var hue = atan2(lab.b, lab.a) * 180 / .pi
        if hue < 0 { hue += 360 }
        return LuskoOKLCH(l: lab.l, c: chroma, h: hue)
    }

    /// OKLCH back to sRGB, UNclamped (out-of-gamut values stay outside 0...1).
    static func rgb(from lch: LuskoOKLCH) -> LuskoRGB {
        let radians = (lch.h ?? 0) * .pi / 180
        let a = lch.c * cos(radians)
        let b = lch.c * sin(radians)
        let l_ = lch.l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = lch.l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = lch.l - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return LuskoRGB(r: fromLinear(r), g: fromLinear(g), b: fromLinear(bl))
    }

    // MARK: Text

    /// CSS Color 4 functional notation: `oklch(0.628 0.258 29.23)`. An
    /// achromatic colour writes hue 0.
    static func oklchString(_ c: LuskoRGB) -> String {
        let v = oklch(c)
        let posix = Locale(identifier: "en_US_POSIX")
        return String(format: "oklch(%.3f %.3f %.2f)", locale: posix, v.l, v.c, v.h ?? 0)
    }
}
