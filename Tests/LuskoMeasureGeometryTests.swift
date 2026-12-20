// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: displays, points and pixels (docs/lusko/MEASURE.md §4.3, §4.6).
// Hand-worked numbers; see `LuskoMeasureTests`.

import CoreGraphics
import Foundation

enum LuskoMeasureGeometryTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureGeometryTests.testPixelOnRetinaPrimary") { testRetinaPrimary(suite) }
        suite.run("MeasureGeometryTests.testDisplayLeftOfPrimaryHasNegativeX") { testLeftOfPrimary(suite) }
        suite.run("MeasureGeometryTests.testDisplayAboveWithOwnScale") { testAbove(suite) }
        suite.run("MeasureGeometryTests.testSharedEdgeBelongsToTheNextDisplay") { testSharedEdge(suite) }
        suite.run("MeasureGeometryTests.testEffectiveScaleFollowsTheImage") { testEffectiveScale(suite) }
        suite.run("MeasureGeometryTests.testViewRectRoundTrip") { testViewRect(suite) }
    }

    private static func same(_ a: (x: Int, y: Int)?, _ x: Int, _ y: Int) -> Bool {
        a?.x == x && a?.y == y
    }

    private static func testRetinaPrimary(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testPixelOnRetinaPrimary"
        let primary = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                          scale: 2, pixelWidth: 3024, pixelHeight: 1964)
        // x = floor(100.25 * 2) = 200; y = floor((982 - 881.75) * 2) = floor(200.5) = 200.
        let p = LuskoMeasureGeometry.pixel(of: CGPoint(x: 100.25, y: 881.75), on: primary)
        suite.expect(same(p, 200, 200), "\(name): (100.25, 881.75) on a 2x primary is pixel (200, 200): \(String(describing: p))")
        // The top-left corner of the screen is pixel (0, 0): y is flipped.
        let corner = LuskoMeasureGeometry.pixel(of: CGPoint(x: 0, y: 981.9), on: primary)
        suite.expect(same(corner, 0, 0), "\(name): the top-left corner is pixel (0, 0): \(String(describing: corner))")
        let empty = LuskoMeasureDisplay(id: 2, frame: CGRect(x: 0, y: 0, width: 10, height: 10),
                                        scale: 1, pixelWidth: 0, pixelHeight: 0)
        suite.expect(LuskoMeasureGeometry.pixel(of: CGPoint(x: 1, y: 1), on: empty) == nil,
                     "\(name): a display with no pixels has no pixel")
    }

    private static func testLeftOfPrimary(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testDisplayLeftOfPrimaryHasNegativeX"
        let left = LuskoMeasureDisplay(id: 2, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                                       scale: 1, pixelWidth: 1920, pixelHeight: 1080)
        let a = LuskoMeasureGeometry.pixel(of: CGPoint(x: -1919.5, y: 1079.5), on: left)
        suite.expect(same(a, 0, 0), "\(name): its top-left pixel: \(String(describing: a))")
        let b = LuskoMeasureGeometry.pixel(of: CGPoint(x: -0.5, y: 0.5), on: left)
        suite.expect(same(b, 1919, 1079), "\(name): its bottom-right pixel: \(String(describing: b))")
    }

    private static func testAbove(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testDisplayAboveWithOwnScale"
        let above = LuskoMeasureDisplay(id: 3, frame: CGRect(x: 0, y: 982, width: 2560, height: 1440),
                                        scale: 2, pixelWidth: 5120, pixelHeight: 2880)
        // y = floor((982 + 1440 - 2421) * 2) = 2, x = floor(10 * 2) = 20.
        let p = LuskoMeasureGeometry.pixel(of: CGPoint(x: 10, y: 2421), on: above)
        suite.expect(same(p, 20, 2), "\(name): the flip uses THIS display's top edge: \(String(describing: p))")
    }

    private static func testSharedEdge(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testSharedEdgeBelongsToTheNextDisplay"
        let primary = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                          scale: 2, pixelWidth: 3024, pixelHeight: 1964)
        let right = LuskoMeasureDisplay(id: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                                        scale: 1, pixelWidth: 1920, pixelHeight: 1080)
        let displays = [primary, right]
        suite.expect(LuskoMeasureGeometry.display(containing: CGPoint(x: 1512, y: 100), in: displays)?.id == 2,
                     "\(name): x = 1512 is the right display's first column")
        suite.expect(LuskoMeasureGeometry.display(containing: CGPoint(x: 1511.5, y: 100), in: displays)?.id == 1,
                     "\(name): x = 1511.5 is still the primary")
        suite.expect(LuskoMeasureGeometry.display(containing: CGPoint(x: 100, y: 982), in: displays) == nil,
                     "\(name): the top edge belongs to no display (nothing above the primary)")
        suite.expect(LuskoMeasureGeometry.display(containing: CGPoint(x: 5000, y: 5), in: displays) == nil,
                     "\(name): a point past every display has none")
    }

    private static func testEffectiveScale(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testEffectiveScaleFollowsTheImage"
        let exact = LuskoMeasureGeometry.effectiveScale(imageWidth: 3024, frameWidth: 1512, backingScale: 2)
        suite.expect(exact == 2, "\(name): image 3024 over frame 1512 with backing 2 is 2: \(exact)")
        let scaled = LuskoMeasureGeometry.effectiveScale(imageWidth: 2880, frameWidth: 1512, backingScale: 2)
        suite.expect(abs(scaled - 2880.0 / 1512.0) < 1e-12,
                     "\(name): a capture that disagrees by more than 1 px uses the image's ratio (1.9047...): \(scaled)")
        let off = LuskoMeasureGeometry.effectiveScale(imageWidth: 3025, frameWidth: 1512, backingScale: 2)
        suite.expect(off == 2, "\(name): one pixel of rounding keeps the backing scale: \(off)")
        let none = LuskoMeasureGeometry.effectiveScale(imageWidth: 0, frameWidth: 1512, backingScale: 2)
        suite.expect(none == 2, "\(name): no image falls back to the backing scale: \(none)")
    }

    private static func testViewRect(_ suite: TestSuite) {
        let name = "MeasureGeometryTests.testViewRectRoundTrip"
        let d = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                                    scale: 2, pixelWidth: 200, pixelHeight: 200)
        let r = LuskoMeasureGeometry.viewRect(of: LuskoPixelRect(x: 12, y: 9, width: 10, height: 6), on: d)
        suite.expect(r == CGRect(x: 6, y: 4.5, width: 5, height: 3),
                     "\(name): pixels (12, 9, 10 x 6) at 2x are view points (6, 4.5, 5 x 3): \(r)")
        // The far edge is the far pixel's EDGE: a 1 px rect at x = 3 spans 1.5 ... 2 points.
        let one = LuskoMeasureGeometry.viewRect(of: LuskoPixelRect(x: 3, y: 0, width: 1, height: 1), on: d)
        suite.expect(one == CGRect(x: 1.5, y: 0, width: 0.5, height: 0.5),
                     "\(name): a single pixel is half a point wide at 2x: \(one)")
    }
}
