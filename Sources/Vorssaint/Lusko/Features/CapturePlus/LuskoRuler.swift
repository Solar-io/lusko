// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3. The ruler's maths (docs/lusko/WPG-SHOTTR.md §4.4, M10, M11,
// M12): edge scans from a pixel, the near-uniform region around it, the
// sensitivity setting, and logical-versus-physical units. TEST-LINKED:
// CoreGraphics types only, no AppKit.
//
// "Colour difference" is the Euclidean distance between two pixels in LINEAR
// sRGB (plus the alpha difference), compared against a tolerance with a strict
// `>`: a pixel whose distance equals the tolerance is still "the same".

import CoreGraphics
import Foundation

enum LuskoRulerDirection: CaseIterable, Equatable {
    case left, right, up, down

    var dx: Int {
        switch self {
        case .left: return -1
        case .right: return 1
        case .up, .down: return 0
        }
    }

    var dy: Int {
        switch self {
        case .up: return -1
        case .down: return 1
        case .left, .right: return 0
        }
    }
}

/// How a length is shown. Logical = points (pixels over the capture's scale);
/// physical = the capture's own pixels.
enum LuskoRulerUnits: String, CaseIterable {
    case logical
    case physical

    var toggled: LuskoRulerUnits { self == .logical ? .physical : .logical }
    var suffix: String { self == .logical ? "pt" : "px" }
}

/// The ruler sensitivity setting: 0 (ignores all but strong edges) to 100 (any
/// difference at all is an edge). Higher = more sensitive = smaller tolerance.
enum LuskoRulerSensitivity {
    static let range = 0...100
    static let `default` = 12
    static let step = 4

    static func clamped(_ value: Int) -> Int { min(max(value, range.lowerBound), range.upperBound) }

    /// The largest colour distance (linear sRGB) still treated as "no edge".
    /// Quadratic, so the low end of the slider has fine control over the faint
    /// edges and the high end does not jump: 0 -> 0.30, 12 -> 0.2323, 50 -> 0.075,
    /// 100 -> 0 (every difference is an edge).
    static func tolerance(_ sensitivity: Int) -> Double {
        let remaining = Double(range.upperBound - clamped(sensitivity)) / Double(range.upperBound)
        return 0.30 * remaining * remaining
    }
}

/// One scan from the pointer pixel.
struct LuskoRulerRay: Equatable {
    let direction: LuskoRulerDirection
    /// The coordinate (x for left/right, y for up/down) of the LAST pixel that
    /// still matched the start. Equal to the start when the next pixel differs.
    let stop: Int
    /// Pixels travelled from the start to `stop` (0 when the very next pixel
    /// differs).
    let steps: Int
    /// True when the scan ran into the image border without finding a
    /// different pixel, so the true edge is beyond what was captured.
    let hitImageEdge: Bool
}

/// Left/right/up/down from one pixel.
struct LuskoRulerMeasurement: Equatable {
    let originX: Int
    let originY: Int
    let left: LuskoRulerRay
    let right: LuskoRulerRay
    let up: LuskoRulerRay
    let down: LuskoRulerRay

    /// Pixels in the unbroken horizontal run through the start, start included.
    var horizontalLength: Int { right.stop - left.stop + 1 }
    var verticalLength: Int { down.stop - up.stop + 1 }
}

/// The 4-connected near-uniform region around a pixel.
struct LuskoRulerRegion: Equatable {
    let bounds: LuskoPixelRect
    /// Pixels in the region (not the bounding box).
    let pixelCount: Int
}

enum LuskoRuler {
    // MARK: Colour difference

    /// 8-bit sRGB -> linear light, by lookup.
    private static let linearTable: [Double] = (0...255).map { LuskoColorMath.toLinear(Double($0) / 255) }

    /// Distance between two RGBA pixels at byte offsets `i` and `j`.
    @inline(__always)
    private static func distance(_ rgba: [UInt8], _ i: Int, _ j: Int) -> Double {
        let dr = linearTable[Int(rgba[i])] - linearTable[Int(rgba[j])]
        let dg = linearTable[Int(rgba[i + 1])] - linearTable[Int(rgba[j + 1])]
        let db = linearTable[Int(rgba[i + 2])] - linearTable[Int(rgba[j + 2])]
        let da = (Double(rgba[i + 3]) - Double(rgba[j + 3])) / 255
        return (dr * dr + dg * dg + db * db + da * da).squareRoot()
    }

    /// The colour distance between two pixels of a buffer; nil when either is
    /// outside it.
    static func difference(_ buffer: LuskoPixelBuffer, _ a: (x: Int, y: Int), _ b: (x: Int, y: Int)) -> Double? {
        guard buffer.contains(x: a.x, y: a.y), buffer.contains(x: b.x, y: b.y) else { return nil }
        return distance(buffer.rgba, (a.y * buffer.width + a.x) * 4, (b.y * buffer.width + b.x) * 4)
    }

    // MARK: Edge scan

