// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's retouching: paint over something and it is filled from the rest of the picture, and red-eye correction.
// TEST-LINKED. Everything here is pure and slow enough that the caller runs it off the main thread. The synthesis itself
// is in LuskoEditFileInpaint.swift.

import CoreGraphics
import CoreImage
import Foundation

/// One drag of the brush, in the picture's own pixels from its top left.
struct LuskoEditFileStroke: Equatable, Sendable {
    var points: [CGPoint]
    var radius: Double
}

/// What has been painted over. A plain value, so undo keeps copies of it.
struct LuskoEditFileMask: Equatable, Sendable {
    var strokes: [LuskoEditFileStroke] = []

    var isEmpty: Bool { strokes.allSatisfy { !Self.usable($0) } }

    static let largestRadius = 8192.0

    /// How far past the brush the fill fades into the picture. Everything painted is replaced completely.
    static func feather(radius: Double) -> Double { min(max(radius * 0.15, 1.5), 8) }

    private static func usable(_ stroke: LuskoEditFileStroke) -> Bool {
        stroke.radius.isFinite && stroke.radius > 0 && stroke.points.contains { $0.x.isFinite && $0.y.isFinite }
    }

    /// The part of the picture with any coverage, or nil when the brush never touched it.
    func bounds(width: Int, height: Int) -> LuskoEditFileRegion? {
        var region: LuskoEditFileRegion?
        for stroke in strokes where Self.usable(stroke) {
            let radius = min(stroke.radius, Self.largestRadius)
            let reach = radius + Self.feather(radius: radius)
            for point in stroke.points where point.x.isFinite && point.y.isFinite {
                guard let dot = LuskoEditFileRegion(x0: Double(point.x) - reach, y0: Double(point.y) - reach,
                                                    x1: Double(point.x) + reach, y1: Double(point.y) + reach,
                                                    width: width, height: height) else { continue }
                region = region.map { $0.union(dot) } ?? dot
            }
            // A segment can cross the picture with both of its ends outside it.
            for (a, b) in zip(stroke.points, stroke.points.dropFirst())
            where a.x.isFinite && a.y.isFinite && b.x.isFinite && b.y.isFinite {
                guard let span = LuskoEditFileRegion(x0: Double(min(a.x, b.x)) - reach, y0: Double(min(a.y, b.y)) - reach,
                                                     x1: Double(max(a.x, b.x)) + reach, y1: Double(max(a.y, b.y)) + reach,
                                                     width: width, height: height) else { continue }
                region = region.map { $0.union(span) } ?? span
            }
        }
        return region
    }

    /// Coverage of every pixel of the picture, 0 to 255, rows from the top: 255 under the brush, fading just outside it.
    func coverage(width: Int, height: Int) -> [UInt8] {
        guard width > 0, height > 0 else { return [] }
        var out = [UInt8](repeating: 0, count: width * height)
        out.withUnsafeMutableBufferPointer { buffer in
            for stroke in strokes where Self.usable(stroke) {
                let radius = min(stroke.radius, Self.largestRadius)
                let feather = Self.feather(radius: radius)
                var previous: CGPoint?
                var drawn = false
                for point in stroke.points where point.x.isFinite && point.y.isFinite {
                    if let previous {
                        Self.paint(previous, point, radius, feather, width, height, buffer)
                        drawn = true
                    }
                    previous = point
                }
                if !drawn, let previous { Self.paint(previous, previous, radius, feather, width, height, buffer) }
            }
        }
        return out
    }

