// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where a cut-out subject really ends. Vision's mask is smooth: it goes around hair and fur at a little distance and takes in
// the old background between the strands, which then shows as a rim on a new one. Near the edge, a pixel that looks like the
// background beside it is taken for background. TEST-LINKED (Accelerate and Core Image, both part of macOS).

import Accelerate
import CoreGraphics
import CoreImage
import Foundation

enum LuskoEditFileSoftEdge {
    /// What the picture looks like around each place, worked out on a small version because it changes slowly.
    private struct Around {
        let width: Int, height: Int
        /// The background's colour, and what a difference from it is multiplied with to say how solid a pixel is.
        var background: [SIMD4<Float>]
        /// How much that may change the mask, 0 to 1: only near the edge, and only where subject and background look different.
        var trust: [Float]
    }

    /// `mask`, white for the subject in its red part, without the background it takes in at soft edges. It never gets larger.
    static func tightened(_ mask: CIImage, around photo: CIImage, in extent: CGRect, context: CIContext) -> CIImage {
        let (width, height) = (Int(extent.width), Int(extent.height))
        var solid = Data(count: width * height)
        solid.withUnsafeMutableBytes {
            context.render(mask, toBitmap: $0.baseAddress!, rowBytes: width, bounds: extent, format: .R8, colorSpace: nil)
        }
        if let around = around(mask, photo, extent, context), let box = box(of: around, width: width, height: height) {
            tighten(&solid, width: width, height: height, box: box, photo: photo, extent: extent, around: around, context: context)
        }
        // Vision leaves a trace of white far from the subject, too little to see and enough to tint a plain colour.
        solid.withUnsafeMutableBytes { raw in
            for i in raw.indices { if raw[i] < 6 { raw[i] = 0 } else if raw[i] > 249 { raw[i] = 255 } }
        }
        return CIImage(bitmapData: solid, bytesPerRow: width, size: extent.size, format: .R8, colorSpace: nil)
    }

