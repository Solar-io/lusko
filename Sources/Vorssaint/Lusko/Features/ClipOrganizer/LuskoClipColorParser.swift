// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, G45). The 24 colour families a copy can be, read from text. It sits beside `ColorValue` (Core/ColorValue.swift), which
// still reads hex, `rgb()`, `hsl()` and SwiftUI's `Color(red:...)` exactly as before; this adds the rest. PURE, TEST-LINKED.
//
//   * WHOLE STRING ONLY. A colour inside a longer text is not one, and nothing is trimmed but the ends. A bare `RRGGBB` and a bare `0xRRGGBB` are rejected, because they match plain numbers and hashes.
//   * THE VALUE KEEPS WHAT sRGB CANNOT SHOW. `LuskoClipColor` holds CIE XYZ (D65), unclamped, so `LuskoClipColorConvert` can write a Display P3 colour back out as Display P3. `swatch` is the sRGB the
//     eye gets: out-of-gamut channels are clipped, which is what a swatch can draw and what `ColorSwatch` (upstream, sRGB only) is handed.
//   * THE SPELLINGS ARE THE ONES CODE AND DESIGN TOOLS WRITE. CSS (`lab(50% 40 59.5)`, `color(display-p3 1 0 0 / 0.5)`), the comma forms designers type (`cmyk(0%, 100%, 100%, 0%)`), and source code (`UIColor(red:green:blue:alpha:)`,
//     `Color(0xFF336699)`, `new THREE.Color(0xff8800)`).
//   * Where a spelling is ambiguous the choice is stated at the code: `cmyk(a, b, c, d)` with bare numbers reads them as 0 to 100, `device-cmyk(...)` as 0 to 1 (CSS), a bare channel of `hsb()`/`hwb()` as 0 to 100.

import Foundation

enum LuskoClipColorFamily: String, CaseIterable, Sendable {
    case hex, rgb, hsl, hsb, hwb, cmyk, lab, lch, oklab, oklch
    case srgb, srgbLinear = "srgb-linear", displayP3 = "display-p3", a98 = "a98-rgb", prophoto = "prophoto-rgb", rec2020
    case xyz, xyzD50 = "xyz-d50", xyzD65 = "xyz-d65"
    case swiftUI = "swiftui", android, uiColor = "uicolor", nsColor = "nscolor", threeJS = "threejs"

    /// What the menu and the settings list call it. Technical names, so not localised.
    var label: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        case .hsb: return "HSB"
        case .hwb: return "HWB"
        case .cmyk: return "CMYK"
        case .lab: return "Lab"
        case .lch: return "LCH"
        case .oklab: return "OKLab"
        case .oklch: return "OKLCH"
        case .srgb: return "sRGB"
        case .srgbLinear: return "sRGB Linear"
        case .displayP3: return "Display P3"
        case .a98: return "A98 RGB"
        case .prophoto: return "ProPhoto RGB"
        case .rec2020: return "Rec. 2020"
        case .xyz: return "XYZ"
        case .xyzD50: return "XYZ D50"
        case .xyzD65: return "XYZ D65"
        case .swiftUI: return "SwiftUI"
        case .android: return "Android / Compose / Flutter"
        case .uiColor: return "UIColor"
        case .nsColor: return "NSColor"
        case .threeJS: return "three.js"
        }
    }
}

/// A parsed colour: where it came from, and what it is, independent of any one space.
struct LuskoClipColor: Equatable, Sendable {
    var family: LuskoClipColorFamily
    /// CIE XYZ under D65, unclamped.
    var x: Double
    var y: Double
    var z: Double
    var alpha: Double

    var xyz: LuskoClipColorSpaces.Vector { (x, y, z) }

    /// The sRGB the swatch draws: channels outside the gamut are clipped.
    var swatch: ColorValue {
        let rgb = LuskoClipColorSpaces.RGB.srgb.components(of: xyz)
        func clip(_ v: Double) -> Double { min(max(v.isFinite ? v : 0, 0), 1) }
        return ColorValue(red: clip(rgb.0), green: clip(rgb.1), blue: clip(rgb.2), alpha: min(max(alpha, 0), 1))
    }
}

