// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8 extras (docs/lusko/WPG-SHOTTR.md section 25.6): the six things G8
// first left to the owner. Snapping while drawing, the bend grip of a curved arrow,
// digit keys for a spotlight's darkness, Command-click to reverse an arrow,
// hand-drawn text, and the box kinds (spotlight, shape, image) keeping a rectangle so
// upstream's eight grips work on them.
//
// What is tested here is the logic and the drawing, as numbers and as real pixels.
// What reads the editor's state (the model extension in
// `Live/LuskoAnnotationExtrasLive.swift`) is app-only and is not in the test binary.
//
// Every expectation is a hard-coded number worked out by hand, never read back from
// the constant it pins. Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusExtrasTests {
    typealias Annotation = ScreenshotSupport.Annotation

    static func run(_ suite: TestSuite) {
        suite.run("BoxKindTests.testOnlySpotlightShapeAndImageKeepARectangle") { testKeepsRect(suite) }
        suite.run("BoxKindTests.testCornersReadTheRectangleOrThePoints") { testCorners(suite) }
        suite.run("BoxKindTests.testBoxToolsDragARectangleAndGetEightGrips") { testToolsDragRect(suite) }
        suite.run("BoxKindTests.testSpotlightFromARectangleLightsItsInsideOnly") { testSpotlightRectPixels(suite) }
        suite.run("BoxKindTests.testShapeFromARectangleDrawsItsOutline") { testShapeRectPixels(suite) }
        suite.run("BoxKindTests.testHitTestingReadsTheRectangle") { testRectHits(suite) }
        suite.run("SnapPolicyTests.testOnlyLineAndBoxToolsSnap") { testSnapTools(suite) }
        suite.run("SnapPolicyTests.testPointPullsOntoAnotherMarksEdgeAndReportsTheGuide") { testSnapOntoMark(suite) }
        suite.run("SnapPolicyTests.testOptionZoomAndExclusionChangeWhatSnaps") { testSnapConditions(suite) }
        suite.run("BendGripTests.testGripIsTheMiddleOfTheArc") { testGripPosition(suite) }
        suite.run("BendGripTests.testDraggingTheGripGivesBackTheBendAndClamps") { testGripBend(suite) }
        suite.run("BendGripTests.testPressPicksUpTheGripButTheEndsWin") { testGrabs(suite) }
        suite.run("ReverseTests.testArrowSwapsItsEnds") { testReverseArrow(suite) }
        suite.run("ReverseTests.testCurveKeepsItsArcOnTheSameSide") { testReverseCurve(suite) }
        suite.run("ReverseTests.testOnlyTwoPointArrowsReverse") { testReverseRefusals(suite) }
        suite.run("DarknessKeyTests.testDigitsOneToNineAreTenToNinetyPercent") { testDarknessDigits(suite) }
        suite.run("HandTextTests.testStraysAreSeededBoundedAndRepeatable") { testStrays(suite) }
        suite.run("HandTextTests.testAppliesOnlyToFlaggedText") { testHandTextApplies(suite) }
        suite.run("HandTextTests.testHandDrawnTextDrawsAndDiffersFromPlain") { testHandTextPixels(suite) }
        suite.run("ChromeTests.testBendGripIsAWhiteDiscWithABlueRing") { testGripChrome(suite) }
        suite.run("ChromeTests.testGuidesAreFullLengthLinesOnTheNamedAxes") { testGuideChrome(suite) }
    }

    // MARK: Helpers

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func near(_ a: CGPoint, _ b: CGPoint, _ tolerance: CGFloat = 1e-6) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
    }

    private static func solid(_ width: Int, _ height: Int, white: Bool = true) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: white ? 1 : 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private struct Pixels {
        let width: Int
        let bytes: [UInt8]
        func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let index = (y * width + x) * 4
            return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]), Int(bytes[index + 3]))
        }
        func isGreen(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.g > 230 && p.r < 40 && p.b < 40
        }
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r > 250 && p.g > 250 && p.b > 250
        }
    }

    private static func read(_ image: CGImage) -> Pixels? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, bytes: bytes) : nil
    }

    /// Through the editor's own exporter. Row 0 of the result is the top.
    private static func render(base: CGImage, _ marks: [Annotation]) -> Pixels? {
        var blur = ScreenshotRenderer.BlurSources.none
        blur.image = base
        guard let export = ScreenshotRenderer.renderExport(
            baseImage: base, annotations: marks, blurSources: blur, scale: 1,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(),
            watermarkImage: nil, style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0),
            fill: .none, downscaleTo1x: false) else { return nil }
        return read(export.image)
    }

    /// A transparent bitmap to draw chrome on, drawn with the editor's top-left origin.
    private static func chromePixels(_ width: Int, _ height: Int, draw: (CGContext) -> Void) -> Pixels? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        guard let image = context.makeImage() else { return nil }
        return read(image)
    }

    private static func greenPayload(_ kind: LuskoAnnotationKind) -> LuskoAnnotationPayload {
        var payload = LuskoAnnotationPayload.defaults(for: kind)
        payload.custom = LuskoMarkColor(red: 0, green: 1, blue: 0)
        payload.customBase = .red
        return payload
    }

    private static func box(_ tool: ScreenshotSupport.Tool, _ rect: CGRect,
                            payload: LuskoAnnotationPayload? = nil) -> Annotation {
        var annotation = Annotation(tool: tool, rect: rect, color: .red, stroke: .medium)
        annotation.mixer = payload
        return annotation
    }

    private static func curve(_ start: CGPoint, _ end: CGPoint, bend: Double? = nil) -> Annotation {
        var annotation = Annotation(tool: .luskoCurve, points: [start, end], color: .red, stroke: .medium)
        if let bend {
            var payload = LuskoAnnotationPayload.defaults(for: .curve)
            payload.bend = bend
            annotation.mixer = payload
        }
        return annotation
    }

    // MARK: Box kinds

    private static func testKeepsRect(_ suite: TestSuite) {
        let name = "BoxKindTests.testOnlySpotlightShapeAndImageKeepARectangle"
        let kept = LuskoAnnotationKind.allCases.filter(\.keepsRect)
        suite.expect(Set(kept) == [.spotlight, .shape, .overlay],
                     "\(name): box kinds are spotlight, shape and overlay: got \(kept)")
        suite.expect(kept.count == 3, "\(name): exactly three: got \(kept.count)")
    }

    private static func testCorners(_ suite: TestSuite) {
        let name = "BoxKindTests.testCornersReadTheRectangleOrThePoints"
        let fromRect = LuskoBox.corners(box(.luskoShape, CGRect(x: 10, y: 20, width: 30, height: 40)))
        suite.expect(fromRect.map { near($0.0, pt(10, 20)) && near($0.1, pt(40, 60)) } == true,
                     "\(name): a shape's rect gives its corners: got \(String(describing: fromRect))")
        var withPoints = Annotation(tool: .luskoShape, points: [pt(1, 2), pt(3, 4)])
        withPoints.rect = CGRect(x: 100, y: 100, width: 5, height: 5)
        let both = LuskoBox.corners(withPoints)
        suite.expect(both.map { near($0.0, pt(1, 2)) && near($0.1, pt(3, 4)) } == true,
                     "\(name): two points win over a rect: got \(String(describing: both))")
        let notABox = LuskoBox.corners(box(.luskoCurve, CGRect(x: 10, y: 20, width: 30, height: 40)))
        suite.expect(notABox == nil, "\(name): a curve does not read a rect: got \(String(describing: notABox))")
        let insane = LuskoBox.corners(box(.luskoSpotlight, CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 5)))
        suite.expect(insane == nil, "\(name): a rect that is not finite gives nothing: got \(String(describing: insane))")
        let upstream = LuskoBox.corners(box(.rect, CGRect(x: 1, y: 1, width: 5, height: 5)))
        suite.expect(upstream == nil, "\(name): an upstream tool is not ours to read: got \(String(describing: upstream))")
    }

    private static func testToolsDragRect(_ suite: TestSuite) {
        let name = "BoxKindTests.testBoxToolsDragARectangleAndGetEightGrips"
        for tool in [ScreenshotSupport.Tool.luskoSpotlight, .luskoShape, .luskoOverlay] {
            suite.expect(tool.dragsRect && tool.resizesWithHandles,
                         "\(name): \(tool) drags a rectangle and shows eight grips")
        }
        for tool in [ScreenshotSupport.Tool.luskoMagnifier, .luskoCallout, .luskoCurve] {
            suite.expect(!tool.dragsRect && !tool.resizesWithHandles,
                         "\(name): \(tool) keeps two points and shows two dots")
        }
        suite.expect(ScreenshotSupport.Tool.rect.dragsRect && !ScreenshotSupport.Tool.arrow.dragsRect,
                     "\(name): upstream's own tools are unchanged")
    }

    private static func testSpotlightRectPixels(_ suite: TestSuite) {
        let name = "BoxKindTests.testSpotlightFromARectangleLightsItsInsideOnly"
        guard let base = solid(40, 40), let pixels = render(
            base: base, [box(.luskoSpotlight, CGRect(x: 10, y: 10, width: 20, height: 20))]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(pixels.isWhite(20, 20), "\(name): the inside stays lit: got \(pixels.at(20, 20))")
        suite.expect(pixels.at(2, 2).r < 120 && pixels.at(37, 37).r < 120,
                     "\(name): the outside goes dark: got \(pixels.at(2, 2)) and \(pixels.at(37, 37))")
    }

    private static func testShapeRectPixels(_ suite: TestSuite) {
        let name = "BoxKindTests.testShapeFromARectangleDrawsItsOutline"
        var payload = greenPayload(.shape)
        payload.fillOpacity = 0
        guard let base = solid(60, 60), let pixels = render(
            base: base, [box(.luskoShape, CGRect(x: 10, y: 10, width: 40, height: 40), payload: payload)]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(pixels.isGreen(10, 30) || pixels.isGreen(9, 30) || pixels.isGreen(11, 30),
                     "\(name): the left edge is drawn: got \(pixels.at(10, 30))")
        suite.expect(pixels.isWhite(30, 30), "\(name): the unfilled inside stays white: got \(pixels.at(30, 30))")
        suite.expect(pixels.isWhite(2, 2), "\(name): outside stays white: got \(pixels.at(2, 2))")
    }

    private static func testRectHits(_ suite: TestSuite) {
        let name = "BoxKindTests.testHitTestingReadsTheRectangle"
        let shape = box(.luskoShape, CGRect(x: 10, y: 10, width: 40, height: 40))
        suite.expect(LuskoAnnotations.hit(shape, at: pt(10, 30), tolerance: 4, scale: 1, includeInterior: false),
                     "\(name): the outline is hit")
        suite.expect(!LuskoAnnotations.hit(shape, at: pt(30, 30), tolerance: 4, scale: 1, includeInterior: false),
                     "\(name): the inside is not hit unless asked for")
        suite.expect(LuskoAnnotations.hit(shape, at: pt(30, 30), tolerance: 4, scale: 1, includeInterior: true),
                     "\(name): the inside is hit when asked for")
        let spot = box(.luskoSpotlight, CGRect(x: 10, y: 10, width: 40, height: 40))
        suite.expect(LuskoAnnotations.hit(spot, at: pt(30, 30), tolerance: 4, scale: 1, includeInterior: true)
                        && !LuskoAnnotations.hit(spot, at: pt(80, 80), tolerance: 4, scale: 1, includeInterior: true),
                     "\(name): a spotlight is hit in its lit area and not outside")
        let overlay = box(.luskoOverlay, CGRect(x: 10, y: 10, width: 40, height: 40))
        suite.expect(LuskoAnnotations.hit(overlay, at: pt(30, 30), tolerance: 4, scale: 1, includeInterior: false),
                     "\(name): an image is hit inside its box")
    }

    // MARK: Snapping

    private static func testSnapTools(_ suite: TestSuite) {
        let name = "SnapPolicyTests.testOnlyLineAndBoxToolsSnap"
        let yes: [ScreenshotSupport.Tool] = [.arrow, .line, .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight,
                                             .luskoSpotlight, .luskoMagnifier, .luskoCallout, .luskoCurve,
                                             .luskoShape, .luskoOverlay]
        let no: [ScreenshotSupport.Tool] = [.select, .crop, .text, .sticker, .counter, .freehand, .expandCanvas, .image]
        for tool in yes { suite.expect(LuskoSnapPolicy.snaps(tool), "\(name): \(tool) snaps") }
        for tool in no { suite.expect(!LuskoSnapPolicy.snaps(tool), "\(name): \(tool) does not snap") }
        suite.expect(yes.count + no.count == ScreenshotSupport.Tool.allCases.count,
                     "\(name): every tool is in one list: got \(yes.count + no.count) of \(ScreenshotSupport.Tool.allCases.count)")
    }

    private static func snapped(_ point: CGPoint, tool: ScreenshotSupport.Tool = .arrow,
                                annotations: [Annotation] = [], excluding: UUID? = nil,
                                zoom: CGFloat = 1, option: Bool = false) -> LuskoSnap.Result {
        LuskoSnapPolicy.snapped(point, tool: tool, imageSize: CGSize(width: 400, height: 300),
                                annotations: annotations, excluding: excluding, zoom: zoom, holdingOption: option)
    }

    private static func testSnapOntoMark(_ suite: TestSuite) {
        let name = "SnapPolicyTests.testPointPullsOntoAnotherMarksEdgeAndReportsTheGuide"
        let other = box(.luskoShape, CGRect(x: 100, y: 80, width: 100, height: 60))
        let result = snapped(pt(103, 170), annotations: [other])
        suite.expect(near(result.point, pt(100, 170)) && result.guideX == 100 && result.guideY == nil,
                     "\(name): x pulls onto the mark's left edge, y is left alone: got \(result)")
        let both = snapped(pt(203, 142), annotations: [other])
        suite.expect(near(both.point, pt(200, 140)) && both.guideX == 200 && both.guideY == 140,
                     "\(name): both axes can snap: got \(both)")
        let edge = snapped(pt(3, 297))
        suite.expect(near(edge.point, pt(0, 300)) && edge.guideX == 0 && edge.guideY == 300,
                     "\(name): the picture's own edges count: got \(edge)")
        let far = snapped(pt(170, 170), annotations: [other])
        suite.expect(far.guideX == nil && far.guideY == nil && near(far.point, pt(170, 170)),
                     "\(name): out of reach stays where it is: got \(far)")
    }

    private static func testSnapConditions(_ suite: TestSuite) {
        let name = "SnapPolicyTests.testOptionZoomAndExclusionChangeWhatSnaps"
        let other = box(.luskoShape, CGRect(x: 100, y: 80, width: 100, height: 60))
        let held = snapped(pt(103, 150), annotations: [other], option: true)
        suite.expect(near(held.point, pt(103, 150)) && held.guideX == nil,
                     "\(name): Option held means no snapping: got \(held)")
        let selectTool = snapped(pt(103, 150), tool: .select, annotations: [other])
        suite.expect(near(selectTool.point, pt(103, 150)), "\(name): select does not snap: got \(selectTool)")
        // Six view points is 12 image pixels at half zoom and 3 at double zoom.
        let zoomedOut = snapped(pt(110, 150), annotations: [other], zoom: 0.5)
        suite.expect(zoomedOut.guideX == 100, "\(name): zoomed out the reach is wider: got \(zoomedOut)")
        let zoomedIn = snapped(pt(105, 150), annotations: [other], zoom: 2)
        suite.expect(zoomedIn.guideX == nil, "\(name): zoomed in the reach is narrower: got \(zoomedIn)")
        let ownEdges = snapped(pt(103, 150), annotations: [other], excluding: other.id)
        suite.expect(ownEdges.guideX == nil, "\(name): the mark being drawn is not snapped to: got \(ownEdges)")
        let noZoom = snapped(pt(103, 150), annotations: [other], zoom: 0)
        suite.expect(near(noZoom.point, pt(103, 150)), "\(name): an unusable zoom changes nothing: got \(noZoom)")
    }

    // MARK: Bend grip

    private static func testGripPosition(_ suite: TestSuite) {
        let name = "BendGripTests.testGripIsTheMiddleOfTheArc"
        // Travelling right, the left is up the page (y down): control (50, -40), arc middle (50, -20).
        let up = LuskoBendGrip.handle(start: pt(0, 0), end: pt(100, 0), bend: 0.4)
        suite.expect(up.map { near($0, pt(50, -20)) } == true, "\(name): bend 0.4: got \(String(describing: up))")
        let down = LuskoBendGrip.handle(start: pt(0, 0), end: pt(100, 0), bend: -0.4)
        suite.expect(down.map { near($0, pt(50, 20)) } == true, "\(name): bend -0.4: got \(String(describing: down))")
        let straight = LuskoBendGrip.handle(start: pt(0, 0), end: pt(100, 0), bend: 0)
        suite.expect(straight.map { near($0, pt(50, 0)) } == true, "\(name): no bend is the middle of the chord")
        let broken = LuskoBendGrip.handle(start: pt(CGFloat.nan, 0), end: pt(100, 0), bend: 0.4)
        suite.expect(broken == nil, "\(name): a non-finite end gives no grip")
    }

    private static func testGripBend(_ suite: TestSuite) {
        let name = "BendGripTests.testDraggingTheGripGivesBackTheBendAndClamps"
        let start = pt(0, 0)
        let end = pt(100, 0)
        for bend in [-0.7, -0.2, 0, 0.35, 0.9] {
            guard let grip = LuskoBendGrip.handle(start: start, end: end, bend: bend),
                  let back = LuskoBendGrip.bend(dragging: grip, start: start, end: end) else {
                suite.expect(false, "\(name): bend \(bend) has a grip and gives one back")
                continue
            }
            suite.expect(abs(back - bend) < 1e-9, "\(name): dragging to the grip of \(bend) gives back \(back)")
        }
        // Worked by hand: dragging to (50, -10) is 10 up, so bend = 2 * 10 / 100 = 0.2.
        let ten = LuskoBendGrip.bend(dragging: pt(50, -10), start: start, end: end)
        suite.expect(ten.map { abs($0 - 0.2) < 1e-9 } == true, "\(name): 10 up of a 100 chord is 0.2: got \(String(describing: ten))")
        // Travelling down the page, the left is +x.
        let sideways = LuskoBendGrip.bend(dragging: pt(10, 50), start: pt(0, 0), end: pt(0, 100))
        suite.expect(sideways.map { abs($0 - 0.2) < 1e-9 } == true,
                     "\(name): travelling down, +x is the left: got \(String(describing: sideways))")
        suite.expect(LuskoBendGrip.bend(dragging: pt(50, -500), start: start, end: end) == 1,
                     "\(name): far left clamps to 1")
        suite.expect(LuskoBendGrip.bend(dragging: pt(50, 500), start: start, end: end) == -1,
                     "\(name): far right clamps to -1")
        suite.expect(LuskoBendGrip.bend(dragging: pt(50, 5), start: pt(3, 3), end: pt(3, 3)) == nil,
                     "\(name): an arrow with no length has no bend")
        suite.expect(LuskoBendGrip.bend(dragging: pt(CGFloat.nan, 5), start: start, end: end) == nil,
                     "\(name): a point that is not finite gives nothing")
    }

    private static func testGrabs(_ suite: TestSuite) {
        let name = "BendGripTests.testPressPicksUpTheGripButTheEndsWin"
        let arrow = curve(pt(0, 0), pt(100, 0), bend: 0.4)
        suite.expect(LuskoBendGrip.grabs(pt(50, -20), annotation: arrow, tolerance: 12), "\(name): on the grip")
        suite.expect(LuskoBendGrip.grabs(pt(55, -25), annotation: arrow, tolerance: 12), "\(name): near the grip")
        suite.expect(!LuskoBendGrip.grabs(pt(50, -60), annotation: arrow, tolerance: 12), "\(name): away from the grip")
        suite.expect(!LuskoBendGrip.grabs(pt(3, 2), annotation: arrow, tolerance: 12), "\(name): on the start is not the grip")
        let short = curve(pt(0, 0), pt(20, 0), bend: 0)
        suite.expect(!LuskoBendGrip.grabs(pt(10, 0), annotation: short, tolerance: 12),
                     "\(name): on a short arrow the ends win over a grip they overlap")
        var plain = arrow
        plain.tool = .arrow
        suite.expect(!LuskoBendGrip.grabs(pt(50, -20), annotation: plain, tolerance: 12), "\(name): an upstream arrow has no grip")
        suite.expect(!LuskoBendGrip.grabs(pt(50, -20), annotation: arrow, tolerance: 0), "\(name): no reach, no grab")
    }

    // MARK: Reverse

    private static func testReverseArrow(_ suite: TestSuite) {
        let name = "ReverseTests.testArrowSwapsItsEnds"
        let arrow = Annotation(tool: .arrow, points: [pt(1, 2), pt(30, 40)], color: .blue, stroke: .large)
        guard let reversed = LuskoArrowReverse.reversed(arrow) else {
            suite.expect(false, "\(name): an arrow reverses")
            return
        }
        suite.expect(reversed.points == [pt(30, 40), pt(1, 2)], "\(name): ends swapped: got \(reversed.points)")
        suite.expect(reversed.id == arrow.id && reversed.color == .blue && reversed.stroke == .large
                        && reversed.mixer == nil, "\(name): nothing else changes")
        suite.expect(LuskoArrowReverse.reversed(reversed)?.points == arrow.points, "\(name): twice is back where it began")
    }

    private static func testReverseCurve(_ suite: TestSuite) {
        let name = "ReverseTests.testCurveKeepsItsArcOnTheSameSide"
        let original = curve(pt(0, 0), pt(100, 40), bend: 0.5)
        guard let reversed = LuskoArrowReverse.reversed(original) else {
            suite.expect(false, "\(name): a curved arrow reverses")
            return
        }
        suite.expect(reversed.points == [pt(100, 40), pt(0, 0)], "\(name): ends swapped")
        suite.expect(LuskoAnnotations.payload(of: reversed).bend == -0.5, "\(name): bend flips sign: got \(LuskoAnnotations.payload(of: reversed).bend)")
        // The same arc, walked the other way.
        guard let before = LuskoCurve.flattened(start: pt(0, 0), end: pt(100, 40), bend: 0.5),
              let after = LuskoCurve.flattened(start: reversed.points[0], end: reversed.points[1],
                                               bend: LuskoAnnotations.payload(of: reversed).bend) else {
            suite.expect(false, "\(name): both flatten")
            return
        }
        let same = zip(before, after.reversed()).allSatisfy { near($0, $1, 1e-9) }
        suite.expect(same && before.count == after.count, "\(name): the curve passes through the same points")
        // A curved arrow still on the factory settings reverses from the factory bend.
        let factory = LuskoArrowReverse.reversed(curve(pt(0, 0), pt(10, 0)))
        suite.expect(factory.map { LuskoAnnotations.payload(of: $0).bend == -0.35 } == true,
                     "\(name): factory bend 0.35 becomes -0.35")
        let heads = { () -> Bool in
            var payload = LuskoAnnotationPayload.defaults(for: .curve)
            payload.heads = .both
            payload.handDrawn = true
            var mark = curve(pt(0, 0), pt(10, 0))
            mark.mixer = payload
            let flipped = LuskoArrowReverse.reversed(mark).map { LuskoAnnotations.payload(of: $0) }
            return flipped?.heads == .both && flipped?.handDrawn == true
        }()
        suite.expect(heads, "\(name): other settings are kept")
    }

    private static func testReverseRefusals(_ suite: TestSuite) {
        let name = "ReverseTests.testOnlyTwoPointArrowsReverse"
        suite.expect(LuskoArrowReverse.reversed(Annotation(tool: .line, points: [pt(0, 0), pt(5, 5)])) == nil,
                     "\(name): a plain line has no direction to reverse")
        suite.expect(LuskoArrowReverse.reversed(Annotation(tool: .arrow, points: [pt(0, 0)])) == nil,
                     "\(name): one point")
        suite.expect(LuskoArrowReverse.reversed(Annotation(tool: .arrow, points: [pt(0, 0), pt(1, 1), pt(2, 2)])) == nil,
                     "\(name): three points")
        suite.expect(LuskoArrowReverse.reversed(Annotation(tool: .luskoCallout, points: [pt(0, 0), pt(5, 5)])) == nil,
                     "\(name): a callout is not an arrow")
    }

    // MARK: Darkness keys

    private static func testDarknessDigits(_ suite: TestSuite) {
        let name = "DarknessKeyTests.testDigitsOneToNineAreTenToNinetyPercent"
        let expected: [Int: Double] = [1: 0.1, 2: 0.2, 3: 0.3, 4: 0.4, 5: 0.5, 6: 0.6, 7: 0.7, 8: 0.8, 9: 0.9]
        for (digit, dim) in expected {
            let got = LuskoDarknessKey.dim(forDigit: digit)
            suite.expect(got.map { abs($0 - dim) < 1e-12 } == true, "\(name): \(digit) is \(dim): got \(String(describing: got))")
            suite.expect(got.map { LuskoAnnotationPayload.dimRange.contains($0) } == true,
                         "\(name): \(digit) is inside what a spotlight accepts")
        }
        for other in [0, 10, -1, 99] {
            suite.expect(LuskoDarknessKey.dim(forDigit: other) == nil, "\(name): \(other) is not a darkness")
        }
        suite.expect(LuskoDarknessKey.dim(forDigit: nil) == nil, "\(name): no digit, no darkness")
    }

    // MARK: Hand-drawn text

    private static func testStrays(_ suite: TestSuite) {
        let name = "HandTextTests.testStraysAreSeededBoundedAndRepeatable"
        let first = LuskoHandText.strays(count: 40, seed: 7)
        suite.expect(first.count == 40, "\(name): one stray per letter: got \(first.count)")
        suite.expect(first == LuskoHandText.strays(count: 40, seed: 7), "\(name): the same seed gives the same wobble")
        suite.expect(first != LuskoHandText.strays(count: 40, seed: 8), "\(name): another seed gives another wobble")
        suite.expect(first.allSatisfy { abs($0.dx) <= 0.02 && abs($0.dy) <= 0.06 && abs($0.angle) <= 0.07 },
                     "\(name): no letter strays past 2 percent sideways, 6 percent up or down, 0.07 radians")
        suite.expect(first.contains { abs($0.dy) > 0.005 } && first.contains { abs($0.angle) > 0.005 },
                     "\(name): and they do stray")
        suite.expect(LuskoHandText.strays(count: 0, seed: 1).isEmpty, "\(name): none for no letters")
        suite.expect(LuskoHandText.strays(count: 2001, seed: 1).isEmpty, "\(name): none past the 2000-letter cap")
        suite.expect(LuskoHandText.strays(count: 2000, seed: 1).count == 2000, "\(name): 2000 is allowed")
    }

    private static func textMark(_ handDrawn: Bool?, seed: UInt64 = 1) -> Annotation {
        var mark = Annotation(tool: .text, text: "Hello", color: .red, textSize: 19)
        mark.rect = ScreenshotRenderer.textBounds("Hello", at: pt(5, 5), textSize: 19, scale: 1)
        if let handDrawn {
            var payload = LuskoAnnotationPayload()
            payload.handDrawn = handDrawn
            payload.seed = seed
            mark.mixer = payload
        }
        return mark
    }

    private static func testHandTextApplies(_ suite: TestSuite) {
        let name = "HandTextTests.testAppliesOnlyToFlaggedText"
        suite.expect(LuskoHandText.applies(to: textMark(true)), "\(name): flagged text")
        suite.expect(!LuskoHandText.applies(to: textMark(false)), "\(name): unflagged payload")
        suite.expect(!LuskoHandText.applies(to: textMark(nil)), "\(name): no payload")
        var arrow = textMark(true)
        arrow.tool = .arrow
        suite.expect(!LuskoHandText.applies(to: arrow), "\(name): only text")
    }

    private static func testHandTextPixels(_ suite: TestSuite) {
        let name = "HandTextTests.testHandDrawnTextDrawsAndDiffersFromPlain"
        guard let base = solid(120, 40),
              let plain = render(base: base, [textMark(nil)]),
              let wobbly = render(base: base, [textMark(true, seed: 1)]),
              let other = render(base: base, [textMark(true, seed: 99)]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        func reds(_ pixels: Pixels) -> Int {
            var count = 0
            for y in 0..<40 { for x in 0..<120 where pixels.at(x, y).g < 120 && pixels.at(x, y).r > 150 { count += 1 } }
            return count
        }
        suite.expect(reds(plain) > 40, "\(name): plain text draws red pixels: got \(reds(plain))")
        suite.expect(reds(wobbly) > 40, "\(name): hand-drawn text draws too: got \(reds(wobbly))")
        suite.expect(plain.bytes != wobbly.bytes, "\(name): the hand-drawn look is not the plain one")
        suite.expect(wobbly.bytes != other.bytes, "\(name): another seed draws another wobble")
        // The ink stays in the neighbourhood of the plain text's box: nothing far to the right of it.
        let boxRight = Int(textMark(true).rect.maxX) + 6
        var stray = 0
        for y in 0..<40 { for x in min(boxRight, 119)..<120 where wobbly.at(x, y).g < 200 { stray += 1 } }
        suite.expect(stray == 0, "\(name): no ink well past the text's own box: got \(stray) pixels")
    }

    // MARK: Chrome

    private static func testGripChrome(_ suite: TestSuite) {
        let name = "ChromeTests.testBendGripIsAWhiteDiscWithABlueRing"
        guard let pixels = chromePixels(40, 40, draw: { LuskoAnnotationChrome.drawBendGrip(at: CGPoint(x: 20, y: 20), in: $0, scale: 1) })
        else {
            suite.expect(false, "\(name): could not draw")
            return
        }
        suite.expect(pixels.isWhite(20, 20), "\(name): the middle is white: got \(pixels.at(20, 20))")
        let ring = pixels.at(25, 20)
        suite.expect(ring.b > 120 && ring.r < 60 && ring.b > ring.r + 100 && ring.a > 120, "\(name): the ring is blue: got \(ring)")
        suite.expect(pixels.at(31, 20).a == 0 && pixels.at(20, 31).a == 0, "\(name): nothing past the ring")
        guard let none = chromePixels(40, 40, draw: { LuskoAnnotationChrome.drawBendGrip(at: CGPoint(x: CGFloat.nan, y: 20), in: $0, scale: 1) })
        else { return }
        suite.expect(none.bytes.allSatisfy { $0 == 0 }, "\(name): a point that is not finite draws nothing")
    }

    private static func testGuideChrome(_ suite: TestSuite) {
        let name = "ChromeTests.testGuidesAreFullLengthLinesOnTheNamedAxes"
        let size = CGSize(width: 40, height: 30)
        guard let vertical = chromePixels(40, 30, draw: { LuskoAnnotationChrome.drawGuides(x: 10.5, y: nil, imageSize: size, in: $0, scale: 1) }),
              let horizontal = chromePixels(40, 30, draw: { LuskoAnnotationChrome.drawGuides(x: nil, y: 20.5, imageSize: size, in: $0, scale: 1) }),
              let neither = chromePixels(40, 30, draw: { LuskoAnnotationChrome.drawGuides(x: nil, y: nil, imageSize: size, in: $0, scale: 1) })
        else {
            suite.expect(false, "\(name): could not draw")
            return
        }
        func isGuide(_ p: (r: Int, g: Int, b: Int, a: Int)) -> Bool { p.a > 200 && p.r > 200 && p.b > 140 && p.g < 80 }
        suite.expect(isGuide(vertical.at(10, 0)) && isGuide(vertical.at(10, 29)) && isGuide(vertical.at(10, 15)),
                     "\(name): a vertical line runs the full height: got \(vertical.at(10, 0)) \(vertical.at(10, 29))")
        suite.expect(vertical.at(30, 15).a == 0, "\(name): and only there")
        suite.expect(isGuide(horizontal.at(0, 20)) && isGuide(horizontal.at(39, 20)) && isGuide(horizontal.at(20, 20)),
                     "\(name): a horizontal line runs the full width: got \(horizontal.at(0, 20))")
        suite.expect(horizontal.at(20, 5).a == 0, "\(name): and only there")
        suite.expect(neither.bytes.allSatisfy { $0 == 0 }, "\(name): no guide named, nothing drawn")
    }
}