    /// One capsule: every pixel near the segment from `a` to `b`, row by row.
    private static func paint(_ a: CGPoint, _ b: CGPoint, _ radius: Double, _ feather: Double, _ width: Int, _ height: Int,
                              _ out: UnsafeMutableBufferPointer<UInt8>) {
        let reach = radius + feather
        let ax = Double(a.x), ay = Double(a.y), dx = Double(b.x) - ax, dy = Double(b.y) - ay
        let lengthSquared = dx * dx + dy * dy
        guard let box = LuskoEditFileRegion(x0: min(ax, ax + dx) - reach, y0: min(ay, ay + dy) - reach,
                                            x1: max(ax, ax + dx) + reach, y1: max(ay, ay + dy) + reach,
                                            width: width, height: height) else { return }
        for y in box.y..<box.maxY {
            let py = Double(y) + 0.5 - ay
            var first = box.x, end = box.maxX
            // Only the part of a long diagonal's box that the capsule reaches on this row.
            if abs(dy) > 1 {
                let t0 = min(max((py - reach) / dy, 0), 1), t1 = min(max((py + reach) / dy, 0), 1)
                let low = ax + min(t0 * dx, t1 * dx) - reach, high = ax + max(t0 * dx, t1 * dx) + reach
                first = max(first, Int(max(low - 1, -1)))
                end = min(end, Int(min(high + 2, Double(width))))
            }
            guard first < end else { continue }
            for x in first..<end {
                let px = Double(x) + 0.5 - ax
                let t = lengthSquared > 0 ? min(max((px * dx + py * dy) / lengthSquared, 0), 1) : 0
                let ex = px - t * dx, ey = py - t * dy
                let squared = ex * ex + ey * ey
                if squared >= reach * reach { continue }
                let value: UInt8 = squared <= radius * radius
                    ? 255 : UInt8(max(1, (255 * (reach - squared.squareRoot()) / feather).rounded()))
                let index = y * width + x
                if value > out[index] { out[index] = value }
            }
        }
    }
}

/// A rectangle of whole pixels, from the top left, never empty.
struct LuskoEditFileRegion: Equatable, Sendable {
    var x: Int, y: Int, width: Int, height: Int

    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var area: Int { width * height }

    init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    /// The pixels of a `width` by `height` picture that the box from (x0, y0) to (x1, y1) touches.
    init?(x0: Double, y0: Double, x1: Double, y1: Double, width: Int, height: Int) {
        let left = Int(min(max(x0.rounded(.down), 0), Double(width)))
        let top = Int(min(max(y0.rounded(.down), 0), Double(height)))
        let right = Int(min(max(x1.rounded(.up), 0), Double(width)))
        let bottom = Int(min(max(y1.rounded(.up), 0), Double(height)))
        guard right > left, bottom > top else { return nil }
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }

    func union(_ other: LuskoEditFileRegion) -> LuskoEditFileRegion {
        let left = min(x, other.x), top = min(y, other.y)
        return LuskoEditFileRegion(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }

    /// Grown by `pad` on every side, inside a `width` by `height` picture.
    func padded(_ pad: Int, width: Int, height: Int) -> LuskoEditFileRegion {
        let left = max(x - pad, 0), top = max(y - pad, 0)
        return LuskoEditFileRegion(x: left, y: top, width: min(maxX + pad, width) - left, height: min(maxY + pad, height) - top)
    }
}

enum LuskoEditFileRetouch {
    // MARK: Erase

    /// The most pixels synthesized from in one piece; a larger surround is split into tiles or worked on smaller.
    static let largestPiece = 4_000_000
    private static let tile = 768

    /// `image` with what `mask` covers filled from its surroundings. Pixels the mask does not reach keep their exact
    /// values (8 bits a channel, like every edit here). The picture itself comes back for a mask that misses it, and nil when cancelled, when there is nothing
    /// left to fill from (the mask covers it all), or when the picture cannot be held.
    static func erase(_ image: CGImage, mask: LuskoEditFileMask, largestPiece: Int = largestPiece,
                      isCancelled: () -> Bool = { false }) -> CGImage? {
        let width = image.width, height = image.height
        guard let bounds = mask.bounds(width: width, height: height) else { return image }
        if isCancelled() { return nil }
        guard let context = LuskoEditFilePicture.canvas(width, height, like: image), let data = context.data else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)

        // What is still to be filled. A pixel leaves it once written, and is then something to fill from.
        var left = mask.coverage(width: width, height: height)
        var covered = 0
        for y in bounds.y..<bounds.maxY {
            for x in bounds.x..<bounds.maxX where left[y * width + x] > 0 { covered += 1 }
        }
        guard covered > 0 else { return image }
        guard covered < width * height else { return nil }

