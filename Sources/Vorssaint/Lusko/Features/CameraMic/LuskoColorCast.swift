// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. How far a frame is from neutral, in CIE Lab
// (docs/lusko/WPE-CAMERA-MIC.md §4.5 step 3). Pure.
//
// Two modes (owner decision Q3: keep both):
//
//   * NEUTRAL (gray-world). sRGB → linear → XYZ (D65) → Lab. Pixels with any
//     channel ≥ 250 (clipped) or luma < 20 (dark) are dropped, then the 50 %
//     of the remainder with the LOWEST chroma is kept — the near-neutral
//     surfaces. The cast is their mean a*, b*. Clipped highlights carry no
//     colour information (the channel that clipped lost it), and they are
//     often the lowest-chroma pixels in the frame, so letting them through
//     would make the estimate follow the lamp, not the scene (T10, M-E10).
//
//   * FACE. The mean Lab of the central 60 % of the largest face (Vision finds
//     the rectangle; that part is app-only). Skin is not neutral, so the cast
//     is the distance from a TARGET skin colour at the measured chroma: hue
//     angle h_ab = `skinHueTarget` (55° by default — a named assumption, to be
//     calibrated on the owner in live phase L7 and stored as a preference,
//     `LuskoCameraMicKeys.skinHueTarget`).
//
// Both modes return the same thing — a cast (a*, b*) that is zero when the
// frame looks right — so the tuner drives one quantity whichever mode ran.

import Foundation

/// One BGRA8 frame (kCVPixelFormatType_32BGRA), row-major.
struct LuskoFrame: Equatable, Sendable {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    let pixels: [UInt8]

    init(width: Int, height: Int, bytesPerRow: Int? = nil, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow ?? width * 4
        self.pixels = pixels
    }

    /// A uniform frame of one colour, for tests and placeholders.
    static func solid(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8) -> LuskoFrame {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            pixels[index * 4] = blue
            pixels[index * 4 + 1] = green
            pixels[index * 4 + 2] = red
        }
        return LuskoFrame(width: width, height: height, pixels: pixels)
    }

    /// (r, g, b) at (x, y).
    func rgb(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let offset = y * bytesPerRow + x * 4
        return (pixels[offset + 2], pixels[offset + 1], pixels[offset])
    }
}

/// A rectangle in normalised frame coordinates, origin TOP-left.
struct LuskoNormalizedRect: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    /// The central `fraction` of this rectangle (0.6 for the face's middle 60 %).
    func centered(_ fraction: Double) -> LuskoNormalizedRect {
        let w = width * fraction, h = height * fraction
        return LuskoNormalizedRect(x: x + (width - w) / 2, y: y + (height - h) / 2, width: w, height: h)
    }
}

struct LuskoLab: Equatable, Sendable {
    var l: Double
    var a: Double
    var b: Double

    var chroma: Double { (a * a + b * b).squareRoot() }
    /// h_ab in degrees, 0..<360.
    var hueDegrees: Double {
        let h = atan2(b, a) * 180 / .pi
        return h < 0 ? h + 360 : h
    }
}

enum LuskoColorCastMode: String, CaseIterable, Sendable {
    /// Gray-world over the near-neutral pixels. The default.
    case neutral
    /// The largest face, against the calibrated skin hue.
    case face
}

struct LuskoColorCast: Equatable, Sendable {
    /// What to drive toward zero. For `.neutral` this is the mean a*, b*; for
    /// `.face`, the face's a*, b* minus the target skin colour.
    var a: Double
    var b: Double
    /// The mean Lab the cast was computed from.
    var measured: LuskoLab
    /// The mode that actually ran. `.neutral` when face mode found no face.
    var mode: LuskoColorCastMode
    /// True when face mode was asked for and fell back to neutral.
    var fellBack: Bool
    var sampleCount: Int

    /// ΔE in the cast plane: √(a² + b²).
    var magnitude: Double { (a * a + b * b).squareRoot() }

    enum Direction: Equatable, Sendable {
        /// The frame is warm (b* > 0): a camera's WB-temperature setting is the
        /// illuminant it ASSUMES, so assuming a warmer light (lower K) cools the
        /// image. A UI hint only — the tuner learns the real slope by probing.
        case lowerKelvin
        case raiseKelvin
        case neutral
    }

    var direction: Direction {
        if b > Self.neutralBand { return .lowerKelvin }
        if b < -Self.neutralBand { return .raiseKelvin }
        return .neutral
    }

    static let neutralBand = 1.0
}

enum LuskoColorCastEstimator {
    // MARK: Constants (§4.5 step 3)

    /// Any channel at or above this is clipped and carries no colour.
    static let clipLevel: UInt8 = 250
    /// Rec. 709 luma below this (0–255 scale) is too dark to trust.
    static let darkLuma = 20.0
    /// The share of surviving pixels, lowest chroma first, that gray-world keeps.
    static let neutralShare = 0.5
    /// The central share of the face rectangle face mode reads.
    static let faceCenterFraction = 0.6
    /// The starting skin hue angle (Q3). The live value is a preference.
    static let defaultSkinHueTarget = 55.0
    /// At most this many pixels are converted per frame; larger frames are
    /// sampled on a regular grid, which is plenty for a mean.
    static let maxSamples = 40_000

