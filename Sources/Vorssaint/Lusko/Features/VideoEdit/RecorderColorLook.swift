// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The video editor's colour: four sliders for the whole video, and the one-click Improve that sets them from a few frames.
// The sliders do what Edit File's do to a photo, on the same stored sRGB values. TEST-LINKED.

import AVFoundation
import CoreImage
import Foundation

/// -1 to 1 each; 0 is unchanged.
struct RecorderColorLook: Codable, Equatable, Sendable {
    var brightness: Double = 0 { didSet { brightness = Self.kept(brightness) } }
    var contrast: Double = 0 { didSet { contrast = Self.kept(contrast) } }
    var saturation: Double = 0 { didSet { saturation = Self.kept(saturation) } }
    /// Blue to amber.
    var warmth: Double = 0 { didSet { warmth = Self.kept(warmth) } }

    init(brightness: Double = 0, contrast: Double = 0, saturation: Double = 0, warmth: Double = 0) {
        self.brightness = Self.kept(brightness)
        self.contrast = Self.kept(contrast)
        self.saturation = Self.kept(saturation)
        self.warmth = Self.kept(warmth)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys) throws -> Double { try container.decodeIfPresent(Double.self, forKey: key) ?? 0 }
        self.init(brightness: try read(.brightness), contrast: try read(.contrast),
                  saturation: try read(.saturation), warmth: try read(.warmth))
    }

    private static func kept(_ value: Double) -> Double { value.isFinite ? min(max(value, -1), 1) : 0 }

    var isNeutral: Bool { brightness == 0 && contrast == 0 && saturation == 0 && warmth == 0 }

    // MARK: - Drawing

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// The picture with the sliders applied. The maths is meant for the values a screen is sent, so the picture leaves Core
    /// Image's linear working space for it and comes back.
    func applied(to image: CIImage) -> CIImage {
        guard !isNeutral, var output = image.matchedFromWorkingSpace(to: Self.space) else { return image }
        output = output.applyingFilter("CIColorClamp")
        if warmth != 0 {
            output = output.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + 0.16 * warmth, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1 + 0.02 * warmth, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.24 * warmth, w: 0),
            ])
        }
        if brightness != 0 {
            // A curve through black and white, so brightening never washes out a black or burns a white.
            output = output.applyingFilter("CIGammaAdjust", parameters: ["inputPower": pow(2, -brightness * 1.1)])
        }
        if contrast != 0 {
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: contrast > 0 ? 1 + contrast * 0.8 : 1 + contrast * 0.6,
            ])
        }
        if saturation != 0 {
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: saturation > 0 ? 1 + saturation * 0.9 : 1 + saturation,
            ])
        }
        return output.matchedToWorkingSpace(from: Self.space) ?? image
    }

    // MARK: - Improve

    private static let sampleCount = 5

    enum ImproveFailure: Error { case unreadable }

    /// Looks at a few frames spread over what the edit keeps, once. Neutral when they need nothing.
    static func improved(for asset: AVAsset, timeMap: RecorderTimeMap) async throws -> RecorderColorLook {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var pixels: [SIMD3<Double>] = []
        for sample in 0..<sampleCount {
            try Task.checkCancellation()
            let output = timeMap.duration.seconds * (Double(sample) + 0.5) / Double(sampleCount)
            let time = CMTime(seconds: timeMap.sourceTime(atOutput: output), preferredTimescale: 600)
            guard let frame = try? await generator.image(at: time).image else { continue }
            pixels += values(of: frame)
        }
        guard !pixels.isEmpty else { throw ImproveFailure.unreadable }
        return improving(pixels)
    }

    /// The frame's pixels as sRGB values from 0 to 1.
    private static func values(of image: CGImage) -> [SIMD3<Double>] {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        return stride(from: 0, to: bytes.count, by: 4).map {
            SIMD3(Double(bytes[$0]), Double(bytes[$0 + 1]), Double(bytes[$0 + 2])) / 255
        }
    }

    /// Careful on purpose: most recordings are of screens, where large areas of white or black are meant to be so. Only a
    /// picture that is dim, washed out, flat, pale or tinted is changed.
    static func improving(_ pixels: [SIMD3<Double>]) -> RecorderColorLook {
        guard !pixels.isEmpty else { return RecorderColorLook() }
        func luma(_ p: SIMD3<Double>) -> Double { 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z }
        let lumas = pixels.map(luma).sorted()
        func percentile(_ share: Double) -> Double { lumas[Int(Double(lumas.count - 1) * share)] }
        let black = percentile(0.01), middle = percentile(0.5), white = percentile(0.99)
        // One flat colour, a blank screen, says nothing about what is wrong.
        guard white - black > 0.05 else { return RecorderColorLook() }
        func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        var look = RecorderColorLook()

        // Dim: nothing near white. Washed out: bright, with nothing near black.
        var power = 1.0
        if middle < 0.4, white < 0.9 {
            power = log(middle + (0.45 - middle) * 0.6) / log(max(middle, 0.02))
        } else if middle > 0.6, black > 0.2 {
            power = log(middle - (middle - 0.5) * 0.6) / log(min(middle, 0.98))
        }
        look.brightness = rounded(min(max(-log2(power) / 1.1, -0.6), 0.6))

        // Stretch around middle grey, never so far that either end clips.
        let gamma = pow(2, -look.brightness * 1.1)
        let low = pow(black, gamma), high = pow(white, gamma)
        if high - low < 0.85 {
            var stretch = min(0.9 / max(high - low, 0.05), 1.4)
            if low < 0.5 { stretch = min(stretch, 0.5 / (0.5 - low)) }
            if high > 0.5 { stretch = min(stretch, 0.5 / (high - 0.5)) }
            look.contrast = rounded(max(0, stretch - 1) / 0.8)
        }

        // Pale colour, judged only where there is enough picture between black and white.
        let midtones = pixels.filter { (0.15...0.85).contains(luma($0)) }
        if midtones.count * 4 >= pixels.count {
            let chroma = midtones.reduce(0) { $0 + $1.max() - $1.min() } / Double(midtones.count)
            if chroma > 0.02, chroma < 0.15 { look.saturation = rounded(min((0.15 - chroma) * 2, 0.25)) }
        }

        // A cast shows in what ought to be grey.
        let greys = pixels.filter { (0.3...0.95).contains(luma($0)) && $0.max() - $0.min() < 0.25 * $0.max() }
        if greys.count * 10 >= pixels.count {
            let sum = greys.reduce(SIMD3<Double>(), +) / Double(greys.count)
            if abs(sum.x - sum.z) > 0.03 {
                let even = (sum.z - sum.x) / (0.16 * sum.x + 0.24 * sum.z)
                look.warmth = rounded(min(max(even * 0.7, -0.5), 0.5))
            }
        }
        return look
    }
}