    private static func around(_ mask: CIImage, _ photo: CIImage, _ extent: CGRect, _ context: CIContext) -> Around? {
        let factor = min(1, 1024 / max(extent.width, extent.height))
        let width = max(1, Int((extent.width * factor).rounded())), height = max(1, Int((extent.height * factor).rounded()))
        let count = width * height, span = Double(max(width, height))
        let fit = CGAffineTransform(scaleX: CGFloat(width) / extent.width, y: CGFloat(height) / extent.height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        func small(_ image: CIImage) -> [SIMD4<Float>] {
            var pixels = [SIMD4<Float>](repeating: .zero, count: count)
            pixels.withUnsafeMutableBytes {
                context.render(image.clampedToExtent().transformed(by: fit, highQualityDownsample: factor < 1), toBitmap: $0.baseAddress!,
                               rowBytes: width * 16, bounds: bounds, format: .RGBAf, colorSpace: nil)
            }
            return pixels
        }
        let colors = small(photo), solid = small(mask).map { min(max($0.x, 0), 1) }
        guard let wide = blurred(solid, width, height, sigma: span * 0.006) else { return nil }
        // The pixels that are surely one or the other say what each side looks like, the farther from the edge the more.
        let inside = (0..<count).map { max(solid[$0] * 2 - 1, 0) * pow(wide[$0], 8) }
        let outside = (0..<count).map { max(1 - solid[$0] * 2, 0) * pow(1 - wide[$0], 8) }
        let reach = max(3, span * 0.01)
        func average(_ weight: [Float]) -> (colors: [SIMD4<Float>], weight: [Float])? {
            guard let sum = blurred(weight, width, height, sigma: reach) else { return nil }
            var result = [SIMD4<Float>](repeating: .zero, count: count)
            for part in 0..<3 {
                guard let plane = blurred((0..<count).map { colors[$0][part] * weight[$0] }, width, height, sigma: reach) else { return nil }
                for i in 0..<count { result[i][part] = plane[i] / max(sum[i], .leastNormalMagnitude) }
            }
            return (result, sum)
        }
        guard let subject = average(inside), var ground = average(outside) else { return nil }
        var trust = [Float](repeating: 0, count: count), alike = trust
        for i in 0..<count where subject.weight[i] > 1e-6 && ground.weight[i] > 1e-6 {
            let apart = difference(subject.colors[i], ground.colors[i])
            ground.colors[i].w = 1 / max(0.85 * apart, 0.001)
            trust[i] = (1 - step(wide[i], 0.9, 0.99)) * step(apart, 0.08, 0.25)
        }
        // A subject whose own pattern has the background's colour in it would lose that at its edge, so it is left alone.
        for i in 0..<count { alike[i] = min(difference(colors[i], ground.colors[i]) * ground.colors[i].w, 1) * inside[i] }
        guard let own = blurred(alike, width, height, sigma: reach) else { return nil }
        for i in 0..<count where trust[i] > 0 { trust[i] *= step(own[i] / max(subject.weight[i], .leastNormalMagnitude), 0.65, 0.9) }
        return Around(width: width, height: height, background: ground.colors, trust: trust)
    }

    /// The part of the full picture that can change.
    private static func box(of around: Around, width: Int, height: Int) -> CGRect? {
        var (left, top, right, bottom) = (around.width, around.height, -1, -1)
        for y in 0..<around.height { for x in 0..<around.width where around.trust[y * around.width + x] > 0 {
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
        } }
        guard right >= 0 else { return nil }
        let (across, down) = (Double(width) / Double(around.width), Double(height) / Double(around.height))
        return CGRect(x: Double(left - 1) * across, y: Double(top - 1) * down, width: Double(right - left + 3) * across,
                      height: Double(bottom - top + 3) * down).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }

    private static func tighten(_ solid: inout Data, width: Int, height: Int, box: CGRect, photo: CIImage, extent: CGRect, around: Around,
                                context: CIContext) {
        let (left, top, across, down) = (Int(box.minX), Int(box.minY), Int(box.width), Int(box.height))
        guard across > 0, down > 0 else { return }
        var pixels = [SIMD4<UInt8>](repeating: .zero, count: across * down)
        pixels.withUnsafeMutableBytes {
            // Rows run from the top here and from the bottom in Core Image.
            context.render(photo, toBitmap: $0.baseAddress!, rowBytes: across * 4,
                           bounds: CGRect(x: box.minX, y: extent.height - box.maxY, width: box.width, height: box.height), format: .RGBA8, colorSpace: nil)
        }
        let scaleX = Float(around.width) / Float(width), scaleY = Float(around.height) / Float(height)
        solid.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self).baseAddress!
            pixels.withUnsafeBufferPointer { pixels in around.background.withUnsafeBufferPointer { ground in around.trust.withUnsafeBufferPointer { trust in
                DispatchQueue.concurrentPerform(iterations: down) { row in
                    let y = max((Float(top + row) + 0.5) * scaleY - 0.5, 0), y0 = min(Int(y), around.height - 1), y1 = min(y0 + 1, around.height - 1)
                    let fy = y - Float(y0)
                    for column in 0..<across {
                        let at = (top + row) * width + left + column
                        guard bytes[at] > 0 else { continue }
                        let x = max((Float(left + column) + 0.5) * scaleX - 0.5, 0), x0 = min(Int(x), around.width - 1), x1 = min(x0 + 1, around.width - 1)
                        let fx = x - Float(x0)
                        let (a, b, c, d) = (y0 * around.width + x0, y0 * around.width + x1, y1 * around.width + x0, y1 * around.width + x1)
                        let (wa, wb, wc, wd) = ((1 - fx) * (1 - fy), fx * (1 - fy), (1 - fx) * fy, fx * fy)
                        let share = trust[a] * wa + trust[b] * wb + trust[c] * wc + trust[d] * wd
                        guard share > 0 else { continue }
                        // One term at a time: as one expression, Swift 6.3 gives up type-checking it.
                        var behind: SIMD4<Float> = ground[a] * wa
                        behind += ground[b] * wb
                        behind += ground[c] * wc
                        behind += ground[d] * wd
                        let here = SIMD4<Float>(pixels[row * across + column]) / 255
                        let old = Float(bytes[at]) / 255, seen = min(old, difference(here, behind) * behind.w)
                        bytes[at] = UInt8(min(max((old + share * (seen - old)) * 255 + 0.5, 0), 255))
                    }
                }
            } } }
        }
    }

    @inline(__always)
    private static func difference(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Float {
        max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
    }

    private static func step(_ value: Float, _ from: Float, _ to: Float) -> Float {
        let t = min(max((value - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func blurred(_ plane: [Float], _ width: Int, _ height: Int, sigma: Double) -> [Float]? {
        let side = max(1, Int((sigma * 3).rounded(.up)))
        var kernel = (-side...side).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let sum = kernel.reduce(0, +)
        for i in kernel.indices { kernel[i] /= sum }
        var plane = plane, result = [Float](repeating: 0, count: plane.count)
        let error = plane.withUnsafeMutableBytes { from in result.withUnsafeMutableBytes { to -> vImage_Error in
            var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
            var target = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
            return vImageSepConvolve_PlanarF(&source, &target, nil, 0, 0, kernel, UInt32(kernel.count), kernel, UInt32(kernel.count), 0, 0,
                                             vImage_Flags(kvImageEdgeExtend))
        } }
        return error == kvImageNoError ? result : nil
    }
}