enum LuskoClipColorParser {
    /// Longer than any accepted form with generous spacing; the cap keeps a render from trimming or scanning a large entry.
    static let maxLength = 128

    /// The colour the whole text is, or nil.
    static func parse(_ text: String) -> LuskoClipColor? {
        guard text.utf8.count <= maxLength else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        // What `ColorValue` read before keeps its exact answer.
        if let old = ColorValue(text: value) {
            let family: LuskoClipColorFamily = value.hasPrefix("#") ? .hex : value.hasPrefix("rgb") ? .rgb : value.hasPrefix("hsl") ? .hsl : .swiftUI
            return make(family, srgb: (old.red, old.green, old.blue), alpha: old.alpha)
        }
        if value.hasPrefix("new ") { return threeJS(String(value.dropFirst(4))) }
        guard value.hasSuffix(")"), let open = value.firstIndex(of: "(") else { return nil }
        let name = String(value[..<open])
        let inner = String(value[value.index(after: open)..<value.index(before: value.endIndex)])
        switch name {
        case "hsb", "hsba", "hsv", "hsva": return hsb(inner)
        case "hwb": return hwb(inner)
        case "cmyk": return cmyk(inner, bareIsFraction: false)
        case "device-cmyk": return cmyk(inner, bareIsFraction: true)
        case "lab": return lab(inner)
        case "lch": return lch(inner)
        case "oklab": return oklab(inner)
        case "oklch": return oklch(inner)
        case "xyz": return css(inner, forcedSpace: "xyz")
        case "color": return color(inner)
        case "uicolor": return labelled(inner, family: .uiColor, alphaLabel: "alpha")
        case "nscolor": return labelled(inner, family: .nsColor, alphaLabel: "alpha")
        case "color.parsecolor", "color.rgb", "color.argb", "color.fromargb", "color.fromrgbo": return android(name: name, inner)
        default: return nil
        }
    }

    /// `color(...)` is CSS (`color(display-p3 1 0 0)`), SwiftUI (`Color(.sRGB, red: ...)`), Compose (`Color(red = 0.2f, ...)`) or an ARGB number (`Color(0xFF336699)`).
    private static func color(_ inner: String) -> LuskoClipColor? {
        let text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains(":") { return swiftUI(inner) }
        if text.hasPrefix("0x") { return androidHex(text.hasSuffix("l") ? String(text.dropLast()) : text, prefix: "0x") }
        if text.contains("=") { return compose(text) }
        return css(inner, forcedSpace: nil)
    }

    /// The sRGB swatch of a text that is a colour; what every surface that draws one asks for.
    static func swatch(_ text: String) -> ColorValue? { parse(text)?.swatch }

    // MARK: Building

    private static func make(_ family: LuskoClipColorFamily, space: LuskoClipColorSpaces.RGB, _ c: LuskoClipColorSpaces.Vector, alpha: Double) -> LuskoClipColor? {
        guard c.0.isFinite, c.1.isFinite, c.2.isFinite else { return nil }
        let xyz = space.xyz(c.0, c.1, c.2)
        return LuskoClipColor(family: family, x: xyz.0, y: xyz.1, z: xyz.2, alpha: alpha)
    }

    private static func make(_ family: LuskoClipColorFamily, srgb c: LuskoClipColorSpaces.Vector, alpha: Double) -> LuskoClipColor? {
        make(family, space: .srgb, c, alpha: alpha)
    }

    private static func make(_ family: LuskoClipColorFamily, xyz: LuskoClipColorSpaces.Vector, alpha: Double) -> LuskoClipColor? {
        guard xyz.0.isFinite, xyz.1.isFinite, xyz.2.isFinite else { return nil }
        return LuskoClipColor(family: family, x: xyz.0, y: xyz.1, z: xyz.2, alpha: alpha)
    }

    // MARK: Arguments

    private struct Argument {
        var value: Double
        var percent: Bool
    }