        let whole = bounds.padded(padding(for: bounds), width: width, height: height)
        // Thin or scattered marks on a large surround (a wire, several spots) are filled a tile at a time at full detail.
        var pieces: [LuskoEditFileRegion] = [bounds]
        var tiled = false
        if whole.area > largestPiece / 4, covered < bounds.area / 6 {
            tiled = true
            pieces = stride(from: bounds.y, to: bounds.maxY, by: tile).flatMap { y in
                stride(from: bounds.x, to: bounds.maxX, by: tile).map { x in
                    LuskoEditFileRegion(x: x, y: y, width: min(tile, bounds.maxX - x), height: min(tile, bounds.maxY - y))
                }
            }
        }
        for piece in pieces {
            guard fill(piece, thin: tiled, largestPiece: largestPiece, pixels: pixels, rowBytes: context.bytesPerRow, width: width, height: height, left: &left,
                       isCancelled: isCancelled) else { return nil }
        }
        return isCancelled() ? nil : context.makeImage()
    }

    private static func padding(for region: LuskoEditFileRegion) -> Int {
        max(96, min(max(region.width, region.height), 1200))
    }

    /// Fills what is left of the mask inside `piece`. False when cancelled or impossible.
    private static func fill(_ piece: LuskoEditFileRegion, thin: Bool, largestPiece: Int, pixels: UnsafeMutablePointer<UInt8>, rowBytes: Int,
                             width: Int, height: Int, left: inout [UInt8], isCancelled: () -> Bool) -> Bool {
        var found: LuskoEditFileRegion?
        var covered = 0
        for y in piece.y..<piece.maxY {
            var first = -1, last = -1
            for x in piece.x..<piece.maxX where left[y * width + x] > 0 {
                if first < 0 { first = x }
                last = x
                covered += 1
            }
            guard first >= 0 else { continue }
            let row = LuskoEditFileRegion(x: first, y: y, width: last - first + 1, height: 1)
            found = found.map { $0.union(row) } ?? row
        }
        guard let target = found else { return true }
        // A tile of a thin mark needs surroundings as wide as the mark is, not as long.
        let pad = thin ? max(128, min(4 * covered / max(target.width, target.height), 768)) : padding(for: target)
        var roi = target.padded(pad, width: width, height: height)
        var known = hasKnown(roi, left: left, width: width)
        // Nearly everything painted: look further.
        while !known, roi.area < width * height {
            roi = roi.padded(max(roi.width, roi.height), width: width, height: height)
            known = hasKnown(roi, left: left, width: width)
        }
        guard known else { return false }

        // A surround too large to hold is averaged down first; the fill is then stretched back over the hole.
        var scale = 1
        while ((roi.width + scale - 1) / scale) * ((roi.height + scale - 1) / scale) > largestPiece { scale *= 2 }
        let w = (roi.width + scale - 1) / scale, h = (roi.height + scale - 1) / scale
        var colors = [SIMD4<Float>](repeating: .zero, count: w * h)
        var hole = [Bool](repeating: false, count: w * h)
        for cy in 0..<h {
            if cy & 63 == 0, isCancelled() { return false }
            for cx in 0..<w {
                var sum = SIMD4<Float>.zero, count: Float = 0, holed = false
                for y in (roi.y + cy * scale)..<min(roi.y + cy * scale + scale, roi.maxY) {
                    for x in (roi.x + cx * scale)..<min(roi.x + cx * scale + scale, roi.maxX) {
                        if left[y * width + x] > 0 { holed = true; continue }
                        let p = pixels + y * rowBytes + x * 4
                        sum += SIMD4<Float>(Float(p[0]), Float(p[1]), Float(p[2]), Float(p[3]))
                        count += 1
                    }
                }
                colors[cy * w + cx] = count > 0 ? sum / count : .zero
                hole[cy * w + cx] = holed
            }
        }
        guard let filled = LuskoEditFileInpaint.fill(colors, hole: hole, width: w, height: h, isCancelled: isCancelled)
        else { return false }

        for y in target.y..<target.maxY {
            for x in target.x..<target.maxX {
                let index = y * width + x
                // Only this piece's own pixels: the rest of the hole in sight belongs to a later tile.
                guard left[index] > 0, x >= piece.x, x < piece.maxX, y >= piece.y, y < piece.maxY else { continue }
                var value: SIMD4<Float>
                if scale == 1 {
                    value = filled[(y - roi.y) * w + (x - roi.x)]
                } else {
                    let fx = min(max((Float(x - roi.x) + 0.5) / Float(scale) - 0.5, 0), Float(w - 1))
                    let fy = min(max((Float(y - roi.y) + 0.5) / Float(scale) - 0.5, 0), Float(h - 1))
                    let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
                    let ax = fx - Float(x0), ay = fy - Float(y0)
                    let top = filled[y0 * w + x0] * (1 - ax) + filled[y0 * w + x1] * ax
                    let bottom = filled[y1 * w + x0] * (1 - ax) + filled[y1 * w + x1] * ax
                    value = top * (1 - ay) + bottom * ay
                }
                let p = pixels + y * rowBytes + x * 4
                let alpha = Float(left[index]) / 255
                let old = SIMD4<Float>(Float(p[0]), Float(p[1]), Float(p[2]), Float(p[3]))
                value = old + (value - old) * alpha
                // Premultiplied colour may not exceed its own transparency.
                value = pointwiseMin(value, SIMD4(repeating: value.w))
                value = value.rounded(.toNearestOrAwayFromZero).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                (p[0], p[1], p[2], p[3]) = (UInt8(value.x), UInt8(value.y), UInt8(value.z), UInt8(value.w))
            }
        }
        for y in target.y..<target.maxY where y >= piece.y && y < piece.maxY {
            for x in target.x..<target.maxX where x >= piece.x && x < piece.maxX { left[y * width + x] = 0 }
        }
        return true
    }

