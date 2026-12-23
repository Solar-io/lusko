// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's retouching: the brush mask, that a painted-over mark is gone from known backgrounds, that nothing else
// changes, and the edges (nothing painted, everything painted, the picture's border, cancel). Pictures are made byte by
// byte and expected values are HARDCODED. What no test here can do: judge how natural a fill looks on a photograph.

import CoreGraphics
import Foundation

enum LuskoEditFileRetouchTests {
    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let cases: [(String, (TestSuite) -> Void)] = [
            ("testTheBrushCoversWhatItPaints", coverage),
            ("testADotOnAGradientIsGone", gradient),
            ("testADotOnStripesIsGone", stripes),
            ("testEvenShadingRunsThrough", shading),
            ("testNothingOutsideTheBrushChanges", untouched),
            ("testTheSameEraseGivesTheSamePicture", determinism),
            ("testCancelGivesNothing", cancel),
            ("testNothingPaintedAndEverythingPainted", extremes),
            ("testMarksAtTheEdgeAndCorner", edges),
            ("testSeeThroughAndColourSpaceAreKept", alpha),
            ("testAThinMarkOnALargePictureIsGone", thinMark),
            ("testASurroundTooLargeToHoldIsWorkedSmaller", smaller),
            ("testNoRedEyeGivesNothing", redEye),
        ]
        for (name, body) in cases { suite.run("LuskoEditFileRetouchTests.\(name)") { body(suite) } }
        return cases.count
    }

    // MARK: Fixtures

    private typealias Pixel = (UInt8, UInt8, UInt8, UInt8)

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func picture(_ width: Int, _ height: Int, alpha: Bool = false, space: CGColorSpace = sRGB,
                                _ pixel: (Int, Int) -> Pixel) -> CGImage {
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                bytes.append(contentsOf: [p.0, p.1, p.2, p.3])
            }
        }
        let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: info.rawValue),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    }

    /// The stored bytes, rows from the top, four a pixel.
    private static func bytes(_ image: CGImage?) -> [UInt8] {
        guard let image, let data = image.dataProvider?.data as Data? else { return [] }
        var out = [UInt8]()
        for y in 0..<image.height {
            let start = data.startIndex + y * image.bytesPerRow
            out.append(contentsOf: data[start..<(start + image.width * 4)])
        }
        return out
    }

    private static func dot(_ x: Int, _ y: Int, _ cx: Int, _ cy: Int, _ radius: Int) -> Bool {
        (x - cx) * (x - cx) + (y - cy) * (y - cy) <= radius * radius
    }

    private static func mask(_ radius: Double, _ points: (Double, Double)...) -> LuskoEditFileMask {
        LuskoEditFileMask(strokes: [LuskoEditFileStroke(points: points.map { CGPoint(x: $0.0, y: $0.1) }, radius: radius)])
    }

    /// Grey rising by two a column, with a red dot of radius 6 in the middle.
    private static func dotOnGradient(_ width: Int = 96, _ height: Int = 96) -> CGImage {
        picture(width, height) { x, y in
            if dot(x, y, 48, 48, 6) { return (255, 0, 0, 255) }
            let grey = UInt8(20 + x * 2 % 220)
            return (grey, grey, grey, 255)
        }
    }

    /// Upright stripes eight wide, 40 and 200.
    private static func stripe(_ x: Int) -> UInt8 { (x / 8) % 2 == 0 ? 40 : 200 }

    private static func noise(_ x: Int, _ y: Int) -> Pixel {
        var v = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263)
        v = (v ^ (v >> 13)) &* 1_274_126_177
        return (UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v >> 16), 255)
    }

    /// The largest difference from `expected` in any colour channel inside the dot.
    private static func worst(_ out: [UInt8], _ width: Int, _ cx: Int, _ cy: Int, _ radius: Int,
                              _ expected: (Int, Int) -> Int) -> Int {
        guard !out.isEmpty else { return 999 }
        var worst = 0
        for y in (cy - radius)...(cy + radius) {
            for x in (cx - radius)...(cx + radius) where dot(x, y, cx, cy, radius) {
                for c in 0..<3 { worst = max(worst, abs(Int(out[(y * width + x) * 4 + c]) - expected(x, y))) }
            }
        }
        return worst
    }

    // MARK: Cases

    private static func coverage(_ suite: TestSuite) {
        var painted = mask(10, (20, 20), (40, 20))
        let out = painted.coverage(width: 60, height: 40)
        suite.expect(out.count == 2400, "one value a pixel")
        suite.expect(out[20 * 60 + 30] == 255 && out[11 * 60 + 30] == 255, "under the brush, and at its rim")
        suite.expect(out[9 * 60 + 30] > 0 && out[9 * 60 + 30] < 255, "the fade just outside: \(out[9 * 60 + 30])")
        suite.expect(out[7 * 60 + 30] == 0 && out[20 * 60 + 55] == 0, "nothing further out")
        suite.expect(painted.bounds(width: 60, height: 40) == LuskoEditFileRegion(x: 8, y: 8, width: 44, height: 24),
                     "bounds: \(String(describing: painted.bounds(width: 60, height: 40)))")
        let before = painted
        painted.strokes.append(LuskoEditFileStroke(points: [CGPoint(x: 5, y: 35)], radius: 2))
        suite.expect(painted != before && before.strokes.count == 1, "a kept copy is not changed by a later stroke")
        suite.expect(mask(0, (5, 5)).isEmpty && mask(4).isEmpty && mask(4, (.nan, 1)).isEmpty, "strokes that paint nothing")
        let crossing = mask(3, (-50, 20), (110, 20))
        suite.expect(crossing.coverage(width: 60, height: 40)[20 * 60 + 30] == 255, "a segment with both ends outside")
    }

    private static func gradient(_ suite: TestSuite) {
        let out = bytes(LuskoEditFileRetouch.erase(dotOnGradient(), mask: mask(9, (48.5, 48.5))))
        let off = worst(out, 96, 48, 48, 6) { x, _ in 20 + x * 2 }
        suite.expect(off <= 6, "the gradient runs through where the dot was, off by \(off)")
    }

    private static func stripes(_ suite: TestSuite) {
        let image = picture(96, 96) { x, y in
            dot(x, y, 48, 48, 6) ? (255, 0, 0, 255) : (stripe(x), stripe(x), stripe(x), 255)
        }
        let out = bytes(LuskoEditFileRetouch.erase(image, mask: mask(9, (48.5, 48.5))))
        let off = worst(out, 96, 48, 48, 6) { x, _ in Int(stripe(x)) }
        suite.expect(off <= 12, "the stripes run through where the dot was, off by \(off)")
    }

    private static func shading(_ suite: TestSuite) {
        // Light rising evenly both across and down, under a large dot.
        let shade: (Int, Int) -> Int = { x, y in 30 + x + y }
        let image = picture(96, 96) { x, y in
            if dot(x, y, 48, 48, 12) { return (255, 0, 0, 255) }
            let grey = UInt8(shade(x, y))
            return (grey, grey, grey, 255)
        }
        let out = bytes(LuskoEditFileRetouch.erase(image, mask: mask(15, (48.5, 48.5))))
        let off = worst(out, 96, 48, 48, 17, shade)
        suite.expect(off <= 8, "the shading runs smoothly through, off by \(off)")
    }

    private static func untouched(_ suite: TestSuite) {
        let image = picture(80, 64, noise)
        let painted = mask(7, (30, 30), (44, 36))
        let before = bytes(image), after = bytes(LuskoEditFileRetouch.erase(image, mask: painted))
        let coverage = painted.coverage(width: 80, height: 64)
        suite.expect(after.count == 80 * 64 * 4, "same size")
        guard after.count == before.count else { return }
        var outside = 0, inside = 0
        for i in 0..<(80 * 64) where before[(i * 4)..<(i * 4 + 4)] != after[(i * 4)..<(i * 4 + 4)] {
            if coverage[i] == 0 { outside += 1 } else { inside += 1 }
        }
        suite.expect(outside == 0, "\(outside) pixels changed outside the brush")
        suite.expect(inside > 200, "the painted pixels were replaced: \(inside)")
    }

    private static func determinism(_ suite: TestSuite) {
        let image = picture(96, 80) { x, y in
            let v = UInt8((x * 7 + y * 3) % 61 + Int(noise(x, y).0) % 80)
            return (v, v / 2, 255 - v, 255)
        }
        let painted = mask(14, (40, 40), (60, 44))
        let first = bytes(LuskoEditFileRetouch.erase(image, mask: painted))
        suite.expect(!first.isEmpty && first == bytes(LuskoEditFileRetouch.erase(image, mask: painted)), "the same bytes twice")
    }

    private static func cancel(_ suite: TestSuite) {
        let image = dotOnGradient()
        suite.expect(LuskoEditFileRetouch.erase(image, mask: mask(9, (48, 48)), isCancelled: { true }) == nil,
                     "cancelled before it starts")
        var asked = 0
        let late = LuskoEditFileRetouch.erase(image, mask: mask(9, (48, 48))) {
            asked += 1
            return asked > 4
        }
        suite.expect(late == nil && asked > 4, "cancelled part way, after \(asked) checks")
    }

    private static func extremes(_ suite: TestSuite) {
        let image = picture(48, 32, noise)
        suite.expect(bytes(LuskoEditFileRetouch.erase(image, mask: LuskoEditFileMask())) == bytes(image), "nothing painted")
        suite.expect(bytes(LuskoEditFileRetouch.erase(image, mask: mask(5, (500, 500)))) == bytes(image),
                     "painted beside the picture")
        suite.expect(LuskoEditFileRetouch.erase(image, mask: mask(100, (24, 16))) == nil, "nothing left to fill from")
        // All but the right-hand columns: no whole patch is left, so the fill is smooth.
        let flat = picture(48, 32) { _, _ in (90, 120, 150, 255) }
        let out = bytes(LuskoEditFileRetouch.erase(flat, mask: mask(37, (5, 16))))
        suite.expect(!out.isEmpty && out == bytes(flat), "nearly everything painted on a flat picture stays flat")
    }

    private static func edges(_ suite: TestSuite) {
        for (cx, cy) in [(0, 0), (95, 95), (0, 48), (48, 95)] {
            let image = picture(96, 96) { x, y in
                dot(x, y, cx, cy, 6) ? (255, 0, 0, 255) : (70, 140, 90, 255)
            }
            let out = bytes(LuskoEditFileRetouch.erase(image, mask: mask(9, (Double(cx) + 0.5, Double(cy) + 0.5))))
            let red = out.isEmpty ? -1 : stride(from: 0, to: out.count, by: 4).filter { out[$0] != 70 }.count
            suite.expect(red == 0, "a mark at \(cx),\(cy): \(red) pixels still wrong")
        }
    }

    private static func alpha(_ suite: TestSuite) {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        // See-through on the left, opaque blue on the right, with a mark in the see-through half.
        let image = picture(96, 64, alpha: true, space: p3) { x, y in
            if dot(x, y, 24, 32, 5) { return (200, 0, 0, 255) }
            return x < 48 ? (0, 0, 0, 0) : (0, 0, 180, 255)
        }
        let result = LuskoEditFileRetouch.erase(image, mask: mask(8, (24.5, 32.5)))
        suite.expect(result?.colorSpace?.name == CGColorSpace.displayP3, "still Display P3")
        suite.expect(result.map(LuskoEditFilePicture.hasAlpha) == true, "still has transparency")
        let out = bytes(result)
        guard out.count == 96 * 64 * 4 else { return suite.expect(false, "same size") }
        suite.expect(Array(out[(32 * 96 + 24) * 4..<(32 * 96 + 24) * 4 + 4]) == [0, 0, 0, 0], "the mark is see-through now")
        suite.expect(Array(out[(32 * 96 + 70) * 4..<(32 * 96 + 70) * 4 + 4]) == [0, 0, 180, 255], "the blue is as it was")
    }

    private static func thinMark(_ suite: TestSuite) {
        // A dark diagonal wire across bands of grey, on a surround far larger than the piece size: filled tile by tile.
        let image = picture(900, 120) { x, y in
            if abs(y - (20 + x / 12)) <= 2 { return (10, 10, 10, 255) }
            return y < 60 ? (180, 180, 180, 255) : (120, 120, 120, 255)
        }
        let painted = mask(5, (0, 20.5), (899, 95.5))
        let out = bytes(LuskoEditFileRetouch.erase(image, mask: painted, largestPiece: 60_000))
        guard out.count == 900 * 120 * 4 else { return suite.expect(false, "filled") }
        let dark = stride(from: 0, to: out.count, by: 4).filter { out[$0] < 100 }.count
        suite.expect(dark == 0, "\(dark) pixels of the wire are left")
    }

    private static func smaller(_ suite: TestSuite) {
        let image = picture(160, 160) { x, y in
            dot(x, y, 80, 80, 30) ? (255, 0, 0, 255) : (70, 140, 90, 255)
        }
        let out = bytes(LuskoEditFileRetouch.erase(image, mask: mask(34, (80, 80)), largestPiece: 4_000))
        suite.expect(out.count == 160 * 160 * 4, "filled")
        let wrong = out.isEmpty ? -1 : stride(from: 0, to: out.count, by: 4).filter { out[$0] != 70 || out[$0 + 1] != 140 }.count
        suite.expect(wrong == 0, "a large mark worked at a smaller size: \(wrong) pixels wrong")
    }

    private static func redEye(_ suite: TestSuite) {
        suite.expect(LuskoEditFileRetouch.redEye(dotOnGradient()) == nil, "a red dot with no face is not an eye")
        suite.expect(LuskoEditFileRetouch.redEye(picture(64, 64, noise)) == nil, "noise has no eyes")
    }
}