    /// The arguments of a CSS-style function: split on commas, spaces and the slash before the alpha. `none` is zero. `turn` and `deg` end a hue.
    private static func arguments(_ inner: String) -> [Argument]? {
        let parts = inner.split(whereSeparator: { $0 == "," || $0 == "/" || $0.isWhitespace })
        var out: [Argument] = []
        for part in parts {
            guard let argument = argument(String(part)) else { return nil }
            out.append(argument)
        }
        return out
    }

    private static func argument(_ text: String) -> Argument? {
        if text == "none" { return Argument(value: 0, percent: false) }
        if text.hasSuffix("%") {
            guard let v = number(String(text.dropLast())) else { return nil }
            return Argument(value: v, percent: true)
        }
        if text.hasSuffix("deg") { return number(String(text.dropLast(3))).map { Argument(value: $0, percent: false) } }
        if text.hasSuffix("turn") { return number(String(text.dropLast(4))).map { Argument(value: $0 * 360, percent: false) } }
        return number(text).map { Argument(value: $0, percent: false) }
    }

    private static func number(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// Opaque when absent; otherwise a 0...1 number or a percentage.
    private static func alpha(_ argument: Argument?) -> Double? {
        guard let argument else { return 1 }
        let value = argument.percent ? argument.value / 100 : argument.value
        return (0...1).contains(value) ? value : nil
    }

    /// A channel read as a fraction: a percentage is of `full`, a bare number is itself.
    private static func scaled(_ argument: Argument, full: Double) -> Double { argument.percent ? argument.value / 100 * full : argument.value }

    /// 0...100 as a fraction; a percent sign changes nothing.
    private static func hundred(_ argument: Argument) -> Double? {
        (0...100).contains(argument.value) ? argument.value / 100 : nil
    }

    // MARK: Functions

    private static func hsb(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let s = hundred(a[1]), let v = hundred(a[2]), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        return make(.hsb, srgb: LuskoClipColorSpaces.srgb(hue: a[0].value, saturation: s, brightness: v), alpha: alpha)
    }

    private static func hwb(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let w = hundred(a[1]), let k = hundred(a[2]), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        if w + k >= 1 {
            let gray = w / (w + k)
            return make(.hwb, srgb: (gray, gray, gray), alpha: alpha)
        }
        let pure = LuskoClipColorSpaces.srgb(hue: a[0].value, saturation: 1, brightness: 1)
        func mix(_ c: Double) -> Double { c * (1 - w - k) + w }
        return make(.hwb, srgb: (mix(pure.0), mix(pure.1), mix(pure.2)), alpha: alpha)
    }

    /// `cmyk(0%, 100%, 100%, 0%)`. Bare numbers are 0 to 100 here, which is how design tools write them, and 0 to 1 in `device-cmyk()`, which is what CSS says.
    private static func cmyk(_ inner: String, bareIsFraction: Bool) -> LuskoClipColor? {
        guard let a = arguments(inner), (4...5).contains(a.count), let alpha = alpha(a.count > 4 ? a[4] : nil) else { return nil }
        var channels: [Double] = []
        for argument in a.prefix(4) {
            let fraction = argument.percent || !bareIsFraction ? argument.value / 100 : argument.value
            guard (0...1).contains(fraction) else { return nil }
            channels.append(fraction)
        }
        let k = channels[3]
        return make(.cmyk, srgb: ((1 - channels[0]) * (1 - k), (1 - channels[1]) * (1 - k), (1 - channels[2]) * (1 - k)), alpha: alpha)
    }

    private static func lab(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        let l = scaled(a[0], full: 100), x = scaled(a[1], full: 125), y = scaled(a[2], full: 125)
        guard (0...100).contains(l), abs(x) <= 400, abs(y) <= 400 else { return nil }
        return make(.lab, xyz: LuskoClipColorSpaces.xyz(fromLab: (l, x, y)), alpha: alpha)
    }

    private static func lch(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        let l = scaled(a[0], full: 100), c = scaled(a[1], full: 150)
        guard (0...100).contains(l), (0...500).contains(c) else { return nil }
        let ab = LuskoClipColorSpaces.rectangular(c, a[2].value)
        return make(.lch, xyz: LuskoClipColorSpaces.xyz(fromLab: (l, ab.a, ab.b)), alpha: alpha)
    }

    private static func oklab(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        let l = scaled(a[0], full: 1), x = scaled(a[1], full: 0.4), y = scaled(a[2], full: 0.4)
        guard (0...1).contains(l), abs(x) <= 2, abs(y) <= 2 else { return nil }
        return make(.oklab, xyz: LuskoClipColorSpaces.xyz(fromOKLab: (l, x, y)), alpha: alpha)
    }

    private static func oklch(_ inner: String) -> LuskoClipColor? {
        guard let a = arguments(inner), (3...4).contains(a.count), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        let l = scaled(a[0], full: 1), c = scaled(a[1], full: 0.4)
        guard (0...1).contains(l), (0...2).contains(c) else { return nil }
        let ab = LuskoClipColorSpaces.rectangular(c, a[2].value)
        return make(.oklch, xyz: LuskoClipColorSpaces.xyz(fromOKLab: (l, ab.a, ab.b)), alpha: alpha)
    }

    /// `color(display-p3 1 0 0 / 0.5)` and the bare `xyz(x, y, z)`.
    private static func css(_ inner: String, forcedSpace: String?) -> LuskoClipColor? {
        var space = forcedSpace
        var rest = inner
        if space == nil {
            let trimmed = inner.drop(while: { $0.isWhitespace })
            guard let end = trimmed.firstIndex(where: { $0.isWhitespace || $0 == "," }) else { return nil }
            space = String(trimmed[..<end])
            rest = String(trimmed[end...])
        }
        guard let space, let a = arguments(rest), (3...4).contains(a.count), let alpha = alpha(a.count > 3 ? a[3] : nil) else { return nil }
        let rgbSpaces: [String: (LuskoClipColorFamily, LuskoClipColorSpaces.RGB)] = [
            "srgb": (.srgb, .srgb), "srgb-linear": (.srgbLinear, .srgbLinear), "display-p3": (.displayP3, .displayP3),
            "a98-rgb": (.a98, .a98), "prophoto-rgb": (.prophoto, .prophoto), "rec2020": (.rec2020, .rec2020),
        ]
        if let (family, rgb) = rgbSpaces[space] {
            let c = a.prefix(3).map { scaled($0, full: 1) }
            guard c.allSatisfy({ abs($0) <= 4 }) else { return nil }
            return make(family, space: rgb, (c[0], c[1], c[2]), alpha: alpha)
        }
        let c = a.prefix(3).map { $0.value }
        guard !a.prefix(3).contains(where: \.percent), c.allSatisfy({ abs($0) <= 4 }) else { return nil }
        switch space {
        case "xyz", "xyz-d65": return make(space == "xyz" ? .xyz : .xyzD65, xyz: (c[0], c[1], c[2]), alpha: alpha)
        case "xyz-d50": return make(.xyzD50, xyz: LuskoClipColorSpaces.multiply(LuskoClipColorSpaces.d50ToD65, (c[0], c[1], c[2])), alpha: alpha)
        default: return nil
        }
    }

    // MARK: Source code

    /// `label: value` or `label = value` pairs, split on commas. A leading `.sRGB`-style argument is returned as the space.
    private static func pairs(_ inner: String) -> (space: String?, pairs: [(label: String, value: String)])? {
        var parts = inner.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var space: String?
        if let first = parts.first, first.hasPrefix(".") { space = String(first.dropFirst()); parts.removeFirst() }
        var out: [(String, String)] = []
        for part in parts {
            let sides = part.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "=" })
            guard sides.count == 2 else { return nil }
            out.append((sides[0].trimmingCharacters(in: .whitespacesAndNewlines), sides[1].trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return (space, out)
    }

    /// A 0...1 channel, written with an optional `f` as Kotlin and Dart do.
    private static func fraction(_ text: String) -> Double? {
        let digits = text.hasSuffix("f") ? String(text.dropLast()) : text
        guard let v = number(digits), (0...1).contains(v) else { return nil }
        return v
    }

    /// `Color(.sRGB, red: 0.2, green: 0.4, blue: 0.6, opacity: 1)`, `Color(hue:saturation:brightness:opacity:)` and `Color(white:opacity:)`. The plain `Color(red:...)` is `ColorValue`'s.
    private static func swiftUI(_ inner: String) -> LuskoClipColor? {
        guard let parsed = pairs(inner) else { return nil }
        let space: LuskoClipColorSpaces.RGB
        switch parsed.space {
        case nil, "srgb": space = .srgb
        case "srgblinear": space = .srgbLinear
        case "displayp3": space = .displayP3
        default: return nil
        }
        return fromLabelled(.swiftUI, parsed.pairs, space: space, alphaLabel: "opacity")
    }

    /// `UIColor(red:green:blue:alpha:)`, `NSColor(srgbRed:...)`, `UIColor(displayP3Red:...)`, `UIColor(white:alpha:)`, `UIColor(hue:saturation:brightness:alpha:)`.
    private static func labelled(_ inner: String, family: LuskoClipColorFamily, alphaLabel: String) -> LuskoClipColor? {
        guard let parsed = pairs(inner), parsed.space == nil, let first = parsed.pairs.first?.label else { return nil }
        // `red:` on both is the device RGB space, which is sRGB for every Mac and iPhone display this reads for. Only the Display P3 initialiser says otherwise.
        let space: LuskoClipColorSpaces.RGB = first == "displayp3red" ? .displayP3 : .srgb
        return fromLabelled(family, parsed.pairs, space: space, alphaLabel: alphaLabel)
    }

    private static func fromLabelled(_ family: LuskoClipColorFamily, _ pairs: [(label: String, value: String)], space: LuskoClipColorSpaces.RGB, alphaLabel: String) -> LuskoClipColor? {
        let labels = pairs.map(\.label)
        func value(at i: Int) -> Double? { fraction(pairs[i].value) }
        func opacity(from index: Int) -> Double? {
            if pairs.count == index { return 1 }
            guard pairs.count == index + 1, pairs[index].label == alphaLabel else { return nil }
            return value(at: index)
        }
        let redLabels: Set = ["red", "srgbred", "calibratedred", "devicered", "displayp3red"]
        if labels.count >= 3, redLabels.contains(labels[0]), labels[1] == "green", labels[2] == "blue",
           let r = value(at: 0), let g = value(at: 1), let b = value(at: 2), let a = opacity(from: 3) {
            return make(family, space: space, (r, g, b), alpha: a)
        }
        if labels.count >= 3, labels[0] == "hue", labels[1] == "saturation", labels[2] == "brightness",
           let h = value(at: 0), let s = value(at: 1), let v = value(at: 2), let a = opacity(from: 3) {
            return make(family, srgb: LuskoClipColorSpaces.srgb(hue: h * 360, saturation: s, brightness: v), alpha: a)
        }
        if labels.count >= 1, ["white", "calibratedwhite", "devicewhite"].contains(labels[0]), let w = value(at: 0), let a = opacity(from: 1) {
            return make(family, space: space, (w, w, w), alpha: a)
        }
        return nil
    }

    /// `Color(0xFF336699)` (Compose and Flutter, alpha first), `Color(red = 0.2f, green = 0.4f, blue = 0.6f)`, `Color.parseColor("#336699")`, `Color.rgb(51, 102, 153)`,
    /// `Color.argb(255, 51, 102, 153)`, `Color.fromARGB(255, 51, 102, 153)` and `Color.fromRGBO(51, 102, 153, 1.0)`.
    private static func android(name: String, _ inner: String) -> LuskoClipColor? {
        let text = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "color.parsecolor" {
            let quote = text.first
            guard text.count >= 4, quote == "\"" || quote == "'", text.last == quote else { return nil }
            return androidHex(String(text.dropFirst().dropLast()), prefix: "#")
        }
        if text.contains("=") { return nil }
        let ints = text.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        func byte(_ v: Int?) -> Double? { v.flatMap { (0...255).contains($0) ? Double($0) / 255 : nil } }
        switch name {
        case "color.rgb":
            guard ints.count == 3, let r = byte(ints[0]), let g = byte(ints[1]), let b = byte(ints[2]) else { return nil }
            return make(.android, srgb: (r, g, b), alpha: 1)
        case "color.argb", "color.fromargb":
            guard ints.count == 4, let a = byte(ints[0]), let r = byte(ints[1]), let g = byte(ints[2]), let b = byte(ints[3]) else { return nil }
            return make(.android, srgb: (r, g, b), alpha: a)
        case "color.fromrgbo":
            let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 4, let r = Int(parts[0]).flatMap({ byte($0) }), let g = Int(parts[1]).flatMap({ byte($0) }), let b = Int(parts[2]).flatMap({ byte($0) }),
                  let a = number(parts[3]), (0...1).contains(a) else { return nil }
            return make(.android, srgb: (r, g, b), alpha: a)
        default: return nil
        }
    }

    /// `Color(red = 0.2f, green = 0.4f, blue = 0.6f, alpha = 1f)`, or the Int overload with 0 to 255.
    private static func compose(_ text: String) -> LuskoClipColor? {
        guard let parsed = pairs(text), parsed.space == nil, (3...4).contains(parsed.pairs.count) else { return nil }
        let expected = ["red", "green", "blue", "alpha"]
        var channels: [Double] = []
        for (pair, label) in zip(parsed.pairs, expected) {
            guard pair.label == label else { return nil }
            let isFloat = pair.value.hasSuffix("f") || pair.value.contains(".")
            if isFloat { guard let v = fraction(pair.value) else { return nil }; channels.append(v) } else {
                guard let n = Int(pair.value), label == "alpha" ? (0...1).contains(n) : (0...255).contains(n) else { return nil }
                channels.append(label == "alpha" ? Double(n) : Double(n) / 255)
            }
        }
        return make(.android, srgb: (channels[0], channels[1], channels[2]), alpha: channels.count > 3 ? channels[3] : 1)
    }

    /// 6 digits are opaque RGB, 8 are ARGB.
    private static func androidHex(_ digits: String, prefix: String) -> LuskoClipColor? {
        guard digits.hasPrefix(prefix) else { return nil }
        let hex = digits.dropFirst(prefix.count)
        guard [6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit), let n = UInt32(hex, radix: 16) else { return nil }
        let rgb = hex.count == 8 ? n & 0xFFFFFF : n
        let a = hex.count == 8 ? Double(n >> 24) / 255 : 1
        return make(.android, srgb: (Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255), alpha: a)
    }

    /// `new THREE.Color(0xff8800)`, `new THREE.Color("#ff8800")`, `new THREE.Color(1, 0.5, 0)`; `new Color(...)` too.
    private static func threeJS(_ rest: String) -> LuskoClipColor? {
        guard rest.hasSuffix(")") else { return nil }
        let body: String
        if rest.hasPrefix("three.color(") { body = String(rest.dropFirst(12).dropLast()) } else if rest.hasPrefix("color(") { body = String(rest.dropFirst(6).dropLast()) } else { return nil }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("0x") {
            let hex = text.dropFirst(2)
            guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let n = UInt32(hex, radix: 16) else { return nil }
            return make(.threeJS, srgb: (Double(n >> 16 & 0xFF) / 255, Double(n >> 8 & 0xFF) / 255, Double(n & 0xFF) / 255), alpha: 1)
        }
        if let quote = text.first, quote == "\"" || quote == "'", text.count >= 3, text.last == quote {
            guard let inner = ColorValue(text: String(text.dropFirst().dropLast())) else { return nil }
            return make(.threeJS, srgb: (inner.red, inner.green, inner.blue), alpha: inner.alpha)
        }
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3, let r = number(parts[0]), let g = number(parts[1]), let b = number(parts[2]), [r, g, b].allSatisfy({ (0...1).contains($0) }) else { return nil }
        return make(.threeJS, srgb: (r, g, b), alpha: 1)
    }
}
