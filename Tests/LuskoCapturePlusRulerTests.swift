// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G3: the ruler, zoom and pan, guides, loupe window and the ruler's
// key decisions (docs/lusko/WPG-SHOTTR.md §9.2: M10, M11, M12).
//
// Every expectation is a hard-coded number worked out by hand, never read back
// from the constant it pins. Linear-light values used to size the cases:
// sRGB 248 -> 0.9387, 241 -> 0.8795, 234 -> 0.8227, 235 -> 0.8308, 255 -> 1.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusRulerTests {
    static func run(_ suite: TestSuite) {
        suite.run("RulerTests.testFindsEdgesBothSides") { testEdgesBothSides(suite) }
        suite.run("RulerTests.testLogicalVsPhysicalOn2x") { testUnits(suite) }
        suite.run("RulerTests.testToleranceIgnoresAntialiasRamp") { testAntialiasRamp(suite) }
        suite.run("RulerTests.testSensitivityHighVsLow") { testSensitivityHighLow(suite) }
        suite.run("RulerTests.testToleranceEqualToDistanceIsNotAnEdge") { testToleranceBoundary(suite) }
        suite.run("RulerTests.testSensitivityMapping") { testSensitivityMapping(suite) }
        suite.run("RulerTests.testImageBordersOneByOneAndUniform") { testBorders(suite) }
        suite.run("RulerTests.testComparesWithTheStartNotThePreviousPixel") { testGradientDrift(suite) }
        suite.run("RulerTests.testAlphaDifferenceIsAnEdge") { testAlphaEdge(suite) }
        suite.run("RulerTests.testRegionIsFourConnectedAndMeasuredByBoundingBox") { testRegion(suite) }
        suite.run("RulerTests.testRegionSensitivityKeepsOrDropsTheAntialiasRing") { testRegionSensitivity(suite) }
        suite.run("RulerTests.testRegionOnUniformAndTinyImages") { testRegionUniform(suite) }
        suite.run("ViewportTests.testFitMatchesLetterboxGeometry") { testViewportFit(suite) }
        suite.run("ViewportTests.testZoomKeepsThePointUnderTheCursor") { testViewportZoomAnchor(suite) }
        suite.run("ViewportTests.testPanClampsToTheEdgesAndCentresSmallImages") { testViewportClamp(suite) }
        suite.run("ViewportTests.testScaleLimitsAndActualSize") { testViewportLimits(suite) }
        suite.run("ViewportTests.testFitSelectionCentresTheRectangle") { testViewportSelection(suite) }
        suite.run("ViewportTests.testZ-clickTogglesBetweenFitAndZoom") { testViewportToggle(suite) }
        suite.run("ViewportTests.testResizeKeepsFitAndKeepsTheCentreWhenZoomed") { testViewportResize(suite) }
        suite.run("ViewportTests.testPixelHitTestEdges") { testViewportPixel(suite) }
        suite.run("GuideTests.testToggleAddsRemovesAndIgnoresOutOfRange") { testGuides(suite) }
        suite.run("LoupeTests.testWindowSlidesAtBordersAndShrinksOnlyForSmallImages") { testLoupe(suite) }
        suite.run("RulerStateTests.testRulerKeyMap") { testKeyMap(suite) }
        suite.run("RulerStateTests.testZoomKeyMap") { testZoomKeys(suite) }
        suite.run("RulerStateTests.testWhatTheRulerMeasuresAndInWhichOrder") { testCurrentPriority(suite) }
        suite.run("RulerStateTests.testCopyTextFollowsUnitsAndScale") { testCopyText(suite) }
        suite.run("RulerStateTests.testSensitivityKeysStepAndClamp") { testSensitivityKeys(suite) }
        suite.run("RulerStateTests.testGuideKeysNeedAPointerAndClearOnlyWhenPresent") { testGuideKeys(suite) }
        suite.run("RulerStateTests.testImprintMarksLandOnPixelEdges") { testImprint(suite) }
        suite.run("RulerStateTests.testInitSanitises") { testInit(suite) }
        suite.run("RulerDefaultsTests.testSavedSensitivityAndUnitsRoundTripAndGarbageFallsBack") { testDefaults(suite) }
        suite.run("RulerDefaultsTests.testHotkeyShortcutDefaultAndSaved") { testHotkey(suite) }
        suite.run("RulerReadoutTests.testLinesPerDirectionMarkTheImageEdge") { testReadout(suite) }
    }

    // MARK: Helpers

    private typealias Pixel = (r: UInt8, g: UInt8, b: UInt8, a: UInt8)

    private static func grid(_ w: Int, _ h: Int, _ pixel: (Int, Int) -> Pixel) -> LuskoPixelBuffer {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let p = pixel(x, y), i = (y * w + x) * 4
                bytes[i] = p.r; bytes[i + 1] = p.g; bytes[i + 2] = p.b; bytes[i + 3] = p.a
            }
        }
        return LuskoPixelBuffer(width: w, height: h, rgba: bytes)!
    }

    private static func grey(_ v: UInt8, alpha: UInt8 = 255) -> Pixel { (v, v, v, alpha) }

    private static func near(_ a: Double, _ b: Double, _ eps: Double) -> Bool { abs(a - b) <= eps }

    // MARK: M10 edges

    private static func testEdgesBothSides(_ suite: TestSuite) {
        let name = "RulerTests.testFindsEdgesBothSides"
        // 30 x 5: white 0-9, black 10-19, white 20-29.
        let b = grid(30, 5) { x, _ in (10..<20).contains(x) ? grey(0) : grey(255) }
        guard let m = LuskoRuler.measure(b, x: 15, y: 2, sensitivity: 12) else {
            suite.expect(false, "\(name): measure returned nil inside the image")
            return
        }
        suite.expect(m.left.stop == 10 && m.left.steps == 5 && !m.left.hitImageEdge,
                     "\(name): left run ends at 10 after 5 steps, a real edge: \(m.left)")
        suite.expect(m.right.stop == 19 && m.right.steps == 4 && !m.right.hitImageEdge,
                     "\(name): right run ends at 19 after 4 steps, a real edge: \(m.right)")
        suite.expect(m.horizontalLength == 10, "\(name): the black band is 10 wide: got \(m.horizontalLength)")
        suite.expect(m.up.stop == 0 && m.up.hitImageEdge && m.down.stop == 4 && m.down.hitImageEdge,
                     "\(name): vertically the band spans the whole image: \(m.up) \(m.down)")
        suite.expect(m.verticalLength == 5, "\(name): vertical length is the image height: \(m.verticalLength)")
        // From the left white band the run stops at the image border.
        let l = LuskoRuler.measure(b, x: 3, y: 0, sensitivity: 12)!
        suite.expect(l.left.stop == 0 && l.left.steps == 3 && l.left.hitImageEdge,
                     "\(name): left of x=3 runs to the border: \(l.left)")
        suite.expect(l.right.stop == 9 && !l.right.hitImageEdge, "\(name): right of x=3 stops at the band: \(l.right)")
        // Standing on the first black pixel: the left neighbour already differs.
        let edge = LuskoRuler.measure(b, x: 10, y: 1, sensitivity: 12)!
        suite.expect(edge.left.stop == 10 && edge.left.steps == 0, "\(name): zero steps when the next pixel differs: \(edge.left)")
    }

    // MARK: M11 units

    private static func testUnits(_ suite: TestSuite) {
        let name = "RulerTests.testLogicalVsPhysicalOn2x"
        suite.expect(LuskoRulerUnitMath.text(pixels: 40, scale: 2, units: .logical) == "20 pt",
                     "\(name): 40 px on a 2x capture is 20 pt: got \(LuskoRulerUnitMath.text(pixels: 40, scale: 2, units: .logical))")
        suite.expect(LuskoRulerUnitMath.text(pixels: 40, scale: 2, units: .physical) == "40 px",
                     "\(name): physical stays 40 px")
        suite.expect(LuskoRulerUnitMath.sizeText(width: 40, height: 21, scale: 2, units: .logical) == "20 \u{00D7} 10.5 pt",
                     "\(name): 40 x 21 at 2x is 20 x 10.5 pt: got \(LuskoRulerUnitMath.sizeText(width: 40, height: 21, scale: 2, units: .logical))")
        suite.expect(LuskoRulerUnitMath.text(pixels: 1, scale: 3, units: .logical) == "0.33 pt",
                     "\(name): 1 px at 3x is 0.33 pt (two decimals)")
        suite.expect(LuskoRulerUnitMath.text(pixels: 2, scale: 3, units: .logical) == "0.67 pt",
                     "\(name): 2 px at 3x is 0.6667 and rounds to 0.67 (not truncated to 0.66)")
        suite.expect(LuskoRulerUnitMath.text(pixels: 10, scale: 4, units: .logical) == "2.5 pt",
                     "\(name): trailing zeros are dropped: 2.5, not 2.50")
        suite.expect(LuskoRulerUnitMath.text(pixels: 40, scale: 0, units: .logical) == "40 pt",
                     "\(name): a zero scale counts as 1")
        suite.expect(LuskoRulerUnitMath.text(pixels: 40, scale: -2, units: .logical) == "40 pt",
                     "\(name): a negative scale counts as 1")
        suite.expect(LuskoRulerUnitMath.text(pixels: 0, scale: 2, units: .logical) == "0 pt", "\(name): zero")
        suite.expect(near(LuskoRulerUnitMath.value(pixels: 7, scale: 2, units: .logical), 3.5, 1e-12),
                     "\(name): 7 px at 2x is 3.5")
    }

    // MARK: M12 sensitivity

    private static func testAntialiasRamp(_ suite: TestSuite) {
        let name = "RulerTests.testToleranceIgnoresAntialiasRamp"
        // 12 x 1: white 0-5, one faint anti-alias pixel (248) at 6, black 7-11.
        let b = grid(12, 1) { x, _ in x < 6 ? grey(255) : (x == 6 ? grey(248) : grey(0)) }
        let normal = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 12)!
        suite.expect(normal.right.stop == 6 && !normal.right.hitImageEdge,
                     "\(name): at the default sensitivity the faint pixel is part of the white run, edge at 7: \(normal.right)")
        let strict = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 100)!
        suite.expect(strict.right.stop == 5,
                     "\(name): at sensitivity 100 (tolerance 0) the faint pixel is already an edge: \(strict.right)")
        suite.expect(LuskoRulerSensitivity.tolerance(LuskoRulerSensitivity.default) > 0.2,
                     "\(name): the default tolerance is well above zero")
    }

    private static func testSensitivityHighLow(_ suite: TestSuite) {
        let name = "RulerTests.testSensitivityHighVsLow"
        // 12 x 1: white 0-5, light grey 235 at 6-11 (colour distance 0.2931).
        let b = grid(12, 1) { x, _ in x < 6 ? grey(255) : grey(235) }
        let low = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 0)!
        suite.expect(low.right.stop == 11 && low.right.hitImageEdge,
                     "\(name): at sensitivity 0 (tolerance 0.30) the light grey is not an edge: \(low.right)")
        let normal = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 12)!
        suite.expect(normal.right.stop == 5 && !normal.right.hitImageEdge,
                     "\(name): at the default (0.2323) it is an edge: \(normal.right)")
        let high = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 95)!
        suite.expect(high.right.stop == 5 && !high.right.hitImageEdge,
                     "\(name): at 95 it is an edge: \(high.right)")
        // Out-of-range settings clamp instead of misbehaving.
        let below = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: -40)!
        let above = LuskoRuler.measure(b, x: 2, y: 0, sensitivity: 400)!
        suite.expect(below == low, "\(name): -40 behaves as 0")
        suite.expect(above.right.stop == 5, "\(name): 400 behaves as 100 (an edge)")
    }

    private static func testToleranceBoundary(_ suite: TestSuite) {
        let name = "RulerTests.testToleranceEqualToDistanceIsNotAnEdge"
        let b = grid(4, 1) { x, _ in x < 2 ? grey(255) : grey(235) }
        guard let d = LuskoRuler.difference(b, (0, 0), (3, 0)) else {
            suite.expect(false, "\(name): difference nil inside the image")
            return
        }
        suite.expect(near(d, 0.2931, 0.001), "\(name): white vs 235 grey is 0.2931 apart: got \(d)")
        let equal = LuskoRuler.ray(b, x: 0, y: 0, direction: .right, tolerance: d)!
        suite.expect(equal.hitImageEdge && equal.stop == 3,
                     "\(name): a distance exactly equal to the tolerance is still the same colour: \(equal)")
        let under = LuskoRuler.ray(b, x: 0, y: 0, direction: .right, tolerance: d - 1e-9)!
        suite.expect(!under.hitImageEdge && under.stop == 1,
                     "\(name): a hair under the distance is an edge: \(under)")
        suite.expect(LuskoRuler.difference(b, (0, 0), (4, 0)) == nil && LuskoRuler.difference(b, (-1, 0), (0, 0)) == nil,
                     "\(name): outside the image has no difference")
    }

    private static func testSensitivityMapping(_ suite: TestSuite) {
        let name = "RulerTests.testSensitivityMapping"
        suite.expect(near(LuskoRulerSensitivity.tolerance(0), 0.30, 1e-12), "\(name): 0 -> 0.30")
        suite.expect(near(LuskoRulerSensitivity.tolerance(100), 0, 1e-12), "\(name): 100 -> 0")
        suite.expect(near(LuskoRulerSensitivity.tolerance(50), 0.075, 1e-12), "\(name): 50 -> 0.075")
        suite.expect(near(LuskoRulerSensitivity.tolerance(12), 0.232320, 1e-6), "\(name): 12 -> 0.23232")
        suite.expect(LuskoRulerSensitivity.tolerance(-5) == LuskoRulerSensitivity.tolerance(0), "\(name): below range clamps")
        suite.expect(LuskoRulerSensitivity.tolerance(150) == LuskoRulerSensitivity.tolerance(100), "\(name): above range clamps")
        var previous = Double.infinity
        var strictlyFalling = true
        for s in 0...100 {
            let t = LuskoRulerSensitivity.tolerance(s)
            if !(t < previous) { strictlyFalling = false }
            previous = t
        }
        suite.expect(strictlyFalling, "\(name): more sensitive always means a smaller tolerance")
        suite.expect(LuskoRulerSensitivity.default == 12 && LuskoRulerSensitivity.step == 4, "\(name): default 12, step 4")
    }

    // MARK: Borders, tiny, uniform

    private static func testBorders(_ suite: TestSuite) {
        let name = "RulerTests.testImageBordersOneByOneAndUniform"
        let one = grid(1, 1) { _, _ in grey(7) }
        let m1 = LuskoRuler.measure(one, x: 0, y: 0, sensitivity: 12)!
        suite.expect([m1.left, m1.right, m1.up, m1.down].allSatisfy { $0.steps == 0 && $0.hitImageEdge },
                     "\(name): a 1x1 image: every ray is zero steps and hits the border")
        suite.expect(m1.horizontalLength == 1 && m1.verticalLength == 1, "\(name): 1x1 lengths are 1")
        suite.expect(LuskoRuler.measure(one, x: 1, y: 0, sensitivity: 12) == nil
                     && LuskoRuler.measure(one, x: 0, y: -1, sensitivity: 12) == nil,
                     "\(name): a pointer outside the image measures nothing")
        let uniform = grid(4, 3) { _, _ in grey(90) }
        let u = LuskoRuler.measure(uniform, x: 2, y: 1, sensitivity: 100)!
        suite.expect(u.left.stop == 0 && u.right.stop == 3 && u.up.stop == 0 && u.down.stop == 2,
                     "\(name): a uniform image runs border to border even at sensitivity 100: \(u)")
        suite.expect(u.horizontalLength == 4 && u.verticalLength == 3, "\(name): uniform lengths are the image size")
        suite.expect([u.left, u.right, u.up, u.down].allSatisfy { $0.hitImageEdge }, "\(name): all four hit the border")
        // A single column and a single row.
        let column = grid(1, 5) { _, y in y < 2 ? grey(0) : grey(255) }
        let c = LuskoRuler.measure(column, x: 0, y: 3, sensitivity: 12)!
        suite.expect(c.up.stop == 2 && !c.up.hitImageEdge && c.down.stop == 4 && c.down.hitImageEdge
                        && c.left.hitImageEdge && c.right.hitImageEdge,
                     "\(name): 1x5 column: edge above at row 2, border below: \(c)")
        suite.expect(c.verticalLength == 3 && c.horizontalLength == 1, "\(name): 1x5 lengths 3 and 1")
        // The image corners.
        let corner = LuskoRuler.measure(uniform, x: 3, y: 2, sensitivity: 12)!
        suite.expect(corner.right.steps == 0 && corner.down.steps == 0 && corner.left.steps == 3 && corner.up.steps == 2,
                     "\(name): bottom-right corner: 0, 0, 3, 2 steps")
    }

    private static func testGradientDrift(_ suite: TestSuite) {
        let name = "RulerTests.testComparesWithTheStartNotThePreviousPixel"
        // 255, 248, 241, 234, 227, 220: each step is under 0.12 apart, but 234 is 0.307 from 255.
        let values: [UInt8] = [255, 248, 241, 234, 227, 220]
        let b = grid(6, 1) { x, _ in grey(values[x]) }
        let r = LuskoRuler.ray(b, x: 0, y: 0, direction: .right, tolerance: LuskoRulerSensitivity.tolerance(12))!
        suite.expect(r.stop == 2 && r.steps == 2 && !r.hitImageEdge,
                     "\(name): a slow ramp ends the run once it is far from the START (stop 2): \(r)")
        // Standing on the far end of the ramp scans back the same way.
        let back = LuskoRuler.ray(b, x: 5, y: 0, direction: .left, tolerance: LuskoRulerSensitivity.tolerance(12))!
        suite.expect(back.stop == 3 && !back.hitImageEdge, "\(name): scanning back from 220 stops at 227's neighbour 3: \(back)")
    }

    private static func testAlphaEdge(_ suite: TestSuite) {
        let name = "RulerTests.testAlphaDifferenceIsAnEdge"
        let b = grid(6, 1) { x, _ in x < 3 ? grey(200) : grey(200, alpha: 0) }
        let r = LuskoRuler.ray(b, x: 0, y: 0, direction: .right, tolerance: LuskoRulerSensitivity.tolerance(12))!
        suite.expect(r.stop == 2 && !r.hitImageEdge,
                     "\(name): the same colour at alpha 0 ends the run (colour distance 0, alpha distance 1): \(r)")
    }

    // MARK: Region (outer size)

    private static func testRegion(_ suite: TestSuite) {
        let name = "RulerTests.testRegionIsFourConnectedAndMeasuredByBoundingBox"
        // 8 x 6: a black bar at x=4 splits white into 0-3 and 5-7.
        let split = grid(8, 6) { x, _ in x == 4 ? grey(0) : grey(255) }
        let left = LuskoRuler.region(split, x: 1, y: 2, sensitivity: 12)!
        suite.expect(left.bounds == LuskoPixelRect(x: 0, y: 0, width: 4, height: 6) && left.pixelCount == 24,
                     "\(name): left half only: 4 x 6, 24 pixels: \(left)")
        let right = LuskoRuler.region(split, x: 6, y: 0, sensitivity: 12)!
        suite.expect(right.bounds == LuskoPixelRect(x: 5, y: 0, width: 3, height: 6) && right.pixelCount == 18,
                     "\(name): right half: 3 x 6, 18 pixels: \(right)")
        // L-shape: a black 3 x 2 block in the top-right of a 5 x 5 white image.
        let lshape = grid(5, 5) { x, y in (x >= 2 && y < 2) ? grey(0) : grey(255) }
        let l = LuskoRuler.region(lshape, x: 0, y: 0, sensitivity: 12)!
        suite.expect(l.bounds == LuskoPixelRect(x: 0, y: 0, width: 5, height: 5) && l.pixelCount == 19,
                     "\(name): the L fills the bounding box but counts only its 19 pixels: \(l)")
        // Diagonal neighbours do not connect.
        let diagonal = grid(3, 3) { x, y in x == y && x < 2 ? grey(255) : grey(0) }
        let d = LuskoRuler.region(diagonal, x: 0, y: 0, sensitivity: 12)!
        suite.expect(d.pixelCount == 1 && d.bounds == LuskoPixelRect(x: 0, y: 0, width: 1, height: 1),
                     "\(name): (0,0) and (1,1) touch only at a corner: 4-connectivity gives 1 pixel: \(d)")
        suite.expect(LuskoRuler.region(split, x: 8, y: 0, sensitivity: 12) == nil, "\(name): outside the image is nil")
        // A winding path: the whole snake, bounding box wider than any one row.
        let snake = grid(5, 3) { x, y in
            (y == 1 && x >= 1) ? grey(0) : grey(255)
        }
        let s = LuskoRuler.region(snake, x: 0, y: 0, sensitivity: 12)!
        suite.expect(s.pixelCount == 11 && s.bounds == LuskoPixelRect(x: 0, y: 0, width: 5, height: 3),
                     "\(name): flood goes around a wall through the open column: 11 pixels, 5 x 3: \(s)")
    }

    private static func testRegionSensitivity(_ suite: TestSuite) {
        let name = "RulerTests.testRegionSensitivityKeepsOrDropsTheAntialiasRing"
        // 7 x 7 black (0) with a near-black ring (6) at distance 1 around a centre 3 x 3 of pure black.
        let b = grid(7, 7) { x, y in
            let inCore = (2...4).contains(x) && (2...4).contains(y)
            let inRing = (1...5).contains(x) && (1...5).contains(y)
            if inCore { return grey(0) }
            return inRing ? grey(6) : grey(255)
        }
        let loose = LuskoRuler.region(b, x: 3, y: 3, sensitivity: 12)!
        suite.expect(loose.bounds == LuskoPixelRect(x: 1, y: 1, width: 5, height: 5) && loose.pixelCount == 25,
                     "\(name): at the default the near-black ring belongs to the object (5 x 5): \(loose)")
        let strict = LuskoRuler.region(b, x: 3, y: 3, sensitivity: 100)!
        suite.expect(strict.bounds == LuskoPixelRect(x: 2, y: 2, width: 3, height: 3) && strict.pixelCount == 9,
                     "\(name): at 100 only the pure-black core (3 x 3) counts: \(strict)")
    }

    private static func testRegionUniform(_ suite: TestSuite) {
        let name = "RulerTests.testRegionOnUniformAndTinyImages"
        let uniform = grid(6, 4) { _, _ in grey(33) }
        let r = LuskoRuler.region(uniform, x: 5, y: 3, sensitivity: 100)!
        suite.expect(r.bounds == LuskoPixelRect(x: 0, y: 0, width: 6, height: 4) && r.pixelCount == 24,
                     "\(name): a uniform image is one region of its whole area: \(r)")
        let one = LuskoRuler.region(grid(1, 1) { _, _ in grey(1) }, x: 0, y: 0, sensitivity: 12)!
        suite.expect(one.bounds == LuskoPixelRect(x: 0, y: 0, width: 1, height: 1) && one.pixelCount == 1,
                     "\(name): 1x1: \(one)")
        // Same colour, different alpha: the region stops at the transparent pixel.
        let seeThrough = grid(4, 1) { x, _ in x < 2 ? grey(120) : grey(120, alpha: 0) }
        let t = LuskoRuler.region(seeThrough, x: 0, y: 0, sensitivity: 12)!
        suite.expect(t.pixelCount == 2 && t.bounds == LuskoPixelRect(x: 0, y: 0, width: 2, height: 1),
                     "\(name): alpha is part of the difference in a region too: \(t)")
        let alone = grid(3, 1) { x, _ in x == 1 ? grey(0) : grey(255) }
        let a = LuskoRuler.region(alone, x: 1, y: 0, sensitivity: 12)!
        suite.expect(a.pixelCount == 1 && a.bounds == LuskoPixelRect(x: 1, y: 0, width: 1, height: 1),
                     "\(name): a lone one-pixel object is a 1 x 1 region: \(a)")
    }

    // MARK: Viewport

    private static func vp(_ vw: Double, _ vh: Double, _ iw: Int, _ ih: Int) -> LuskoViewport {
        LuskoViewport(viewWidth: vw, viewHeight: vh, imageWidth: iw, imageHeight: ih)
    }

    private static func testViewportFit(_ suite: TestSuite) {
        let name = "ViewportTests.testFitMatchesLetterboxGeometry"
        let v = vp(200, 100, 100, 100)
        suite.expect(v.scale == 1 && v.originX == 50 && v.originY == 0 && v.isFit,
                     "\(name): 100x100 in 200x100 fits at 1x, centred horizontally: \(v.scale) \(v.originX) \(v.originY)")
        let big = vp(500, 500, 1000, 1000)
        suite.expect(big.scale == 0.5 && big.originX == 0 && big.originY == 0, "\(name): 1000 in 500 is 0.5x")
        let r = big.viewRect(of: LuskoPixelRect(x: 100, y: 200, width: 40, height: 20))
        suite.expect(r.x == 50 && r.y == 100 && r.width == 20 && r.height == 10, "\(name): view rect of a pixel rect: \(r)")
        suite.expect(v.viewX(ofPixelEdge: 10) == 60 && v.viewY(ofPixelEdge: 10) == 10, "\(name): pixel edge to view")
    }

    private static func testViewportZoomAnchor(_ suite: TestSuite) {
        let name = "ViewportTests.testZoomKeepsThePointUnderTheCursor"
        var v = vp(400, 400, 100, 100)  // fit scale 4
        let before = v.pixel(atX: 100, y: 100)
        suite.expect(before?.x == 25 && before?.y == 25, "\(name): at fit, view (100,100) is pixel (25,25)")
        v.zoom(by: 2, around: (100, 100))
        suite.expect(v.scale == 8 && !v.isFit, "\(name): scale doubled to 8 and no longer fit: \(v.scale)")
        let after = v.pixel(atX: 100, y: 100)
        suite.expect(after?.x == 25 && after?.y == 25, "\(name): the same pixel is still under (100,100): \(String(describing: after))")
        suite.expect(v.originX == -100 && v.originY == -100, "\(name): origin moved to keep it there: \(v.originX) \(v.originY)")
        v.zoom(by: 0.5, around: (100, 100))
        suite.expect(v.scale == 4 && v.originX == 0 && v.originY == 0, "\(name): zooming back out restores the fit origin")
        var w = vp(400, 400, 1000, 1000)
        w.zoom(by: .nan)
        w.zoom(by: 0)
        w.zoom(by: -2)
        suite.expect(w.isFit && w.scale == 0.4, "\(name): nonsense factors are ignored")
    }

    private static func testViewportClamp(_ suite: TestSuite) {
        let name = "ViewportTests.testPanClampsToTheEdgesAndCentresSmallImages"
        var v = vp(100, 100, 1000, 1000)
        v.actualSize()  // scale 1, centred on the view centre
        suite.expect(v.scale == 1 && v.originX == -450 && v.originY == -450,
                     "\(name): 100% around the view centre shows the image centre: \(v.originX) \(v.originY)")
        v.pan(dx: 99_999, dy: 99_999)
        suite.expect(v.originX == 0 && v.originY == 0, "\(name): dragging past the top-left stops at the image corner")
        v.pan(dx: -99_999, dy: -99_999)
        suite.expect(v.originX == -900 && v.originY == -900,
                     "\(name): dragging past the bottom-right stops with the far edge at the view edge: \(v.originX)")
        var small = vp(400, 300, 100, 100)  // fit scale 3
        small.zoom(by: 0.5)  // 1.5x, still smaller than the view
        small.pan(dx: 500, dy: -500)
        suite.expect(small.originX == 125 && small.originY == 75,
                     "\(name): an image smaller than the view stays centred however it is dragged: \(small.originX) \(small.originY)")
        suite.expect(!small.isFit, "\(name): panning clears the fit flag")
    }

    private static func testViewportLimits(_ suite: TestSuite) {
        let name = "ViewportTests.testScaleLimitsAndActualSize"
        var v = vp(400, 400, 1000, 1000)
        v.zoom(by: 1e9)
        suite.expect(v.scale == 64, "\(name): the largest scale is 64: got \(v.scale)")
        v.zoom(by: 1e-12)
        suite.expect(v.scale == 0.02, "\(name): the smallest scale is 0.02: got \(v.scale)")
        v.actualSize()
        suite.expect(v.scale == 1, "\(name): actual size is 1")
        var s = vp(400, 400, 100, 100)
        s.zoom(by: 100)
        s.fit()
        suite.expect(s.isFit && s.scale == 4 && s.originX == 0, "\(name): fit() restores the fitted state")
    }

    private static func testViewportSelection(_ suite: TestSuite) {
        let name = "ViewportTests.testFitSelectionCentresTheRectangle"
        var v = vp(500, 500, 1000, 1000)
        v.zoom(toFit: LuskoPixelRect(x: 100, y: 100, width: 100, height: 50))
        suite.expect(v.scale == 5, "\(name): 100 wide into 500 is 5x: got \(v.scale)")
        let r = v.viewRect(of: LuskoPixelRect(x: 100, y: 100, width: 100, height: 50))
        suite.expect(r.x == 0 && r.y == 125 && r.width == 500 && r.height == 250,
                     "\(name): the selection fills the width and is centred vertically: \(r)")
        let before = v
        v.zoom(toFit: LuskoPixelRect(x: 0, y: 0, width: 0, height: 5))
        suite.expect(v == before, "\(name): an empty rectangle changes nothing")
        v.zoom(toFit: LuskoPixelRect(x: 10, y: 10, width: 1, height: 1))
        suite.expect(v.scale == 64, "\(name): one pixel zooms to the 64x limit, not 500x: \(v.scale)")
    }

    private static func testViewportToggle(_ suite: TestSuite) {
        let name = "ViewportTests.testZ-clickTogglesBetweenFitAndZoom"
        var v = vp(500, 500, 1000, 1000)  // fit 0.5
        v.toggleZoom(around: (250, 250))
        suite.expect(v.scale == 1 && !v.isFit, "\(name): fit 0.5 zooms to 100%: \(v.scale)")
        let p = v.pixel(atX: 250, y: 250)
        suite.expect(p?.x == 500 && p?.y == 500, "\(name): the clicked point stays put (pixel 500,500): \(String(describing: p))")
        v.toggleZoom(around: (250, 250))
        suite.expect(v.isFit && v.scale == 0.5, "\(name): a second toggle returns to fit")
        var small = vp(400, 400, 100, 100)  // fit 4: already above 100%
        small.toggleZoom(around: (200, 200))
        suite.expect(small.scale == 8, "\(name): from a fit above 100% the toggle doubles instead of shrinking: \(small.scale)")
    }

    private static func testViewportResize(_ suite: TestSuite) {
        let name = "ViewportTests.testResizeKeepsFitAndKeepsTheCentreWhenZoomed"
        var v = vp(400, 400, 100, 100)
        v.resize(viewWidth: 800, viewHeight: 400)
        suite.expect(v.isFit && v.scale == 4 && v.originX == 200, "\(name): a fitted image refits and recentres: \(v.scale) \(v.originX)")
        // The aspect ratio changes: a fitted image must refit (scale 4 -> 1), not just recentre.
        var tall = vp(400, 400, 100, 100)
        tall.resize(viewWidth: 400, viewHeight: 100)
        suite.expect(tall.isFit && tall.scale == 1 && tall.originX == 150 && tall.originY == 0,
                     "\(name): a fitted image refits to the new shape: \(tall.scale) \(tall.originX)")
        var z = vp(400, 400, 1000, 1000)
        z.actualSize(around: (200, 200))  // image point (500,500) under the view centre
        z.resize(viewWidth: 600, viewHeight: 600)
        let c = z.pixel(atX: 300, y: 300)
        suite.expect(c?.x == 500 && c?.y == 500, "\(name): the pixel at the view centre is still the centre pixel: \(String(describing: c))")
        let same = z
        z.resize(viewWidth: 0, viewHeight: 10)
        suite.expect(z == same, "\(name): a zero-size view is ignored")
    }

    private static func testViewportPixel(_ suite: TestSuite) {
        let name = "ViewportTests.testPixelHitTestEdges"
        let v = vp(200, 100, 100, 100)  // origin x 50, scale 1
        suite.expect(v.pixel(atX: 49.99, y: 10) == nil, "\(name): left of the image is outside")
        suite.expect(v.pixel(atX: 50, y: 0)?.x == 0, "\(name): the first column starts at the origin")
        suite.expect(v.pixel(atX: 149.99, y: 99.99)?.x == 99, "\(name): the last pixel's far edge is inside")
        suite.expect(v.pixel(atX: 150, y: 10) == nil, "\(name): the image's right edge itself is outside")
        suite.expect(v.pixel(atX: 60, y: -0.01) == nil, "\(name): above the image is outside")
    }

    // MARK: Guides, loupe

    private static func testGuides(_ suite: TestSuite) {
        let name = "GuideTests.testToggleAddsRemovesAndIgnoresOutOfRange"
        var g: [LuskoGuide] = []
        g = LuskoGuides.toggled(g, axis: .vertical, at: 5, imageWidth: 10, imageHeight: 4)
        g = LuskoGuides.toggled(g, axis: .horizontal, at: 3, imageWidth: 10, imageHeight: 4)
        suite.expect(g == [LuskoGuide(axis: .vertical, position: 5), LuskoGuide(axis: .horizontal, position: 3)],
                     "\(name): two guides in the order added: \(g)")
        g = LuskoGuides.toggled(g, axis: .vertical, at: 5, imageWidth: 10, imageHeight: 4)
        suite.expect(g == [LuskoGuide(axis: .horizontal, position: 3)], "\(name): a second press on the same line removes it: \(g)")
        let kept = LuskoGuides.toggled(g, axis: .horizontal, at: 4, imageWidth: 10, imageHeight: 4)
        suite.expect(kept == g, "\(name): row 4 of a 4-row image does not exist")
        let kept2 = LuskoGuides.toggled(g, axis: .vertical, at: -1, imageWidth: 10, imageHeight: 4)
        suite.expect(kept2 == g, "\(name): a negative position is ignored")
        let same = LuskoGuides.toggled([], axis: .vertical, at: 3, imageWidth: 10, imageHeight: 4)
        let other = LuskoGuides.toggled([], axis: .horizontal, at: 3, imageWidth: 10, imageHeight: 4)
        suite.expect(same != other, "\(name): a vertical and a horizontal guide at 3 are different guides")
    }

    private static func testLoupe(_ suite: TestSuite) {
        let name = "LoupeTests.testWindowSlidesAtBordersAndShrinksOnlyForSmallImages"
        let mid = LuskoLoupe.sourceRect(centerX: 50, centerY: 40, radius: 4, imageWidth: 100, imageHeight: 100)
        suite.expect(mid == LuskoPixelRect(x: 46, y: 36, width: 9, height: 9), "\(name): centred 9x9: \(String(describing: mid))")
        let corner = LuskoLoupe.sourceRect(centerX: 0, centerY: 0, radius: 4, imageWidth: 100, imageHeight: 100)
        suite.expect(corner == LuskoPixelRect(x: 0, y: 0, width: 9, height: 9),
                     "\(name): at the corner the window slides, it keeps its 9x9 size: \(String(describing: corner))")
        let far = LuskoLoupe.sourceRect(centerX: 99, centerY: 99, radius: 4, imageWidth: 100, imageHeight: 100)
        suite.expect(far == LuskoPixelRect(x: 91, y: 91, width: 9, height: 9), "\(name): far corner: \(String(describing: far))")
        let tiny = LuskoLoupe.sourceRect(centerX: 1, centerY: 0, radius: 4, imageWidth: 3, imageHeight: 2)
        suite.expect(tiny == LuskoPixelRect(x: 0, y: 0, width: 3, height: 2), "\(name): a 3x2 image gives the whole image: \(String(describing: tiny))")
        let one = LuskoLoupe.sourceRect(centerX: 0, centerY: 0, radius: 0, imageWidth: 1, imageHeight: 1)
        suite.expect(one == LuskoPixelRect(x: 0, y: 0, width: 1, height: 1), "\(name): radius 0 on 1x1")
        suite.expect(LuskoLoupe.sourceRect(centerX: 100, centerY: 0, radius: 4, imageWidth: 100, imageHeight: 100) == nil
                     && LuskoLoupe.sourceRect(centerX: 0, centerY: -1, radius: 4, imageWidth: 100, imageHeight: 100) == nil
                     && LuskoLoupe.sourceRect(centerX: 0, centerY: 0, radius: -1, imageWidth: 100, imageHeight: 100) == nil,
                     "\(name): a centre outside the image, or a negative radius, has no window")
    }

    // MARK: Keys and state

    private static func testKeyMap(_ suite: TestSuite) {
        let name = "RulerStateTests.testRulerKeyMap"
        func key(_ c: String, option: Bool = false, command: Bool = false, control: Bool = false) -> LuskoRulerKey? {
            LuskoRulerKey(characters: c, option: option, command: command, control: control)
        }
        suite.expect(key("r") == .toggle && key("R") == .toggle, "\(name): R toggles")
        suite.expect(key("u") == .toggleUnits, "\(name): U toggles units")
        suite.expect(key(".") == .moreSensitive && key(",") == .lessSensitive, "\(name): . more, , less")
        suite.expect(key("m") == .copyMeasurement && key("i") == .imprint, "\(name): M copies, I imprints")
        suite.expect(key("s", option: true) == .verticalGuide && key("d", option: true) == .horizontalGuide,
                     "\(name): option-S vertical, option-D horizontal")
        suite.expect(key("\u{7F}", option: true) == .clearGuides, "\(name): option-delete clears guides")
        suite.expect(key("s") == nil && key("d") == nil, "\(name): bare S and D are not guide keys")
        suite.expect(key("r", option: true) == nil, "\(name): option-R is not the ruler toggle")
        suite.expect(key("r", command: true) == nil && key("r", control: true) == nil, "\(name): command/control chords are not ruler keys")
        suite.expect(key("c") == nil && key("\t") == nil, "\(name): the colour inspector's keys are not ruler keys")
    }

    private static func testZoomKeys(_ suite: TestSuite) {
        let name = "RulerStateTests.testZoomKeyMap"
        suite.expect(LuskoZoomKey(characters: "1", command: true) == .fit, "\(name): cmd-1 fit")
        suite.expect(LuskoZoomKey(characters: "0", command: true) == .actualSize, "\(name): cmd-0 100%")
        suite.expect(LuskoZoomKey(characters: "2", command: true) == .fitSelection, "\(name): cmd-2 selection")
        suite.expect(LuskoZoomKey(characters: "=", command: true) == .zoomIn && LuskoZoomKey(characters: "+", command: true) == .zoomIn,
                     "\(name): cmd-= and cmd-+ zoom in")
        suite.expect(LuskoZoomKey(characters: "-", command: true) == .zoomOut, "\(name): cmd-minus zooms out")
        suite.expect(LuskoZoomKey(characters: "1", command: false) == nil, "\(name): without command it is not a zoom key")
        suite.expect(LuskoZoomKey(characters: "3", command: true) == nil, "\(name): cmd-3 is nothing")
        suite.expect(LuskoZoomKey.step == 1.25, "\(name): one step is 1.25x")
    }

    private static func state(scale: Double = 1, units: LuskoRulerUnits = .logical, enabled: Bool = true) -> LuskoRulerState {
        var s = LuskoRulerState(scale: scale, units: units)
        s.enabled = enabled
        return s
    }

    private static func testCurrentPriority(_ suite: TestSuite) {
        let name = "RulerStateTests.testWhatTheRulerMeasuresAndInWhichOrder"
        let b = grid(30, 5) { x, _ in (10..<20).contains(x) ? grey(0) : grey(255) }
        var s = state()
        // Axes.
        if case .axes(let m)? = s.current(buffer: b, pointer: (15, 2), selection: nil) {
            suite.expect(m.horizontalLength == 10, "\(name): axes measure the band: \(m.horizontalLength)")
        } else {
            suite.expect(false, "\(name): expected .axes with no selection and no shift")
        }
        // Shift: region.
        s.outerSize = true
        if case .region(let r)? = s.current(buffer: b, pointer: (15, 2), selection: nil) {
            suite.expect(r.bounds == LuskoPixelRect(x: 10, y: 0, width: 10, height: 5), "\(name): shift measures the region: \(r.bounds)")
        } else {
            suite.expect(false, "\(name): expected .region with shift")
        }
        // A selection beats shift.
        let sel = LuskoPixelRect(x: 2, y: 1, width: 6, height: 3)
        if case .area(let a)? = s.current(buffer: b, pointer: (15, 2), selection: sel) {
            suite.expect(a == sel, "\(name): a dragged rectangle wins: \(a)")
        } else {
            suite.expect(false, "\(name): expected .area with a selection")
        }
        suite.expect(s.current(buffer: b, pointer: nil, selection: nil) == nil, "\(name): no pointer, no selection: nothing")
        suite.expect(s.current(buffer: b, pointer: (99, 2), selection: nil) == nil, "\(name): a pointer outside the image: nothing")
        s.enabled = false
        suite.expect(s.current(buffer: b, pointer: (15, 2), selection: sel) == nil, "\(name): ruler off: nothing, even with a selection")
        let area = LuskoMeasure.area(sel)
        suite.expect(area.size.width == 6 && area.size.height == 3, "\(name): area size is the rectangle")
    }

    private static func testCopyText(_ suite: TestSuite) {
        let name = "RulerStateTests.testCopyTextFollowsUnitsAndScale"
        let b = grid(100, 100) { _, _ in grey(255) }
        var s = state(scale: 2)
        let sel = LuskoPixelRect(x: 0, y: 0, width: 40, height: 21)
        let first = s.apply(.copyMeasurement, buffer: b, pointer: (1, 1), selection: sel)
        suite.expect(first == .copy(text: "20 \u{00D7} 10.5 pt", what: "Measurement"),
                     "\(name): logical on a 2x capture: \(first)")
        _ = s.apply(.toggleUnits, buffer: b, pointer: (1, 1), selection: sel)
        let second = s.apply(.copyMeasurement, buffer: b, pointer: (1, 1), selection: sel)
        suite.expect(second == .copy(text: "40 \u{00D7} 21 px", what: "Measurement"), "\(name): physical: \(second)")
        let none = s.apply(.copyMeasurement, buffer: b, pointer: nil, selection: nil)
        suite.expect(none == .nothing, "\(name): nothing to copy without a pointer or selection")
        var off = state(scale: 2, enabled: false)
        suite.expect(off.apply(.copyMeasurement, buffer: b, pointer: (1, 1), selection: sel) == .nothing,
                     "\(name): ruler off copies nothing")
        // Uniform 100x100: the axes measure the whole image.
        let axes = s.apply(.copyMeasurement, buffer: b, pointer: (50, 50), selection: nil)
        suite.expect(axes == .copy(text: "100 \u{00D7} 100 px", what: "Measurement"), "\(name): axes on a uniform image: \(axes)")
    }

    private static func testSensitivityKeys(_ suite: TestSuite) {
        let name = "RulerStateTests.testSensitivityKeysStepAndClamp"
        let b = grid(2, 2) { _, _ in grey(0) }
        var s = state()
        _ = s.apply(.moreSensitive, buffer: b, pointer: nil, selection: nil)
        suite.expect(s.sensitivity == 16, "\(name): 12 + 4 = 16: got \(s.sensitivity)")
        _ = s.apply(.lessSensitive, buffer: b, pointer: nil, selection: nil)
        _ = s.apply(.lessSensitive, buffer: b, pointer: nil, selection: nil)
        suite.expect(s.sensitivity == 8, "\(name): 16 - 8 = 8: got \(s.sensitivity)")
        for _ in 0..<10 { _ = s.apply(.lessSensitive, buffer: b, pointer: nil, selection: nil) }
        suite.expect(s.sensitivity == 0, "\(name): stops at 0: got \(s.sensitivity)")
        for _ in 0..<40 { _ = s.apply(.moreSensitive, buffer: b, pointer: nil, selection: nil) }
        suite.expect(s.sensitivity == 100, "\(name): stops at 100: got \(s.sensitivity)")
        let e = s.apply(.toggle, buffer: b, pointer: nil, selection: nil)
        suite.expect(e == .redraw && s.enabled == false, "\(name): the toggle flips the ruler (it was on)")
    }

    private static func testGuideKeys(_ suite: TestSuite) {
        let name = "RulerStateTests.testGuideKeysNeedAPointerAndClearOnlyWhenPresent"
        let b = grid(10, 6) { _, _ in grey(0) }
        var s = state()
        suite.expect(s.apply(.verticalGuide, buffer: b, pointer: nil, selection: nil) == .nothing, "\(name): no pointer, no guide")
        suite.expect(s.apply(.clearGuides, buffer: b, pointer: nil, selection: nil) == .nothing, "\(name): nothing to clear")
        suite.expect(s.apply(.verticalGuide, buffer: b, pointer: (4, 2), selection: nil) == .redraw
                     && s.apply(.horizontalGuide, buffer: b, pointer: (4, 2), selection: nil) == .redraw,
                     "\(name): both guides added")
        suite.expect(s.guides == [LuskoGuide(axis: .vertical, position: 4), LuskoGuide(axis: .horizontal, position: 2)],
                     "\(name): vertical guide at the pointer's x, horizontal at its y: \(s.guides)")
        suite.expect(s.apply(.clearGuides, buffer: b, pointer: nil, selection: nil) == .redraw && s.guides.isEmpty,
                     "\(name): cleared")
    }

    private static func testImprint(_ suite: TestSuite) {
        let name = "RulerStateTests.testImprintMarksLandOnPixelEdges"
        // 30 x 5, black band at 10-19: from (15,2).
        let b = grid(30, 5) { x, _ in (10..<20).contains(x) ? grey(0) : grey(255) }
        var s = state(scale: 2)
        let effect = s.apply(.imprint, buffer: b, pointer: (15, 2), selection: nil)
        let expected: [LuskoImprintMark] = [
            .line(from: CGPoint(x: 10, y: 2.5), to: CGPoint(x: 20, y: 2.5)),
            .text(at: CGPoint(x: 15, y: 2.5), string: "5 pt"),
            .line(from: CGPoint(x: 15.5, y: 0), to: CGPoint(x: 15.5, y: 5)),
            .text(at: CGPoint(x: 15.5, y: 2.5), string: "2.5 pt"),
        ]
        suite.expect(effect == .imprint(expected), "\(name): axes imprint: \(effect)")
        let area = LuskoImprint.marks(for: .area(LuskoPixelRect(x: 4, y: 6, width: 10, height: 20)), scale: 1, units: .physical)
        suite.expect(area == [
            .line(from: CGPoint(x: 4, y: 6), to: CGPoint(x: 14, y: 6)),
            .text(at: CGPoint(x: 9, y: 6), string: "10 px"),
            .line(from: CGPoint(x: 4, y: 6), to: CGPoint(x: 4, y: 26)),
            .text(at: CGPoint(x: 4, y: 16), string: "20 px"),
        ], "\(name): area imprint draws its top and left edges with lengths: \(area)")
        s.enabled = false
        suite.expect(s.apply(.imprint, buffer: b, pointer: (15, 2), selection: nil) == .nothing,
                     "\(name): nothing to imprint with the ruler off")
    }

    private static func testInit(_ suite: TestSuite) {
        let name = "RulerStateTests.testInitSanitises"
        let s = LuskoRulerState(scale: 0, units: .physical, sensitivity: 999)
        suite.expect(s.scale == 1 && s.sensitivity == 100 && s.units == .physical && !s.enabled,
                     "\(name): zero scale becomes 1, 999 clamps to 100, ruler starts off: \(s)")
        let d = LuskoRulerState()
        suite.expect(d.sensitivity == 12 && d.units == .logical && d.scale == 1 && d.guides.isEmpty, "\(name): defaults")
    }

    // MARK: Persisted settings and readout

    private static func scratchDefaults() -> (UserDefaults, String) {
        // The harness sweeps this namespace's plists after a run (build.sh).
        let domain = "com.vorssaint.tests.mixer-ruler.\(UUID().uuidString)"
        return (UserDefaults(suiteName: domain)!, domain)
    }

    private static func testDefaults(_ suite: TestSuite) {
        let name = "RulerDefaultsTests.testSavedSensitivityAndUnitsRoundTripAndGarbageFallsBack"
        let (d, suiteName) = scratchDefaults()
        defer { d.removePersistentDomain(forName: suiteName) }
        let fresh = LuskoRulerDefaults.state(scale: 2, defaults: d)
        suite.expect(fresh.sensitivity == 12 && fresh.units == .logical && fresh.scale == 2 && !fresh.enabled,
                     "\(name): nothing saved gives 12, logical, the given scale, ruler off: \(fresh)")
        var changed = fresh
        changed.sensitivity = 60
        changed.units = .physical
        LuskoRulerDefaults.save(changed, defaults: d)
        let back = LuskoRulerDefaults.state(scale: 3, defaults: d)
        suite.expect(back.sensitivity == 60 && back.units == .physical && back.scale == 3,
                     "\(name): saved values come back, scale comes from the caller: \(back)")
        d.set("furlongs", forKey: LuskoRulerDefaults.unitsKey)
        d.set(5000, forKey: LuskoRulerDefaults.sensitivityKey)
        let junk = LuskoRulerDefaults.state(scale: 1, defaults: d)
        suite.expect(junk.units == .logical && junk.sensitivity == 100,
                     "\(name): unknown units fall back to logical, an out-of-range sensitivity clamps: \(junk)")
        d.set("loud", forKey: LuskoRulerDefaults.sensitivityKey)
        suite.expect(LuskoRulerDefaults.state(scale: 1, defaults: d).sensitivity == 12,
                     "\(name): a non-number sensitivity falls back to 12")
    }

    private static func testHotkey(_ suite: TestSuite) {
        let name = "RulerDefaultsTests.testHotkeyShortcutDefaultAndSaved"
        let (d, suiteName) = scratchDefaults()
        defer { d.removePersistentDomain(forName: suiteName) }
        suite.expect(!LuskoRulerDefaults.hotkeyEnabled(defaults: d), "\(name): ships off")
        suite.expect(LuskoRulerDefaults.hotkey(defaults: d) == LuskoRulerDefaults.defaultHotkey,
                     "\(name): nothing saved gives the default")
        suite.expect(LuskoRulerDefaults.defaultHotkey.storageValue == "control+option+shift+command:15",
                     "\(name): the default is control-option-shift-command-R (key code 15): "
                     + LuskoRulerDefaults.defaultHotkey.storageValue)
        d.set("control+command:46", forKey: LuskoRulerDefaults.hotkeyShortcutKey)
        d.set(true, forKey: LuskoRulerDefaults.hotkeyEnabledKey)
        let saved = LuskoRulerDefaults.hotkey(defaults: d)
        suite.expect(saved.keyCode == 46 && saved.modifiers == [.control, .command] && LuskoRulerDefaults.hotkeyEnabled(defaults: d),
                     "\(name): a saved shortcut is read back: \(saved.storageValue)")
        d.set("not a shortcut", forKey: LuskoRulerDefaults.hotkeyShortcutKey)
        suite.expect(LuskoRulerDefaults.hotkey(defaults: d) == LuskoRulerDefaults.defaultHotkey,
                     "\(name): an unparseable value falls back to the default")
    }

    private static func testReadout(_ suite: TestSuite) {
        let name = "RulerReadoutTests.testLinesPerDirectionMarkTheImageEdge"
        let b = grid(30, 5) { x, _ in (10..<20).contains(x) ? grey(0) : grey(255) }
        let m = LuskoRuler.measure(b, x: 15, y: 2, sensitivity: 12)!
        let lines = LuskoRulerReadout.lines(for: .axes(m), scale: 2, units: .logical)
        suite.expect(lines == ["Left 2.5 pt", "Right 2 pt", "Up 1 pt (image edge)", "Down 1 pt (image edge)"],
                     "\(name): 5, 4, 2 and 2 steps at 2x; the vertical runs hit the border: \(lines)")
        let physical = LuskoRulerReadout.lines(for: .axes(m), scale: 2, units: .physical)
        suite.expect(physical.first == "Left 5 px", "\(name): physical shows pixels: \(physical)")
        let region = LuskoRulerReadout.lines(for: .region(LuskoRulerRegion(bounds: LuskoPixelRect(x: 3, y: 4, width: 5, height: 6), pixelCount: 21)),
                                             scale: 2, units: .logical)
        suite.expect(region == ["Top-left 3, 4 px", "21 px in the region"], "\(name): region lines: \(region)")
        let area = LuskoRulerReadout.lines(for: .area(LuskoPixelRect(x: 7, y: 8, width: 1, height: 1)), scale: 1, units: .logical)
        suite.expect(area == ["Top-left 7, 8 px"], "\(name): area line: \(area)")
    }
}