    private static func hasKnown(_ roi: LuskoEditFileRegion, left: [UInt8], width: Int) -> Bool {
        for y in roi.y..<roi.maxY {
            for x in roi.x..<roi.maxX where left[y * width + x] == 0 { return true }
        }
        return false
    }

    // MARK: Red-eye

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// macOS's own red-eye correction, which finds the faces itself. Nil when it changes nothing. Only the pixels it
    /// corrects differ from `image`.
    static func redEye(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let filters = input.autoAdjustmentFilters(options: [.redEye: true, .enhance: false])
        guard !filters.isEmpty else { return nil }
        var output = input
        for filter in filters {
            filter.setValue(output, forKey: kCIInputImageKey)
            output = filter.outputImage ?? output
        }
        let width = image.width, height = image.height
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        guard let result = context.createCGImage(output.cropped(to: extent), from: extent, format: .RGBA8,
                                                 colorSpace: LuskoEditFilePicture.space(for: image)),
              // Both drawn the same way, so only the correction itself can tell them apart.
              let unchanged = context.createCGImage(input, from: extent, format: .RGBA8,
                                                    colorSpace: LuskoEditFilePicture.space(for: image)),
              let before = LuskoEditFilePicture.canvas(width, height, like: image),
              let after = LuskoEditFilePicture.canvas(width, height, like: image),
              let final = LuskoEditFilePicture.canvas(width, height, like: image),
              let a = before.data, let b = after.data, let out = final.data else { return nil }
        for (canvas, picture) in [(before, unchanged), (after, result), (final, image)] {
            canvas.interpolationQuality = .none
            canvas.draw(picture, in: extent)
        }
        var changed = false
        for y in 0..<height {
            let row = y * final.bytesPerRow
            for x in 0..<width {
                let i = row + x * 4
                if memcmp(a + i, b + i, 4) != 0 {
                    memcpy(out + i, b + i, 4)
                    changed = true
                }
            }
        }
        return changed ? final.makeImage() : nil
    }
}
