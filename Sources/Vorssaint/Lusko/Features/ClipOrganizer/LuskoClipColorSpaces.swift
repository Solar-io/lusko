// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, G45). The colour spaces the parser reads and the converter writes. PURE, TEST-LINKED.
//
// Every colour is held as CIE XYZ under D65, unclamped, so a wide-gamut value keeps what sRGB cannot show and converting it back out loses nothing. The matrices and transfer
// functions are the CSS Color Module Level 4 ones (the sample code in §10 and §17 of that specification); only the forward matrices are written here, and the inverses are
// computed once from them so the two directions cannot drift apart.

import Foundation

enum LuskoClipColorSpaces {
    typealias Vector = (Double, Double, Double)
    typealias Matrix = [[Double]]

    static func multiply(_ m: Matrix, _ v: Vector) -> Vector {
        (m[0][0] * v.0 + m[0][1] * v.1 + m[0][2] * v.2,
         m[1][0] * v.0 + m[1][1] * v.1 + m[1][2] * v.2,
         m[2][0] * v.0 + m[2][1] * v.1 + m[2][2] * v.2)
    }

    /// The inverse of a 3x3 by cofactors. The matrices here are all well conditioned.
    static func inverse(_ m: Matrix) -> Matrix {
        let a = m[0][0], b = m[0][1], c = m[0][2], d = m[1][0], e = m[1][1], f = m[1][2], g = m[2][0], h = m[2][1], i = m[2][2]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        return [[(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det],
                [(f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det],
                [(d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]]
    }

    // MARK: RGB spaces

    enum RGB: CaseIterable {
        case srgb, srgbLinear, displayP3, a98, prophoto, rec2020

        /// Linear light of this space to XYZ D65.
        var toXYZ: Matrix {
            switch self {
            case .srgb, .srgbLinear:
                return [[0.41239079926595934, 0.357584339383878, 0.1804807884018343],
                        [0.21263900587151027, 0.715168678767756, 0.07219231536073371],
                        [0.01933081871559182, 0.11919477979462598, 0.9505321522496607]]
            case .displayP3:
                return [[0.4865709486482162, 0.26566769316909306, 0.1982172852343625],
                        [0.2289745640697488, 0.6917385218365064, 0.079286914093745],
                        [0.0, 0.04511338185890264, 1.043944368900976]]
            case .a98:
                return [[0.5766690429101305, 0.1855582379065463, 0.1882286462349947],
                        [0.29734497525053605, 0.6273635662554661, 0.0752914584939978],
                        [0.02703136138641234, 0.07068885253582723, 0.9913375368376388]]
            case .prophoto:
                // ProPhoto is natively D50, so its matrix is followed by the Bradford adaptation to D65.
                let native: Matrix = [[0.7977604896723027, 0.13518583717574031, 0.0313493495815248],
                                      [0.2880711282292934, 0.7118432178101014, 0.00008565396060525902],
                                      [0.0, 0.0, 0.8251046025104601]]
                return LuskoClipColorSpaces.product(LuskoClipColorSpaces.d50ToD65, native)
            case .rec2020:
                return [[0.6369580483012914, 0.14461690358620832, 0.1688809751641721],
                        [0.2627002120112671, 0.6779980715188708, 0.05930171646986196],
                        [0.0, 0.028072693049087428, 1.060985057710791]]
            }
        }

        /// A value of this space to linear light.
        func decode(_ v: Double) -> Double {
            let magnitude = abs(v)
            let sign: Double = v < 0 ? -1 : 1
            switch self {
            case .srgbLinear:
                return v
            case .srgb, .displayP3:
                return magnitude <= 0.04045 ? v / 12.92 : sign * pow((magnitude + 0.055) / 1.055, 2.4)
            case .a98:
                return sign * pow(magnitude, 563.0 / 256.0)
            case .prophoto:
                return magnitude <= 16.0 / 512.0 ? v / 16 : sign * pow(magnitude, 1.8)
            case .rec2020:
                let alpha = 1.09929682680944, beta = 0.018053968510807
                return magnitude < beta * 4.5 ? v / 4.5 : sign * pow((magnitude + alpha - 1) / alpha, 1 / 0.45)
            }
        }

        /// Linear light to a value of this space.
        func encode(_ v: Double) -> Double {
            let magnitude = abs(v)
            let sign: Double = v < 0 ? -1 : 1
            switch self {
            case .srgbLinear:
                return v
            case .srgb, .displayP3:
                return magnitude <= 0.0031308 ? 12.92 * v : sign * (1.055 * pow(magnitude, 1 / 2.4) - 0.055)
            case .a98:
                return sign * pow(magnitude, 256.0 / 563.0)
            case .prophoto:
                return magnitude >= 1.0 / 512.0 ? sign * pow(magnitude, 1 / 1.8) : 16 * v
            case .rec2020:
                let alpha = 1.09929682680944, beta = 0.018053968510807
                return magnitude >= beta ? sign * (alpha * pow(magnitude, 0.45) - (alpha - 1)) : 4.5 * v
            }
        }

        func xyz(_ r: Double, _ g: Double, _ b: Double) -> Vector {
            LuskoClipColorSpaces.multiply(toXYZ, (decode(r), decode(g), decode(b)))
        }

        func components(of xyz: Vector) -> Vector {
            let linear = LuskoClipColorSpaces.multiply(LuskoClipColorSpaces.inversesByCase[self]!, xyz)
            return (encode(linear.0), encode(linear.1), encode(linear.2))
        }
    }

    static func product(_ a: Matrix, _ b: Matrix) -> Matrix {
        (0..<3).map { row in (0..<3).map { column in (0..<3).reduce(0) { $0 + a[row][$1] * b[$1][column] } } }
    }

    private static let inversesByCase: [RGB: Matrix] = Dictionary(uniqueKeysWithValues: RGB.allCases.map { ($0, inverse($0.toXYZ)) })

    // MARK: White points

    /// The Bradford adaptation between D65 and D50, as CSS Color 4 gives it.
    static let d65ToD50: Matrix = [[1.0479297925449969, 0.022946870601609652, -0.05019226628920524],
                                   [0.02962780877005599, 0.9904344267538799, -0.017073799063418826],
                                   [-0.009243040646204504, 0.015055191490298152, 0.7518742814281371]]
    static let d50ToD65: Matrix = [[0.955473421488075, -0.02309845494876471, 0.06325924320057072],
                                   [-0.0283697093338637, 1.0099953980813041, 0.021041441191917323],
                                   [0.012314014864481998, -0.020507649298898964, 1.330365926242124]]
    /// D50 reference white, from its chromaticity (0.3457, 0.3585).
    static let d50White: Vector = (0.3457 / 0.3585, 1, (1 - 0.3457 - 0.3585) / 0.3585)

    // MARK: CIE Lab (D50) and LCH

    private static let epsilon = 216.0 / 24389.0
    private static let kappa = 24389.0 / 27.0

    static func lab(fromXYZ xyz: Vector) -> Vector {
        let d50 = multiply(d65ToD50, xyz)
        func f(_ t: Double) -> Double { t > epsilon ? cbrt(t) : (kappa * t + 16) / 116 }
        let fx = f(d50.0 / d50White.0), fy = f(d50.1 / d50White.1), fz = f(d50.2 / d50White.2)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    static func xyz(fromLab lab: Vector) -> Vector {
        let fy = (lab.0 + 16) / 116
        let fx = lab.1 / 500 + fy
        let fz = fy - lab.2 / 200
        func inverse(_ t: Double) -> Double { t * t * t > epsilon ? t * t * t : (116 * t - 16) / kappa }
        let x = inverse(fx) * d50White.0
        let y = (lab.0 > kappa * epsilon ? pow((lab.0 + 16) / 116, 3) : lab.0 / kappa) * d50White.1
        let z = inverse(fz) * d50White.2
        return multiply(d50ToD65, (x, y, z))
    }

    static func polar(_ a: Double, _ b: Double) -> (chroma: Double, hue: Double) {
        let chroma = (a * a + b * b).squareRoot()
        var hue = atan2(b, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        return (chroma, chroma < 1e-9 ? 0 : hue)
    }

    static func rectangular(_ chroma: Double, _ hue: Double) -> (a: Double, b: Double) {
        let radians = hue * .pi / 180
        return (chroma * cos(radians), chroma * sin(radians))
    }

    // MARK: OKLab

    private static let xyzToLMS: Matrix = [[0.8190224379967030, 0.3619062600528904, -0.1288737815209879],
                                           [0.0329836539323885, 0.9292868615863434, 0.0361446663506424],
                                           [0.0481771893596242, 0.2642395317527308, 0.6335478284694309]]
    private static let lmsToOKLab: Matrix = [[0.2104542683093140, 0.7936177747023054, -0.0040720430116193],
                                             [1.9779985324311684, -2.4285922420485799, 0.4505937096174110],
                                             [0.0259040424655478, 0.7827717124575296, -0.8086757549230774]]
    private static let lmsToXYZ = inverse(xyzToLMS)
    private static let okLabToLMS = inverse(lmsToOKLab)

    static func okLab(fromXYZ xyz: Vector) -> Vector {
        let lms = multiply(xyzToLMS, xyz)
        return multiply(lmsToOKLab, (cbrt(lms.0), cbrt(lms.1), cbrt(lms.2)))
    }

    static func xyz(fromOKLab lab: Vector) -> Vector {
        let lms = multiply(okLabToLMS, lab)
        return multiply(lmsToXYZ, (lms.0 * lms.0 * lms.0, lms.1 * lms.1 * lms.1, lms.2 * lms.2 * lms.2))
    }

    // MARK: HSB, HWB, CMYK, through sRGB

    static func srgb(hue: Double, saturation s: Double, brightness v: Double) -> Vector {
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 60
        let chroma = v * s
        let x = chroma * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = v - chroma
        let base: Vector
        switch Int(h) {
        case 0: base = (chroma, x, 0)
        case 1: base = (x, chroma, 0)
        case 2: base = (0, chroma, x)
        case 3: base = (0, x, chroma)
        case 4: base = (x, 0, chroma)
        default: base = (chroma, 0, x)
        }
        return (base.0 + m, base.1 + m, base.2 + m)
    }

    /// Hue in degrees, saturation and brightness as 0...1, of sRGB components already in range.
    static func hsb(red r: Double, green g: Double, blue b: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let top = max(r, g, b), bottom = min(r, g, b), delta = top - bottom
        guard delta > 1e-9 else { return (0, 0, top) }
        var hue: Double
        if top == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) } else if top == g { hue = (b - r) / delta + 2 } else { hue = (r - g) / delta + 4 }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, delta / top, top)
    }
}