    // MARK: Colour science

    static func linear(_ channel: UInt8) -> Double {
        let c = Double(channel) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// sRGB (8-bit) → CIE Lab under D65.
    static func lab(red: UInt8, green: UInt8, blue: UInt8) -> LuskoLab {
        let r = linear(red), g = linear(green), b = linear(blue)
        let x = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z = 0.0193339 * r + 0.1191920 * g + 0.9503041 * b
        func f(_ t: Double) -> Double {
            t > 216.0 / 24389.0 ? cbrt(t) : (24389.0 / 27.0 * t + 16) / 116
        }
        let fx = f(x / 0.95047), fy = f(y / 1.0), fz = f(z / 1.08883)
        return LuskoLab(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    static func isUsable(red: UInt8, green: UInt8, blue: UInt8) -> Bool {
        if red >= clipLevel || green >= clipLevel || blue >= clipLevel { return false }
        let luma = 0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)
        return luma >= darkLuma
    }

    // MARK: Measurement

    /// The cast of `frame`. `face` is the largest face's rectangle when face
    /// mode was asked for and Vision found one; nil falls back to neutral.
    static func measure(_ frame: LuskoFrame, mode: LuskoColorCastMode,
                        face: LuskoNormalizedRect? = nil,
                        skinHueTarget: Double = defaultSkinHueTarget) -> LuskoColorCast? {
        if mode == .face, let face {
            return faceCast(frame, region: face.centered(faceCenterFraction), skinHueTarget: skinHueTarget)
        }
        guard var cast = neutralCast(frame) else { return nil }
        cast.fellBack = mode == .face
        return cast
    }

    static func neutralCast(_ frame: LuskoFrame) -> LuskoColorCast? {
        let samples = usableSamples(frame, region: nil)
        guard !samples.isEmpty else { return nil }
        let keep = max(1, Int((Double(samples.count) * neutralShare).rounded()))
        let neutral = samples.sorted { $0.chroma < $1.chroma }.prefix(keep)
        let mean = average(neutral)
        return LuskoColorCast(a: mean.a, b: mean.b, measured: mean, mode: .neutral,
                              fellBack: false, sampleCount: neutral.count)
    }

    static func faceCast(_ frame: LuskoFrame, region: LuskoNormalizedRect,
                         skinHueTarget: Double) -> LuskoColorCast? {
        let samples = usableSamples(frame, region: region)
        guard !samples.isEmpty else { return nil }
        let mean = average(samples[...])
        let target = skinTarget(chroma: mean.chroma, hueDegrees: skinHueTarget)
        return LuskoColorCast(a: mean.a - target.a, b: mean.b - target.b, measured: mean,
                              mode: .face, fellBack: false, sampleCount: samples.count)
    }

    /// The skin colour the face should have: the measured chroma at the
    /// target hue angle.
    static func skinTarget(chroma: Double, hueDegrees: Double) -> (a: Double, b: Double) {
        let radians = hueDegrees * .pi / 180
        return (chroma * cos(radians), chroma * sin(radians))
    }

    private static func usableSamples(_ frame: LuskoFrame, region: LuskoNormalizedRect?) -> [LuskoLab] {
        guard frame.width > 0, frame.height > 0,
              frame.pixels.count >= frame.bytesPerRow * (frame.height - 1) + frame.width * 4 else { return [] }
        var x0 = 0, y0 = 0, x1 = frame.width, y1 = frame.height
        if let region {
            x0 = max(0, Int((region.x * Double(frame.width)).rounded(.down)))
            y0 = max(0, Int((region.y * Double(frame.height)).rounded(.down)))
            x1 = min(frame.width, Int(((region.x + region.width) * Double(frame.width)).rounded(.up)))
            y1 = min(frame.height, Int(((region.y + region.height) * Double(frame.height)).rounded(.up)))
            guard x1 > x0, y1 > y0 else { return [] }
        }
        let area = (x1 - x0) * (y1 - y0)
        let stride = max(1, Int((Double(area) / Double(maxSamples)).squareRoot().rounded(.up)))
        var out: [LuskoLab] = []
        out.reserveCapacity(min(area, maxSamples))
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let (r, g, b) = frame.rgb(x, y)
                if isUsable(red: r, green: g, blue: b) { out.append(lab(red: r, green: g, blue: b)) }
                x += stride
            }
            y += stride
        }
        return out
    }

    private static func average(_ samples: ArraySlice<LuskoLab>) -> LuskoLab {
        var l = 0.0, a = 0.0, b = 0.0
        for sample in samples { l += sample.l; a += sample.a; b += sample.b }
        let n = Double(max(1, samples.count))
        return LuskoLab(l: l / n, a: a / n, b: b / n)
    }
}
