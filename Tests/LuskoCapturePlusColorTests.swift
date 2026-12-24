// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G2: the colour inspector's maths and decisions
// (docs/lusko/WPG-SHOTTR.md §9.2: M6, M7, M8, M9).
//
// Reference values are PUBLISHED numbers, written out here, never computed from
// the code under test:
// * WCAG 2.x: black on white 21:1 (the definition's extremes); #767676 on white
//   4.54:1 and #777777 on white 4.48:1 (the widely cited AA boundary pair).
// * OKLCH: Bjorn Ottosson, "A perceptual color space for image processing"
//   (2020) and CSS Color 4: red oklch(0.628 0.258 29.23), green
//   oklch(0.866 0.295 142.50), blue oklch(0.452 0.313 264.05), white L = 1, C = 0.
// * sRGB transfer (IEC 61966-2-1): 0.5 encodes 0.2140 linear; 0.04/12.92 on the
//   linear segment.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusColorTests {
    static func run(_ suite: TestSuite) {
        suite.run("ColorMathTests.testWCAGKnownPairs") { testWCAGPairs(suite) }
        suite.run("ColorMathTests.testGradeUsesTheUnroundedRatio") { testGradeUnrounded(suite) }
        suite.run("ColorMathTests.testRatioTextNeverRoundsUp") { testRatioText(suite) }
        suite.run("ColorMathTests.testTransferFunction") { testTransfer(suite) }
        suite.run("ColorMathTests.testOKLCHKnownValues") { testOKLCH(suite) }
        suite.run("ColorMathTests.testGreysHaveNoHue") { testGreys(suite) }
        suite.run("ColorMathTests.testOKLCHRoundTripsThroughTheInverse") { testRoundTrip(suite) }
        suite.run("ColorMathTests.testOKLCHString") { testOKLCHString(suite) }
        suite.run("PixelProbeTests.testDarkestInWindow") { testDarkest(suite) }
        suite.run("PixelProbeTests.testDarkestIsByLuminanceNotByByteSum") { testDarkestLuminance(suite) }
        suite.run("PixelProbeTests.testDarkestClampsAtTheImageEdge") { testDarkestClamp(suite) }
        suite.run("PixelProbeTests.testAverageIsLinearOrSRGBAsSpecified") { testAverageSpace(suite) }
        suite.run("PixelProbeTests.testAverageRectIsInclusiveClampedAndEmptyOutside") { testAverageRect(suite) }
        suite.run("PixelProbeTests.testPixelOutsideTheImageIsNil") { testPixelOutside(suite) }
        suite.run("PixelProbeTests.testBufferFromCGImageIsSRGBAndUnpremultiplied") { testFromCGImage(suite) }
        suite.run("PixelProbeTests.testOpening5KTakesUnder300ms") { testOpen5K(suite) }
        suite.run("InspectorTests.testKeyMap") { testKeys(suite) }
        suite.run("InspectorTests.testCopiesFollowTheChosenFormat") { testCopyFormats(suite) }
        suite.run("InspectorTests.testCopyWithNothingToCopyIsNothing") { testNothingToCopy(suite) }
        suite.run("InspectorTests.testContrastPairAndSummary") { testContrastPair(suite) }
        suite.run("InspectorTests.testFormatCyclesThroughAllAndWraps") { testFormatCycle(suite) }
        suite.run("InspectorTests.testNudgeClampsAndShiftStepsTen") { testNudge(suite) }
        suite.run("InspectorTests.testFitGeometryMapsViewPointsToPixels") { testFit(suite) }
    }

    // MARK: Helpers

    private static func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }

    private static func rgb(_ hex: UInt32) -> LuskoRGB {
        LuskoRGB(r8: UInt8((hex >> 16) & 255), g8: UInt8((hex >> 8) & 255), b8: UInt8(hex & 255))
    }

    /// A solid buffer of `colour`, optionally with some pixels overridden.
    private static func buffer(_ w: Int, _ h: Int, fill: (UInt8, UInt8, UInt8) = (255, 255, 255),
                               set: [(Int, Int, (UInt8, UInt8, UInt8))] = []) -> LuskoPixelBuffer {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            bytes[i * 4] = fill.0; bytes[i * 4 + 1] = fill.1; bytes[i * 4 + 2] = fill.2
        }
        for (x, y, c) in set {
            let i = (y * w + x) * 4
            bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2
        }
        return LuskoPixelBuffer(width: w, height: h, rgba: bytes)!
    }

    // MARK: M6 WCAG

    private static func testWCAGPairs(_ suite: TestSuite) {
        let name = "ColorMathTests.testWCAGKnownPairs"
        let white = rgb(0xFFFFFF)
        suite.expect(near(LuskoColorMath.wcagRatio(rgb(0x000000), white), 21.0, 0.005),
                     "\(name): black on white is 21: got \(LuskoColorMath.wcagRatio(rgb(0x000000), white))")
        suite.expect(near(LuskoColorMath.wcagRatio(white, rgb(0x000000)), 21.0, 0.005),
                     "\(name): order does not matter")
        suite.expect(near(LuskoColorMath.wcagRatio(rgb(0x777777), white), 4.48, 0.005),
                     "\(name): #777777 on white is 4.48: got \(LuskoColorMath.wcagRatio(rgb(0x777777), white))")
        suite.expect(near(LuskoColorMath.wcagRatio(rgb(0x767676), white), 4.54, 0.005),
                     "\(name): #767676 on white is 4.54: got \(LuskoColorMath.wcagRatio(rgb(0x767676), white))")
        suite.expect(near(LuskoColorMath.wcagRatio(white, white), 1.0, 1e-12), "\(name): same colour is 1")
        suite.expect(near(LuskoColorMath.relativeLuminance(rgb(0xFF0000)), 0.2126, 1e-9),
                     "\(name): red luminance is the 0.2126 coefficient")
        suite.expect(near(LuskoColorMath.relativeLuminance(rgb(0x00FF00)), 0.7152, 1e-9),
                     "\(name): green luminance is 0.7152")
        suite.expect(near(LuskoColorMath.relativeLuminance(rgb(0x0000FF)), 0.0722, 1e-9),
                     "\(name): blue luminance is 0.0722")
        let g = LuskoColorMath.wcagGrade(rgb(0x000000), white)
        suite.expect(g.aa && g.aaa && g.aaLarge && g.aaaLarge && g.nonText, "\(name): black on white passes everything")
        let low = LuskoColorMath.wcagGrade(rgb(0x777777), white)
        suite.expect(!low.aa && low.aaLarge && !low.aaa && !low.aaaLarge && low.nonText,
                     "\(name): 4.48 fails AA and AAA, passes AA large and non-text: "
                     + "\(low.aa) \(low.aaLarge) \(low.aaa) \(low.aaaLarge) \(low.nonText)")
        let ok = LuskoColorMath.wcagGrade(rgb(0x767676), white)
        suite.expect(ok.aa && !ok.aaa && ok.aaaLarge, "\(name): 4.54 passes AA and AAA large, fails AAA")
    }

    private static func testGradeUnrounded(_ suite: TestSuite) {
        let name = "ColorMathTests.testGradeUsesTheUnroundedRatio"
        // #767776 on white is 4.49617: it reads 4.50 at two places but fails 4.5.
        let r = LuskoColorMath.wcagRatio(rgb(0x767776), rgb(0xFFFFFF))
        suite.expect(near(r, 4.4962, 0.0005), "\(name): reference ratio is 4.4962: got \(r)")
        suite.expect(LuskoColorMath.wcagGrade(rgb(0x767776), rgb(0xFFFFFF)).aa == false,
                     "\(name): 4.4962 does not pass AA 4.5")
        // Boundaries on plain numbers.
        suite.expect(LuskoWCAGGrade(ratio: 4.5).aa, "\(name): exactly 4.5 passes AA")
        suite.expect(!LuskoWCAGGrade(ratio: 4.4999).aa, "\(name): 4.4999 fails AA")
        suite.expect(LuskoWCAGGrade(ratio: 3.0).aaLarge && !LuskoWCAGGrade(ratio: 2.9999).aaLarge, "\(name): AA large is 3")
        suite.expect(LuskoWCAGGrade(ratio: 7.0).aaa && !LuskoWCAGGrade(ratio: 6.9999).aaa, "\(name): AAA is 7")
        suite.expect(LuskoWCAGGrade(ratio: 4.5).aaaLarge && !LuskoWCAGGrade(ratio: 4.4999).aaaLarge, "\(name): AAA large is 4.5")
    }

    private static func testRatioText(_ suite: TestSuite) {
        let name = "ColorMathTests.testRatioTextNeverRoundsUp"
        suite.expect(LuskoColorMath.ratioText(21.0) == "21.00:1", "\(name): got \(LuskoColorMath.ratioText(21.0))")
        suite.expect(LuskoColorMath.ratioText(4.4962) == "4.49:1", "\(name): 4.4962 reads 4.49:1, got \(LuskoColorMath.ratioText(4.4962))")
        suite.expect(LuskoColorMath.ratioText(4.5) == "4.50:1", "\(name): 4.5 reads 4.50:1")
        suite.expect(LuskoColorMath.ratioText(1.0) == "1.00:1", "\(name): 1 reads 1.00:1")
    }

    private static func testTransfer(_ suite: TestSuite) {
        let name = "ColorMathTests.testTransferFunction"
        suite.expect(near(LuskoColorMath.toLinear(0.5), 0.21404, 0.00001), "\(name): 0.5 -> 0.21404: got \(LuskoColorMath.toLinear(0.5))")
        suite.expect(near(LuskoColorMath.toLinear(0.04), 0.04 / 12.92, 1e-12), "\(name): linear segment")
        suite.expect(near(LuskoColorMath.toLinear(1), 1, 1e-12) && LuskoColorMath.toLinear(0) == 0, "\(name): endpoints")
        suite.expect(near(LuskoColorMath.fromLinear(0.21404), 0.5, 0.00001), "\(name): inverse of 0.5")
        suite.expect(near(LuskoColorMath.fromLinear(LuskoColorMath.toLinear(0.3)), 0.3, 1e-12), "\(name): round trip")
    }

    // MARK: M7 OKLCH

    private static func testOKLCH(_ suite: TestSuite) {
        let name = "ColorMathTests.testOKLCHKnownValues"
        let cases: [(String, UInt32, Double, Double, Double)] = [
            ("red", 0xFF0000, 0.628, 0.258, 29.23),
            ("green", 0x00FF00, 0.866, 0.295, 142.50),
            ("blue", 0x0000FF, 0.452, 0.313, 264.05),
        ]
        for (label, hex, l, c, h) in cases {
            let v = LuskoColorMath.oklch(rgb(hex))
            suite.expect(near(v.l, l, 0.0005), "\(name): \(label) L \(l): got \(v.l)")
            suite.expect(near(v.c, c, 0.0005), "\(name): \(label) C \(c): got \(v.c)")
            suite.expect(v.h.map { near($0, h, 0.005) } == true, "\(name): \(label) H \(h): got \(String(describing: v.h))")
        }
        let white = LuskoColorMath.oklch(rgb(0xFFFFFF))
        suite.expect(near(white.l, 1.0, 0.0005) && near(white.c, 0, 0.0005), "\(name): white L 1 C 0: got \(white)")
        let black = LuskoColorMath.oklch(rgb(0x000000))
        suite.expect(near(black.l, 0, 0.0005) && near(black.c, 0, 0.0005), "\(name): black L 0 C 0: got \(black)")
    }

    private static func testGreys(_ suite: TestSuite) {
        let name = "ColorMathTests.testGreysHaveNoHue"
        for hex: UInt32 in [0x000000, 0x808080, 0xFFFFFF, 0x1A1A1A] {
            suite.expect(LuskoColorMath.oklch(rgb(hex)).h == nil, "\(name): #\(String(hex, radix: 16)) has no hue")
        }
        suite.expect(LuskoColorMath.oklch(rgb(0x808081)).h != nil, "\(name): a one-step tint still has a hue")
    }

    private static func testRoundTrip(_ suite: TestSuite) {
        let name = "ColorMathTests.testOKLCHRoundTripsThroughTheInverse"
        for hex: UInt32 in [0xFF0000, 0x00FF00, 0x0000FF, 0x336699, 0xFFCC00, 0x808080, 0x123456] {
            let c = rgb(hex)
            let back = LuskoColorMath.rgb(from: LuskoColorMath.oklch(c))
            suite.expect(near(back.r, c.r, 1e-4) && near(back.g, c.g, 1e-4) && near(back.b, c.b, 1e-4),
                         "\(name): #\(String(hex, radix: 16)) came back as \(back)")
        }
        // Published inverse: oklch(0.628 0.258 29.23) is sRGB red to 2 dp.
        let red = LuskoColorMath.rgb(from: LuskoOKLCH(l: 0.62796, c: 0.25768, h: 29.2339))
        suite.expect(near(red.r, 1, 0.005) && near(red.g, 0, 0.005) && near(red.b, 0, 0.005), "\(name): published red decodes to red: \(red)")
    }

    private static func testOKLCHString(_ suite: TestSuite) {
        let name = "ColorMathTests.testOKLCHString"
        suite.expect(LuskoColorMath.oklchString(rgb(0xFF0000)) == "oklch(0.628 0.258 29.23)",
                     "\(name): red: got \(LuskoColorMath.oklchString(rgb(0xFF0000)))")
        suite.expect(LuskoColorMath.oklchString(rgb(0x0000FF)) == "oklch(0.452 0.313 264.05)",
                     "\(name): blue: got \(LuskoColorMath.oklchString(rgb(0x0000FF)))")
        suite.expect(LuskoColorMath.oklchString(rgb(0xFFFFFF)) == "oklch(1.000 0.000 0.00)",
                     "\(name): white writes hue 0: got \(LuskoColorMath.oklchString(rgb(0xFFFFFF)))")
    }

    // MARK: M8 text colour

    private static func testDarkest(_ suite: TestSuite) {
        let name = "PixelProbeTests.testDarkestInWindow"
        // Pointer (30,30); the 20x20 window is x 20...39, y 20...39.
        func found(_ x: Int, _ y: Int) -> Bool {
            let b = buffer(60, 60, set: [(x, y, (0, 0, 0))])
            return b.darkestPixel(aroundX: 30, y: 30) == rgb(0x000000)
        }
        suite.expect(found(20, 30), "\(name): a dark pixel on the window's left edge (x 20) is found")
        suite.expect(found(39, 30), "\(name): a dark pixel on the right edge (x 39) is found")
        suite.expect(found(30, 20), "\(name): a dark pixel on the top edge (y 20) is found")
        suite.expect(found(30, 39), "\(name): a dark pixel on the bottom edge (y 39) is found")
        suite.expect(!found(19, 30), "\(name): one pixel left of the window (x 19) is not")
        suite.expect(!found(40, 30), "\(name): one pixel right of the window (x 40) is not")
        suite.expect(!found(30, 19), "\(name): one pixel above (y 19) is not")
        suite.expect(!found(30, 40), "\(name): one pixel below (y 40) is not")
        suite.expect(LuskoPixelBuffer.textWindow == 20, "\(name): the window is 20")
    }

    private static func testDarkestLuminance(_ suite: TestSuite) {
        let name = "PixelProbeTests.testDarkestIsByLuminanceNotByByteSum"
        // Red and blue have equal byte sums; blue is darker by luminance (0.0722 vs 0.2126).
        // Red comes first in reading order, so a tie-on-sum rule would return it.
        let b = buffer(40, 40, set: [(10, 10, (255, 0, 0)), (12, 10, (0, 0, 255))])
        suite.expect(b.darkestPixel(aroundX: 11, y: 11) == rgb(0x0000FF),
                     "\(name): blue wins: got \(String(describing: b.darkestPixel(aroundX: 11, y: 11)))")
        // Two equally dark pixels: the first in reading order.
        let t = buffer(40, 40, set: [(15, 12, (10, 10, 10)), (11, 11, (10, 10, 10)), (12, 11, (9, 9, 9))])
        suite.expect(t.darkestPixel(aroundX: 12, y: 12) == rgb(0x090909), "\(name): the genuinely darkest wins")
    }

    private static func testDarkestClamp(_ suite: TestSuite) {
        let name = "PixelProbeTests.testDarkestClampsAtTheImageEdge"
        let b = buffer(30, 30, set: [(5, 5, (0, 0, 0))])
        suite.expect(b.darkestPixel(aroundX: 0, y: 0) == rgb(0x000000), "\(name): window at the corner reaches (5,5)")
        suite.expect(b.darkestPixel(aroundX: 29, y: 29) == rgb(0xFFFFFF), "\(name): the far corner sees only white")
        suite.expect(b.darkestPixel(aroundX: -1, y: 0) == nil && b.darkestPixel(aroundX: 0, y: 30) == nil,
                     "\(name): pointer outside the image gives nil")
    }

    // MARK: M9 average

    private static func testAverageSpace(_ suite: TestSuite) {
        let name = "PixelProbeTests.testAverageIsLinearOrSRGBAsSpecified"
        let b = buffer(2, 1, set: [(0, 0, (0, 0, 0))])
        let area = LuskoPixelRect(x: 0, y: 0, width: 2, height: 1)
        let enc = b.average(of: area, space: .srgb)
        suite.expect(enc.map { near($0.r, 0.5, 1e-9) && near($0.g, 0.5, 1e-9) } == true, "\(name): encoded mean of black and white is 0.5: \(String(describing: enc))")
        suite.expect(enc?.bytes.r == 128, "\(name): that is byte 128")
        let lin = b.average(of: area, space: .linear)
        // Mean light 0.5 re-encodes to 0.7354 (byte 188).
        suite.expect(lin.map { near($0.r, 0.7354, 0.0005) } == true, "\(name): linear mean is 0.7354: \(String(describing: lin))")
        suite.expect(lin?.bytes.r == 188, "\(name): that is byte 188")
    }

    private static func testAverageRect(_ suite: TestSuite) {
        let name = "PixelProbeTests.testAverageRectIsInclusiveClampedAndEmptyOutside"
        let r = LuskoPixelRect(from: (5, 7), to: (2, 3))
        suite.expect(r == LuskoPixelRect(x: 2, y: 3, width: 4, height: 5), "\(name): corners in either order, both inclusive: \(r)")
        let single = LuskoPixelRect(from: (4, 4), to: (4, 4))
        suite.expect(single.width == 1 && single.height == 1, "\(name): a click selects one pixel")
        let b = buffer(4, 4, set: [(3, 3, (0, 0, 0))])
        // Hangs off the bottom-right: only (3,3) is inside.
        suite.expect(b.average(of: LuskoPixelRect(x: 3, y: 3, width: 5, height: 5), space: .srgb)?.bytes.r == 0,
                     "\(name): clamped to the image")
        suite.expect(b.average(of: LuskoPixelRect(x: 4, y: 0, width: 2, height: 2), space: .srgb) == nil, "\(name): wholly outside is nil")
        suite.expect(b.average(of: LuskoPixelRect(x: -3, y: -3, width: 2, height: 2), space: .srgb) == nil, "\(name): wholly before the origin is nil")
        suite.expect(b.average(of: LuskoPixelRect(x: 0, y: 0, width: 0, height: 3), space: .srgb) == nil, "\(name): empty is nil")
        // 2x2 with one black pixel of four: encoded mean 0.75 -> byte 191 or 192 (0.75*255 = 191.25 -> 191).
        suite.expect(b.average(of: LuskoPixelRect(x: 2, y: 2, width: 2, height: 2), space: .srgb)?.bytes.r == 191,
                     "\(name): three white one black averages to 191")
    }

    private static func testPixelOutside(_ suite: TestSuite) {
        let name = "PixelProbeTests.testPixelOutsideTheImageIsNil"
        let b = buffer(3, 2, set: [(2, 1, (1, 2, 3))])
        suite.expect(b.pixel(x: 2, y: 1) == LuskoRGB(r8: 1, g8: 2, b8: 3), "\(name): last pixel is addressable")
        suite.expect(b.pixel(x: 3, y: 1) == nil && b.pixel(x: 2, y: 2) == nil && b.pixel(x: -1, y: 0) == nil && b.pixel(x: 0, y: -1) == nil,
                     "\(name): outside is nil")
        suite.expect(LuskoPixelBuffer(width: 2, height: 2, rgba: [0, 0, 0]) == nil, "\(name): a short buffer is refused")
    }

    // MARK: Bitmap import

    private static func makeImage(width: Int, height: Int, space: CGColorSpace, info: UInt32,
                                  fill: (CGContext) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { return nil }
        fill(ctx)
        return ctx.makeImage()
    }

    private static func testFromCGImage(_ suite: TestSuite) {
        let name = "PixelProbeTests.testBufferFromCGImageIsSRGBAndUnpremultiplied"
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let img = makeImage(width: 2, height: 1, space: srgb, info: CGImageAlphaInfo.premultipliedLast.rawValue, fill: { ctx in
                  ctx.setFillColor(CGColor(colorSpace: srgb, components: [1, 0, 0, 1])!)
                  ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
                  ctx.setFillColor(CGColor(colorSpace: srgb, components: [0.2, 0.4, 0.8, 0.5])!)
                  ctx.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
              }),
              let b = LuskoPixelBuffer(image: img) else {
            suite.expect(false, "\(name): could not build the fixture")
            return
        }
        suite.expect(b.width == 2 && b.height == 1, "\(name): size")
        suite.expect(b.pixel(x: 0, y: 0) == rgb(0xFF0000), "\(name): opaque red survives")
        // 0.2/0.4/0.8 at alpha 0.5, un-premultiplied, within quantisation of the 8-bit premultiplied store.
        let p = b.pixel(x: 1, y: 0)
        suite.expect(p.map { abs(Int($0.bytes.r) - 51) <= 3 && abs(Int($0.bytes.g) - 102) <= 3 && abs(Int($0.bytes.b) - 204) <= 3 } == true,
                     "\(name): translucent pixel reports its own colour (51,102,204): got \(String(describing: p?.bytes))")
        // Grey ramp in a Generic Gray space converts to the sRGB encoding of the same grey.
        if let gray = CGColorSpace(name: CGColorSpace.linearGray),
           let g = makeImage(width: 1, height: 1, space: gray, info: CGImageAlphaInfo.none.rawValue, fill: { ctx in
               ctx.setFillColor(CGColor(colorSpace: gray, components: [0.2140, 1])!)
               ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
           }),
           let gb = LuskoPixelBuffer(image: g) {
            // linear 0.214 is sRGB-encoded 0.5 (byte 127 or 128).
            let byte = Int(gb.pixel(x: 0, y: 0)?.bytes.r ?? 0)
            suite.expect(abs(byte - 128) <= 2, "\(name): a linear-light grey is converted to sRGB encoding: byte \(byte)")
        } else {
            suite.expect(false, "\(name): could not build the linear-gray fixture")
        }
    }

    private static func testOpen5K(_ suite: TestSuite) {
        let name = "PixelProbeTests.testOpening5KTakesUnder300ms"
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let img = makeImage(width: 5120, height: 2880, space: srgb, info: CGImageAlphaInfo.premultipliedLast.rawValue, fill: { ctx in
                  ctx.setFillColor(CGColor(colorSpace: srgb, components: [0.3, 0.6, 0.9, 1])!)
                  ctx.fill(CGRect(x: 0, y: 0, width: 5120, height: 2880))
              }) else {
            suite.expect(false, "\(name): could not build the 5K fixture")
            return
        }
        let budget = TestSuite.budget(ms: 300)  // 3x on the CI runner (LUSKO_CI=1), 300 elsewhere
        // The 300 ms is this thread's CPU time: a busy Mac makes the thread wait its turn, which the clock on the wall counts
        // and the CPU clock does not. The wall clock has a loose limit of its own, for an open that sleeps or waits on
        // something. The fastest of up to five opens counts: a real slowdown is over the budget every time.
        let wallBudget = budget * 10
        var cpu = Double.infinity, wall = Double.infinity
        for _ in 0..<5 where cpu >= budget || wall >= wallBudget {
            let wallStart = DispatchTime.now().uptimeNanoseconds
            let cpuStart = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let b = LuskoPixelBuffer(image: img)
            cpu = min(cpu, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1_000_000)
            wall = min(wall, Double(DispatchTime.now().uptimeNanoseconds - wallStart) / 1_000_000)
            suite.expect(b?.width == 5120 && b?.height == 2880, "\(name): decoded at full size")
        }
        print("open-5K: \(Int(cpu)) ms CPU, \(Int(wall)) ms elapsed")
        suite.expect(cpu < budget, "\(name): opened with \(Int(cpu)) ms of CPU, budget \(Int(budget))")
        suite.expect(wall < wallBudget, "\(name): opened in \(Int(wall)) ms elapsed, limit \(Int(wallBudget))")
    }

    // MARK: Inspector decisions

    private static func testKeys(_ suite: TestSuite) {
        let name = "InspectorTests.testKeyMap"
        suite.expect(LuskoInspectorKey(characters: "\t", shift: false) == .copyPixel, "\(name): TAB")
        suite.expect(LuskoInspectorKey(characters: "\t", shift: true) == .copyText, "\(name): shift-TAB as tab+shift")
        suite.expect(LuskoInspectorKey(characters: "\u{19}", shift: true) == .copyText, "\(name): shift-TAB as back-tab")
        suite.expect(LuskoInspectorKey(characters: "c", shift: false) == .copyAverage, "\(name): C")
        suite.expect(LuskoInspectorKey(characters: "C", shift: true) == .copyAverage, "\(name): shift-C")
        suite.expect(LuskoInspectorKey(characters: "f", shift: false) == .setForeground, "\(name): F")
        suite.expect(LuskoInspectorKey(characters: "b", shift: false) == .setBackground, "\(name): B")
        suite.expect(LuskoInspectorKey(characters: "x", shift: false) == .swap, "\(name): X")
        suite.expect(LuskoInspectorKey(characters: "l", shift: false) == .toggleLinearAverage, "\(name): L")
        suite.expect(LuskoInspectorKey(characters: "]", shift: false) == .nextFormat, "\(name): ]")
        suite.expect(LuskoInspectorKey(characters: "\u{1B}", shift: false) == .clearSelection, "\(name): Esc")
        suite.expect(LuskoInspectorKey(characters: "k", shift: false) == .copyContrast, "\(name): K")
        suite.expect(LuskoInspectorKey(characters: "q", shift: false) == nil, "\(name): an unmapped key is nil")
    }

    private static func testCopyFormats(_ suite: TestSuite) {
        let name = "InspectorTests.testCopiesFollowTheChosenFormat"
        let b = buffer(30, 30, fill: (255, 0, 0))
        var s = LuskoInspectorState()
        s.pointer = (5, 5)
        suite.expect(s.apply(.copyPixel, in: b) == .copy(text: "#FF0000", what: "Colour"), "\(name): hex: \(s.apply(.copyPixel, in: b))")
        s.bareHex = true
        suite.expect(s.apply(.copyPixel, in: b) == .copy(text: "FF0000", what: "Colour"), "\(name): bare hex")
        s.bareHex = false
        s.format = .rgb
        suite.expect(s.apply(.copyPixel, in: b) == .copy(text: "rgb(255, 0, 0)", what: "Colour"), "\(name): rgb")
        s.format = .hsl
        suite.expect(s.apply(.copyPixel, in: b) == .copy(text: "hsl(0, 100%, 50%)", what: "Colour"), "\(name): hsl")
        s.format = .oklch
        suite.expect(s.apply(.copyPixel, in: b) == .copy(text: "oklch(0.628 0.258 29.23)", what: "Colour"), "\(name): oklch")
        suite.expect(s.apply(.copyText, in: b) == .copy(text: "oklch(0.628 0.258 29.23)", what: "Text colour"), "\(name): text colour copies in the same format")
        s.selection = LuskoPixelRect(from: (0, 0), to: (3, 3))
        suite.expect(s.apply(.copyAverage, in: b) == .copy(text: "oklch(0.628 0.258 29.23)", what: "Average colour"), "\(name): average copies in the same format")
        suite.expect(LuskoColorFormat(upstream: .swiftui) == .swiftui && LuskoColorFormat(upstream: .hex) == .hex
                     && LuskoColorFormat(upstream: .rgb) == .rgb && LuskoColorFormat(upstream: .hsl) == .hsl,
                     "\(name): upstream formats map one to one")
    }

    private static func testNothingToCopy(_ suite: TestSuite) {
        let name = "InspectorTests.testCopyWithNothingToCopyIsNothing"
        let b = buffer(10, 10)
        var s = LuskoInspectorState()
        suite.expect(s.apply(.copyPixel, in: b) == .nothing, "\(name): no pointer, no pixel copy")
        suite.expect(s.apply(.copyText, in: b) == .nothing, "\(name): no pointer, no text copy")
        s.pointer = (1, 1)
        suite.expect(s.apply(.copyAverage, in: b) == .nothing, "\(name): no selection, no average copy")
        suite.expect(s.apply(.copyContrast, in: b) == .nothing, "\(name): no pair, no contrast copy")
        s.pointer = (50, 50)
        suite.expect(s.apply(.copyPixel, in: b) == .nothing, "\(name): pointer outside the image copies nothing")
        suite.expect(s.apply(.clearSelection, in: b) == .nothing, "\(name): nothing selected to clear")
        suite.expect(s.apply(.swap, in: b) == .nothing, "\(name): nothing to swap")
    }

    private static func testContrastPair(_ suite: TestSuite) {
        let name = "InspectorTests.testContrastPairAndSummary"
        // Left half black, right half white.
        var sets: [(Int, Int, (UInt8, UInt8, UInt8))] = []
        for y in 0..<10 { for x in 0..<5 { sets.append((x, y, (0, 0, 0))) } }
        let b = buffer(10, 10, set: sets)
        var s = LuskoInspectorState()
        suite.expect(s.contrastSummary == nil && s.contrast == nil, "\(name): no pair, no readout")
        s.pointer = (1, 1)
        suite.expect(s.apply(.setForeground, in: b) == .redraw, "\(name): F sets the foreground")
        s.pointer = (8, 8)
        suite.expect(s.apply(.setBackground, in: b) == .redraw, "\(name): B with no selection uses the pixel")
        suite.expect(s.contrastSummary == "21.00:1  AA pass, AA large pass, AAA pass, AAA large pass",
                     "\(name): black on white: \(String(describing: s.contrastSummary))")
        suite.expect(s.apply(.copyContrast, in: b) == .copy(text: "21.00:1  AA pass, AA large pass, AAA pass, AAA large pass", what: "Contrast"),
                     "\(name): K copies the line")
        _ = s.apply(.swap, in: b)
        suite.expect(s.foreground == rgb(0xFFFFFF) && s.background == rgb(0x000000), "\(name): X swaps")
        suite.expect(s.contrast.map { near($0.ratio, 21, 0.005) } == true, "\(name): swapping keeps the ratio")
        // B with a selection uses the selection's average: half black half white, encoded mean 0.5 -> #808080.
        s.selection = LuskoPixelRect(from: (0, 0), to: (9, 9))
        s.pointer = (1, 1)
        _ = s.apply(.setBackground, in: b)
        suite.expect(s.background?.bytes.r == 128, "\(name): B prefers the selection's average over the pixel: \(String(describing: s.background?.bytes))")
        // Fails: mid-grey vs white.
        s.foreground = rgb(0x777777)
        s.background = rgb(0xFFFFFF)
        suite.expect(s.contrastSummary == "4.47:1  AA fail, AA large pass, AAA fail, AAA large fail",
                     "\(name): #777777 on white fails AA: \(String(describing: s.contrastSummary))")
        // Linear toggle changes the average.
        s.averageSpace = .srgb
        let encoded = s.averageColor(b)?.bytes.r
        _ = s.apply(.toggleLinearAverage, in: b)
        suite.expect(s.averageSpace == .linear && s.averageColor(b)?.bytes.r == 188 && encoded == 128,
                     "\(name): L switches the average to linear light (128 -> 188)")
    }

    private static func testFormatCycle(_ suite: TestSuite) {
        let name = "InspectorTests.testFormatCyclesThroughAllAndWraps"
        let b = buffer(2, 2)
        var s = LuskoInspectorState(format: .hex)
        var seen: [LuskoColorFormat] = [s.format]
        for _ in 0..<5 {
            _ = s.apply(.nextFormat, in: b)
            seen.append(s.format)
        }
        suite.expect(seen == [.hex, .rgb, .hsl, .swiftui, .oklch, .hex], "\(name): hex rgb hsl swiftui oklch hex: got \(seen)")
    }

    private static func testNudge(_ suite: TestSuite) {
        let name = "InspectorTests.testNudgeClampsAndShiftStepsTen"
        let b = buffer(100, 50)
        var s = LuskoInspectorState()
        s.nudge(dx: 1, dy: 0, step: 1, in: b)
        suite.expect(s.pointer?.x == 51 && s.pointer?.y == 25, "\(name): first nudge starts at the centre (50,25) then moves: \(String(describing: s.pointer))")
        s.nudge(dx: 0, dy: -1, step: 10, in: b)
        suite.expect(s.pointer?.x == 51 && s.pointer?.y == 15, "\(name): shift moves ten")
        s.pointer = (2, 2)
        s.nudge(dx: -1, dy: -1, step: 10, in: b)
        suite.expect(s.pointer?.x == 0 && s.pointer?.y == 0, "\(name): clamped at the top-left")
        s.pointer = (97, 47)
        s.nudge(dx: 1, dy: 1, step: 10, in: b)
        suite.expect(s.pointer?.x == 99 && s.pointer?.y == 49, "\(name): clamped at the last pixel, not one past")
    }

    private static func testFit(_ suite: TestSuite) {
        let name = "InspectorTests.testFitGeometryMapsViewPointsToPixels"
        // 200x100 image in a 400x400 view: scale 2, centred vertically (origin y 100).
        let g = LuskoFitGeometry(viewWidth: 400, viewHeight: 400, imageWidth: 200, imageHeight: 100)
        suite.expect(g.scale == 2 && g.originX == 0 && g.originY == 100, "\(name): scale 2, origin (0,100)")
        let p = g.pixel(atX: 0.5, y: 100.5)
        suite.expect(p?.x == 0 && p?.y == 0, "\(name): the first pixel: \(String(describing: p))")
        let q = g.pixel(atX: 399.9, y: 299.9)
        suite.expect(q?.x == 199 && q?.y == 99, "\(name): the last pixel: \(String(describing: q))")
        suite.expect(g.pixel(atX: 10, y: 99.9) == nil && g.pixel(atX: 10, y: 300.1) == nil, "\(name): the letterbox is outside")
        suite.expect(g.pixel(atX: -0.5, y: 150) == nil && g.pixel(atX: 400, y: 150) == nil, "\(name): left and right of the view are outside")
        let r = g.viewRect(of: LuskoPixelRect(x: 10, y: 5, width: 4, height: 2))
        suite.expect(r.x == 20 && r.y == 110 && r.width == 8 && r.height == 4, "\(name): selection rect in view points: \(r)")
        // Wide view, small image: pillarbox, centre pixel under the centre point.
        let t = LuskoFitGeometry(viewWidth: 300, viewHeight: 100, imageWidth: 10, imageHeight: 10)
        suite.expect(t.scale == 10 && t.originX == 100, "\(name): pillarbox")
        suite.expect(t.pixel(atX: 150, y: 50)?.x == 5 && t.pixel(atX: 150, y: 50)?.y == 5, "\(name): centre pixel")
    }
}
