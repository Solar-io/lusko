// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G2. Reads colours out of a capture's pixels
// (docs/lusko/WPG-SHOTTR.md §4.4, M8, M9). TEST-LINKED: CoreGraphics only.
//
// The bitmap is copied ONCE, into an sRGB RGBA buffer, when the inspector opens.
// Everything after that is arithmetic on `[UInt8]`. A capture in a wide-gamut
// display space is converted to sRGB by that copy, so every readout is the
// sRGB value the CSS and WCAG formulas expect.

import CoreGraphics
import Foundation

/// A rectangle of whole pixels, origin top-left, both ends INCLUSIVE of the
/// pixels they name (dragging from a pixel to itself selects that pixel).
struct LuskoPixelRect: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    /// The rectangle spanning two pixel positions, in either order.
    init(from a: (x: Int, y: Int), to b: (x: Int, y: Int)) {
        x = min(a.x, b.x)
        y = min(a.y, b.y)
        width = abs(a.x - b.x) + 1
        height = abs(a.y - b.y) + 1
    }

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// How an area's colours are averaged.
enum LuskoAverageSpace: String, CaseIterable {
    /// Mean of the stored (gamma-encoded) values: what an image editor's
    /// "average" gives. Black + white -> 128.
    case srgb
    /// Mean of the light: physically what the eye blends from afar.
    /// Black + white -> 188.
    case linear
}

struct LuskoPixelBuffer {
    let width: Int
    let height: Int
    /// RGBA, 4 bytes per pixel, row-major from the top, alpha NOT premultiplied.
    let rgba: [UInt8]

    /// Test seam: wraps raw bytes. Fails when the count does not match.
    init?(width: Int, height: Int, rgba: [UInt8]) {
        guard width > 0, height > 0, Self.byteCount(width: width, height: height) == rgba.count else { return nil }
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    /// The most pixels a buffer will hold (the resize limit, 128 MP: a 512 MB bitmap).
    /// A larger picture is refused before anything is allocated.
    static let maxPixels = 134_217_728

    /// width x height x 4, or nil when it overflows or passes `maxPixels`. Checked
    /// arithmetic: a hostile size must be a refusal, not a trap.
    static func byteCount(width: Int, height: Int) -> Int? {
        guard width > 0, height > 0 else { return nil }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixels <= maxPixels else { return nil }
        return pixels * 4
    }

    /// Copies a capture into an sRGB buffer. Transparent pixels are composited
    /// over nothing: their colour is whatever the image stores, un-premultiplied.
    init?(image: CGImage) {
        let w = image.width, h = image.height
        guard let bytes = Self.byteCount(width: w, height: h),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var data = [UInt8](repeating: 0, count: bytes)
        let drawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Un-premultiply so a translucent pixel reports its own colour.
        var i = 0
        while i < data.count {
            let a = Int(data[i + 3])
            if a > 0, a < 255 {
                data[i] = UInt8(min(255, (Int(data[i]) * 255 + a / 2) / a))
                data[i + 1] = UInt8(min(255, (Int(data[i + 1]) * 255 + a / 2) / a))
                data[i + 2] = UInt8(min(255, (Int(data[i + 2]) * 255 + a / 2) / a))
            }
            i += 4
        }
        self.width = w
        self.height = h
        self.rgba = data
    }

    func contains(x: Int, y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }

    /// The colour at a pixel, nil outside the image.
    func pixel(x: Int, y: Int) -> LuskoRGB? {
        guard contains(x: x, y: y) else { return nil }
        let i = (y * width + x) * 4
        return LuskoRGB(r8: rgba[i], g8: rgba[i + 1], b8: rgba[i + 2])
    }

    /// The side of the square searched for the text colour.
    static let textWindow = 20

    /// "Text colour": the darkest pixel (lowest relative luminance) in the
    /// `textWindow` x `textWindow` square around the pointer. For an even side
    /// the square runs from `side/2` pixels before the pointer to `side/2 - 1`
    /// after it. Clamped to the image; the first darkest in reading order wins.
    func darkestPixel(aroundX px: Int, y py: Int, side: Int = LuskoPixelBuffer.textWindow) -> LuskoRGB? {
        guard contains(x: px, y: py) else { return nil }
        let x0 = max(0, px - side / 2), x1 = min(width - 1, px - side / 2 + side - 1)
        let y0 = max(0, py - side / 2), y1 = min(height - 1, py - side / 2 + side - 1)
        guard x0 <= x1, y0 <= y1 else { return nil }
        var best: LuskoRGB?
        var bestLuminance = Double.infinity
        for y in y0...y1 {
            for x in x0...x1 {
                guard let c = pixel(x: x, y: y) else { continue }
                let lum = LuskoColorMath.relativeLuminance(c)
                if lum < bestLuminance {
                    bestLuminance = lum
                    best = c
                }
            }
        }
        return best
    }

    /// Mean colour of the pixels of `rect` that lie inside the image; nil when
    /// none do.
    func average(of rect: LuskoPixelRect, space: LuskoAverageSpace) -> LuskoRGB? {
        let x0 = max(0, rect.x), x1 = min(width - 1, rect.x + rect.width - 1)
        let y0 = max(0, rect.y), y1 = min(height - 1, rect.y + rect.height - 1)
        guard rect.width > 0, rect.height > 0, x0 <= x1, y0 <= y1 else { return nil }
        var sr = 0.0, sg = 0.0, sb = 0.0
        for y in y0...y1 {
            var i = (y * width + x0) * 4
            for _ in x0...x1 {
                let r = Double(rgba[i]) / 255, g = Double(rgba[i + 1]) / 255, b = Double(rgba[i + 2]) / 255
                switch space {
                case .srgb:
                    sr += r; sg += g; sb += b
                case .linear:
                    sr += LuskoColorMath.toLinear(r)
                    sg += LuskoColorMath.toLinear(g)
                    sb += LuskoColorMath.toLinear(b)
                }
                i += 4
            }
        }
        let n = Double((x1 - x0 + 1) * (y1 - y0 + 1))
        switch space {
        case .srgb:
            return LuskoRGB(r: sr / n, g: sg / n, b: sb / n)
        case .linear:
            return LuskoRGB(r: LuskoColorMath.fromLinear(sr / n),
                            g: LuskoColorMath.fromLinear(sg / n),
                            b: LuskoColorMath.fromLinear(sb / n))
        }
    }
}