    /// Walks from (x, y) one pixel at a time in `direction` until a pixel
    /// differs from the START pixel by more than `tolerance`. Comparing with the
    /// start (not the previous pixel) means a slow gradient does end the run,
    /// instead of drifting across the whole image. nil when the start is
    /// outside the image.
    static func ray(_ buffer: LuskoPixelBuffer, x: Int, y: Int,
                    direction: LuskoRulerDirection, tolerance: Double) -> LuskoRulerRay? {
        guard buffer.contains(x: x, y: y) else { return nil }
        let startIndex = (y * buffer.width + x) * 4
        var cx = x, cy = y
        var steps = 0
        while true {
            let nx = cx + direction.dx, ny = cy + direction.dy
            guard buffer.contains(x: nx, y: ny) else {
                return LuskoRulerRay(direction: direction, stop: direction.dx != 0 ? cx : cy,
                                     steps: steps, hitImageEdge: true)
            }
            if distance(buffer.rgba, startIndex, (ny * buffer.width + nx) * 4) > tolerance {
                return LuskoRulerRay(direction: direction, stop: direction.dx != 0 ? cx : cy,
                                     steps: steps, hitImageEdge: false)
            }
            cx = nx
            cy = ny
            steps += 1
        }
    }

    /// All four rays from a pixel. nil when the pixel is outside the image.
    static func measure(_ buffer: LuskoPixelBuffer, x: Int, y: Int, sensitivity: Int) -> LuskoRulerMeasurement? {
        let tolerance = LuskoRulerSensitivity.tolerance(sensitivity)
        guard let left = ray(buffer, x: x, y: y, direction: .left, tolerance: tolerance),
              let right = ray(buffer, x: x, y: y, direction: .right, tolerance: tolerance),
              let up = ray(buffer, x: x, y: y, direction: .up, tolerance: tolerance),
              let down = ray(buffer, x: x, y: y, direction: .down, tolerance: tolerance) else { return nil }
        return LuskoRulerMeasurement(originX: x, originY: y, left: left, right: right, up: up, down: down)
    }

    // MARK: Outer size (region flood)

    /// The 4-connected region of pixels within `tolerance` of the start pixel,
    /// as a bounding box. Iterative (no recursion), each pixel visited once, so
    /// it is bounded by the image area. nil when the start is outside.
    static func region(_ buffer: LuskoPixelBuffer, x: Int, y: Int, sensitivity: Int) -> LuskoRulerRegion? {
        guard buffer.contains(x: x, y: y) else { return nil }
        let tolerance = LuskoRulerSensitivity.tolerance(sensitivity)
        let w = buffer.width, h = buffer.height
        let startIndex = (y * w + x) * 4
        let table = linearTable
        var minX = x, maxX = x, minY = y, maxY = y
        var count = 0
        // Unsafe buffers and no per-pixel allocation: this runs over up to a whole
        // 5K capture, on every pointer move while Shift is held, and the dev
        // build is not optimised.
        var visited = [Bool](repeating: false, count: w * h)
        buffer.rgba.withUnsafeBufferPointer { px in
            visited.withUnsafeMutableBufferPointer { seen in
                let sr = table[Int(px[startIndex])], sg = table[Int(px[startIndex + 1])]
                let sb = table[Int(px[startIndex + 2])], sa = Double(px[startIndex + 3])
                // Same arithmetic as `distance`, so an edge is an edge in both.
                @inline(__always) func similar(_ n: Int) -> Bool {
                    let i = n * 4
                    let dr = table[Int(px[i])] - sr
                    let dg = table[Int(px[i + 1])] - sg
                    let db = table[Int(px[i + 2])] - sb
                    let da = (sa - Double(px[i + 3])) / 255
                    return (dr * dr + dg * dg + db * db + da * da).squareRoot() <= tolerance
                }
                var stack = [y * w + x]
                seen[y * w + x] = true
                while let cell = stack.popLast() {
                    let cx = cell % w, cy = cell / w
                    count += 1
                    if cx < minX { minX = cx }
                    if cx > maxX { maxX = cx }
                    if cy < minY { minY = cy }
                    if cy > maxY { maxY = cy }
                    if cx > 0, !seen[cell - 1] {
                        seen[cell - 1] = true
                        if similar(cell - 1) { stack.append(cell - 1) }
                    }
                    if cx < w - 1, !seen[cell + 1] {
                        seen[cell + 1] = true
                        if similar(cell + 1) { stack.append(cell + 1) }
                    }
                    if cy > 0, !seen[cell - w] {
                        seen[cell - w] = true
                        if similar(cell - w) { stack.append(cell - w) }
                    }
                    if cy < h - 1, !seen[cell + w] {
                        seen[cell + w] = true
                        if similar(cell + w) { stack.append(cell + w) }
                    }
                }
            }
        }
        return LuskoRulerRegion(
            bounds: LuskoPixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1),
            pixelCount: count)
    }
}

// MARK: Units

enum LuskoRulerUnitMath {
    /// A pixel count in the chosen units. `scale` is pixels per point (2 on a
    /// Retina capture); a non-positive scale is treated as 1.
    static func value(pixels: Int, scale: Double, units: LuskoRulerUnits) -> Double {
        let s = scale > 0 ? scale : 1
        switch units {
        case .physical: return Double(pixels)
        case .logical: return Double(pixels) / s
        }
    }

    /// `20 pt`, `10.5 pt`, `40 px`. At most two decimals, trailing zeros dropped.
    static func text(pixels: Int, scale: Double, units: LuskoRulerUnits) -> String {
        number(value(pixels: pixels, scale: scale, units: units)) + " " + units.suffix
    }

    /// `20 x 10 pt` with a multiplication sign.
    static func sizeText(width: Int, height: Int, scale: Double, units: LuskoRulerUnits) -> String {
        number(value(pixels: width, scale: scale, units: units)) + " \u{00D7} "
            + number(value(pixels: height, scale: scale, units: units)) + " " + units.suffix
    }

    private static func number(_ v: Double) -> String {
        let rounded = (v * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        // Fixed point: Lusko's own strings are English only.
        var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }
}
