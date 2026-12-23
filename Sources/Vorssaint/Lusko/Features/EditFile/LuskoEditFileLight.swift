// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's light, colour and filters: one setting, always worked out from the untouched pixels, so moving a slider again
// never adds to what it did before. TEST-LINKED (Core Image only, on this Mac).
//
// Everything runs on the stored values as they are, in the picture's own colour space, so a wide-colour photo stays one. What
// has a reach in pixels (sharpness, noise) is measured in `unit`, the picture's pixels per pixel of the small version shown
// while a slider moves, so both look the same.

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A ready-made look, at full strength what its thumbnail shows.
enum LuskoEditFileLook: String, CaseIterable, Equatable, Sendable {
    case none, vivid, warm, cool, faded, mono, boldMono, sepia, film
}

/// Every slider under Light and color, and the filter. 0 is unchanged everywhere.
struct LuskoEditFileLight: Equatable, Sendable {
    // -1 to 1.
    var brightness: Double = 0 { didSet { brightness = Self.kept(brightness) } }
    var contrast: Double = 0 { didSet { contrast = Self.kept(contrast) } }
    var highlights: Double = 0 { didSet { highlights = Self.kept(highlights) } }
    var shadows: Double = 0 { didSet { shadows = Self.kept(shadows) } }
    /// Blue to amber.
    var warmth: Double = 0 { didSet { warmth = Self.kept(warmth) } }
    /// Green to pink.
    var tint: Double = 0 { didSet { tint = Self.kept(tint) } }
    /// -1 is black and white.
    var color: Double = 0 { didSet { color = Self.kept(color) } }
    // 0 to 1.
    var sharpness: Double = 0 { didSet { sharpness = Self.kept(sharpness, from: 0) } }
    var smoothing: Double = 0 { didSet { smoothing = Self.kept(smoothing, from: 0) } }
    var vignette: Double = 0 { didSet { vignette = Self.kept(vignette, from: 0) } }

    var look = LuskoEditFileLook.none
    /// How much of the look shows, 0 to 1. Means nothing without one.
    var lookStrength: Double = 1 { didSet { lookStrength = Self.kept(lookStrength, from: 0) } }

    init(brightness: Double = 0, contrast: Double = 0) {
        self.brightness = Self.kept(brightness)
        self.contrast = Self.kept(contrast)
    }

    private static func kept(_ value: Double, from least: Double = -1) -> Double {
        value.isFinite ? min(max(value, least), 1) : 0
    }

    /// The sliders alone.
    var hasNeutralSliders: Bool {
        [brightness, contrast, highlights, shadows, warmth, tint, color, sharpness, smoothing, vignette].allSatisfy { $0 == 0 }
    }

    var isNeutral: Bool { hasNeutralSliders && (look == .none || lookStrength == 0) }

    /// The same filter with every slider back at 0.
    var withNeutralSliders: LuskoEditFileLight {
        var plain = LuskoEditFileLight()
        (plain.look, plain.lookStrength) = (look, lookStrength)
        return plain
    }

    /// The same sliders under another filter, at full strength.
    func with(_ look: LuskoEditFileLook) -> LuskoEditFileLight {
        var changed = self
        (changed.look, changed.lookStrength) = (look, 1)
        return changed
    }
}

extension LuskoEditFilePicture {
    /// The longest side of the version shown while a slider moves.
    static let previewSide = 1600

    /// Pixels of `image` per pixel of its preview.
    static func detailUnit(of image: CGImage) -> Double {
        max(1, Double(max(image.width, image.height)) / Double(previewSide))
    }

