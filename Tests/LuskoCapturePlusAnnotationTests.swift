// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G8: Lusko's own annotation kinds (docs/lusko/WPG-SHOTTR.md section 25;
// matrix rows E3, E4, E5, E8, E9, E11, E12, E15, E19): the geometry (bendable arrow,
// spotlight, magnifier, callout tail, hit-testing, hand-drawn wobble, overlay fit,
// paste placement), the payload's clamps, and the drawing itself, read back as real
// pixels from `ScreenshotRenderer.renderExport`, the function the editor's copy,
// save, Send, resize and GIF all end in.
//
// Every expectation is a hard-coded number worked out by hand, never read back from
// the constant it pins. Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusAnnotationTests {
    typealias Annotation = ScreenshotSupport.Annotation

    static func run(_ suite: TestSuite) {
        suite.run("AnnotationPayloadTests.testSanitizedClampsEveryNumberAndRepairsNaN") { testSanitized(suite) }
        suite.run("AnnotationPayloadTests.testCustomColourAppliesOnlyWhileTheBaseColourIsUnchanged") { testCustomColour(suite) }
        suite.run("AnnotationPayloadTests.testRGBClampsAndLuminance") { testRGB(suite) }
        suite.run("AnnotationPayloadTests.testDefaultsDifferByKind") { testDefaults(suite) }
        suite.run("AnnotationPayloadTests.testOverlayImageEqualityIsIdentity") { testOverlayEquality(suite) }
        suite.run("AnnotationToolTests.testSixLuskoToolsMapToKindsAndUpstreamToolsDoNot") { testToolMapping(suite) }
        suite.run("AnnotationToolTests.testRailOrderAppendsOurToolsAndKeepsSavedOrder") { testRailOrder(suite) }
        suite.run("AnnotationToolTests.testAnnotationEqualityTracksThePayload") { testEquality(suite) }
        suite.run("CurveTests.testControlPointBowsToTheLeftOfTravel") { testCurveControl(suite) }
        suite.run("CurveTests.testBendIsClampedAndNonFiniteIsStraight") { testCurveBendClamp(suite) }
        suite.run("CurveTests.testPointOnTheCurve") { testCurvePoint(suite) }
        suite.run("CurveTests.testDegenerateAndInsaneArrowsDrawNothing") { testCurveDegenerate(suite) }
        suite.run("CurveTests.testHeadCorners") { testHeadCorners(suite) }
        suite.run("CurveTests.testPlanShortensTheShaftAndPlacesHeads") { testCurvePlan(suite) }
        suite.run("CurveTests.testHeadLengthFloorAndHalfCurveCap") { testHeadLength(suite) }
        suite.run("CurveTests.testDistanceToTheCurve") { testCurveDistance(suite) }
        suite.run("SpotlightTests.testHoleIsCutToThePictureAndOrderIndependent") { testHole(suite) }
        suite.run("SpotlightTests.testRegionOutsideOrTinyOrBrokenIsNothing") { testHoleRefusals(suite) }
        suite.run("SpotlightTests.testHitIsTheLitAreaOnly") { testSpotlightHit(suite) }
        suite.run("MagnifierTests.testSourceKeepsItsSizeAndLeaderRunsFromTheLensEdge") { testMagnifierPlan(suite) }
        suite.run("MagnifierTests.testSourceSlidesToStayInsideThePicture") { testMagnifierClamp(suite) }
        suite.run("MagnifierTests.testZoomIsClampedAndNaNIsTheFactoryZoom") { testMagnifierZoom(suite) }
        suite.run("MagnifierTests.testLensLargerThanThePictureShrinks") { testMagnifierSmallPicture(suite) }
        suite.run("MagnifierTests.testSpotUnderTheLensHasNoLeader") { testMagnifierNoLeader(suite) }
        suite.run("MagnifierTests.testBrokenInputIsNil") { testMagnifierRefusals(suite) }
        suite.run("MagnifierTests.testPixelRectIsWholePixelsInsideThePicture") { testMagnifierPixels(suite) }
        suite.run("MagnifierTests.testHitCoversLensSpotAndLeader") { testMagnifierHit(suite) }
        suite.run("CalloutTests.testTailLeavesTheTopForATipAboveAndClampsAwayFromTheCorner") { testCalloutTop(suite) }
        suite.run("CalloutTests.testTailLeavesTheRightForATipToTheRight") { testCalloutRight(suite) }
        suite.run("CalloutTests.testSideIsChosenInHalfSidesNotPixels") { testCalloutSide(suite) }
        suite.run("CalloutTests.testTipInsideTheBodyHasNoTail") { testCalloutInside(suite) }
        suite.run("CalloutTests.testBrokenInputIsNil") { testCalloutRefusals(suite) }
        suite.run("CalloutTests.testTriangleContainmentEitherWinding") { testTriangle(suite) }
        suite.run("CalloutTests.testHitCoversBodyTailAndTip") { testCalloutHit(suite) }
        suite.run("ShapeTests.testRectangleRingAndInterior") { testShapeRect(suite) }
        suite.run("ShapeTests.testOvalRingAndInterior") { testShapeOval(suite) }
        suite.run("ShapeTests.testTinyShapeStaysTappableAndNaNIsAMiss") { testShapeTiny(suite) }
        suite.run("HandDrawnTests.testGeneratorMatchesTheReferenceSequence") { testGenerator(suite) }
        suite.run("HandDrawnTests.testJitterIsBoundedDeterministicAndSeedDependent") { testJitter(suite) }
        suite.run("HandDrawnTests.testRectOutlineSubdividesAndStaysNearTheEdge") { testRectOutline(suite) }
        suite.run("HandDrawnTests.testOvalOutlineStaysNearTheEllipse") { testOvalOutline(suite) }
        suite.run("HandDrawnTests.testBrokenInputIsEmpty") { testHandDrawnRefusals(suite) }
        suite.run("OverlayTests.testFitKeepsTheShapeAndCentres") { testOverlayFit(suite) }
        suite.run("OverlayTests.testInitialBoxIsSixtyPercentAtMostAndNeverEnlarges") { testOverlayInitial(suite) }
        suite.run("ClipboardTests.testPasteScalesCascadesAndKeepsInside") { testPasteBasics(suite) }
        suite.run("ClipboardTests.testPasteSlidesBackInsideAndAlignsOversizeToTheStart") { testPasteClamp(suite) }
        suite.run("ClipboardTests.testPasteKeepsEverythingButIdentityAndRefusesWhatItCannotCopy") { testPasteIdentity(suite) }
        suite.run("ClipboardTests.testRectOnlyAnnotationsMoveToo") { testPasteRectOnly(suite) }
        suite.run("ClipboardTests.testCopyThenPasteCascadesAndClearEmpties") { testCopyState(suite) }
        suite.run("ClipboardTests.testBoundsOfPointAndRectAnnotations") { testBounds(suite) }
        suite.run("DrawTests.testSpotlightDimsOutsideAndLeavesTheLitAreaAlone") { testDrawSpotlight(suite) }
        suite.run("DrawTests.testSpotlightOvalAndOffPictureRegion") { testDrawSpotlightOval(suite) }
        suite.run("DrawTests.testMagnifierShowsTheEnlargedSpot") { testDrawMagnifier(suite) }
        suite.run("DrawTests.testMagnifierIsNotUpsideDownAndIsClippedToTheLens") { testDrawMagnifierOrientation(suite) }
        suite.run("DrawTests.testMagnifierWithoutAPictureDoesNotCrashOrFill") { testDrawMagnifierNoImage(suite) }
        suite.run("DrawTests.testCalloutFillsBodyAndTailAndPicksReadableText") { testDrawCallout(suite) }
        suite.run("DrawTests.testCurveBowsAndHeadsAreDrawn") { testDrawCurve(suite) }
        suite.run("DrawTests.testShapeFillAndOutlineOpacities") { testDrawShape(suite) }
        suite.run("DrawTests.testHandDrawnShapeWobblesDeterministically") { testDrawHandDrawn(suite) }
        suite.run("DrawTests.testOverlayFitsAndBlendsAndNoImageIsNothing") { testDrawOverlay(suite) }
        suite.run("DrawTests.testCustomColourPaintsUnlessTheColourMovedOn") { testDrawCustomColour(suite) }
        suite.run("DrawTests.testOneStrokeOfEachKindSurvivesExportAtRetinaScale") { testDrawRetina(suite) }
        suite.run("SnapTests.testSnapsEachAxisToTheNearestLineWithinTheThreshold") { testSnap(suite) }
        suite.run("SnapTests.testTiesGoToTheSmallerCoordinateWhateverTheOrder") { testSnapTies(suite) }
        suite.run("SnapTests.testBrokenInputIsNilAndBrokenLinesAreIgnored") { testSnapRefusals(suite) }
        suite.run("SnapTests.testLinesComeFromThePictureAndOtherAnnotations") { testSnapLines(suite) }
        suite.run("SnapTests.testThresholdShrinksWithZoom") { testSnapThreshold(suite) }
        suite.run("GuideImprintTests.testEachGuideBecomesAFullLengthLineOnItsEdge") { testGuideMarks(suite) }
        suite.run("HitTests.testEachKindIsHitWhereItDrawsAndMissedElsewhere") { testHitDispatch(suite) }
        suite.run("HitTests.testSelectionStyleSaysWhichSharedControlsApply") { testSelectionStyle(suite) }
    }

    // MARK: Helpers

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func near(_ a: CGPoint, _ b: CGPoint, _ tolerance: CGFloat = 1e-6) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
    }

    private static func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 1e-6) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    private static func mark(_ tool: ScreenshotSupport.Tool, _ first: CGPoint, _ second: CGPoint,
                             color: ScreenshotSupport.ColorID = .red,
                             stroke: ScreenshotSupport.StrokeID = .medium,
                             text: String = "", textSize: Int = 19,
                             payload: LuskoAnnotationPayload? = nil) -> Annotation {
        var annotation = Annotation(tool: tool, points: [first, second], text: text, color: color,
                                    stroke: stroke, textSize: textSize)
        annotation.mixer = payload
        return annotation
    }

    private static func green() -> LuskoMarkColor { LuskoMarkColor(red: 0, green: 1, blue: 0) }

    /// A payload painting pure green, so a pixel test never confuses a mark with the
    /// base picture.
    private static func greenPayload(_ kind: LuskoAnnotationKind) -> LuskoAnnotationPayload {
        var payload = LuskoAnnotationPayload.defaults(for: kind)
        payload.custom = green()
        payload.customBase = .red
        return payload
    }

    private static func image(width: Int, height: Int,
                              fill: (inout CGContext) -> Void) -> CGImage? {
        guard var context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        fill(&context)
        return context.makeImage()
    }

    private static func solid(_ width: Int, _ height: Int, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGImage? {
        image(width: width, height: height) { context in
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Left of `split` red, the rest blue.
    private static func redBlue(_ width: Int, _ height: Int, split: Int) -> CGImage? {
        image(width: width, height: height) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: split, height: height))
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: split, y: 0, width: width - split, height: height))
        }
    }

    struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let index = (y * width + x) * 4
            return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]), Int(bytes[index + 3]))
        }

        func isGreen(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.g > 230 && p.r < 40 && p.b < 40
        }

        func isRed(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r > 230 && p.g < 40 && p.b < 40
        }

        func isBlue(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.b > 230 && p.r < 40 && p.g < 40
        }

        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r > 250 && p.g > 250 && p.b > 250
        }
    }

    /// Renders through the editor's own exporter. Row 0 of the result is the top.
    private static func render(base: CGImage, _ marks: [Annotation], scale: CGFloat = 1,
                               sources: Bool = true) -> Pixels? {
        let width = base.width
        let height = base.height
        var blur = ScreenshotRenderer.BlurSources.none
        if sources { blur.image = base }
        guard let export = ScreenshotRenderer.renderExport(
            baseImage: base, annotations: marks, blurSources: blur, scale: scale,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(),
            watermarkImage: nil, style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0),
            fill: .none, downscaleTo1x: false) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(export.image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, height: height, bytes: bytes) : nil
    }

    // MARK: Payload

    private static func testSanitized(_ suite: TestSuite) {
        let name = "AnnotationPayloadTests.testSanitizedClampsEveryNumberAndRepairsNaN"
        var high = LuskoAnnotationPayload()
        high.dim = 5; high.zoom = 100; high.lensRadius = 1e9; high.bend = 5
        high.fillOpacity = 2; high.strokeOpacity = 3; high.imageOpacity = 9
        let top = high.sanitized()
        suite.expect(top.dim == 0.9 && top.zoom == 10 && top.lensRadius == 300 && top.bend == 1
                        && top.fillOpacity == 1 && top.strokeOpacity == 1 && top.imageOpacity == 1,
                     "\(name): upper limits: got \(top)")
        var low = LuskoAnnotationPayload()
        low.dim = -1; low.zoom = 0; low.lensRadius = -4; low.bend = -5
        low.fillOpacity = -1; low.strokeOpacity = -1; low.imageOpacity = 0
        let bottom = low.sanitized()
        suite.expect(bottom.dim == 0.1 && bottom.zoom == 1.25 && bottom.lensRadius == 20 && bottom.bend == -1
                        && bottom.fillOpacity == 0 && bottom.strokeOpacity == 0 && bottom.imageOpacity == 0.05,
                     "\(name): lower limits: got \(bottom)")
        var broken = LuskoAnnotationPayload()
        broken.dim = .nan; broken.zoom = .infinity; broken.lensRadius = -.infinity; broken.bend = .nan
        broken.fillOpacity = .nan; broken.strokeOpacity = .nan; broken.imageOpacity = .nan
        let repaired = broken.sanitized()
        suite.expect(repaired.dim == 0.6 && repaired.zoom == 2.5 && repaired.lensRadius == 60
                        && repaired.bend == 0.35 && repaired.fillOpacity == 0.25
                        && repaired.strokeOpacity == 1 && repaired.imageOpacity == 1,
                     "\(name): NaN and infinity become the factory values: got \(repaired)")
        var inside = LuskoAnnotationPayload()
        inside.dim = 0.4; inside.zoom = 3; inside.bend = -0.2
        let kept = inside.sanitized()
        suite.expect(kept.dim == 0.4 && kept.zoom == 3 && kept.bend == -0.2,
                     "\(name): in-range values are untouched: got \(kept)")
    }

    private static func testCustomColour(_ suite: TestSuite) {
        let name = "AnnotationPayloadTests.testCustomColourAppliesOnlyWhileTheBaseColourIsUnchanged"
        var payload = LuskoAnnotationPayload()
        payload.custom = LuskoMarkColor(red: 0.1, green: 0.2, blue: 0.3)
        payload.customBase = .blue
        let same = payload.effectiveRGB(for: .blue)
        suite.expect(same == LuskoMarkColor(red: 0.1, green: 0.2, blue: 0.3),
                     "\(name): custom applies while the colour is still its base: got \(same)")
        let moved = payload.effectiveRGB(for: .green)
        suite.expect(moved == LuskoMarkColor(red: 0.20, green: 0.78, blue: 0.35),
                     "\(name): another of the eight takes the custom colour off: got \(moved)")
        payload.custom = nil
        suite.expect(payload.effectiveRGB(for: .blue) == LuskoMarkColor(red: 0.04, green: 0.52, blue: 1.00),
                     "\(name): no custom colour is the colour itself")
    }

    private static func testRGB(_ suite: TestSuite) {
        let name = "AnnotationPayloadTests.testRGBClampsAndLuminance"
        let wild = LuskoMarkColor(red: 2, green: -1, blue: .nan)
        suite.expect(wild.red == 1 && wild.green == 0 && wild.blue == 0, "\(name): clamped, NaN is 0: got \(wild)")
        suite.expect(LuskoMarkColor(red: 1, green: 1, blue: 1).luminance > 0.999
                        && LuskoMarkColor(red: 1, green: 1, blue: 1).luminance < 1.001, "\(name): white is 1")
        suite.expect(LuskoMarkColor(red: 0, green: 0, blue: 0).luminance == 0, "\(name): black is 0")
        let red = LuskoMarkColor(red: 1, green: 0, blue: 0).luminance
        suite.expect(abs(red - 0.2126) < 1e-9, "\(name): pure red is 0.2126: got \(red)")
        let green = LuskoMarkColor(red: 0, green: 1, blue: 0).luminance
        suite.expect(abs(green - 0.7152) < 1e-9, "\(name): pure green is 0.7152: got \(green)")
        let dark = LuskoMarkColor(red: 0.02, green: 0.02, blue: 0.02).luminance
        suite.expect(abs(dark - 0.02 / 12.92) < 1e-9, "\(name): the linear segment below 0.04045: got \(dark)")
    }

    private static func testDefaults(_ suite: TestSuite) {
        let name = "AnnotationPayloadTests.testDefaultsDifferByKind"
        suite.expect(LuskoAnnotationPayload.defaults(for: .magnifier).shape == .oval, "\(name): a lens is round")
        suite.expect(LuskoAnnotationPayload.defaults(for: .callout).fillOpacity == 1, "\(name): a callout body is solid")
        suite.expect(LuskoAnnotationPayload.defaults(for: .shape).fillOpacity == 0.25, "\(name): a shape is lightly filled")
        suite.expect(LuskoAnnotationPayload.defaults(for: .spotlight).shape == .rectangle, "\(name): a spotlight is a rectangle")
        suite.expect(LuskoAnnotationPayload.defaults(for: .curve).bend == 0.35, "\(name): a curve bows 0.35")
    }

    private static func testOverlayEquality(_ suite: TestSuite) {
        let name = "AnnotationPayloadTests.testOverlayImageEqualityIsIdentity"
        guard let one = solid(4, 4, 1, 0, 0), let two = solid(4, 4, 1, 0, 0) else {
            suite.expect(false, "\(name): could not build images")
            return
        }
        suite.expect(LuskoOverlayImage(image: one) == LuskoOverlayImage(image: one), "\(name): the same bitmap is equal")
        suite.expect(LuskoOverlayImage(image: one) != LuskoOverlayImage(image: two),
                     "\(name): two bitmaps with the same pixels are not (cheap and exact)")
    }

    // MARK: Tools

    private static func testToolMapping(_ suite: TestSuite) {
        let name = "AnnotationToolTests.testSixLuskoToolsMapToKindsAndUpstreamToolsDoNot"
        let ours = ScreenshotSupport.Tool.allCases.filter { $0.luskoKind != nil }
        suite.expect(ours.count == 6, "\(name): six tools of ours: got \(ours.count)")
        for kind in LuskoAnnotationKind.allCases {
            suite.expect(kind.tool.luskoKind == kind, "\(name): \(kind) round-trips through its tool")
            suite.expect(kind.keepsRect == kind.tool.dragsRect && kind.keepsRect == kind.tool.resizesWithHandles,
                         "\(name): \(kind) has rectangle grips exactly when it keeps a rectangle")
            suite.expect(!kind.title.isEmpty && !kind.symbolName.isEmpty, "\(name): \(kind) has a title and symbol")
            suite.expect(ScreenshotSupport.Tool(rawValue: kind.tool.rawValue) == kind.tool,
                         "\(name): \(kind)'s saved id decodes")
        }
        suite.expect(ScreenshotSupport.Tool.arrow.luskoKind == nil && ScreenshotSupport.Tool.rect.luskoKind == nil
                        && ScreenshotSupport.Tool.select.luskoKind == nil, "\(name): upstream tools are not ours")
        suite.expect(!LuskoAnnotationRail.shows(.luskoCurve, installed: false) && LuskoAnnotationRail.shows(.luskoCurve, installed: true)
                        && LuskoAnnotationRail.shows(.arrow, installed: false) && LuskoAnnotationRail.shows(.arrow, installed: true),
                     "\(name): our tools are in the rail only while Capture+ is installed; upstream's always are")
        suite.expect(LuskoAnnotationKind.spotlight.usesColor == false && LuskoAnnotationKind.overlay.usesColor == false
                        && LuskoAnnotationKind.callout.usesColor, "\(name): colour applies to the kinds that paint with it")
        suite.expect(LuskoAnnotationKind.curve.usesStroke && LuskoAnnotationKind.shape.usesStroke
                        && LuskoAnnotationKind.magnifier.usesStroke && !LuskoAnnotationKind.callout.usesStroke
                        && !LuskoAnnotationKind.spotlight.usesStroke, "\(name): line weight applies to the kinds with a line")
    }

    private static func testRailOrder(_ suite: TestSuite) {
        let name = "AnnotationToolTests.testRailOrderAppendsOurToolsAndKeepsSavedOrder"
        let fresh = ScreenshotSupport.Tool.ordered(from: nil)
        suite.expect(fresh.count == 21, "\(name): fifteen upstream tools and six of ours: got \(fresh.count)")
        suite.expect(Array(fresh.suffix(6)) == [.luskoSpotlight, .luskoMagnifier, .luskoCallout, .luskoCurve,
                                                 .luskoShape, .luskoOverlay],
                     "\(name): ours come last, in this order: got \(fresh.suffix(6))")
        suite.expect(Array(fresh.prefix(3)) == [.select, .arrow, .pixelate],
                     "\(name): upstream's first three keep their place (so keys 1 to 3 do not move)")
        let saved = ScreenshotSupport.Tool.ordered(from: "mixerCurve,arrow,bogus,mixerCurve")
        suite.expect(Array(saved.prefix(2)) == [.luskoCurve, .arrow] && saved.count == 21,
                     "\(name): a saved order with ours in it is honoured, once: got \(saved.prefix(3))")
        suite.expect(ScreenshotSupport.Tool.shortcutTool(number: 9, orderRaw: nil, enabled: true) == .freehand,
                     "\(name): digit 9 is still upstream's freehand")
    }

    private static func testEquality(_ suite: TestSuite) {
        let name = "AnnotationToolTests.testAnnotationEqualityTracksThePayload"
        let id = UUID()
        var one = Annotation(id: id, tool: .luskoSpotlight, points: [pt(1, 1), pt(5, 5)])
        var two = one
        suite.expect(one == two, "\(name): identical annotations are equal")
        var payload = LuskoAnnotationPayload()
        payload.dim = 0.3
        two.mixer = payload
        suite.expect(one != two, "\(name): a payload change is a change (the dirty check and undo see it)")
        one.mixer = payload
        suite.expect(one == two, "\(name): equal payloads are equal")
        payload.custom = LuskoMarkColor(red: 1, green: 0, blue: 0)
        two.mixer = payload
        suite.expect(one != two, "\(name): a custom colour change is a change")
    }

    // MARK: Curve

    private static func testCurveControl(_ suite: TestSuite) {
        let name = "CurveTests.testControlPointBowsToTheLeftOfTravel"
        let right = LuskoCurve.control(start: pt(0, 0), end: pt(100, 0), bend: 0.5)
        suite.expect(right.map { near($0, pt(50, -50)) } ?? false,
                     "\(name): rightward travel, bend +0.5 bows UP (-y): got \(String(describing: right))")
        let reversed = LuskoCurve.control(start: pt(0, 0), end: pt(100, 0), bend: -0.5)
        suite.expect(reversed.map { near($0, pt(50, 50)) } ?? false,
                     "\(name): a negative bend bows the other way: got \(String(describing: reversed))")
        let down = LuskoCurve.control(start: pt(0, 0), end: pt(0, 100), bend: 0.5)
        suite.expect(down.map { near($0, pt(50, 50)) } ?? false,
                     "\(name): downward travel, left of travel is +x: got \(String(describing: down))")
        let longer = LuskoCurve.control(start: pt(0, 0), end: pt(200, 0), bend: 0.5)
        suite.expect(longer.map { near($0, pt(100, -100)) } ?? false,
                     "\(name): the bow scales with the length: got \(String(describing: longer))")
        let diagonal = LuskoCurve.control(start: pt(0, 0), end: pt(30, 40), bend: 1)
        suite.expect(diagonal.map { near($0, pt(15 + 40, 20 - 30)) } ?? false,
                     "\(name): length 50, unit normal (0.8, -0.6): got \(String(describing: diagonal))")
    }

    private static func testCurveBendClamp(_ suite: TestSuite) {
        let name = "CurveTests.testBendIsClampedAndNonFiniteIsStraight"
        let wild = LuskoCurve.control(start: pt(0, 0), end: pt(100, 0), bend: 40)
        suite.expect(wild.map { near($0, pt(50, -100)) } ?? false, "\(name): bend 40 is bend 1: got \(String(describing: wild))")
        let nan = LuskoCurve.control(start: pt(0, 0), end: pt(100, 0), bend: .nan)
        suite.expect(nan.map { near($0, pt(50, 0)) } ?? false, "\(name): NaN bend is no bend: got \(String(describing: nan))")
        let inf = LuskoCurve.control(start: pt(0, 0), end: pt(100, 0), bend: -.infinity)
        suite.expect(inf.map { near($0, pt(50, 0)) } ?? false, "\(name): infinite bend is no bend: got \(String(describing: inf))")
    }

    private static func testCurvePoint(_ suite: TestSuite) {
        let name = "CurveTests.testPointOnTheCurve"
        let start = pt(0, 0), control = pt(50, -50), end = pt(100, 0)
        suite.expect(near(LuskoCurve.point(at: 0, start: start, control: control, end: end), pt(0, 0)), "\(name): t=0 is the start")
        suite.expect(near(LuskoCurve.point(at: 1, start: start, control: control, end: end), pt(100, 0)), "\(name): t=1 is the end")
        suite.expect(near(LuskoCurve.point(at: 0.5, start: start, control: control, end: end), pt(50, -25)),
                     "\(name): t=0.5 is a quarter of the way to the control, halved: (50, -25)")
        suite.expect(near(LuskoCurve.point(at: 0.25, start: start, control: control, end: end), pt(25, -18.75)),
                     "\(name): t=0.25 is (25, -18.75)")
        let line = LuskoCurve.flattened(start: pt(0, 0), end: pt(100, 0), bend: 0.5)
        suite.expect(line?.count == 25, "\(name): 24 segments make 25 points: got \(line?.count ?? -1)")
        suite.expect(line.map { near($0[12], pt(50, -25)) } ?? false, "\(name): the middle point is on the curve")
    }

    private static func testCurveDegenerate(_ suite: TestSuite) {
        let name = "CurveTests.testDegenerateAndInsaneArrowsDrawNothing"
        suite.expect(LuskoCurve.plan(start: pt(5, 5), end: pt(5, 5), bend: 0.4, strokeWidth: 4, heads: .end) == nil,
                     "\(name): a zero-length arrow draws nothing")
        suite.expect(LuskoCurve.plan(start: pt(5, 5), end: pt(5.4, 5), bend: 0, strokeWidth: 4, heads: .end) == nil,
                     "\(name): an arrow under a pixel long draws nothing")
        suite.expect(LuskoCurve.plan(start: pt(.nan, 0), end: pt(5, 5), bend: 0, strokeWidth: 4, heads: .end) == nil,
                     "\(name): NaN start")
        suite.expect(LuskoCurve.plan(start: pt(0, 0), end: pt(.infinity, 5), bend: 0, strokeWidth: 4, heads: .end) == nil,
                     "\(name): infinite end")
        suite.expect(LuskoCurve.plan(start: pt(0, 0), end: pt(1e12, 5), bend: 0, strokeWidth: 4, heads: .end) == nil,
                     "\(name): a coordinate past the sane limit")
        suite.expect(LuskoCurve.plan(start: pt(0, 0), end: pt(50, 5), bend: 0, strokeWidth: .nan, heads: .end) == nil,
                     "\(name): NaN width")
        suite.expect(LuskoCurve.control(start: pt(0, 0), end: pt(0, 0), bend: 1).map { near($0, pt(0, 0)) } ?? false,
                     "\(name): zero length has its control at the point")
        suite.expect(LuskoCurve.distance(from: pt(.nan, 0), start: pt(0, 0), end: pt(5, 5), bend: 0) == nil,
                     "\(name): NaN point has no distance")
        suite.expect(LuskoCurve.plan(start: pt(0, 0), end: pt(1, 0), bend: 0, strokeWidth: 4, heads: .end) != nil,
                     "\(name): exactly one pixel long still draws")
    }

    private static func testHeadCorners(_ suite: TestSuite) {
        let name = "CurveTests.testHeadCorners"
        let head = LuskoCurve.head(tip: pt(100, 0), direction: CGVector(dx: 1, dy: 0), length: 10)
        suite.expect(head.count == 3 && near(head[0], pt(100, 0)) && near(head[1], pt(90, 4.5))
                        && near(head[2], pt(90, -4.5)), "\(name): tip, then two corners 10 back and 4.5 aside: got \(head)")
        let down = LuskoCurve.head(tip: pt(0, 100), direction: CGVector(dx: 0, dy: 1), length: 20)
        suite.expect(down.count == 3 && near(down[0], pt(0, 100)) && near(down[1], pt(-9, 80)) && near(down[2], pt(9, 80)),
                     "\(name): pointing down: got \(down)")
        let unit = LuskoCurve.unit(from: pt(0, 0), to: pt(3, 4))
        suite.expect(unit.map { abs($0.dx - 0.6) < 1e-9 && abs($0.dy - 0.8) < 1e-9 } ?? false, "\(name): unit vector")
        suite.expect(LuskoCurve.unit(from: pt(2, 2), to: pt(2, 2)) == nil, "\(name): no direction between equal points")
    }

    private static func testCurvePlan(_ suite: TestSuite) {
        let name = "CurveTests.testPlanShortensTheShaftAndPlacesHeads"
        guard let single = LuskoCurve.plan(start: pt(0, 0), end: pt(200, 0), bend: 0, strokeWidth: 4, heads: .end) else {
            suite.expect(false, "\(name): a straight arrow has a plan")
            return
        }
        suite.expect(abs(single.length - 200) < 1e-6, "\(name): length 200: got \(single.length)")
        suite.expect(abs(single.shaftEnd.x - 188.1) < 1e-6 && abs(single.shaftEnd.y) < 1e-9,
                     "\(name): the shaft stops 0.85 of a 14 head short of the tip: got \(single.shaftEnd)")
        suite.expect(single.endHead.count == 3 && near(single.endHead[0], pt(200, 0)),
                     "\(name): the head's tip is the end")
        suite.expect(single.startHead.isEmpty && near(single.shaftStart, pt(0, 0)),
                     "\(name): one head leaves the start alone")
        guard let both = LuskoCurve.plan(start: pt(0, 0), end: pt(200, 0), bend: 0, strokeWidth: 4, heads: .both),
              let none = LuskoCurve.plan(start: pt(0, 0), end: pt(200, 0), bend: 0, strokeWidth: 4, heads: .none) else {
            suite.expect(false, "\(name): plans for both and none")
            return
        }
        suite.expect(both.startHead.count == 3 && near(both.startHead[0], pt(0, 0)) && abs(both.shaftStart.x - 11.9) < 1e-6,
                     "\(name): a head at the start pulls the shaft in by 11.9: got \(both.shaftStart)")
        suite.expect(none.endHead.isEmpty && none.startHead.isEmpty && near(none.shaftEnd, pt(200, 0))
                        && near(none.shaftStart, pt(0, 0)), "\(name): no heads leaves the shaft whole")
        guard let bowed = LuskoCurve.plan(start: pt(0, 0), end: pt(100, 0), bend: 0.5, strokeWidth: 4, heads: .end) else {
            suite.expect(false, "\(name): a bowed arrow has a plan")
            return
        }
        suite.expect(near(bowed.control, pt(50, -50)), "\(name): control carried through: got \(bowed.control)")
        suite.expect(bowed.length > 100 && bowed.length < 150, "\(name): a bowed arrow is longer than its chord: got \(bowed.length)")
    }

    private static func testHeadLength(_ suite: TestSuite) {
        let name = "CurveTests.testHeadLengthFloorAndHalfCurveCap"
        suite.expect(LuskoCurve.headLength(strokeWidth: 4, pathLength: 1000) == 14, "\(name): 3.5 widths: 14")
        suite.expect(LuskoCurve.headLength(strokeWidth: 2, pathLength: 1000) == 12, "\(name): never under 12")
        suite.expect(LuskoCurve.headLength(strokeWidth: -5, pathLength: 1000) == 12, "\(name): a negative width counts as zero")
        suite.expect(LuskoCurve.headLength(strokeWidth: 10, pathLength: 20) == 10, "\(name): never over half the curve")
        suite.expect(LuskoCurve.headLength(strokeWidth: 10, pathLength: -4) == 0, "\(name): a negative length gives none")
    }

    private static func testCurveDistance(_ suite: TestSuite) {
        let name = "CurveTests.testDistanceToTheCurve"
        let onCurve = LuskoCurve.distance(from: pt(50, -25), start: pt(0, 0), end: pt(100, 0), bend: 0.5)
        suite.expect(onCurve.map { $0 < 1e-9 } ?? false, "\(name): a point on the curve is at distance 0: got \(String(describing: onCurve))")
        let chord = LuskoCurve.distance(from: pt(50, 0), start: pt(0, 0), end: pt(100, 0), bend: 0.5)
        suite.expect(chord.map { $0 > 20 && $0 < 25.0001 } ?? false, "\(name): the chord's middle is about 25 from the arc: got \(String(describing: chord))")
        let straight = LuskoCurve.distance(from: pt(50, 10), start: pt(0, 0), end: pt(100, 0), bend: 0)
        suite.expect(straight.map { abs($0 - 10) < 1e-9 } ?? false, "\(name): straight, 10 above: got \(String(describing: straight))")
        let beyond = LuskoCurve.distance(from: pt(110, 0), start: pt(0, 0), end: pt(100, 0), bend: 0)
        suite.expect(beyond.map { abs($0 - 10) < 1e-9 } ?? false, "\(name): beyond the end it is the distance to the end: got \(String(describing: beyond))")
    }

    // MARK: Spotlight

    private static func testHole(_ suite: TestSuite) {
        let name = "SpotlightTests.testHoleIsCutToThePictureAndOrderIndependent"
        let size = CGSize(width: 100, height: 100)
        let cut = LuskoSpotlight.hole(from: pt(-50, 20), to: pt(60, 80), imageSize: size)
        suite.expect(cut.map { near($0, CGRect(x: 0, y: 20, width: 60, height: 60)) } ?? false,
                     "\(name): cut at the left edge: got \(String(describing: cut))")
        let swapped = LuskoSpotlight.hole(from: pt(60, 80), to: pt(-50, 20), imageSize: size)
        suite.expect(swapped == cut, "\(name): corners in either order")
        let inside = LuskoSpotlight.hole(from: pt(10, 10), to: pt(30, 50), imageSize: size)
        suite.expect(inside.map { near($0, CGRect(x: 10, y: 10, width: 20, height: 40)) } ?? false, "\(name): inside is untouched")
        let past = LuskoSpotlight.hole(from: pt(80, 80), to: pt(500, 500), imageSize: size)
        suite.expect(past.map { near($0, CGRect(x: 80, y: 80, width: 20, height: 20)) } ?? false, "\(name): cut at the far corner")
        suite.expect(LuskoSpotlight.corner(of: CGRect(x: 0, y: 0, width: 100, height: 50), shape: .rounded) == 9,
                     "\(name): a rounded hole rounds by 18 percent of its short side")
        suite.expect(LuskoSpotlight.corner(of: CGRect(x: 0, y: 0, width: 100, height: 50), shape: .oval) == 0
                        && LuskoSpotlight.corner(of: CGRect(x: 0, y: 0, width: 100, height: 50), shape: .rectangle) == 0,
                     "\(name): other shapes have no corner radius")
    }

    private static func testHoleRefusals(_ suite: TestSuite) {
        let name = "SpotlightTests.testRegionOutsideOrTinyOrBrokenIsNothing"
        let size = CGSize(width: 100, height: 100)
        suite.expect(LuskoSpotlight.hole(from: pt(200, 200), to: pt(300, 300), imageSize: size) == nil, "\(name): wholly outside")
        suite.expect(LuskoSpotlight.hole(from: pt(-200, -200), to: pt(-10, -10), imageSize: size) == nil, "\(name): wholly outside, other side")
        suite.expect(LuskoSpotlight.hole(from: pt(10, 10), to: pt(10, 50), imageSize: size) == nil, "\(name): zero width")
        suite.expect(LuskoSpotlight.hole(from: pt(10, 10), to: pt(10.5, 50), imageSize: size) == nil, "\(name): under a pixel wide")
        suite.expect(LuskoSpotlight.hole(from: pt(10, 10), to: pt(50, 10.9), imageSize: size) == nil, "\(name): under a pixel tall")
        suite.expect(LuskoSpotlight.hole(from: pt(10, 10), to: pt(11, 11), imageSize: size) != nil, "\(name): exactly a pixel is a hole")
        suite.expect(LuskoSpotlight.hole(from: pt(.nan, 10), to: pt(50, 50), imageSize: size) == nil, "\(name): NaN")
        suite.expect(LuskoSpotlight.hole(from: pt(0, 0), to: pt(1e9, 1e9), imageSize: size) == nil, "\(name): absurd coordinate")
        suite.expect(LuskoSpotlight.hole(from: pt(0, 0), to: pt(50, 50), imageSize: CGSize(width: 0, height: 100)) == nil, "\(name): no picture")
        suite.expect(LuskoSpotlight.hole(from: pt(0, 0), to: pt(50, 50), imageSize: CGSize(width: CGFloat.nan, height: 100)) == nil, "\(name): NaN picture")
    }

    private static func testSpotlightHit(_ suite: TestSuite) {
        let name = "SpotlightTests.testHitIsTheLitAreaOnly"
        suite.expect(LuskoSpotlight.hits(pt(30, 30), from: pt(10, 10), to: pt(50, 50), tolerance: 5), "\(name): inside")
        suite.expect(LuskoSpotlight.hits(pt(54, 30), from: pt(10, 10), to: pt(50, 50), tolerance: 5), "\(name): within the tolerance")
        suite.expect(!LuskoSpotlight.hits(pt(56, 30), from: pt(10, 10), to: pt(50, 50), tolerance: 5), "\(name): beyond it is the dimmed rest")
        suite.expect(!LuskoSpotlight.hits(pt(30, 30), from: pt(10, 10), to: pt(50, 50), tolerance: .nan), "\(name): NaN tolerance")
        suite.expect(!LuskoSpotlight.hits(pt(.nan, 30), from: pt(10, 10), to: pt(50, 50), tolerance: 5), "\(name): NaN point")
    }

    // MARK: Magnifier

    private static func testMagnifierPlan(_ suite: TestSuite) {
        let name = "MagnifierTests.testSourceKeepsItsSizeAndLeaderRunsFromTheLensEdge"
        guard let plan = LuskoMagnifier.plan(target: pt(100, 100), lensCenter: pt(300, 100), radius: 50, zoom: 2,
                                             imageSize: CGSize(width: 400, height: 300)) else {
            suite.expect(false, "\(name): a plan")
            return
        }
        suite.expect(near(plan.source, CGRect(x: 75, y: 75, width: 50, height: 50)),
                     "\(name): radius 50 over zoom 2 is a 50 square centred on the spot: got \(plan.source)")
        suite.expect(near(plan.lens, CGRect(x: 250, y: 50, width: 100, height: 100)), "\(name): the lens: got \(plan.lens)")
        suite.expect(abs(plan.effectiveZoom - 2) < 1e-9, "\(name): zoom 2: got \(plan.effectiveZoom)")
        suite.expect(plan.leaderFrom.map { near($0, pt(250, 100)) } ?? false, "\(name): the leader leaves the lens at its near edge: got \(String(describing: plan.leaderFrom))")
        suite.expect(plan.leaderTo.map { near($0, pt(100, 100)) } ?? false, "\(name): and ends on the spot: got \(String(describing: plan.leaderTo))")
        guard let above = LuskoMagnifier.plan(target: pt(100, 100), lensCenter: pt(100, 20), radius: 20, zoom: 4,
                                              imageSize: CGSize(width: 400, height: 300)) else {
            suite.expect(false, "\(name): a second plan")
            return
        }
        suite.expect(above.leaderFrom.map { near($0, pt(100, 40)) } ?? false, "\(name): lens above the spot: the leader leaves its bottom: got \(String(describing: above.leaderFrom))")
        suite.expect(near(above.source, CGRect(x: 95, y: 95, width: 10, height: 10)), "\(name): radius 20 at zoom 4 is a 10 square: got \(above.source)")
    }

    private static func testMagnifierClamp(_ suite: TestSuite) {
        let name = "MagnifierTests.testSourceSlidesToStayInsideThePicture"
        let size = CGSize(width: 400, height: 300)
        let corner = LuskoMagnifier.plan(target: pt(5, 5), lensCenter: pt(300, 200), radius: 50, zoom: 2, imageSize: size)
        suite.expect(corner.map { near($0.source, CGRect(x: 0, y: 0, width: 50, height: 50)) } ?? false,
                     "\(name): top left slides, keeps its size: got \(String(describing: corner?.source))")
        let far = LuskoMagnifier.plan(target: pt(399, 299), lensCenter: pt(100, 100), radius: 50, zoom: 2, imageSize: size)
        suite.expect(far.map { near($0.source, CGRect(x: 350, y: 250, width: 50, height: 50)) } ?? false,
                     "\(name): bottom right slides: got \(String(describing: far?.source))")
        let outside = LuskoMagnifier.plan(target: pt(-900, 5000), lensCenter: pt(100, 100), radius: 50, zoom: 2, imageSize: size)
        suite.expect(outside.map { near($0.source, CGRect(x: 0, y: 250, width: 50, height: 50)) } ?? false,
                     "\(name): a spot far off the picture clamps to its nearest corner: got \(String(describing: outside?.source))")
        suite.expect(outside?.leaderTo.map { near($0, pt(0, 300)) } ?? false,
                     "\(name): the leader ends on the source square, not off the picture: got \(String(describing: outside?.leaderTo))")
    }

    private static func testMagnifierZoom(_ suite: TestSuite) {
        let name = "MagnifierTests.testZoomIsClampedAndNaNIsTheFactoryZoom"
        let size = CGSize(width: 400, height: 300)
        func side(_ zoom: Double) -> CGFloat? {
            LuskoMagnifier.plan(target: pt(200, 150), lensCenter: pt(50, 50), radius: 40, zoom: zoom, imageSize: size)?.source.width
        }
        suite.expect(side(1e9) == 8, "\(name): a huge zoom is zoom 10: side 80/10 = 8: got \(String(describing: side(1e9)))")
        suite.expect(side(0) == 64, "\(name): zero is zoom 1.25: side 64: got \(String(describing: side(0)))")
        suite.expect(side(-3) == 64, "\(name): negative is zoom 1.25: got \(String(describing: side(-3)))")
        suite.expect(side(.nan) == 32, "\(name): NaN is zoom 2.5: side 32: got \(String(describing: side(.nan)))")
        suite.expect(side(.infinity) == 32, "\(name): infinity is zoom 2.5: got \(String(describing: side(.infinity)))")
        suite.expect(side(4) == 20, "\(name): zoom 4: side 20: got \(String(describing: side(4)))")
        let floorSide = LuskoMagnifier.plan(target: pt(200, 150), lensCenter: pt(50, 50), radius: 5, zoom: 10, imageSize: size)
        suite.expect(floorSide?.source.width == 2, "\(name): the source is never under 2 pixels: got \(String(describing: floorSide?.source))")
        suite.expect(floorSide.map { abs($0.effectiveZoom - 5) < 1e-9 } ?? false,
                     "\(name): and the zoom reported is what it came to (radius 5 over a 2 pixel source: 5): got \(String(describing: floorSide?.effectiveZoom))")
        let onePixel = LuskoMagnifier.plan(target: pt(0.5, 0.5), lensCenter: pt(0.5, 0.5), radius: 50, zoom: 2,
                                           imageSize: CGSize(width: 1, height: 1))
        suite.expect(onePixel.map { near($0.source, CGRect(x: 0, y: 0, width: 1, height: 1)) } ?? false,
                     "\(name): the source never outgrows the picture, even a one pixel one: got \(String(describing: onePixel?.source))")
        let huge = LuskoMagnifier.plan(target: pt(200, 150), lensCenter: pt(50, 50), radius: 40, zoom: 1e9, imageSize: size)
        suite.expect(huge.map { abs($0.effectiveZoom - 10) < 1e-9 } ?? false, "\(name): the zoom reported is the one used")
    }

    private static func testMagnifierSmallPicture(_ suite: TestSuite) {
        let name = "MagnifierTests.testLensLargerThanThePictureShrinks"
        let plan = LuskoMagnifier.plan(target: pt(50, 50), lensCenter: pt(50, 50), radius: 400, zoom: 2,
                                       imageSize: CGSize(width: 100, height: 100))
        suite.expect(plan.map { near($0.lens, CGRect(x: 0, y: 0, width: 100, height: 100)) } ?? false,
                     "\(name): radius is capped at half the shorter side: got \(String(describing: plan?.lens))")
        suite.expect(plan.map { near($0.source, CGRect(x: 25, y: 25, width: 50, height: 50)) } ?? false,
                     "\(name): source is 100/2: got \(String(describing: plan?.source))")
        let tiny = LuskoMagnifier.plan(target: pt(5, 5), lensCenter: pt(5, 5), radius: 50, zoom: 1.25,
                                       imageSize: CGSize(width: 10, height: 10))
        suite.expect(tiny.map { near($0.source, CGRect(x: 1, y: 1, width: 8, height: 8)) } ?? false,
                     "\(name): a 10 pixel picture: radius 5, zoom 1.25, side 8, centred on (5, 5): got \(String(describing: tiny?.source))")
        let wide = LuskoMagnifier.plan(target: pt(50, 10), lensCenter: pt(10, 10), radius: 100, zoom: 1.25,
                                       imageSize: CGSize(width: 1000, height: 20))
        suite.expect(wide.map { $0.source.height <= 20 && $0.lens.width == 20 } ?? false,
                     "\(name): a strip picture limits by its short side: got \(String(describing: wide))")
    }

    private static func testMagnifierNoLeader(_ suite: TestSuite) {
        let name = "MagnifierTests.testSpotUnderTheLensHasNoLeader"
        let under = LuskoMagnifier.plan(target: pt(100, 100), lensCenter: pt(110, 100), radius: 50, zoom: 2,
                                        imageSize: CGSize(width: 400, height: 300))
        suite.expect(under != nil && under?.leaderFrom == nil && under?.leaderTo == nil, "\(name): spot inside the lens")
        let edge = LuskoMagnifier.plan(target: pt(150, 100), lensCenter: pt(100, 100), radius: 50, zoom: 2,
                                       imageSize: CGSize(width: 400, height: 300))
        suite.expect(edge != nil && edge?.leaderFrom == nil, "\(name): a spot exactly on the rim has none")
        let just = LuskoMagnifier.plan(target: pt(152, 100), lensCenter: pt(100, 100), radius: 50, zoom: 2,
                                       imageSize: CGSize(width: 400, height: 300))
        suite.expect(just?.leaderFrom != nil, "\(name): just outside has one")
    }

    private static func testMagnifierRefusals(_ suite: TestSuite) {
        let name = "MagnifierTests.testBrokenInputIsNil"
        let size = CGSize(width: 400, height: 300)
        suite.expect(LuskoMagnifier.plan(target: pt(.nan, 1), lensCenter: pt(1, 1), radius: 10, zoom: 2, imageSize: size) == nil, "\(name): NaN spot")
        suite.expect(LuskoMagnifier.plan(target: pt(1, 1), lensCenter: pt(.infinity, 1), radius: 10, zoom: 2, imageSize: size) == nil, "\(name): infinite lens")
        suite.expect(LuskoMagnifier.plan(target: pt(1, 1), lensCenter: pt(1, 1), radius: 0, zoom: 2, imageSize: size) == nil, "\(name): zero radius")
        suite.expect(LuskoMagnifier.plan(target: pt(1, 1), lensCenter: pt(1, 1), radius: -5, zoom: 2, imageSize: size) == nil, "\(name): negative radius")
        suite.expect(LuskoMagnifier.plan(target: pt(1, 1), lensCenter: pt(1, 1), radius: .nan, zoom: 2, imageSize: size) == nil, "\(name): NaN radius")
        suite.expect(LuskoMagnifier.plan(target: pt(1, 1), lensCenter: pt(1, 1), radius: 10, zoom: 2, imageSize: CGSize(width: 0, height: 5)) == nil, "\(name): no picture")
        suite.expect(LuskoMagnifier.plan(target: pt(1e9, 1), lensCenter: pt(1, 1), radius: 10, zoom: 2, imageSize: size) == nil, "\(name): absurd spot")
    }

    private static func testMagnifierPixels(_ suite: TestSuite) {
        let name = "MagnifierTests.testPixelRectIsWholePixelsInsideThePicture"
        let size = CGSize(width: 200, height: 100)
        let whole = LuskoMagnifier.pixelRect(of: CGRect(x: 10.2, y: 20.7, width: 50, height: 50), imageSize: size)
        suite.expect(whole.map { near($0, CGRect(x: 10, y: 20, width: 51, height: 51)) } ?? false,
                     "\(name): rounded outwards: got \(String(describing: whole))")
        let edge = LuskoMagnifier.pixelRect(of: CGRect(x: 180, y: 90, width: 30, height: 30), imageSize: size)
        suite.expect(edge.map { near($0, CGRect(x: 180, y: 90, width: 20, height: 10)) } ?? false,
                     "\(name): cut to the picture: got \(String(describing: edge))")
        suite.expect(LuskoMagnifier.pixelRect(of: CGRect(x: 300, y: 10, width: 20, height: 20), imageSize: size) == nil, "\(name): outside")
        suite.expect(LuskoMagnifier.pixelRect(of: CGRect(x: CGFloat.nan, y: 10, width: 20, height: 20), imageSize: size) == nil, "\(name): NaN")
    }

    private static func testMagnifierHit(_ suite: TestSuite) {
        let name = "MagnifierTests.testHitCoversLensSpotAndLeader"
        func hit(_ x: CGFloat, _ y: CGFloat) -> Bool {
            LuskoMagnifier.hits(pt(x, y), target: pt(100, 100), lensCenter: pt(300, 100), radius: 50, tolerance: 10)
        }
        suite.expect(hit(300, 100), "\(name): the lens centre")
        suite.expect(hit(354, 100), "\(name): within half a tolerance of the rim")
        suite.expect(!hit(358, 100), "\(name): beyond it")
        suite.expect(hit(104, 100), "\(name): the spot")
        suite.expect(hit(92, 100), "\(name): the spot, 8 away on the side away from the leader")
        suite.expect(!hit(88, 100), "\(name): 12 away is not it")
        suite.expect(hit(200, 103), "\(name): near the leader")
        suite.expect(!hit(200, 110), "\(name): away from the leader")
        suite.expect(!LuskoMagnifier.hits(pt(0, 0), target: pt(0, 0), lensCenter: pt(5, 5), radius: 0, tolerance: 10), "\(name): zero radius never hits")
    }

    // MARK: Callout

    private static func testCalloutTop(_ suite: TestSuite) {
        let name = "CalloutTests.testTailLeavesTheTopForATipAboveAndClampsAwayFromTheCorner"
        guard let plan = LuskoCallout.plan(tip: pt(0, 0), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                           padding: 10, baseWidth: 16) else {
            suite.expect(false, "\(name): a plan")
            return
        }
        suite.expect(near(plan.body, CGRect(x: 60, y: 80, width: 80, height: 40)), "\(name): text plus padding all round: got \(plan.body)")
        suite.expect(plan.corner == 12, "\(name): corner 1.2 paddings: got \(plan.corner)")
        let tail = plan.tail ?? []
        suite.expect(tail.count == 3 && near(tail[0], pt(72, 80)) && near(tail[1], pt(0, 0)) && near(tail[2], pt(88, 80)),
                     "\(name): the base sits on the top edge, 20 in from the corner (12 + 8): got \(tail)")
    }

    private static func testCalloutRight(_ suite: TestSuite) {
        let name = "CalloutTests.testTailLeavesTheRightForATipToTheRight"
        let plan = LuskoCallout.plan(tip: pt(300, 100), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                     padding: 10, baseWidth: 16)
        let tail = plan?.tail ?? []
        suite.expect(tail.count == 3 && near(tail[0], pt(140, 92)) && near(tail[1], pt(300, 100)) && near(tail[2], pt(140, 108)),
                     "\(name): on the right edge, centred on the tip's height: got \(tail)")
        let tie = LuskoCallout.plan(tip: pt(180, 140), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                    padding: 10, baseWidth: 16)
        suite.expect((tie?.tail ?? []).first?.x == 140, "\(name): a tip equally far out both ways leaves the side, not the top: got \(String(describing: tie?.tail))")
        let wideBase = LuskoCallout.plan(tip: pt(300, 100), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                         padding: 10, baseWidth: 80)
        let wideTail = wideBase?.tail ?? []
        suite.expect(wideTail.count == 3 && near(wideTail[0], pt(140, 90)) && near(wideTail[2], pt(140, 110)),
                     "\(name): the base is at most a quarter of the side it sits on (10 each way on a 40 side): got \(wideTail)")
        let farUp = LuskoCallout.plan(tip: pt(1000, -1000), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                      padding: 10, baseWidth: 16)
        let farTail = farUp?.tail ?? []
        suite.expect(farTail.count == 3 && near(farTail[0], pt(112, 80)) && near(farTail[2], pt(128, 80)),
                     "\(name): a far tip keeps the base clear of the far corner too (140 - 12 - 8 = 120): got \(farTail)")
        let below = LuskoCallout.plan(tip: pt(100, 300), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                      padding: 10, baseWidth: 16)
        let bottom = below?.tail ?? []
        suite.expect(bottom.count == 3 && near(bottom[0], pt(92, 120)) && near(bottom[2], pt(108, 120)),
                     "\(name): a tip below leaves the bottom edge: got \(bottom)")
        let left = LuskoCallout.plan(tip: pt(-100, 100), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                     padding: 10, baseWidth: 16)
        suite.expect((left?.tail ?? []).first.map { near($0, pt(60, 92)) } ?? false, "\(name): a tip to the left leaves the left edge: got \(String(describing: left?.tail))")
    }

    private static func testCalloutSide(_ suite: TestSuite) {
        let name = "CalloutTests.testSideIsChosenInHalfSidesNotPixels"
        // Body 20 wide, 100 tall, centred (100,100). The tip is 40 right and 40 down:
        // equal in pixels, but 4 half-widths across and only 0.8 half-heights down.
        let plan = LuskoCallout.plan(tip: pt(140, 140), center: pt(100, 100), textSize: CGSize(width: 20, height: 100),
                                     padding: 0, baseWidth: 10)
        let tail = plan?.tail ?? []
        suite.expect(tail.count == 3 && tail[0].x == 110 && tail[2].x == 110,
                     "\(name): the right side, since the tip is far out in half-widths: got \(tail)")
    }

    private static func testCalloutInside(_ suite: TestSuite) {
        let name = "CalloutTests.testTipInsideTheBodyHasNoTail"
        let plan = LuskoCallout.plan(tip: pt(100, 100), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                     padding: 10, baseWidth: 16)
        suite.expect(plan != nil && plan?.tail == nil, "\(name): a body still draws, without a tail")
        let edge = LuskoCallout.plan(tip: pt(139, 100), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                     padding: 10, baseWidth: 16)
        suite.expect(edge?.tail == nil, "\(name): one pixel inside the right edge is inside")
    }

    private static func testCalloutRefusals(_ suite: TestSuite) {
        let name = "CalloutTests.testBrokenInputIsNil"
        func plan(tip: CGPoint = pt(0, 0), text: CGSize = CGSize(width: 60, height: 20), padding: CGFloat = 10,
                  base: CGFloat = 16) -> LuskoCallout.Plan? {
            LuskoCallout.plan(tip: tip, center: pt(100, 100), textSize: text, padding: padding, baseWidth: base)
        }
        suite.expect(plan(text: CGSize(width: 0, height: 20)) == nil, "\(name): zero width text")
        suite.expect(plan(text: CGSize(width: 60, height: -1)) == nil, "\(name): negative height")
        suite.expect(plan(padding: -1) == nil, "\(name): negative padding")
        suite.expect(plan(base: 0) == nil, "\(name): zero base")
        suite.expect(plan(tip: pt(.nan, 0)) == nil, "\(name): NaN tip")
        suite.expect(plan(text: CGSize(width: 30000, height: 20)) == nil, "\(name): absurd text width")
        suite.expect(plan(text: CGSize(width: CGFloat.infinity, height: 20)) == nil, "\(name): infinite text width")
        suite.expect(plan(padding: 0) != nil, "\(name): zero padding is allowed")
    }

    private static func testTriangle(_ suite: TestSuite) {
        let name = "CalloutTests.testTriangleContainmentEitherWinding"
        let one = [pt(0, 0), pt(10, 0), pt(0, 10)]
        let reversed = [pt(0, 0), pt(0, 10), pt(10, 0)]
        for (label, triangle) in [("clockwise", one), ("counter-clockwise", reversed)] {
            suite.expect(LuskoCallout.contains(pt(2, 2), triangle: triangle), "\(name): inside, \(label)")
            suite.expect(!LuskoCallout.contains(pt(8, 8), triangle: triangle), "\(name): beyond the hypotenuse, \(label)")
            suite.expect(!LuskoCallout.contains(pt(-1, 5), triangle: triangle), "\(name): left of the triangle, \(label)")
            suite.expect(LuskoCallout.contains(pt(5, 5), triangle: triangle), "\(name): on the hypotenuse counts, \(label)")
        }
        suite.expect(!LuskoCallout.contains(pt(1, 1), triangle: [pt(0, 0), pt(1, 1)]), "\(name): not a triangle")
    }

    private static func testCalloutHit(_ suite: TestSuite) {
        let name = "CalloutTests.testHitCoversBodyTailAndTip"
        guard let plan = LuskoCallout.plan(tip: pt(0, 0), center: pt(100, 100), textSize: CGSize(width: 60, height: 20),
                                           padding: 10, baseWidth: 16) else {
            suite.expect(false, "\(name): a plan")
            return
        }
        suite.expect(LuskoCallout.hits(pt(100, 100), plan: plan, tolerance: 10), "\(name): the body")
        suite.expect(LuskoCallout.hits(pt(57, 100), plan: plan, tolerance: 10), "\(name): half a tolerance outside the body")
        suite.expect(!LuskoCallout.hits(pt(50, 100), plan: plan, tolerance: 10), "\(name): beyond it")
        suite.expect(LuskoCallout.hits(pt(76, 70), plan: plan, tolerance: 10), "\(name): inside the tail triangle")
        suite.expect(LuskoCallout.hits(pt(4, 4), plan: plan, tolerance: 10), "\(name): near the tip")
        suite.expect(LuskoCallout.hits(pt(-9, 0), plan: plan, tolerance: 10), "\(name): a point 9 from the tip, outside the thin tail, still hits")
        suite.expect(!LuskoCallout.hits(pt(-12, 0), plan: plan, tolerance: 10), "\(name): 12 from it does not")
        suite.expect(!LuskoCallout.hits(pt(30, 5), plan: plan, tolerance: 10), "\(name): beside the tail")
        suite.expect(!LuskoCallout.hits(pt(.nan, 5), plan: plan, tolerance: 10), "\(name): NaN")
    }

    // MARK: Shapes

    private static func testShapeRect(_ suite: TestSuite) {
        let name = "ShapeTests.testRectangleRingAndInterior"
        let rect = CGRect(x: 10, y: 10, width: 100, height: 60)
        func hit(_ x: CGFloat, _ y: CGFloat, interior: Bool, shape: LuskoShape = .rectangle) -> Bool {
            LuskoShapeGeometry.hits(pt(x, y), shape: shape, rect: rect, tolerance: 10, includeInterior: interior)
        }
        suite.expect(hit(60, 40, interior: true), "\(name): the inside answers a selection")
        suite.expect(!hit(60, 40, interior: false), "\(name): but not a creation tap")
        suite.expect(hit(12, 40, interior: false), "\(name): the edge ring always answers")
        suite.expect(hit(6, 40, interior: false), "\(name): just outside the edge, within half a tolerance")
        suite.expect(!hit(4, 40, interior: false), "\(name): beyond that")
        suite.expect(!hit(25, 40, interior: false), "\(name): the ring is one tolerance thick: 15 in is inside, not ring")
        suite.expect(hit(60, 40, interior: true, shape: .rounded), "\(name): rounded works as a rectangle")
        suite.expect(!hit(60, 40, interior: false, shape: .rounded), "\(name): rounded, creation tap")
    }

    private static func testShapeOval(_ suite: TestSuite) {
        let name = "ShapeTests.testOvalRingAndInterior"
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        func hit(_ x: CGFloat, _ y: CGFloat, interior: Bool) -> Bool {
            LuskoShapeGeometry.hits(pt(x, y), shape: .oval, rect: rect, tolerance: 10, includeInterior: interior)
        }
        suite.expect(hit(50, 30, interior: true), "\(name): the centre answers a selection")
        suite.expect(!hit(50, 30, interior: false), "\(name): not a creation tap")
        suite.expect(!hit(2, 2, interior: true), "\(name): the box's corner is outside an oval")
        suite.expect(hit(1, 30, interior: false), "\(name): the left tip is on the ring")
        suite.expect(hit(-4, 30, interior: false), "\(name): half a tolerance outside the tip")
        suite.expect(!hit(-6, 30, interior: false), "\(name): beyond it")
        suite.expect(hit(50, 1, interior: false), "\(name): the top is on the ring")
    }

    private static func testShapeTiny(_ suite: TestSuite) {
        let name = "ShapeTests.testTinyShapeStaysTappableAndNaNIsAMiss"
        let tiny = CGRect(x: 10, y: 10, width: 8, height: 8)
        suite.expect(LuskoShapeGeometry.hits(pt(14, 14), shape: .rectangle, rect: tiny, tolerance: 10, includeInterior: false),
                     "\(name): a box too small for an inside is all ring")
        suite.expect(LuskoShapeGeometry.hits(pt(14, 14), shape: .oval, rect: tiny, tolerance: 10, includeInterior: false),
                     "\(name): and so is an oval")
        suite.expect(!LuskoShapeGeometry.hits(pt(.nan, 14), shape: .rectangle, rect: tiny, tolerance: 10, includeInterior: true), "\(name): NaN point")
        suite.expect(!LuskoShapeGeometry.hits(pt(14, 14), shape: .rectangle, rect: tiny, tolerance: .nan, includeInterior: true), "\(name): NaN tolerance")
        suite.expect(!LuskoShapeGeometry.hits(pt(14, 14), shape: .oval, rect: CGRect(x: 0, y: 0, width: 0, height: 0), tolerance: 0, includeInterior: true),
                     "\(name): an empty oval with no tolerance hits nothing")
        // A rect given with negative size is the same box.
        suite.expect(LuskoShapeGeometry.hits(pt(60, 40), shape: .rectangle, rect: CGRect(x: 110, y: 70, width: -100, height: -60),
                                             tolerance: 10, includeInterior: true), "\(name): a negative-size rect is standardised")
    }

    // MARK: Hand-drawn

    private static func testGenerator(_ suite: TestSuite) {
        let name = "HandDrawnTests.testGeneratorMatchesTheReferenceSequence"
        var zero = LuskoHandDrawn.Generator(seed: 0)
        suite.expect(zero.next() == 0xE220_A839_7B1D_CDAF && zero.next() == 0x6E78_9E6A_A1B9_65F4
                        && zero.next() == 0x06C4_5D18_8009_454F,
                     "\(name): splitmix64 from seed 0 (reference values computed independently)")
        var seven = LuskoHandDrawn.Generator(seed: 7)
        let values = (0..<6).map { _ in seven.signed() }
        let expected: [CGFloat] = [-0.22034050321745702, -0.9664234109436878, 0.8015213612137668,
                                   0.16586058605615617, -0.09511620997706327, -0.5011369554345133]
        suite.expect(zip(values, expected).allSatisfy { abs($0 - $1) < 1e-12 }, "\(name): signed values for seed 7: got \(values)")
        var many = LuskoHandDrawn.Generator(seed: 99)
        let spread = (0..<2000).map { _ in many.signed() }
        suite.expect(spread.allSatisfy { $0 >= -1 && $0 <= 1 } && spread.contains { $0 < -0.9 } && spread.contains { $0 > 0.9 },
                     "\(name): always within -1...1 and uses the whole range")
    }

    private static func testJitter(_ suite: TestSuite) {
        let name = "HandDrawnTests.testJitterIsBoundedDeterministicAndSeedDependent"
        let line = (0..<50).map { pt(CGFloat($0) * 10, 100) }
        let one = LuskoHandDrawn.jittered(line, seed: 5, amplitude: 3)
        let again = LuskoHandDrawn.jittered(line, seed: 5, amplitude: 3)
        let other = LuskoHandDrawn.jittered(line, seed: 6, amplitude: 3)
        suite.expect(one.count == 50 && one == again, "\(name): the same seed draws the same wobble")
        suite.expect(one != other, "\(name): another seed draws another")
        suite.expect(zip(one, line).allSatisfy { abs($0.x - $1.x) <= 3 && abs($0.y - $1.y) <= 3 },
                     "\(name): no point moves more than the amplitude on either axis")
        suite.expect(zip(one, line).contains { abs($0.x - $1.x) > 1.5 || abs($0.y - $1.y) > 1.5 },
                     "\(name): and the wobble is real (some point moves past half the amplitude)")
        suite.expect(zip(one, line).contains { abs($0.y - $1.y) > 1.5 }, "\(name): the y axis wobbles too")
        suite.expect(zip(one, line).contains { abs($0.x - $1.x) > 1.5 }, "\(name): and the x axis")
        suite.expect(LuskoHandDrawn.jittered(line, seed: 5, amplitude: 0) == line, "\(name): amplitude 0 changes nothing")
    }

    private static func testRectOutline(_ suite: TestSuite) {
        let name = "HandDrawnTests.testRectOutlineSubdividesAndStaysNearTheEdge"
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        let flat = LuskoHandDrawn.rectOutline(rect, seed: 3, amplitude: 0, step: 25)
        suite.expect(flat.count == 13, "\(name): 4 + 2 + 4 + 2 pieces and the overshoot point: got \(flat.count)")
        suite.expect(flat.first.map { near($0, pt(0, 0)) } ?? false && flat.last.map { near($0, pt(4, 0)) } ?? false,
                     "\(name): starts at the corner, ends 4 percent along the top (the loop does not close): got \(String(describing: flat.last))")
        suite.expect(flat.contains { near($0, pt(100, 25)) } && flat.contains { near($0, pt(50, 50)) },
                     "\(name): passes through the other sides")
        let wobbly = LuskoHandDrawn.rectOutline(rect, seed: 3, amplitude: 2, step: 25)
        suite.expect(wobbly.count == 13 && zip(wobbly, flat).allSatisfy { abs($0.x - $1.x) <= 2 && abs($0.y - $1.y) <= 2 },
                     "\(name): the wobble stays within the amplitude of the straight outline")
        suite.expect(wobbly != flat, "\(name): and moves it")
        let long = LuskoHandDrawn.rectOutline(CGRect(x: 0, y: 0, width: 1e6, height: 1e6), seed: 1, amplitude: 1, step: 1)
        suite.expect(long.count <= 4 * 200 + 1, "\(name): a huge rectangle is capped at 200 pieces a side: got \(long.count)")
    }

    private static func testOvalOutline(_ suite: TestSuite) {
        let name = "HandDrawnTests.testOvalOutlineStaysNearTheEllipse"
        let rect = CGRect(x: 0, y: 0, width: 100, height: 60)
        let flat = LuskoHandDrawn.ovalOutline(rect, seed: 2, amplitude: 0)
        suite.expect(flat.count == 51, "\(name): a full turn in 48 steps and two past it: got \(flat.count)")
        suite.expect(flat.first.map { near($0, pt(100, 30)) } ?? false, "\(name): starts at the right tip: got \(String(describing: flat.first))")
        suite.expect(flat.contains { near($0, pt(50, 60), 1e-9) } || flat.contains { near($0, pt(50, 60), 1e-6) },
                     "\(name): reaches the bottom")
        let wobbly = LuskoHandDrawn.ovalOutline(rect, seed: 2, amplitude: 1.5)
        suite.expect(zip(wobbly, flat).allSatisfy { abs($0.x - $1.x) <= 1.5 && abs($0.y - $1.y) <= 1.5 }, "\(name): bounded by the amplitude")
    }

    private static func testHandDrawnRefusals(_ suite: TestSuite) {
        let name = "HandDrawnTests.testBrokenInputIsEmpty"
        let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
        suite.expect(LuskoHandDrawn.jittered([pt(.nan, 0)], seed: 1, amplitude: 1).isEmpty, "\(name): NaN point")
        suite.expect(LuskoHandDrawn.jittered([pt(0, 0)], seed: 1, amplitude: .nan).isEmpty, "\(name): NaN amplitude")
        suite.expect(LuskoHandDrawn.jittered([pt(0, 0)], seed: 1, amplitude: -1).isEmpty, "\(name): negative amplitude")
        suite.expect(LuskoHandDrawn.jittered(Array(repeating: pt(0, 0), count: 4001), seed: 1, amplitude: 1).isEmpty, "\(name): too many points")
        suite.expect(LuskoHandDrawn.rectOutline(CGRect(x: 0, y: 0, width: 0, height: 10), seed: 1, amplitude: 1, step: 5).isEmpty, "\(name): zero-width rect")
        suite.expect(LuskoHandDrawn.rectOutline(rect, seed: 1, amplitude: 1, step: 0).isEmpty, "\(name): step under 1")
        suite.expect(LuskoHandDrawn.rectOutline(rect, seed: 1, amplitude: 1, step: .nan).isEmpty, "\(name): NaN step")
        suite.expect(LuskoHandDrawn.ovalOutline(CGRect(x: 0, y: 0, width: 10, height: 0), seed: 1, amplitude: 1).isEmpty, "\(name): flat oval")
        suite.expect(LuskoHandDrawn.ovalOutline(CGRect(x: 1e9, y: 0, width: 10, height: 10), seed: 1, amplitude: 1).isEmpty, "\(name): absurd oval")
    }

    // MARK: Overlay

    private static func testOverlayFit(_ suite: TestSuite) {
        let name = "OverlayTests.testFitKeepsTheShapeAndCentres"
        let wide = LuskoOverlayGeometry.fit(imageSize: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        suite.expect(wide.map { near($0, CGRect(x: 0, y: 25, width: 100, height: 50)) } ?? false, "\(name): a wide picture in a square: got \(String(describing: wide))")
        let tall = LuskoOverlayGeometry.fit(imageSize: CGSize(width: 50, height: 100), in: CGRect(x: 10, y: 10, width: 200, height: 100))
        suite.expect(tall.map { near($0, CGRect(x: 85, y: 10, width: 50, height: 100)) } ?? false, "\(name): a tall picture in a wide box (it is never enlarged past the box): got \(String(describing: tall))")
        let grow = LuskoOverlayGeometry.fit(imageSize: CGSize(width: 10, height: 10), in: CGRect(x: 0, y: 0, width: 100, height: 100))
        suite.expect(grow.map { near($0, CGRect(x: 0, y: 0, width: 100, height: 100)) } ?? false, "\(name): a small picture fills a bigger box")
        suite.expect(LuskoOverlayGeometry.fit(imageSize: CGSize(width: 0, height: 10), in: CGRect(x: 0, y: 0, width: 5, height: 5)) == nil, "\(name): empty picture")
        suite.expect(LuskoOverlayGeometry.fit(imageSize: CGSize(width: 5, height: 5), in: CGRect(x: 0, y: 0, width: 0, height: 5)) == nil, "\(name): empty box")
        suite.expect(LuskoOverlayGeometry.fit(imageSize: CGSize(width: CGFloat.nan, height: 5), in: CGRect(x: 0, y: 0, width: 5, height: 5)) == nil, "\(name): NaN picture")
    }

    private static func testOverlayInitial(_ suite: TestSuite) {
        let name = "OverlayTests.testInitialBoxIsSixtyPercentAtMostAndNeverEnlarges"
        let big = LuskoOverlayGeometry.initialBox(imageSize: CGSize(width: 1000, height: 500), in: CGSize(width: 400, height: 300))
        suite.expect(big.map { near($0, CGRect(x: 110, y: 105, width: 180, height: 90)) } ?? false, "\(name): 60 percent of 300 on the long side: got \(String(describing: big))")
        let small = LuskoOverlayGeometry.initialBox(imageSize: CGSize(width: 50, height: 50), in: CGSize(width: 400, height: 300))
        suite.expect(small.map { near($0, CGRect(x: 175, y: 125, width: 50, height: 50)) } ?? false, "\(name): a small picture keeps its size, centred: got \(String(describing: small))")
        suite.expect(LuskoOverlayGeometry.initialBox(imageSize: CGSize(width: 50, height: 50), in: CGSize(width: 0, height: 300)) == nil, "\(name): no canvas")
    }

    // MARK: Clipboard

    private static func testPasteBasics(_ suite: TestSuite) {
        let name = "ClipboardTests.testPasteScalesCascadesAndKeepsInside"
        let line = Annotation(tool: .line, points: [pt(10, 10), pt(50, 30)])
        let size = CGSize(width: 400, height: 300)
        let same = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 1, step: 0, imageSize: size)
        suite.expect(same?.points == [pt(10, 10), pt(50, 30)], "\(name): step 0, same scale: in place: got \(String(describing: same?.points))")
        let retina = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 2, step: 0, imageSize: size)
        suite.expect(retina?.points == [pt(20, 20), pt(100, 60)], "\(name): into a 2x capture, geometry doubles: got \(String(describing: retina?.points))")
        let down = LuskoAnnotationClipboard.pasted(line, sourceScale: 2, targetScale: 1, step: 0, imageSize: size)
        suite.expect(down?.points == [pt(5, 5), pt(25, 15)], "\(name): out of a 2x capture, geometry halves: got \(String(describing: down?.points))")
        let first = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 1, step: 1, imageSize: size)
        suite.expect(first?.points == [pt(26, 26), pt(66, 46)], "\(name): the first paste steps 16: got \(String(describing: first?.points))")
        let third = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 1, step: 3, imageSize: size)
        suite.expect(third?.points == [pt(58, 58), pt(98, 78)], "\(name): the third steps 48: got \(String(describing: third?.points))")
        let retinaStep = LuskoAnnotationClipboard.pasted(line, sourceScale: 2, targetScale: 2, step: 1, imageSize: size)
        suite.expect(retinaStep?.points == [pt(42, 42), pt(82, 62)], "\(name): the step is 16 points, so 32 pixels at 2x: got \(String(describing: retinaStep?.points))")
        let roomy = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 1, step: 1000,
                                                    imageSize: CGSize(width: 100000, height: 100000))
        suite.expect(roomy?.points == [pt(810, 810), pt(850, 830)], "\(name): in a big picture the cascade stops at 50 steps (800): got \(String(describing: roomy?.points))")
        let hundred = LuskoAnnotationClipboard.pasted(line, sourceScale: 1, targetScale: 1, step: 1000, imageSize: size)
        suite.expect(hundred.map { $0.points.allSatisfy { $0.x <= 400 && $0.y <= 300 && $0.x >= 0 && $0.y >= 0 } } ?? false,
                     "\(name): an absurd step is capped and the copy still lands inside the picture: got \(String(describing: hundred?.points))")
        let bad = LuskoAnnotationClipboard.pasted(line, sourceScale: .nan, targetScale: 0, step: 0, imageSize: size)
        suite.expect(bad?.points == [pt(10, 10), pt(50, 30)], "\(name): unusable scales mean ratio 1: got \(String(describing: bad?.points))")
    }

    private static func testPasteClamp(_ suite: TestSuite) {
        let name = "ClipboardTests.testPasteSlidesBackInsideAndAlignsOversizeToTheStart"
        let size = CGSize(width: 400, height: 300)
        let edge = Annotation(tool: .line, points: [pt(380, 10), pt(395, 20)])
        let moved = LuskoAnnotationClipboard.pasted(edge, sourceScale: 1, targetScale: 1, step: 1, imageSize: size)
        suite.expect(moved?.points == [pt(385, 26), pt(400, 36)], "\(name): 16 over the edge slides back 11: got \(String(describing: moved?.points))")
        let wide = Annotation(tool: .line, points: [pt(-50, 10), pt(600, 20)])
        let oversize = LuskoAnnotationClipboard.pasted(wide, sourceScale: 1, targetScale: 1, step: 0, imageSize: size)
        suite.expect(oversize?.points == [pt(0, 10), pt(650, 20)], "\(name): a copy wider than the picture lines up with the start: got \(String(describing: oversize?.points))")
        suite.expect(LuskoAnnotationClipboard.slide(low: -5, high: 10, limit: 100) == 5, "\(name): slide from the left")
        suite.expect(LuskoAnnotationClipboard.slide(low: 90, high: 110, limit: 100) == -10, "\(name): slide from the right")
        suite.expect(LuskoAnnotationClipboard.slide(low: 10, high: 20, limit: 100) == 0, "\(name): inside stays")
        suite.expect(LuskoAnnotationClipboard.slide(low: 0, high: 100, limit: 100) == 0, "\(name): exactly the picture: not oversize, not moved")
        suite.expect(LuskoAnnotationClipboard.slide(low: 5, high: 106, limit: 100) == -5, "\(name): one pixel too long lines up with the start")
    }

    private static func testPasteIdentity(_ suite: TestSuite) {
        let name = "ClipboardTests.testPasteKeepsEverythingButIdentityAndRefusesWhatItCannotCopy"
        var payload = LuskoAnnotationPayload()
        payload.zoom = 4
        payload.custom = LuskoMarkColor(red: 0.5, green: 0.5, blue: 0.5)
        var original = mark(.luskoMagnifier, pt(50, 50), pt(150, 80), color: .blue, stroke: .large, text: "x", textSize: 24, payload: payload)
        original.scribbleSeed = 77
        original.number = 3
        let copy = LuskoAnnotationClipboard.pasted(original, sourceScale: 1, targetScale: 1, step: 1,
                                                    imageSize: CGSize(width: 400, height: 300))
        suite.expect(copy != nil && copy?.id != original.id, "\(name): a new identity")
        suite.expect(copy?.mixer == payload, "\(name): the payload comes along")
        suite.expect(copy?.tool == .luskoMagnifier && copy?.color == .blue && copy?.stroke == .large && copy?.text == "x"
                        && copy?.textSize == 24 && copy?.scribbleSeed == 77 && copy?.number == 3,
                     "\(name): every other field is kept: got \(String(describing: copy))")
        let blur = Annotation(tool: .pixelate, rect: CGRect(x: 1, y: 1, width: 10, height: 10))
        suite.expect(LuskoAnnotationClipboard.pasted(blur, sourceScale: 1, targetScale: 1, step: 0, imageSize: CGSize(width: 50, height: 50)) == nil,
                     "\(name): a blur area needs the editor's samples: not copied")
        suite.expect(!LuskoAnnotationClipboard.canCopy(Annotation(tool: .select)) && !LuskoAnnotationClipboard.canCopy(Annotation(tool: .crop)),
                     "\(name): select and crop are not annotations")
        suite.expect(LuskoAnnotationClipboard.canCopy(Annotation(tool: .text)) && LuskoAnnotationClipboard.canCopy(Annotation(tool: .redact))
                        && LuskoAnnotationClipboard.canCopy(Annotation(tool: .luskoShape)), "\(name): the rest can be")
        let nan = Annotation(tool: .line, points: [pt(.nan, 1), pt(2, 2)])
        suite.expect(LuskoAnnotationClipboard.pasted(nan, sourceScale: 1, targetScale: 1, step: 0, imageSize: CGSize(width: 50, height: 50)) == nil, "\(name): NaN geometry")
        suite.expect(LuskoAnnotationClipboard.pasted(original, sourceScale: 1, targetScale: 1, step: 0, imageSize: CGSize(width: 0, height: 50)) == nil, "\(name): no picture")
    }

    private static func testPasteRectOnly(_ suite: TestSuite) {
        let name = "ClipboardTests.testRectOnlyAnnotationsMoveToo"
        let text = Annotation(tool: .text, rect: CGRect(x: 20, y: 30, width: 40, height: 10), text: "hi")
        let moved = LuskoAnnotationClipboard.pasted(text, sourceScale: 1, targetScale: 1, step: 2, imageSize: CGSize(width: 400, height: 300))
        suite.expect(moved?.rect == CGRect(x: 52, y: 62, width: 40, height: 10), "\(name): a text label steps 32: got \(String(describing: moved?.rect))")
        suite.expect(moved?.points.isEmpty ?? false, "\(name): and stays a rect-only annotation")
        let scaled = LuskoAnnotationClipboard.pasted(text, sourceScale: 1, targetScale: 2, step: 0, imageSize: CGSize(width: 400, height: 300))
        suite.expect(scaled?.rect == CGRect(x: 40, y: 60, width: 80, height: 20), "\(name): the rect scales with the capture: got \(String(describing: scaled?.rect))")
        let counter = Annotation(tool: .counter, rect: CGRect(x: 395, y: 295, width: 0, height: 0), number: 2)
        let slid = LuskoAnnotationClipboard.pasted(counter, sourceScale: 1, targetScale: 1, step: 1, imageSize: CGSize(width: 400, height: 300))
        suite.expect(slid?.rect == CGRect(x: 400, y: 300, width: 0, height: 0), "\(name): a counter at the edge slides back onto it: got \(String(describing: slid?.rect))")
    }

    private static func testCopyState(_ suite: TestSuite) {
        let name = "ClipboardTests.testCopyThenPasteCascadesAndClearEmpties"
        LuskoAnnotationClipboard.clear()
        let size = CGSize(width: 400, height: 300)
        suite.expect(!LuskoAnnotationClipboard.hasCopy && LuskoAnnotationClipboard.nextPaste(targetScale: 1, imageSize: size) == nil,
                     "\(name): nothing copied, nothing to paste")
        let line = Annotation(tool: .line, points: [pt(10, 10), pt(50, 30)])
        suite.expect(LuskoAnnotationClipboard.copy(line, scale: 1), "\(name): a line copies")
        suite.expect(LuskoAnnotationClipboard.hasCopy, "\(name): and is remembered")
        let one = LuskoAnnotationClipboard.nextPaste(targetScale: 1, imageSize: size)
        let two = LuskoAnnotationClipboard.nextPaste(targetScale: 1, imageSize: size)
        suite.expect(one?.points.first == pt(26, 26) && two?.points.first == pt(42, 42),
                     "\(name): each paste steps further: got \(String(describing: one?.points.first)), \(String(describing: two?.points.first))")
        suite.expect(one?.id != two?.id && one?.id != line.id, "\(name): every paste is a new annotation")
        suite.expect(LuskoAnnotationClipboard.copy(line, scale: 1) && LuskoAnnotationClipboard.pastes == 0,
                     "\(name): copying again restarts the cascade")
        suite.expect(!LuskoAnnotationClipboard.copy(Annotation(tool: .pixelate, rect: CGRect(x: 0, y: 0, width: 5, height: 5)), scale: 1),
                     "\(name): a blur area is refused")
        suite.expect(LuskoAnnotationClipboard.hasCopy, "\(name): and the earlier copy is kept")
        LuskoAnnotationClipboard.clear()
        suite.expect(!LuskoAnnotationClipboard.hasCopy && LuskoAnnotationClipboard.pastes == 0, "\(name): clear empties")
    }

    private static func testBounds(_ suite: TestSuite) {
        let name = "ClipboardTests.testBoundsOfPointAndRectAnnotations"
        let line = Annotation(tool: .line, points: [pt(50, 10), pt(10, 40)])
        suite.expect(LuskoAnnotationBox.bounds(of: line) == CGRect(x: 10, y: 10, width: 40, height: 30), "\(name): two points in any order")
        let box = Annotation(tool: .text, rect: CGRect(x: 5, y: 6, width: 7, height: 8))
        suite.expect(LuskoAnnotationBox.bounds(of: box) == CGRect(x: 5, y: 6, width: 7, height: 8), "\(name): a rect")
        let hand = Annotation(tool: .freehand, rect: CGRect(x: 500, y: 500, width: 5, height: 5), points: [pt(1, 9), pt(4, 2), pt(8, 5)])
        suite.expect(LuskoAnnotationBox.bounds(of: hand) == CGRect(x: 1, y: 2, width: 7, height: 7), "\(name): points win over a stray rect")
        suite.expect(LuskoAnnotationBox.bounds(of: Annotation(tool: .line, points: [pt(.nan, 1), pt(2, 2)])) == nil, "\(name): NaN")
    }

    // MARK: Drawing, read back as pixels

    private static func testDrawSpotlight(_ suite: TestSuite) {
        let name = "DrawTests.testSpotlightDimsOutsideAndLeavesTheLitAreaAlone"
        guard let base = solid(100, 100, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .spotlight)
        payload.dim = 0.6
        let pixels = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(60, 60), payload: payload)])
        guard let pixels else { suite.expect(false, "\(name): render"); return }
        suite.expect(pixels.isWhite(40, 40) && pixels.isWhite(21, 21) && pixels.isWhite(58, 58), "\(name): the lit area is untouched")
        let dark = pixels.at(80, 80)
        suite.expect(abs(dark.r - 102) <= 2 && abs(dark.g - 102) <= 2 && abs(dark.b - 102) <= 2,
                     "\(name): outside, white goes to 40 percent: 102: got \(dark)")
        let top = pixels.at(40, 10)
        suite.expect(abs(top.r - 102) <= 2, "\(name): above the area is dimmed too: got \(top)")
        let lighter = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(60, 60), payload: {
            var p = payload; p.dim = 0.2; return p }())])
        suite.expect(lighter.map { abs($0.at(80, 80).r - 204) <= 2 } ?? false, "\(name): dim 0.2 leaves 80 percent: 204")
        let factory = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(60, 60))])
        suite.expect(factory.map { abs($0.at(80, 80).r - 102) <= 2 } ?? false, "\(name): no payload is the factory dim, 0.6")
        let outOfRange = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(60, 60), payload: {
            var p = payload; p.dim = 7; return p }())])
        suite.expect(outOfRange.map { abs($0.at(80, 80).r - 26) <= 2 } ?? false, "\(name): a stored dim of 7 is drawn as 0.9: 26")
    }

    private static func testDrawSpotlightOval(_ suite: TestSuite) {
        let name = "DrawTests.testSpotlightOvalAndOffPictureRegion"
        guard let base = solid(100, 100, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .spotlight)
        payload.shape = .oval
        if let pixels = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(80, 80), payload: payload)]) {
            suite.expect(pixels.isWhite(50, 50), "\(name): the oval's centre is lit")
            suite.expect(abs(pixels.at(22, 22).r - 102) <= 2, "\(name): the box's corner is outside the oval, so dimmed: got \(pixels.at(22, 22))")
        } else { suite.expect(false, "\(name): render") }
        if let pixels = render(base: base, [mark(.luskoSpotlight, pt(500, 500), pt(600, 600))]) {
            suite.expect(pixels.isWhite(50, 50) && pixels.isWhite(5, 5), "\(name): a spotlight wholly off the picture dims nothing")
        } else { suite.expect(false, "\(name): render off-picture") }
        if let pixels = render(base: base, [mark(.luskoSpotlight, pt(.nan, 5), pt(60, 60))]) {
            suite.expect(pixels.isWhite(50, 50) && pixels.isWhite(80, 80), "\(name): a NaN corner dims nothing")
        } else { suite.expect(false, "\(name): render NaN") }
        var rounded = payload
        rounded.shape = .rounded
        if let pixels = render(base: base, [mark(.luskoSpotlight, pt(20, 20), pt(80, 80), payload: rounded)]) {
            suite.expect(abs(pixels.at(20, 20).r - 102) <= 2 && pixels.isWhite(50, 50), "\(name): a rounded hole cuts its corner: got \(pixels.at(20, 20))")
        } else { suite.expect(false, "\(name): render rounded") }
    }

    private static func testDrawMagnifier(_ suite: TestSuite) {
        let name = "DrawTests.testMagnifierShowsTheEnlargedSpot"
        guard let base = redBlue(200, 100, split: 100) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .magnifier)
        payload.zoom = 2
        payload.lensRadius = 20
        let magnifier = mark(.luskoMagnifier, pt(100, 50), pt(150, 80), color: .black, payload: payload)
        guard let pixels = render(base: base, [magnifier]) else { suite.expect(false, "\(name): render"); return }
        // The spot is the red/blue boundary; the lens sits over solid blue.
        suite.expect(pixels.isBlue(180, 20), "\(name): away from the lens the picture is as it was")
        suite.expect(pixels.isRed(136, 80) && pixels.isRed(144, 80), "\(name): the left half of the lens shows the red side: got \(pixels.at(136, 80)) \(pixels.at(144, 80))")
        suite.expect(pixels.isBlue(156, 80) && pixels.isBlue(164, 80), "\(name): the right half shows the blue side: got \(pixels.at(156, 80))")
        suite.expect(pixels.isBlue(190, 95), "\(name): beside the lens is untouched")
        // The rim is drawn in the mark's colour.
        let rim = pixels.at(150, 60)
        suite.expect(rim.r < 60 && rim.g < 60 && rim.b < 90 && !pixels.isBlue(150, 60), "\(name): the rim is the black mark: got \(rim)")
        // Zoom 4 shows a narrower slice: the boundary stays in the middle, half-widths unchanged
        // but a 4x source is 10 wide, so the same pixels still split at the lens centre.
        var zoomed = payload
        zoomed.zoom = 4
        if let more = render(base: base, [mark(.luskoMagnifier, pt(100, 50), pt(150, 80), color: .black, payload: zoomed)]) {
            suite.expect(more.isRed(140, 80) && more.isBlue(160, 80), "\(name): zoom 4 splits at the lens centre too")
        }
        // Aim at a spot 5 pixels left of the boundary: at zoom 2 the source is x 85...105,
        // so the boundary sits 15 source pixels in, 30 lens pixels: x = 130 + 30 = 160.
        let shifted = mark(.luskoMagnifier, pt(95, 50), pt(150, 80), color: .black, payload: payload)
        if let moved = render(base: base, [shifted]) {
            suite.expect(moved.isRed(150, 80) && moved.isRed(156, 80) && moved.isBlue(164, 80),
                         "\(name): the boundary moves to x = 160 when aimed 5 pixels left: got \(moved.at(156, 80)) \(moved.at(164, 80))")
        } else { suite.expect(false, "\(name): render shifted") }
    }

    private static func testDrawMagnifierOrientation(_ suite: TestSuite) {
        let name = "DrawTests.testMagnifierIsNotUpsideDownAndIsClippedToTheLens"
        // Red above y = 100, blue below it: the spot is the boundary.
        guard let base = image(width: 100, height: 200, fill: { context in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 100, width: 100, height: 100))
        }) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .magnifier)
        payload.zoom = 2
        payload.lensRadius = 20
        guard let pixels = render(base: base, [mark(.luskoMagnifier, pt(50, 100), pt(50, 160), color: .black, payload: payload)]) else {
            suite.expect(false, "\(name): render")
            return
        }
        suite.expect(pixels.isRed(70, 100 - 5) && pixels.isBlue(70, 100 + 5), "\(name): the picture itself: red above, blue below")
        suite.expect(pixels.isRed(50, 150) && pixels.isRed(50, 145), "\(name): in the lens the red half is still above the middle: got \(pixels.at(50, 150))")
        suite.expect(pixels.isBlue(50, 170) && pixels.isBlue(50, 175), "\(name): and the blue half below: got \(pixels.at(50, 170))")
        // The corner of the lens's square is outside the circle: nothing of the enlargement reaches it.
        guard let wide = redBlue(200, 100, split: 100),
              let corner = render(base: wide, [mark(.luskoMagnifier, pt(100, 50), pt(150, 80), color: .black, payload: payload)]) else {
            suite.expect(false, "\(name): render corner")
            return
        }
        suite.expect(corner.isBlue(132, 62) && corner.isBlue(168, 98), "\(name): the square's corners keep the picture: got \(corner.at(132, 62))")
    }

    private static func testDrawMagnifierNoImage(_ suite: TestSuite) {
        let name = "DrawTests.testMagnifierWithoutAPictureDoesNotCrashOrFill"
        guard let base = redBlue(200, 100, split: 100) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .magnifier)
        payload.lensRadius = 20
        guard let pixels = render(base: base, [mark(.luskoMagnifier, pt(100, 50), pt(150, 80), color: .black, payload: payload)],
                                  sources: false) else { suite.expect(false, "\(name): render"); return }
        suite.expect(pixels.isBlue(150, 80), "\(name): with no picture to enlarge the lens interior is left as it was")
        suite.expect(!pixels.isBlue(150, 60), "\(name): but the rim still draws")
    }

    private static func testDrawCallout(_ suite: TestSuite) {
        let name = "DrawTests.testCalloutFillsBodyAndTailAndPicksReadableText"
        guard let base = solid(300, 200, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        let payload = greenPayload(.callout)
        let empty = mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "", payload: payload)
        guard let plan = LuskoAnnotations.calloutPlan(empty, scale: 1), let tail = plan.tail,
              let pixels = render(base: base, [empty]) else { suite.expect(false, "\(name): plan and render"); return }
        suite.expect(pixels.isGreen(Int(plan.body.midX), Int(plan.body.midY)), "\(name): the body is filled")
        suite.expect(pixels.isGreen(Int(plan.body.minX) + 2, Int(plan.body.midY)), "\(name): to its left edge")
        suite.expect(pixels.isWhite(Int(plan.body.minX) - 6, Int(plan.body.midY)), "\(name): and no further")
        let middle = CGPoint(x: (tail[0].x + tail[1].x + tail[2].x) / 3, y: (tail[0].y + tail[1].y + tail[2].y) / 3)
        suite.expect(pixels.isGreen(Int(middle.x), Int(middle.y)), "\(name): the tail is filled: \(middle)")
        suite.expect(pixels.isWhite(30, 90), "\(name): away from the tail is the picture")
        // A label: dark text on the bright green, so some pixel in the body is dark.
        let labelled = mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "WWWW", payload: payload)
        if let withText = render(base: base, [labelled]), let textPlan = LuskoAnnotations.calloutPlan(labelled, scale: 1) {
            var dark = 0
            for y in Int(textPlan.body.minY)..<Int(textPlan.body.maxY) {
                for x in Int(textPlan.body.minX)..<Int(textPlan.body.maxX) where withText.at(x, y).r < 90 && withText.at(x, y).g < 140 { dark += 1 }
            }
            suite.expect(dark > 20, "\(name): bright fills take dark text: dark pixels \(dark)")
        } else { suite.expect(false, "\(name): render label") }
        // A dark fill takes white text.
        var navy = LuskoAnnotationPayload.defaults(for: .callout)
        navy.custom = LuskoMarkColor(red: 0, green: 0, blue: 0.4)
        navy.customBase = .red
        let darkMark = mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "WWWW", payload: navy)
        if let darkPixels = render(base: base, [darkMark]), let darkPlan = LuskoAnnotations.calloutPlan(darkMark, scale: 1) {
            var light = 0
            for y in Int(darkPlan.body.minY)..<Int(darkPlan.body.maxY) {
                for x in Int(darkPlan.body.minX)..<Int(darkPlan.body.maxX) where darkPixels.at(x, y).r > 200 && darkPixels.at(x, y).g > 200 { light += 1 }
            }
            suite.expect(light > 20, "\(name): dark fills take white text: light pixels \(light)")
        } else { suite.expect(false, "\(name): render dark label") }
        // A callout with no settings of its own is the factory callout: a solid body.
        let factory = mark(.luskoCallout, pt(30, 30), pt(150, 100))
        if let solid = render(base: base, [factory]), let factoryPlan = LuskoAnnotations.calloutPlan(factory, scale: 1) {
            let centre = solid.at(Int(factoryPlan.body.midX), Int(factoryPlan.body.midY))
            suite.expect(centre.r > 220 && centre.g < 90, "\(name): the factory callout is solid red: got \(centre)")
        } else { suite.expect(false, "\(name): render factory") }
        // A faint fill takes the colour itself for the text, so nothing in it is dark.
        var faintCallout = payload
        faintCallout.fillOpacity = 0.3
        let faintMark = mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "WWWW", payload: faintCallout)
        if let faintPixels = render(base: base, [faintMark]), let faintPlan = LuskoAnnotations.calloutPlan(faintMark, scale: 1) {
            var dark = 0
            var coloured = 0
            for y in Int(faintPlan.body.minY)..<Int(faintPlan.body.maxY) {
                for x in Int(faintPlan.body.minX)..<Int(faintPlan.body.maxX) {
                    if faintPixels.at(x, y).r < 90 && faintPixels.at(x, y).g < 140 { dark += 1 }
                    if faintPixels.at(x, y).r < 60 && faintPixels.at(x, y).g > 230 { coloured += 1 }
                }
            }
            suite.expect(dark == 0 && coloured > 20, "\(name): a 30 percent fill: the text is the colour, green (dark \(dark), green \(coloured))")
        } else { suite.expect(false, "\(name): render faint") }
        // A bigger text size makes a bigger body.
        let small = LuskoAnnotations.calloutPlan(mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "abc", textSize: 12), scale: 1)
        let large = LuskoAnnotations.calloutPlan(mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "abc", textSize: 48), scale: 1)
        suite.expect((small?.body.width ?? 0) > 0 && (large?.body.width ?? 0) > 2 * (small?.body.width ?? 1), "\(name): text size scales the body")
        let retina = LuskoAnnotations.calloutPlan(mark(.luskoCallout, pt(30, 30), pt(150, 100), text: "abc", textSize: 12), scale: 2)
        suite.expect((retina?.body.width ?? 0) > 1.8 * (small?.body.width ?? 1), "\(name): and so does the capture scale")
    }

    private static func testDrawCurve(_ suite: TestSuite) {
        let name = "DrawTests.testCurveBowsAndHeadsAreDrawn"
        guard let base = solid(200, 100, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var straight = greenPayload(.curve)
        straight.bend = 0
        straight.heads = .none
        if let pixels = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), stroke: .large, payload: straight)]) {
            suite.expect(pixels.isGreen(100, 50) && pixels.isGreen(100, 48) && pixels.isGreen(100, 52), "\(name): a straight line through y = 50")
            suite.expect(pixels.isWhite(100, 58) && pixels.isWhite(100, 42), "\(name): 7 pixels wide, so 8 away is clear")
            suite.expect(pixels.isWhite(160, 58), "\(name): no head when there are none")
        } else { suite.expect(false, "\(name): render straight") }
        var bowed = straight
        bowed.bend = 0.5
        if let pixels = render(base: base, [mark(.luskoCurve, pt(20, 80), pt(180, 80), stroke: .large, payload: bowed)]) {
            suite.expect(pixels.isGreen(100, 40), "\(name): the apex is 40 above the chord (bend 0.5 of 160, halved): got \(pixels.at(100, 40))")
            suite.expect(pixels.isWhite(100, 80), "\(name): and the chord's middle is not drawn")
        } else { suite.expect(false, "\(name): render bowed") }
        var down = straight
        down.bend = -0.5
        if let pixels = render(base: base, [mark(.luskoCurve, pt(20, 20), pt(180, 20), stroke: .large, payload: down)]) {
            suite.expect(pixels.isGreen(100, 60) && pixels.isWhite(100, 20), "\(name): a negative bend bows downward (+y)")
        } else { suite.expect(false, "\(name): render negative") }
        var headed = straight
        headed.heads = .end
        if let pixels = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), stroke: .large, payload: headed)]) {
            suite.expect(pixels.isGreen(160, 57) && pixels.isGreen(160, 43), "\(name): the head is wider than the shaft: got \(pixels.at(160, 57))")
            suite.expect(pixels.isGreen(172, 50) && pixels.isWhite(172, 58), "\(name): and narrows to the tip")
            suite.expect(pixels.isWhite(30, 58), "\(name): the start has none")
        } else { suite.expect(false, "\(name): render headed") }
        var both = headed
        both.heads = .both
        if let pixels = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), stroke: .large, payload: both)]) {
            suite.expect(pixels.isGreen(40, 57) && pixels.isGreen(160, 57), "\(name): a head at each end")
        } else { suite.expect(false, "\(name): render both") }
        if let pixels = render(base: base, [mark(.luskoCurve, pt(50, 50), pt(50, 50), stroke: .large, payload: headed)]) {
            suite.expect(pixels.isWhite(50, 50), "\(name): a zero-length arrow draws nothing")
        } else { suite.expect(false, "\(name): render zero") }
        var rough = straight
        rough.handDrawn = true
        if let one = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), payload: rough)]),
           let two = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), payload: rough)]),
           let plain = render(base: base, [mark(.luskoCurve, pt(20, 50), pt(180, 50), payload: straight)]) {
            suite.expect(one.bytes == two.bytes, "\(name): a hand-drawn curve draws the same every time")
            suite.expect(one.bytes != plain.bytes, "\(name): and differs from the clean one")
        } else { suite.expect(false, "\(name): render hand-drawn") }
    }

    private static func testDrawShape(_ suite: TestSuite) {
        let name = "DrawTests.testShapeFillAndOutlineOpacities"
        guard let base = solid(100, 100, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var filled = greenPayload(.shape)
        filled.fillOpacity = 1
        filled.strokeOpacity = 0
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), payload: filled)]) {
            suite.expect(pixels.isGreen(50, 50) && pixels.isGreen(22, 22), "\(name): fill only, solid")
            suite.expect(pixels.isWhite(15, 50) && pixels.isWhite(85, 50), "\(name): and no outline beyond it")
        } else { suite.expect(false, "\(name): render filled") }
        var outline = greenPayload(.shape)
        outline.fillOpacity = 0
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), stroke: .large, payload: outline)]) {
            suite.expect(pixels.isWhite(50, 50), "\(name): no fill leaves the inside alone")
            suite.expect(pixels.isGreen(20, 50) && pixels.isGreen(50, 20), "\(name): the outline is on the edge")
        } else { suite.expect(false, "\(name): render outline") }
        var half = greenPayload(.shape)
        half.fillOpacity = 0.5
        half.strokeOpacity = 0
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), payload: half)]) {
            let inside = pixels.at(50, 50)
            suite.expect(abs(inside.r - 128) <= 3 && inside.g >= 254 && abs(inside.b - 128) <= 3, "\(name): half fill over white is (128, 255, 128): got \(inside)")
        } else { suite.expect(false, "\(name): render half") }
        var faint = greenPayload(.shape)
        faint.fillOpacity = 0
        faint.strokeOpacity = 0.5
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), stroke: .large, payload: faint)]) {
            let edge = pixels.at(20, 50)
            suite.expect(abs(edge.r - 128) <= 3 && edge.g >= 254, "\(name): half-strength outline over white: got \(edge)")
        } else { suite.expect(false, "\(name): render faint") }
        var oval = filled
        oval.shape = .oval
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), payload: oval)]) {
            suite.expect(pixels.isGreen(50, 50) && pixels.isWhite(22, 22), "\(name): an oval leaves the box's corner")
        } else { suite.expect(false, "\(name): render oval") }
        var rounded = filled
        rounded.shape = .rounded
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), payload: rounded)]) {
            suite.expect(pixels.isGreen(50, 50) && pixels.isWhite(21, 21), "\(name): a rounded box cuts its corner")
        } else { suite.expect(false, "\(name): render rounded") }
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(20.4, 80), payload: filled)]) {
            suite.expect(pixels.isWhite(20, 50), "\(name): a shape under a pixel wide is not drawn")
        } else { suite.expect(false, "\(name): render thin") }
    }

    private static func testDrawHandDrawn(_ suite: TestSuite) {
        let name = "DrawTests.testHandDrawnShapeWobblesDeterministically"
        guard let base = solid(120, 120, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var plain = greenPayload(.shape)
        plain.fillOpacity = 0
        var rough = plain
        rough.handDrawn = true
        rough.seed = 11
        var other = rough
        other.seed = 12
        func shot(_ payload: LuskoAnnotationPayload, _ shape: LuskoShape) -> Pixels? {
            var p = payload
            p.shape = shape
            return render(base: base, [mark(.luskoShape, pt(20, 20), pt(100, 100), stroke: .medium, payload: p)])
        }
        for shape in [LuskoShape.rectangle, .oval] {
            guard let clean = shot(plain, shape), let one = shot(rough, shape), let two = shot(rough, shape),
                  let diff = shot(other, shape) else { suite.expect(false, "\(name): render \(shape)"); continue }
            suite.expect(one.bytes == two.bytes, "\(name): \(shape): the same seed draws the same bytes")
            suite.expect(one.bytes != clean.bytes, "\(name): \(shape): hand-drawn differs from clean")
            suite.expect(one.bytes != diff.bytes, "\(name): \(shape): another seed draws differently")
        }
    }

    private static func testDrawOverlay(_ suite: TestSuite) {
        let name = "DrawTests.testOverlayFitsAndBlendsAndNoImageIsNothing"
        guard let base = solid(100, 100, 1, 1, 1), let wide = solid(20, 10, 0, 1, 0) else { suite.expect(false, "\(name): base"); return }
        var payload = LuskoAnnotationPayload.defaults(for: .overlay)
        payload.image = LuskoOverlayImage(image: wide)
        if let pixels = render(base: base, [mark(.luskoOverlay, pt(20, 20), pt(80, 80), payload: payload)]) {
            suite.expect(pixels.isGreen(50, 50) && pixels.isGreen(22, 36) && pixels.isGreen(78, 63), "\(name): the picture fills the box's width")
            suite.expect(pixels.isWhite(50, 25) && pixels.isWhite(50, 75), "\(name): and keeps its shape: the box's top and bottom stay clear")
        } else { suite.expect(false, "\(name): render") }
        var faint = payload
        faint.imageOpacity = 0.5
        if let pixels = render(base: base, [mark(.luskoOverlay, pt(20, 20), pt(80, 80), payload: faint)]) {
            let centre = pixels.at(50, 50)
            suite.expect(abs(centre.r - 128) <= 3 && centre.g >= 254 && abs(centre.b - 128) <= 3, "\(name): half opacity blends: got \(centre)")
        } else { suite.expect(false, "\(name): render faint") }
        if let pixels = render(base: base, [mark(.luskoOverlay, pt(80, 80), pt(20, 20), payload: payload)]) {
            suite.expect(pixels.isGreen(50, 50), "\(name): corners in either order")
        } else { suite.expect(false, "\(name): render reversed") }
        if let pixels = render(base: base, [mark(.luskoOverlay, pt(20, 20), pt(80, 80))]) {
            suite.expect(pixels.isWhite(50, 50), "\(name): no image draws nothing")
        } else { suite.expect(false, "\(name): render empty") }
        // Drawn upright: a picture red on top, blue below keeps that order.
        let twoColour = image(width: 10, height: 10) { context in
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 5))
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 5, width: 10, height: 5))
        }
        if let twoColour {
            var upright = LuskoAnnotationPayload.defaults(for: .overlay)
            upright.image = LuskoOverlayImage(image: twoColour)
            if let pixels = render(base: base, [mark(.luskoOverlay, pt(20, 20), pt(80, 80), payload: upright)]) {
                suite.expect(pixels.isRed(50, 30) && pixels.isBlue(50, 70), "\(name): the picture is not flipped: red above, blue below")
            } else { suite.expect(false, "\(name): render upright") }
        }
    }

    private static func testDrawCustomColour(_ suite: TestSuite) {
        let name = "DrawTests.testCustomColourPaintsUnlessTheColourMovedOn"
        guard let base = solid(100, 100, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var payload = greenPayload(.shape)
        payload.fillOpacity = 1
        payload.strokeOpacity = 0
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), color: .red, payload: payload)]) {
            suite.expect(pixels.isGreen(50, 50), "\(name): custom green while the colour is still red")
        } else { suite.expect(false, "\(name): render custom") }
        if let pixels = render(base: base, [mark(.luskoShape, pt(20, 20), pt(80, 80), color: .blue, payload: payload)]) {
            let p = pixels.at(50, 50)
            suite.expect(abs(p.r - 10) <= 3 && abs(p.g - 133) <= 3 && p.b >= 253,
                         "\(name): once the colour is blue the custom green steps aside: (10, 133, 255): got \(p)")
        } else { suite.expect(false, "\(name): render stepped aside") }
    }

    private static func testDrawRetina(_ suite: TestSuite) {
        let name = "DrawTests.testOneStrokeOfEachKindSurvivesExportAtRetinaScale"
        guard let base = solid(400, 400, 1, 1, 1) else { suite.expect(false, "\(name): base"); return }
        var curve = greenPayload(.curve)
        curve.bend = 0
        curve.heads = .none
        // Stroke .medium is 4 points: 8 pixels at scale 2.
        if let pixels = render(base: base, [mark(.luskoCurve, pt(40, 200), pt(360, 200), payload: curve)], scale: 2) {
            suite.expect(pixels.isGreen(200, 196) && pixels.isGreen(200, 203) && pixels.isWhite(200, 206) && pixels.isWhite(200, 193),
                         "\(name): a 4-point line is 8 pixels at 2x")
        } else { suite.expect(false, "\(name): render curve") }
        var lens = LuskoAnnotationPayload.defaults(for: .magnifier)
        lens.lensRadius = 30
        if let pixels = render(base: base, [mark(.luskoMagnifier, pt(100, 100), pt(300, 300), color: .black, payload: lens)], scale: 2) {
            // Radius 30 points is 60 pixels: the rim crosses y = 300 - 60 = 240.
            let rim = pixels.at(300, 240)
            suite.expect(rim.r < 80, "\(name): the lens radius scales with the capture: rim at 240: got \(rim)")
            suite.expect(pixels.isWhite(300, 200), "\(name): and is not at 30 pixels: got \(pixels.at(300, 200))")
        } else { suite.expect(false, "\(name): render magnifier") }
    }

    // MARK: Snapping and guide imprint

    private static func testSnap(_ suite: TestSuite) {
        let name = "SnapTests.testSnapsEachAxisToTheNearestLineWithinTheThreshold"
        let lines = LuskoSnap.Lines(xs: [0, 100, 250], ys: [0, 80])
        let both = LuskoSnap.snap(pt(103, 77), to: lines, threshold: 6)
        suite.expect(both == LuskoSnap.Result(point: pt(100, 80), guideX: 100, guideY: 80), "\(name): both axes: got \(String(describing: both))")
        let xOnly = LuskoSnap.snap(pt(103, 40), to: lines, threshold: 6)
        suite.expect(xOnly == LuskoSnap.Result(point: pt(100, 40), guideX: 100, guideY: nil), "\(name): only x is close: got \(String(describing: xOnly))")
        let none = LuskoSnap.snap(pt(160, 40), to: lines, threshold: 6)
        suite.expect(none == LuskoSnap.Result(point: pt(160, 40), guideX: nil, guideY: nil), "\(name): nothing close: untouched")
        let edge = LuskoSnap.snap(pt(106, 40), to: lines, threshold: 6)
        suite.expect(edge?.guideX == 100, "\(name): exactly the threshold away still snaps")
        let past = LuskoSnap.snap(pt(106.5, 40), to: lines, threshold: 6)
        suite.expect(past?.guideX == nil, "\(name): just past it does not")
        let nearer = LuskoSnap.snap(pt(246, 0), to: LuskoSnap.Lines(xs: [240, 249], ys: []), threshold: 6)
        suite.expect(nearer?.point.x == 249, "\(name): the nearer of two candidates wins: got \(String(describing: nearer))")
        let empty = LuskoSnap.snap(pt(5, 5), to: LuskoSnap.Lines(), threshold: 6)
        suite.expect(empty?.point == pt(5, 5) && empty?.guideX == nil, "\(name): no lines, no snap")
    }

    private static func testSnapTies(_ suite: TestSuite) {
        let name = "SnapTests.testTiesGoToTheSmallerCoordinateWhateverTheOrder"
        let one = LuskoSnap.snap(pt(50, 0), to: LuskoSnap.Lines(xs: [44, 56], ys: []), threshold: 10)
        let two = LuskoSnap.snap(pt(50, 0), to: LuskoSnap.Lines(xs: [56, 44], ys: []), threshold: 10)
        suite.expect(one?.guideX == 44 && two?.guideX == 44, "\(name): the same answer either way round: got \(String(describing: one?.guideX)), \(String(describing: two?.guideX))")
    }

    private static func testSnapRefusals(_ suite: TestSuite) {
        let name = "SnapTests.testBrokenInputIsNilAndBrokenLinesAreIgnored"
        let lines = LuskoSnap.Lines(xs: [10], ys: [10])
        suite.expect(LuskoSnap.snap(pt(.nan, 5), to: lines, threshold: 6) == nil, "\(name): NaN point")
        suite.expect(LuskoSnap.snap(pt(5, 5), to: lines, threshold: 0) == nil, "\(name): zero threshold")
        suite.expect(LuskoSnap.snap(pt(5, 5), to: lines, threshold: -3) == nil, "\(name): negative threshold")
        suite.expect(LuskoSnap.snap(pt(5, 5), to: lines, threshold: .nan) == nil, "\(name): NaN threshold")
        suite.expect(LuskoSnap.snap(pt(1e12, 5), to: lines, threshold: 6) == nil, "\(name): absurd point")
        let broken = LuskoSnap.snap(pt(5, 5), to: LuskoSnap.Lines(xs: [.nan, .infinity, 7], ys: [-.infinity]), threshold: 6)
        suite.expect(broken?.guideX == 7 && broken?.guideY == nil, "\(name): non-finite lines are skipped, the rest still work")
    }

    private static func testSnapLines(_ suite: TestSuite) {
        let name = "SnapTests.testLinesComeFromThePictureAndOtherAnnotations"
        let a = Annotation(tool: .line, points: [pt(10, 20), pt(50, 60)])
        let b = Annotation(tool: .text, rect: CGRect(x: 70, y: 5, width: 20, height: 10))
        let lines = LuskoSnap.lines(imageSize: CGSize(width: 200, height: 100), annotations: [a, b], excluding: nil)
        suite.expect(lines.xs == [0, 100, 200, 10, 30, 50, 70, 80, 90], "\(name): picture edges and middle, then each box's left, middle, right: got \(lines.xs)")
        suite.expect(lines.ys == [0, 50, 100, 20, 40, 60, 5, 10, 15], "\(name): and the same down: got \(lines.ys)")
        let without = LuskoSnap.lines(imageSize: CGSize(width: 200, height: 100), annotations: [a, b], excluding: a.id)
        suite.expect(without.xs == [0, 100, 200, 70, 80, 90], "\(name): the mark being moved is not a line to snap to: got \(without.xs)")
        let broken = Annotation(tool: .line, points: [pt(.nan, 1), pt(2, 2)])
        suite.expect(LuskoSnap.lines(imageSize: CGSize(width: 10, height: 10), annotations: [broken], excluding: nil).xs == [0, 5, 10],
                     "\(name): an annotation with broken numbers adds nothing")
        suite.expect(LuskoSnap.lines(imageSize: CGSize(width: 0, height: 10), annotations: [a], excluding: nil) == LuskoSnap.Lines(),
                     "\(name): no picture, no lines")
        let crowd = (0..<300).map { Annotation(tool: .line, points: [pt(CGFloat($0), 0), pt(CGFloat($0) + 1, 1)]) }
        suite.expect(LuskoSnap.lines(imageSize: CGSize(width: 10, height: 10), annotations: crowd, excluding: nil).xs.count == 3 + 200 * 3,
                     "\(name): at most 200 annotations are looked at")
    }

    private static func testSnapThreshold(_ suite: TestSuite) {
        let name = "SnapTests.testThresholdShrinksWithZoom"
        suite.expect(LuskoSnap.threshold(zoom: 1) == 6, "\(name): 6 points at 100 percent")
        suite.expect(LuskoSnap.threshold(zoom: 0.5) == 12, "\(name): zoomed out, more image pixels per screen point")
        suite.expect(LuskoSnap.threshold(zoom: 3) == 2, "\(name): zoomed in, fewer")
        suite.expect(LuskoSnap.threshold(zoom: 0) == nil && LuskoSnap.threshold(zoom: -1) == nil
                        && LuskoSnap.threshold(zoom: .nan) == nil && LuskoSnap.threshold(zoom: .infinity) == nil,
                     "\(name): an unusable zoom gives none")
    }

    private static func testGuideMarks(_ suite: TestSuite) {
        let name = "GuideImprintTests.testEachGuideBecomesAFullLengthLineOnItsEdge"
        let guides = [LuskoGuide(axis: .vertical, position: 10), LuskoGuide(axis: .horizontal, position: 20)]
        let marks = LuskoImprint.guideMarks(guides, imageWidth: 100, imageHeight: 50)
        suite.expect(marks == [.line(from: pt(10, 0), to: pt(10, 50)), .line(from: pt(0, 20), to: pt(100, 20))],
                     "\(name): a vertical guide spans the height, a horizontal one the width: got \(marks)")
        let outside = LuskoImprint.guideMarks([LuskoGuide(axis: .vertical, position: 100), LuskoGuide(axis: .horizontal, position: 50),
                                               LuskoGuide(axis: .vertical, position: -1), LuskoGuide(axis: .horizontal, position: -1),
                                               LuskoGuide(axis: .vertical, position: 99)],
                                              imageWidth: 100, imageHeight: 50)
        suite.expect(outside == [.line(from: pt(99, 0), to: pt(99, 50))], "\(name): a guide outside the picture adds nothing; the last column does: got \(outside)")
        suite.expect(LuskoImprint.guideMarks(guides, imageWidth: 0, imageHeight: 50).isEmpty
                        && LuskoImprint.guideMarks(guides, imageWidth: 100, imageHeight: 0).isEmpty
                        && LuskoImprint.guideMarks([], imageWidth: 100, imageHeight: 50).isEmpty, "\(name): no picture or no guides, no marks")
    }

    // MARK: Hit dispatch and selection style

    private static func testHitDispatch(_ suite: TestSuite) {
        let name = "HitTests.testEachKindIsHitWhereItDrawsAndMissedElsewhere"
        func hit(_ annotation: Annotation, _ x: CGFloat, _ y: CGFloat, interior: Bool = true, scale: CGFloat = 1) -> Bool {
            LuskoAnnotations.hit(annotation, at: pt(x, y), tolerance: 10, scale: scale, includeInterior: interior)
        }
        let spot = mark(.luskoSpotlight, pt(20, 20), pt(60, 60))
        suite.expect(hit(spot, 40, 40) && !hit(spot, 90, 90), "\(name): spotlight: lit area only")
        suite.expect(hit(spot, 64, 40) && !hit(spot, 67, 40), "\(name): and 5 pixels of give (half the tolerance)")
        let lens = mark(.luskoMagnifier, pt(50, 50), pt(200, 50))
        suite.expect(hit(lens, 200, 50) && hit(lens, 50, 50) && !hit(lens, 125, 90), "\(name): magnifier: lens and spot")
        let bowed = { () -> Annotation in
            var payload = LuskoAnnotationPayload()
            payload.bend = 0.5
            return mark(.luskoCurve, pt(0, 0), pt(100, 0), payload: payload)
        }()
        suite.expect(hit(bowed, 50, -25) && !hit(bowed, 50, 0), "\(name): curve: on the arc, not on its chord")
        let wide = mark(.luskoCurve, pt(0, 0), pt(100, 0), stroke: .large, payload: { var p = LuskoAnnotationPayload(); p.bend = 0; return p }())
        suite.expect(hit(wide, 50, 12) && !hit(wide, 50, 15), "\(name): curve: tolerance plus half the 7-point line: 13.5")
        suite.expect(hit(wide, 50, 20, scale: 2) == false && hit(wide, 50, 17, scale: 2), "\(name): and the line is twice as thick at 2x: 10 + 7")
        let shape = mark(.luskoShape, pt(20, 20), pt(80, 80))
        suite.expect(hit(shape, 50, 50) && !hit(shape, 50, 50, interior: false) && hit(shape, 20, 50, interior: false)
                        && !hit(shape, 95, 50), "\(name): shape: interior only when asked, edge always")
        let overlay = mark(.luskoOverlay, pt(20, 20), pt(80, 80))
        suite.expect(hit(overlay, 50, 50) && hit(overlay, 50, 50, interior: false) && !hit(overlay, 95, 50), "\(name): image: its box, creation tap included")
        let callout = mark(.luskoCallout, pt(10, 10), pt(150, 100), text: "hello")
        suite.expect(hit(callout, 150, 100) && hit(callout, 10, 10) && !hit(callout, 250, 200), "\(name): callout: body and tip")
        suite.expect(!LuskoAnnotations.hit(Annotation(tool: .arrow, points: [pt(0, 0), pt(9, 9)]), at: pt(1, 1), tolerance: 10, scale: 1, includeInterior: true),
                     "\(name): not ours")
        suite.expect(!LuskoAnnotations.hit(Annotation(tool: .luskoCurve, points: [pt(0, 0)]), at: pt(0, 0), tolerance: 10, scale: 1, includeInterior: true),
                     "\(name): a mark with fewer than two points is never hit")
        suite.expect(!LuskoAnnotations.hit(spot, at: pt(30, 30), tolerance: 10, scale: .nan, includeInterior: true)
                        && !LuskoAnnotations.hit(spot, at: pt(30, 30), tolerance: 10, scale: 0, includeInterior: true), "\(name): a broken scale is a miss")
    }

    private static func testSelectionStyle(_ suite: TestSuite) {
        let name = "HitTests.testSelectionStyleSaysWhichSharedControlsApply"
        let curve = LuskoAnnotations.selectionStyle(mark(.luskoCurve, pt(0, 0), pt(9, 9), color: .blue, stroke: .large))
        suite.expect(curve.color == .blue && curve.stroke == .large && curve.arrowStyle == nil && curve.textSize == nil,
                     "\(name): curve: colour and weight: got \(curve)")
        let callout = LuskoAnnotations.selectionStyle(mark(.luskoCallout, pt(0, 0), pt(9, 9), color: .green, textSize: 36))
        suite.expect(callout.color == .green && callout.stroke == nil && callout.textSize == 36, "\(name): callout: colour and text size, no weight: got \(callout)")
        let spot = LuskoAnnotations.selectionStyle(mark(.luskoSpotlight, pt(0, 0), pt(9, 9)))
        suite.expect(spot.color == nil && spot.stroke == nil && spot.textSize == nil, "\(name): spotlight: none of them")
        let lens = LuskoAnnotations.selectionStyle(mark(.luskoMagnifier, pt(0, 0), pt(9, 9), color: .purple, stroke: .small))
        suite.expect(lens.color == .purple && lens.stroke == .small, "\(name): magnifier: colour and weight")
        let viaSupport = ScreenshotSupport.selectionStyle(for: mark(.luskoShape, pt(0, 0), pt(9, 9), color: .orange, stroke: .large))
        suite.expect(viaSupport.color == .orange && viaSupport.stroke == .large, "\(name): upstream's own entry point reaches ours")
        let upstream = LuskoAnnotations.selectionStyle(Annotation(tool: .arrow, points: [pt(0, 0), pt(9, 9)]))
        suite.expect(upstream.color == nil && upstream.stroke == nil, "\(name): an upstream annotation gets nothing from us")
    }
}