    static func lit(_ image: CGImage, _ light: LuskoEditFileLight, unit: Double? = nil) -> CGImage? {
        guard !light.isNeutral else { return image }
        let unit = unit ?? detailUnit(of: image)
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var output = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
        if light.smoothing > 0 { output = smoothed(output, light.smoothing, unit: unit, in: extent) }
        if light.warmth != 0 || light.tint != 0 {
            // Red against blue, green against both, as a camera's white balance does it.
            let (warmth, tint) = (light.warmth, light.tint)
            output = scaled(output, red: 1 + 0.16 * warmth + 0.05 * tint, green: 1 + 0.02 * warmth - 0.12 * tint,
                            blue: 1 - 0.24 * warmth + 0.05 * tint)
        }
        if light.brightness != 0 {
            // A curve through black and white, so brightening never washes out a black or burns a white.
            let filter = CIFilter.gammaAdjust()
            filter.inputImage = output
            filter.power = Float(pow(2, -light.brightness * 1.1))
            output = filter.outputImage ?? output
        }
        if light.contrast != 0 {
            output = controlled(output, contrast: light.contrast > 0 ? 1 + light.contrast * 0.8 : 1 + light.contrast * 0.6)
        }
        if light.shadows != 0 || light.highlights != 0 {
            // x + s·x(1-x)² + h·x²(1-x): the first bulge peaks in the dark third, the second in the bright one, and black,
            // white and the order of the tones stay as they are.
            let s = light.shadows * (light.shadows > 0 ? 1.4 : 1), h = light.highlights * (light.highlights > 0 ? 1 : 1.4)
            output = curved(output, [0, 1 + s, h - 2 * s, s - h])
        }
        if light.color != 0 { output = controlled(output, saturation: light.color > 0 ? 1 + light.color * 0.9 : 1 + light.color) }
        if light.look != .none, light.lookStrength > 0 {
            let filter = CIFilter.mix()
            filter.inputImage = looking(output, light.look)
            filter.backgroundImage = output
            filter.amount = Float(light.lookStrength)
            output = filter.outputImage ?? output
        }
        if light.sharpness > 0 {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = output.clampedToExtent()
            filter.sharpness = Float(light.sharpness * 1.4)
            filter.radius = Float(1.6 * unit)
            output = filter.outputImage?.cropped(to: extent) ?? output
        }
        if light.vignette > 0 { output = vignetted(output, light.vignette, in: extent) }
        return rendered(output, like: image, plainContext)
    }

    // MARK: Pieces

    private static func scaled(_ input: CIImage, red: Double, green: Double, blue: Double) -> CIImage {
        mixed(input, [red, 0, 0], [0, green, 0], [0, 0, blue])
    }

    /// Each new channel as shares of the old red, green and blue.
    private static func mixed(_ input: CIImage, _ red: [Double], _ green: [Double], _ blue: [Double]) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = input
        filter.rVector = CIVector(x: red[0], y: red[1], z: red[2], w: 0)
        filter.gVector = CIVector(x: green[0], y: green[1], z: green[2], w: 0)
        filter.bVector = CIVector(x: blue[0], y: blue[1], z: blue[2], w: 0)
        return filter.outputImage ?? input
    }

    private static func controlled(_ input: CIImage, contrast: Double = 1, saturation: Double = 1) -> CIImage {
        let filter = CIFilter.colorControls()
        filter.inputImage = input
        filter.brightness = 0
        filter.saturation = Float(saturation)
        filter.contrast = Float(contrast)
        return filter.outputImage ?? input
    }

    /// a + bx + cx² + dx³ on all three channels, or on each its own.
    private static func curved(_ input: CIImage, _ red: [Double], _ green: [Double]? = nil, _ blue: [Double]? = nil) -> CIImage {
        func vector(_ c: [Double]) -> CIVector { CIVector(x: c[0], y: c[1], z: c[2], w: c[3]) }
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = input
        let filter = CIFilter.colorPolynomial()
        filter.inputImage = clamp.outputImage ?? input
        filter.redCoefficients = vector(red)
        filter.greenCoefficients = vector(green ?? red)
        filter.blueCoefficients = vector(blue ?? red)
        filter.alphaCoefficients = CIVector(x: 0, y: 1, z: 0, w: 0)
        return filter.outputImage ?? input
    }

    /// The dark and bright bulges of the shadows and highlights sliders, from `black` up to `white`.
    private static func tone(shadows s: Double = 0, highlights h: Double = 0, black: Double = 0, white: Double = 1) -> [Double] {
        let range = white - black
        return [black, range * (1 + s), range * (h - 2 * s), range * (s - h)]
    }

    private static func looking(_ input: CIImage, _ look: LuskoEditFileLook) -> CIImage {
        switch look {
        case .none:
            return input
        case .vivid:
            let filter = CIFilter.vibrance()
            filter.inputImage = curved(input, tone(shadows: -0.25, highlights: 0.35))
            filter.amount = 0.45
            return controlled(filter.outputImage ?? input, saturation: 1.1)
        case .warm:
            return curved(controlled(input, saturation: 1.05), tone(shadows: 0.15, highlights: 0.45, black: 0.015), tone(shadows: 0.05, highlights: 0.05),
                          tone(shadows: -0.15, highlights: -0.4, white: 0.92))
        case .cool:
            return curved(controlled(input, saturation: 0.92), tone(shadows: -0.15, highlights: -0.35, white: 0.96),
                          tone(highlights: 0.05), tone(shadows: 0.35, highlights: 0.2, black: 0.02))
        case .faded:
            return curved(controlled(input, saturation: 0.72), tone(shadows: 0.15, highlights: 0.1, black: 0.11, white: 0.97),
                          tone(shadows: 0.1, highlights: 0.1, black: 0.11, white: 0.96), tone(shadows: 0.1, highlights: 0.05, black: 0.125, white: 0.93))
        case .mono:
            // More red than the eye's own balance, which is kinder to skin and darkens a blue sky.
            return mixed(input, [0.38, 0.52, 0.10], [0.38, 0.52, 0.10], [0.38, 0.52, 0.10])
        case .boldMono:
            return curved(mixed(input, [0.46, 0.46, 0.08], [0.46, 0.46, 0.08], [0.46, 0.46, 0.08]), tone(shadows: -0.6, highlights: 0.8))
        case .sepia:
            return curved(mixed(input, [0.34, 0.56, 0.10], [0.34, 0.56, 0.10], [0.34, 0.56, 0.10]),
                          tone(shadows: 0.45, highlights: 0.4, black: 0.05), tone(shadows: 0.1, highlights: 0.2, black: 0.03, white: 0.95),
                          tone(shadows: -0.3, highlights: -0.1, black: 0.02, white: 0.82))
        case .film:
            // Soft blacks that lean to teal, bright parts that lean to amber.
            return curved(controlled(input, saturation: 0.88), tone(shadows: -0.45, highlights: 0.4, black: 0.045, white: 0.99),
                          tone(shadows: -0.25, highlights: 0.25, black: 0.06, white: 0.965), tone(shadows: -0.1, highlights: -0.05, black: 0.085, white: 0.89))
        }
    }

    /// Smooths where the picture is only noisy, and leaves edges: a soft copy is laid over the parts that differ little from it.
    private static func smoothed(_ input: CIImage, _ amount: Double, unit: Double, in extent: CGRect) -> CIImage {
        func soft(_ image: CIImage, _ radius: Double) -> CIImage {
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = image.clampedToExtent()
            filter.radius = Float(radius)
            return filter.outputImage?.cropped(to: extent) ?? image
        }
        let blurred = soft(input, (0.7 + amount) * unit)
        let difference = CIFilter.colorAbsoluteDifference()
        difference.inputImage = input
        difference.inputImage2 = blurred
        let largest = CIFilter.maximumComponent()
        largest.inputImage = difference.outputImage
        guard let step = largest.outputImage else { return input }
        // White, all soft, up to `quiet`; black, untouched, from twice that.
        let quiet = 0.015 + 0.045 * amount
        let edges = CIFilter.colorMatrix()
        edges.inputImage = soft(step, 1.2 * unit)
        let slope = -1 / quiet
        edges.rVector = CIVector(x: slope, y: 0, z: 0, w: 0)
        edges.gVector = CIVector(x: slope, y: 0, z: 0, w: 0)
        edges.bVector = CIVector(x: slope, y: 0, z: 0, w: 0)
        edges.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        edges.biasVector = CIVector(x: 2, y: 2, z: 2, w: 1)
        let mask = CIFilter.colorClamp()
        mask.inputImage = edges.outputImage
        mask.maxComponents = CIVector(x: min(1, 0.4 + amount), y: min(1, 0.4 + amount), z: min(1, 0.4 + amount), w: 1)
        let filter = CIFilter.blendWithRedMask()
        filter.inputImage = blurred
        filter.backgroundImage = input
        filter.maskImage = mask.outputImage
        return filter.outputImage?.cropped(to: extent) ?? input
    }

    /// Darker towards the corners, in the picture's own shape.
    private static func vignetted(_ input: CIImage, _ amount: Double, in extent: CGRect) -> CIImage {
        let side: CGFloat = 1000
        let gradient = CIFilter.radialGradient()
        gradient.center = .zero
        // The corners are at √2 of the way to the sides.
        gradient.radius0 = Float(side * 0.45)
        gradient.radius1 = Float(side * 1.55)
        gradient.color0 = .white
        gradient.color1 = CIColor(red: 1 - 0.95 * amount, green: 1 - 0.95 * amount, blue: 1 - 0.95 * amount)
        guard let shade = gradient.outputImage?
            .transformed(by: CGAffineTransform(scaleX: extent.width / 2 / side, y: extent.height / 2 / side))
            .transformed(by: CGAffineTransform(translationX: extent.midX, y: extent.midY)).cropped(to: extent) else { return input }
        let filter = CIFilter.multiplyCompositing()
        filter.inputImage = shade
        filter.backgroundImage = input
        return filter.outputImage ?? input
    }
}
