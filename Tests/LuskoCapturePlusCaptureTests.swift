// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G6: capture extras (docs/lusko/WPG-SHOTTR.md section 9 M13, M14, M17,
// M19 and section 23): smart select, selection keys and the square drag, combine
// and expand canvas, the before/after GIF, the window shadow mode, the typed
// delay, and the Delete-key erase area.
//
// Every expectation is a hard-coded value worked out by hand, never read back from
// the constant it pins. The canvas and GIF tests draw real pixels and read the real
// bytes back through ImageIO.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation
import ImageIO

enum LuskoCapturePlusCaptureTests {
    static func run(_ suite: TestSuite) {
        suite.run("SelectionKeysTests.testKeyMapping") { testKeyMapping(suite) }
        suite.run("SelectionKeysTests.testNudgeKeepsSizeAndSlidesInside") { testNudge(suite) }
        suite.run("SelectionKeysTests.testResizeNearAndFarMoveTheirOwnEdges") { testResizeEdges(suite) }
        suite.run("SelectionKeysTests.testEnlargeAndResizeClampToImage") { testClamp(suite) }
        suite.run("SelectionKeysTests.testShrinkStopsAtTheMinimumAndNothingDrawnIsUntouched") { testShrink(suite) }
        suite.run("SquareDragTests.testShiftSquareStaysSquareAtTheEdge") { testSquareAtEdge(suite) }
        suite.run("SquareDragTests.testDragRectMatchesUpstreamAwayFromTheEdge") { testDragRectMatchesUpstream(suite) }
        suite.run("SmartSelectTests.testTrimsUniformBorderOnly") { testTrim(suite) }
        suite.run("SmartSelectTests.testBackgroundIsTheCommonCornerColour") { testBackgroundCorner(suite) }
        suite.run("SmartSelectTests.testNothingToTrimGivesNil") { testNothingToTrim(suite) }
        suite.run("SmartSelectTests.testProposalSnapsEdgesToNearbyOverlappingElementsOnly") { testProposal(suite) }
        suite.run("SmartSelectTests.testObjectBoundsFindsTheClickedObjectNotTheBackdrop") { testObject(suite) }
        suite.run("SmartSelectTests.testAnalysisWindowIsBoundedAndSlidesInside") { testWindow(suite) }
        suite.run("SmartSelectTests.testViewAndPixelMapping") { testMapping(suite) }
        suite.run("ImageOpsTests.testAppendRightAlignsTopAndGrowsCanvas") { testAppendRight(suite) }
        suite.run("ImageOpsTests.testCombineEdgesAlignmentGapAndScale") { testCombineVariants(suite) }
        suite.run("ImageOpsTests.testCombineAndExpandRefuseWhatTheyCannotBuild") { testCanvasRefusals(suite) }
        suite.run("ImageOpsTests.testCanvasRefusalsAreNamedAndOverflowSafe") { testCanvasHostile(suite) }
        suite.run("ImageOpsTests.testExpandPlacesThePictureByItsPadding") { testExpand(suite) }
        suite.run("ImageOpsTests.testRenderPutsEachPictureWhereTheLayoutSaysAndFillsTheRest") { testRender(suite) }
        suite.run("GIFPlanTests.testFramesScaledToCommonSizeAndLoopForever") { testGIFLayoutAndFile(suite) }
        suite.run("GIFPlanTests.testFrameCountLimits") { testGIFFrameCount(suite) }
        suite.run("GIFPlanTests.testSizeLimitsScaleDownKeepingTheShape") { testGIFSizeLimits(suite) }
        suite.run("GIFPlanTests.testHoldIsClampedAndStoredInCentiseconds") { testGIFHold(suite) }
        suite.run("GIFPlanTests.testOutputOverTheByteCapIsRefused") { testGIFByteCap(suite) }
        suite.run("GIFPlanTests.testFileCarriesNoMetadataBeyondTheGIFBlock") { testGIFMetadata(suite) }
        suite.run("GIFPlanTests.testHandBuiltLayoutsPastTheLimitsAreRefusedBeforeAnyBitmap") { testGIFHandBuilt(suite) }
        suite.run("GIFPlanTests.testHostileSizesDoNotTrap") { testGIFHostile(suite) }
        suite.run("SmartSelectTests.testBuffersRefuseOverflowAndOversizeBeforeAllocating") { testBufferLimits(suite) }
        suite.run("SmartSelectTests.testHostileNumbersNeverTrap") { testSmartHostile(suite) }
        suite.run("WindowShadowTests.testParsingAndWhichModesTakeOver") { testShadowModes(suite) }
        suite.run("WindowShadowTests.testCaptureSizeUsesTheContentRectOnlyWithShadow") { testShadowSize(suite) }
        suite.run("WindowShadowTests.testConfigKeyRoundTripsAndWrongValuesAreReported") { testShadowConfig(suite) }
        suite.run("WindowShadowTests.testScriptsNameTheShadowOnlyForWindowCaptures") { testShadowCommand(suite) }
        suite.run("CaptureHookTests.testTakeNextTakesExactlyOneCaptureAheadOfTheScriptedHook") { testTakeNext(suite) }
        suite.run("DelayTextTests.testParsesWholeSecondsAndRefusesTheRest") { testDelayText(suite) }
        suite.run("EraseSelectionTests.testAreaSnapsClampsAndRefusesWholeImageAndSlips") { testErase(suite) }
    }

    // MARK: Fixtures

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    private static func size(_ w: Int, _ h: Int) -> LuskoPixelSize { LuskoPixelSize(width: w, height: h) }

    private static func px(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> LuskoPixelRect {
        LuskoPixelRect(x: x, y: y, width: w, height: h)
    }

    /// A buffer filled with `background`, with each `(rect, colour)` painted over it.
    private static func buffer(_ width: Int, _ height: Int, background: (UInt8, UInt8, UInt8) = (255, 255, 255),
                               paint: [(LuskoPixelRect, (UInt8, UInt8, UInt8))] = []) -> LuskoPixelBuffer {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func put(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8)) {
            let i = (y * width + x) * 4
            bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2; bytes[i + 3] = 255
        }
        for y in 0..<height { for x in 0..<width { put(x, y, background) } }
        for (area, colour) in paint {
            for y in area.y..<(area.y + area.height) { for x in area.x..<(area.x + area.width) { put(x, y, colour) } }
        }
        return LuskoPixelBuffer(width: width, height: height, rgba: bytes)!
    }

    private static let dark: (UInt8, UInt8, UInt8) = (20, 20, 20)
    private static let light: (UInt8, UInt8, UInt8) = (235, 235, 235)
    private static let blue: (UInt8, UInt8, UInt8) = (30, 60, 200)

    private static func srgb() -> CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB)! }

    private static func solid(_ width: Int, _ height: Int, _ c: (UInt8, UInt8, UInt8)) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) { bytes[i * 4] = c.0; bytes[i * 4 + 1] = c.1; bytes[i * 4 + 2] = c.2 }
        let context = bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: srgb(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        }
        return context.makeImage()!
    }

    /// Deterministic noise, so an encoded file is not trivially tiny.
    private static func noisy(_ width: Int, _ height: Int) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt32 = 987_654
        for i in 0..<(width * height) {
            for channel in 0..<3 {
                state = state &* 1_664_525 &+ 1_013_904_223
                bytes[i * 4 + channel] = UInt8(truncatingIfNeeded: state >> 24)
            }
        }
        let context = bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: srgb(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        }
        return context.makeImage()!
    }

    /// The colour at a pixel of a rendered image (top-left origin).
    private static func colour(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int)? {
        guard let buffer = LuskoPixelBuffer(image: image), let p = buffer.pixel(x: x, y: y) else { return nil }
        let i = (y * buffer.width + x) * 4
        _ = p
        return (Int(buffer.rgba[i]), Int(buffer.rgba[i + 1]), Int(buffer.rgba[i + 2]), Int(buffer.rgba[i + 3]))
    }

    private static func combine(base: LuskoPixelSize, baseScale: CGFloat, added: LuskoPixelSize, addedScale: CGFloat,
                                edge: LuskoCombineEdge, align: LuskoCombineAlign = .start, gap: Int = 0) -> LuskoCombinePlan? {
        if case .success(let plan) = LuskoCanvasOps.combine(base: base, baseScale: baseScale, added: added, addedScale: addedScale,
                                                           edge: edge, align: align, gap: gap) { return plan }
        return nil
    }

    private static func expanded(_ size: LuskoPixelSize, padding: LuskoCanvasOps.Padding) -> (canvas: LuskoPixelSize, picture: CGRect)? {
        if case .success(let layout) = LuskoCanvasOps.expanded(size, padding: padding) { return layout }
        return nil
    }

    // MARK: Selection keys

    private static func press(_ key: Int, _ character: String? = nil, command: Bool = false, shift: Bool = false,
                              option: Bool = false, control: Bool = false) -> LuskoKeyPress {
        LuskoKeyPress(keyCode: key, character: character, command: command, shift: shift, option: option,
                      control: control)
    }

    private static func testKeyMapping(_ suite: TestSuite) {
        let name = "SelectionKeysTests.testKeyMapping"
        suite.expect(LuskoSelectionKeys.action(for: press(0, "a")) == .smartSelect, "\(name): A is smart select")
        suite.expect(LuskoSelectionKeys.action(for: press(0, "a", command: true)) == nil, "\(name): Command-A is not ours")
        suite.expect(LuskoSelectionKeys.action(for: press(0, "a", option: true)) == nil, "\(name): Option-A is not ours")
        suite.expect(LuskoSelectionKeys.action(for: press(123)) == .nudge(dx: -1, dy: 0), "\(name): left nudges 1")
        suite.expect(LuskoSelectionKeys.action(for: press(124)) == .nudge(dx: 1, dy: 0), "\(name): right nudges 1")
        suite.expect(LuskoSelectionKeys.action(for: press(126)) == .nudge(dx: 0, dy: -1), "\(name): up is -y in a flipped view")
        suite.expect(LuskoSelectionKeys.action(for: press(125)) == .nudge(dx: 0, dy: 1), "\(name): down is +y")
        suite.expect(LuskoSelectionKeys.action(for: press(124, shift: true)) == .nudge(dx: 10, dy: 0), "\(name): Shift makes it 10")
        suite.expect(LuskoSelectionKeys.action(for: press(125, command: true)) == .resizeFar(dx: 0, dy: 1),
                     "\(name): Command-down grows the bottom edge")
        suite.expect(LuskoSelectionKeys.action(for: press(123, command: true, shift: true)) == .resizeFar(dx: -10, dy: 0),
                     "\(name): Command-Shift-left shrinks the right edge by 10")
        suite.expect(LuskoSelectionKeys.action(for: press(124, command: true, option: true)) == .resizeNear(dx: 1, dy: 0),
                     "\(name): Command-Option-right moves the left edge")
        suite.expect(LuskoSelectionKeys.action(for: press(124, option: true)) == nil, "\(name): Option-arrow alone is not ours")
        suite.expect(LuskoSelectionKeys.action(for: press(124, control: true)) == nil, "\(name): Control means not ours")
        suite.expect(LuskoSelectionKeys.action(for: press(30, "]")) == .enlarge(by: 1), "\(name): ] enlarges by 1")
        suite.expect(LuskoSelectionKeys.action(for: press(33, "[", shift: true)) == .enlarge(by: -10), "\(name): Shift-[ shrinks by 10")
        suite.expect(LuskoSelectionKeys.action(for: press(30, "]", command: true)) == nil, "\(name): Command-] is not ours")
        suite.expect(LuskoSelectionKeys.action(for: press(99, "q")) == nil, "\(name): an unrelated key is not ours")
    }

    private static func testNudge(_ suite: TestSuite) {
        let name = "SelectionKeysTests.testNudgeKeepsSizeAndSlidesInside"
        let bounds = rect(0, 0, 200, 100)
        let start = rect(50, 40, 30, 20)
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: 1, dy: 0), to: start, within: bounds) == rect(51, 40, 30, 20),
                     "\(name): moves one point")
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: 0, dy: -10), to: start, within: bounds) == rect(50, 30, 30, 20),
                     "\(name): moves ten up")
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: -10, dy: 0), to: rect(4, 40, 30, 20), within: bounds) == rect(0, 40, 30, 20),
                     "\(name): stops at the left edge with the size unchanged")
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: 10, dy: 10), to: rect(165, 75, 30, 20), within: bounds) == rect(170, 80, 30, 20),
                     "\(name): stops at the right and bottom edges with the size unchanged")
    }

    private static func testResizeEdges(_ suite: TestSuite) {
        let name = "SelectionKeysTests.testResizeNearAndFarMoveTheirOwnEdges"
        let bounds = rect(0, 0, 200, 100)
        let start = rect(50, 40, 30, 20)
        suite.expect(LuskoSelectionKeys.apply(.resizeFar(dx: 5, dy: 0), to: start, within: bounds) == rect(50, 40, 35, 20),
                     "\(name): far edge right grows the width")
        suite.expect(LuskoSelectionKeys.apply(.resizeFar(dx: 0, dy: -5), to: start, within: bounds) == rect(50, 40, 30, 15),
                     "\(name): far edge up shrinks the height")
        suite.expect(LuskoSelectionKeys.apply(.resizeNear(dx: -5, dy: 0), to: start, within: bounds) == rect(45, 40, 35, 20),
                     "\(name): near edge left grows the width and moves the origin")
        suite.expect(LuskoSelectionKeys.apply(.resizeNear(dx: 0, dy: 5), to: start, within: bounds) == rect(50, 45, 30, 15),
                     "\(name): near edge down shrinks the height from the top")
        suite.expect(LuskoSelectionKeys.apply(.resizeFar(dx: -100, dy: 0), to: start, within: bounds) == rect(50, 40, 2, 20),
                     "\(name): the far edge cannot pass the minimum width")
        suite.expect(LuskoSelectionKeys.apply(.resizeNear(dx: 100, dy: 0), to: start, within: bounds) == rect(78, 40, 2, 20),
                     "\(name): the near edge cannot pass the minimum width")
    }

    private static func testClamp(_ suite: TestSuite) {
        let name = "SelectionKeysTests.testEnlargeAndResizeClampToImage"
        let bounds = rect(0, 0, 200, 100)
        suite.expect(LuskoSelectionKeys.apply(.enlarge(by: 10), to: rect(5, 40, 30, 20), within: bounds) == rect(0, 30, 45, 40),
                     "\(name): enlarging stops at the left edge while the other sides grow")
        suite.expect(LuskoSelectionKeys.apply(.enlarge(by: 10), to: rect(170, 80, 30, 20), within: bounds) == rect(160, 70, 40, 30),
                     "\(name): enlarging stops at the right and bottom edges")
        suite.expect(LuskoSelectionKeys.apply(.resizeFar(dx: 50, dy: 50), to: rect(150, 60, 40, 30), within: bounds) == rect(150, 60, 50, 40),
                     "\(name): the far edge stops at the image")
        suite.expect(LuskoSelectionKeys.apply(.resizeNear(dx: -50, dy: -50), to: rect(10, 10, 40, 30), within: bounds) == rect(0, 0, 50, 40),
                     "\(name): the near edge stops at the image")
    }

    private static func testShrink(_ suite: TestSuite) {
        let name = "SelectionKeysTests.testShrinkStopsAtTheMinimumAndNothingDrawnIsUntouched"
        let bounds = rect(0, 0, 200, 100)
        suite.expect(LuskoSelectionKeys.apply(.enlarge(by: -3), to: rect(50, 40, 30, 20), within: bounds) == rect(53, 43, 24, 14),
                     "\(name): shrinks 3 on every side")
        suite.expect(LuskoSelectionKeys.apply(.enlarge(by: -100), to: rect(50, 40, 30, 20), within: bounds) == rect(59, 49, 12, 2),
                     "\(name): never below 2 on the short side, and the long side shrinks by the same amount")
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: 1, dy: 1), to: .zero, within: bounds) == .zero,
                     "\(name): an empty selection is not moved")
        suite.expect(LuskoSelectionKeys.apply(.enlarge(by: 5), to: rect(10, 10, 1, 1), within: bounds) == rect(10, 10, 1, 1),
                     "\(name): a one-point selection is not an area to adjust")
    }

    // MARK: Square drag

    private static func testSquareAtEdge(_ suite: TestSuite) {
        let name = "SquareDragTests.testShiftSquareStaysSquareAtTheEdge"
        let bounds = rect(0, 0, 100, 100)
        let free = LuskoSelectionKeys.dragRect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 50, y: 30), square: true,
                                               fromCenter: false, within: bounds)
        suite.expect(free == rect(10, 10, 40, 40), "\(name): the longer side wins in open space")
        let nearRight = LuskoSelectionKeys.dragRect(from: CGPoint(x: 80, y: 10), to: CGPoint(x: 140, y: 30), square: true,
                                                    fromCenter: false, within: bounds)
        suite.expect(nearRight == rect(80, 10, 20, 20), "\(name): 20 points of room at the right edge makes a 20 point square")
        let upLeft = LuskoSelectionKeys.dragRect(from: CGPoint(x: 30, y: 40), to: CGPoint(x: -20, y: 35), square: true,
                                                 fromCenter: false, within: bounds)
        suite.expect(upLeft == rect(0, 10, 30, 30), "\(name): dragging up-left stops when the left edge does")
        let centred = LuskoSelectionKeys.dragRect(from: CGPoint(x: 50, y: 20), to: CGPoint(x: 90, y: 30), square: true,
                                                  fromCenter: true, within: bounds)
        suite.expect(centred == rect(30, 0, 40, 40), "\(name): from the centre the nearest edge (20 above) limits the half side")
        let outside = LuskoSelectionKeys.dragRect(from: CGPoint(x: 150, y: 10), to: CGPoint(x: 160, y: 20), square: true,
                                                  fromCenter: false, within: bounds)
        suite.expect(outside.width == 0 && outside.height == 0, "\(name): no room means no rectangle, never a negative size")
    }

    private static func testDragRectMatchesUpstream(_ suite: TestSuite) {
        let name = "SquareDragTests.testDragRectMatchesUpstreamAwayFromTheEdge"
        let bounds = rect(0, 0, 1000, 1000)
        let cases: [(CGPoint, CGPoint, Bool, Bool)] = [
            (CGPoint(x: 100, y: 80), CGPoint(x: 160, y: 120), false, false),
            (CGPoint(x: 100, y: 80), CGPoint(x: 40, y: 20), false, false),
            (CGPoint(x: 300, y: 300), CGPoint(x: 340, y: 380), true, false),
            (CGPoint(x: 300, y: 300), CGPoint(x: 250, y: 280), true, false),
            (CGPoint(x: 500, y: 500), CGPoint(x: 540, y: 520), false, true),
            (CGPoint(x: 500, y: 500), CGPoint(x: 460, y: 570), true, true),
        ]
        for (from, to, square, centre) in cases {
            let ours = LuskoSelectionKeys.dragRect(from: from, to: to, square: square, fromCenter: centre, within: bounds)
            let theirs = ScreenshotSupport.selectionRect(from: from, to: to, square: square, fromCenter: centre)
            suite.expect(ours == theirs, "\(name): square \(square) centre \(centre) from \(from) to \(to) agrees with upstream")
        }
    }

    // MARK: Smart select

    private static func testTrim(_ suite: TestSuite) {
        let name = "SmartSelectTests.testTrimsUniformBorderOnly"
        // White page, dark block at x 8..13, y 9..12; one dark pixel in the block's
        // top row only. A row that merely CONTAINS background pixels must stay.
        let image = buffer(30, 24, paint: [(px(8, 9, 6, 4), dark)])
        let whole = px(0, 0, 30, 24)
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: whole) == px(8, 9, 6, 4),
                     "\(name): the border is trimmed to exactly the block")
        // A selection that already cuts through the block keeps the cut.
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: px(0, 0, 11, 24)) == px(8, 9, 3, 4),
                     "\(name): a selection ending inside the block keeps its edge there")
        // Content touching the selection edge is not trimmed on that side.
        let edge = buffer(30, 24, paint: [(px(0, 5, 4, 3), dark)])
        suite.expect(LuskoSmartSelect.trimUniformBorder(edge, rect: whole) == px(0, 5, 4, 3),
                     "\(name): a block touching the left edge keeps x = 0")
        // Two separate blocks: the box spans both and the gap between stays.
        let two = buffer(30, 24, paint: [(px(3, 3, 2, 2), dark), (px(20, 15, 2, 2), dark)])
        suite.expect(LuskoSmartSelect.trimUniformBorder(two, rect: whole) == px(3, 3, 19, 14),
                     "\(name): the result is the box around everything that is not background")
        // Only the part inside the selection counts.
        suite.expect(LuskoSmartSelect.trimUniformBorder(two, rect: px(10, 0, 20, 24)) == px(20, 15, 2, 2),
                     "\(name): content outside the selection is ignored")
    }

    private static func testBackgroundCorner(_ suite: TestSuite) {
        let name = "SmartSelectTests.testBackgroundIsTheCommonCornerColour"
        // Dark theme: dark page, light block.
        let darkPage = buffer(20, 20, background: dark, paint: [(px(5, 6, 4, 3), light)])
        suite.expect(LuskoSmartSelect.trimUniformBorder(darkPage, rect: px(0, 0, 20, 20)) == px(5, 6, 4, 3),
                     "\(name): a dark page is trimmed just like a light one")
        // The block runs into one corner; the other three corners still say "dark".
        let cornerBlock = buffer(20, 20, background: dark, paint: [(px(0, 0, 6, 5), light)])
        suite.expect(LuskoSmartSelect.trimUniformBorder(cornerBlock, rect: px(0, 0, 20, 20)) == px(0, 0, 6, 5),
                     "\(name): the commonest corner colour is the background even when one corner holds content")
    }

    private static func testNothingToTrim(_ suite: TestSuite) {
        let name = "SmartSelectTests.testNothingToTrimGivesNil"
        let flat = buffer(10, 10)
        suite.expect(LuskoSmartSelect.trimUniformBorder(flat, rect: px(0, 0, 10, 10)) == nil, "\(name): one flat colour has nothing")
        suite.expect(LuskoSmartSelect.trimUniformBorder(flat, rect: px(50, 50, 5, 5)) == nil, "\(name): outside the image has nothing")
        let image = buffer(10, 10, paint: [(px(2, 2, 3, 3), dark)])
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: px(-5, -5, 30, 30)) == px(2, 2, 3, 3),
                     "\(name): a selection past the image is clipped to it first")
        suite.expect(LuskoSmartSelect.propose(flat, selection: px(0, 0, 10, 10), elements: []) == nil,
                     "\(name): a flat selection gets no proposal")
    }

    private static func testProposal(_ suite: TestSuite) {
        let name = "SmartSelectTests.testProposalSnapsEdgesToNearbyOverlappingElementsOnly"
        let image = buffer(100, 80, paint: [(px(20, 20, 40, 30), dark)])
        let whole = px(0, 0, 100, 80)
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: []) == px(20, 20, 40, 30),
                     "\(name): no elements gives the plain trim")
        // Element edges: left 17 (3 away), top 14 (6 away), right 63 (3 away past 60), bottom 60 (10 away from 50).
        let element = px(17, 14, 46, 46)
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: [element]) == px(17, 14, 46, 36),
                     "\(name): left, top and right snap within 6; the bottom, 10 away, stays on the content")
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: [element], snap: 2) == px(20, 20, 40, 30),
                     "\(name): a snap distance of 2 snaps nothing here")
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: [element], snap: 10) == px(17, 14, 46, 46),
                     "\(name): a snap distance of 10 also takes the bottom edge")
        let elsewhere = px(62, 22, 30, 30)
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: [elsewhere]) == px(20, 20, 40, 30),
                     "\(name): an element that does not overlap the content is ignored")
        let near = px(18, 18, 44, 34)
        let farther = px(14, 20, 50, 30)
        suite.expect(LuskoSmartSelect.propose(image, selection: whole, elements: [farther, near]) == px(18, 20, 44, 30),
                     "\(name): the nearest candidate edge wins on each side (2 beats 6 on the left, an exact 0 beats 2 at the top)")
    }

    private static func testObject(_ suite: TestSuite) {
        let name = "SmartSelectTests.testObjectBoundsFindsTheClickedObjectNotTheBackdrop"
        // A blue button with a dark label inside, on a white page.
        let page = buffer(100, 60, paint: [(px(30, 20, 40, 20), blue), (px(40, 26, 8, 4), dark)])
        suite.expect(LuskoSmartSelect.objectBounds(page, at: (x: 32, y: 22)) == px(30, 20, 40, 20),
                     "\(name): a click on the button fill gives the button box, label included")
        suite.expect(LuskoSmartSelect.objectBounds(page, at: (x: 2, y: 2)) == nil,
                     "\(name): the page around the button is the backdrop, not an object")
        suite.expect(LuskoSmartSelect.objectBounds(page, at: (x: 42, y: 27)) == px(40, 26, 8, 4),
                     "\(name): a click on the label gives the label's own box")
        let dot = buffer(100, 60, paint: [(px(30, 20, 40, 20), blue), (px(50, 28, 1, 1), dark)])
        suite.expect(LuskoSmartSelect.objectBounds(dot, at: (x: 50, y: 28)) == nil,
                     "\(name): a region smaller than 2 pixels either way is no object")
        let thin = buffer(100, 60, paint: [(px(10, 10, 1, 30), blue)])
        suite.expect(LuskoSmartSelect.objectBounds(thin, at: (x: 10, y: 20)) == nil, "\(name): a one-pixel line is not an object")
        suite.expect(LuskoSmartSelect.objectBounds(page, at: (x: 500, y: 5)) == nil, "\(name): a click outside the buffer is nothing")
    }

    private static func testWindow(_ suite: TestSuite) {
        let name = "SmartSelectTests.testAnalysisWindowIsBoundedAndSlidesInside"
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 5000, y: 3000), imageWidth: 10_000, imageHeight: 6000)
                     == px(3976, 1976, 2048, 2048), "\(name): never more than 2048 pixels a side, centred on the point")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 10, y: 20), imageWidth: 10_000, imageHeight: 6000)
                     == px(0, 0, 2048, 2048), "\(name): near the corner it slides inside rather than shrinks")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 9990, y: 5990), imageWidth: 10_000, imageHeight: 6000)
                     == px(7952, 3952, 2048, 2048), "\(name): near the far corner it slides back too")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 50, y: 40), imageWidth: 300, imageHeight: 200)
                     == px(0, 0, 300, 200), "\(name): a small image is analysed whole")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 50, y: 40), imageWidth: 10_000, imageHeight: 6000, side: 100_000)
                     == px(0, 0, 2048, 2048), "\(name): a larger requested side is cut to the limit")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 300, y: 40), imageWidth: 300, imageHeight: 200) == nil,
                     "\(name): a point outside the image has no window")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 500, y: 300), imageWidth: 1000, imageHeight: 600, side: 100)
                     == px(450, 250, 100, 100), "\(name): a requested side smaller than the limit is honoured")
    }

    private static func testMapping(_ suite: TestSuite) {
        let name = "SmartSelectTests.testViewAndPixelMapping"
        let view = CGSize(width: 100, height: 50)
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(10, 5, 20, 10), viewSize: view, imageWidth: 200, imageHeight: 100)
                     == px(20, 10, 40, 20), "\(name): a 2x display doubles the rectangle")
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(10.3, 5.2, 20, 10), viewSize: view, imageWidth: 200, imageHeight: 100)
                     == px(20, 10, 41, 21), "\(name): a rectangle between pixels covers every pixel it touches")
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(90, 40, 40, 40), viewSize: view, imageWidth: 200, imageHeight: 100)
                     == px(180, 80, 20, 20), "\(name): clipped to the image")
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(200, 0, 10, 10), viewSize: view, imageWidth: 200, imageHeight: 100) == nil,
                     "\(name): outside is nil")
        suite.expect(LuskoSmartSelect.viewRect(fromPixels: px(20, 10, 40, 20), viewSize: view, imageWidth: 200, imageHeight: 100)
                     == rect(10, 5, 20, 10), "\(name): pixels map back to points")
        let found = LuskoSmartSelect.pixel(fromView: CGPoint(x: 25.9, y: 12.4), viewSize: view, imageWidth: 200, imageHeight: 100)
        suite.expect(found?.x == 51 && found?.y == 24, "\(name): the pixel under a point")
        suite.expect(LuskoSmartSelect.pixel(fromView: CGPoint(x: 100, y: 10), viewSize: view, imageWidth: 200, imageHeight: 100) == nil,
                     "\(name): the far edge belongs to no pixel")
    }

    // MARK: Combine and expand

    private static func testAppendRight(_ suite: TestSuite) {
        let name = "ImageOpsTests.testAppendRightAlignsTopAndGrowsCanvas"
        let plan = combine(base: size(100, 50), baseScale: 1, added: size(40, 80), addedScale: 1, edge: .right)
        suite.expect(plan?.canvas == size(140, 80), "\(name): 100 x 50 beside 40 x 80 needs 140 x 80")
        suite.expect(plan?.base == rect(0, 0, 100, 50), "\(name): the base stays at the top left")
        suite.expect(plan?.added == rect(100, 0, 40, 80), "\(name): the new picture is top-aligned beside it")
        let shorter = combine(base: size(100, 50), baseScale: 1, added: size(40, 20), addedScale: 1, edge: .right)
        suite.expect(shorter?.canvas == size(140, 50), "\(name): a shorter picture does not shrink the canvas")
    }

    private static func testCombineVariants(_ suite: TestSuite) {
        let name = "ImageOpsTests.testCombineEdgesAlignmentGapAndScale"
        let base = size(100, 50)
        let added = size(40, 80)
        let below = combine(base: base, baseScale: 1, added: added, addedScale: 1, edge: .below, align: .center, gap: 10)
        suite.expect(below?.canvas == size(100, 140), "\(name): below with a 10 gap is 50 + 10 + 80 tall")
        suite.expect(below?.base == rect(0, 0, 100, 50) && below?.added == rect(30, 60, 40, 80),
                     "\(name): centred below, the narrower picture sits 30 in")
        let left = combine(base: base, baseScale: 1, added: added, addedScale: 1, edge: .left, align: .end)
        suite.expect(left?.canvas == size(140, 80), "\(name): to the left grows the width")
        suite.expect(left?.added == rect(0, 0, 40, 80) && left?.base == rect(40, 30, 100, 50),
                     "\(name): bottom-aligned, the base is pushed right and down by the difference")
        let above = combine(base: base, baseScale: 1, added: size(160, 20), addedScale: 1, edge: .above, align: .end)
        suite.expect(above?.canvas == size(160, 70), "\(name): above a wider picture grows the width")
        suite.expect(above?.added == rect(0, 0, 160, 20) && above?.base == rect(60, 20, 100, 50),
                     "\(name): right-aligned, the base sits 60 in under it")
        // A 1x picture added to a 2x one is doubled; a 2x one added to a 1x is halved.
        let doubled = combine(base: size(200, 100), baseScale: 2, added: size(50, 25), addedScale: 1, edge: .right)
        suite.expect(doubled?.added == rect(200, 0, 100, 50) && doubled?.canvas == size(300, 100),
                     "\(name): a 1x picture beside a 2x one is drawn at twice its pixels")
        let halved = combine(base: size(100, 50), baseScale: 1, added: size(200, 100), addedScale: 2, edge: .right)
        suite.expect(halved?.added == rect(100, 0, 100, 50), "\(name): a 2x picture beside a 1x one is drawn at half its pixels")
    }

    private static func testCanvasRefusals(_ suite: TestSuite) {
        let name = "ImageOpsTests.testCombineAndExpandRefuseWhatTheyCannotBuild"
        suite.expect(combine(base: size(0, 10), baseScale: 1, added: size(5, 5), addedScale: 1, edge: .right) == nil,
                     "\(name): an empty base")
        suite.expect(combine(base: size(10, 10), baseScale: 0, added: size(5, 5), addedScale: 1, edge: .right) == nil,
                     "\(name): a zero scale")
        suite.expect(combine(base: size(10, 10), baseScale: 1, added: size(5, 5), addedScale: 1, edge: .right, gap: -1) == nil,
                     "\(name): a negative gap")
        suite.expect(combine(base: size(10_000, 100), baseScale: 1, added: size(6_384, 100), addedScale: 1, edge: .right) != nil,
                     "\(name): a canvas of exactly 16384 wide is allowed")
        suite.expect(combine(base: size(10_000, 100), baseScale: 1, added: size(6_385, 100), addedScale: 1, edge: .right) == nil,
                     "\(name): 16385 wide is refused")
        suite.expect(combine(base: size(16_000, 16_000), baseScale: 1, added: size(100, 100), addedScale: 1, edge: .below) == nil,
                     "\(name): a canvas over the pixel limit is refused")
        suite.expect(expanded(size(100, 100), padding: .all(-1)) == nil, "\(name): negative padding is a crop, not an expand")
        suite.expect(expanded(size(100, 100), padding: .init()) == nil, "\(name): no padding at all is no change")
        suite.expect(expanded(size(16_000, 100), padding: .init(right: 385)) == nil, "\(name): padding past the side limit")
        suite.expect(expanded(size(16_000, 100), padding: .init(right: 384)) != nil, "\(name): padding to exactly the side limit")
        suite.expect(expanded(size(0, 100), padding: .all(5)) == nil, "\(name): an empty picture")
    }

    private static func testExpand(_ suite: TestSuite) {
        let name = "ImageOpsTests.testExpandPlacesThePictureByItsPadding"
        let result = expanded(size(100, 50), padding: .init(top: 10, left: 20, bottom: 30, right: 40))
        suite.expect(result?.canvas == size(160, 90), "\(name): 100 + 20 + 40 by 50 + 10 + 30")
        suite.expect(result?.picture == rect(20, 10, 100, 50), "\(name): the picture sits at (left, top)")
        let uniform = expanded(size(100, 50), padding: .all(8))
        suite.expect(uniform?.canvas == size(116, 66) && uniform?.picture == rect(8, 8, 100, 50), "\(name): the same padding all round")
    }

    private static func testRender(_ suite: TestSuite) {
        let name = "ImageOpsTests.testRenderPutsEachPictureWhereTheLayoutSaysAndFillsTheRest"
        let red: (UInt8, UInt8, UInt8) = (255, 0, 0)
        let green: (UInt8, UInt8, UInt8) = (0, 255, 0)
        guard let plan = combine(base: size(4, 2), baseScale: 1, added: size(2, 4), addedScale: 1, edge: .right),
              let image = LuskoCanvasOps.render(
                layers: [.init(image: solid(4, 2, red), rect: plan.base), .init(image: solid(2, 4, green), rect: plan.added)],
                size: plan.canvas, fill: .white) else {
            suite.expect(false, "\(name): a layout and a render were produced")
            return
        }
        suite.expect(image.width == 6 && image.height == 4, "\(name): the picture is 6 x 4")
        let topLeft = colour(image, 0, 0)
        let underBase = colour(image, 0, 3)
        let addedTop = colour(image, 4, 0)
        let addedBottom = colour(image, 5, 3)
        suite.expect(topLeft?.r == 255 && topLeft?.g == 0, "\(name): the base is red at the top left")
        suite.expect(underBase?.r == 255 && underBase?.g == 255 && underBase?.b == 255, "\(name): below the base is the white fill")
        suite.expect(addedTop?.g == 255 && addedTop?.r == 0, "\(name): the added picture is green at the top right")
        suite.expect(addedBottom?.g == 255 && addedBottom?.r == 0, "\(name): and green at its bottom right")
        let clear = LuskoCanvasOps.render(layers: [.init(image: solid(2, 2, red), rect: rect(1, 1, 2, 2))], size: size(4, 4), fill: .transparent)
        suite.expect(colour(clear!, 0, 0)?.a == 0 && colour(clear!, 1, 1)?.a == 255, "\(name): a transparent fill stays transparent")
        let edge = LuskoCanvasOps.render(layers: [], size: size(2, 2), fill: .edge, edgeColor: [0, 0, 1, 1])
        suite.expect(colour(edge!, 0, 0)?.b == 255 && colour(edge!, 0, 0)?.r == 0, "\(name): the edge fill uses the colour given")
        suite.expect(LuskoCanvasOps.render(layers: [], size: size(16_385, 10), fill: .white) == nil, "\(name): an over-limit canvas is not allocated")
    }

    // MARK: GIF

    private static func gifProperties(_ data: Data) -> (count: Int, loop: Int?, delays: [Double], width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let fileProps = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loop = (fileProps?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        var delays: [Double] = []
        for index in 0..<CGImageSourceGetCount(source) {
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append((gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? -1)
        }
        let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (CGImageSourceGetCount(source), loop, delays,
                (first?[kCGImagePropertyPixelWidth] as? Int) ?? 0, (first?[kCGImagePropertyPixelHeight] as? Int) ?? 0)
    }

    private static func testGIFLayoutAndFile(_ suite: TestSuite) {
        let name = "GIFPlanTests.testFramesScaledToCommonSizeAndLoopForever"
        // Layout: the first picture sets the canvas; the second (half the size, same
        // shape) is scaled up to fill it; a different shape is fitted whole, centred.
        guard case .success(let layout) = LuskoGIFPlan.plan(sizes: [size(200, 100), size(100, 50)], holds: [1, 0.5]) else {
            suite.expect(false, "\(name): a plan was made")
            return
        }
        suite.expect(layout.canvas == size(200, 100), "\(name): the canvas is the first picture's size")
        suite.expect(layout.frames[1].fit == rect(0, 0, 200, 100), "\(name): the smaller picture is scaled to fill")
        suite.expect(layout.loopCount == 0, "\(name): 0 means repeat forever")
        suite.expect(layout.frames.map(\.delayCentiseconds) == [100, 50], "\(name): holds are stored in hundredths")
        guard case .success(let tall) = LuskoGIFPlan.plan(sizes: [size(200, 100), size(50, 100)], holds: []) else {
            suite.expect(false, "\(name): a second plan was made")
            return
        }
        suite.expect(tall.frames[1].fit == rect(75, 0, 50, 100), "\(name): a taller picture is fitted whole and centred")
        suite.expect(tall.frames.map(\.delayCentiseconds) == [100, 100], "\(name): missing holds default to one second")
        // The real file.
        let before = solid(60, 30, (255, 0, 0))
        let after = solid(30, 15, (0, 0, 255))
        guard case .success(let data) = LuskoGIFEncoder.beforeAfter(before: before, after: after, holdSeconds: 0.75),
              let props = gifProperties(data) else {
            suite.expect(false, "\(name): a GIF was encoded and read back")
            return
        }
        suite.expect(props.count == 2, "\(name): the file holds two frames")
        suite.expect(props.loop == 0, "\(name): the file loops forever (loop count 0)")
        suite.expect(props.delays.count == 2 && props.delays.allSatisfy { abs($0 - 0.75) < 0.001 }, "\(name): each frame shows for 0.75 s")
        suite.expect(props.width == 60 && props.height == 30, "\(name): the canvas is 60 x 30")
        suite.expect(data.prefix(4) == Data("GIF8".utf8), "\(name): it is a GIF file")
    }

    private static func testGIFFrameCount(_ suite: TestSuite) {
        let name = "GIFPlanTests.testFrameCountLimits"
        let one = [size(10, 10)]
        suite.expect(LuskoGIFPlan.plan(sizes: one, holds: []) == .failure(.tooFewFrames), "\(name): one frame is not an animation")
        suite.expect(LuskoGIFPlan.plan(sizes: [], holds: []) == .failure(.tooFewFrames), "\(name): no frames")
        let eight = Array(repeating: size(10, 10), count: 8)
        let nine = Array(repeating: size(10, 10), count: 9)
        if case .success(let layout) = LuskoGIFPlan.plan(sizes: eight, holds: []) {
            suite.expect(layout.frames.count == 8, "\(name): eight frames are allowed")
        } else {
            suite.expect(false, "\(name): eight frames are allowed")
        }
        suite.expect(LuskoGIFPlan.plan(sizes: nine, holds: []) == .failure(.tooManyFrames), "\(name): nine frames are refused")
        suite.expect(LuskoGIFPlan.plan(sizes: [size(10, 10), size(0, 5)], holds: []) == .failure(.emptyFrame), "\(name): an empty frame is refused")
        // The encoder checks the count itself, not only the planner.
        let image = solid(4, 4, (0, 0, 0))
        let layout = LuskoGIFLayout(canvas: size(4, 4), frames: [.init(fit: rect(0, 0, 4, 4), delayCentiseconds: 10)], loopCount: 0, downscaled: false)
        suite.expect(LuskoGIFEncoder.data(images: [image], layout: layout) == .failure(.tooFewFrames), "\(name): the encoder refuses one frame")
        let many = Array(repeating: image, count: 9)
        let manyLayout = LuskoGIFLayout(canvas: size(4, 4), frames: Array(repeating: layout.frames[0], count: 9), loopCount: 0, downscaled: false)
        suite.expect(LuskoGIFEncoder.data(images: many, layout: manyLayout) == .failure(.tooManyFrames), "\(name): the encoder refuses nine frames")
    }

    private static func testGIFSizeLimits(_ suite: TestSuite) {
        let name = "GIFPlanTests.testSizeLimitsScaleDownKeepingTheShape"
        func canvas(_ sizes: [LuskoPixelSize]) -> (LuskoPixelSize, Bool)? {
            if case .success(let layout) = LuskoGIFPlan.plan(sizes: sizes, holds: []) { return (layout.canvas, layout.downscaled) }
            return nil
        }
        let ok = canvas([size(1000, 800), size(1000, 800)])
        suite.expect(ok?.0 == size(1000, 800) && ok?.1 == false, "\(name): a modest pair is untouched")
        let wide = canvas([size(8192, 1024), size(8192, 1024)])
        suite.expect(wide?.0 == size(4096, 512) && wide?.1 == true, "\(name): the longest side is cut to 4096, the shape kept")
        let tall = canvas([size(1000, 8000), size(1000, 8000)])
        suite.expect(tall?.0 == size(512, 4096) && tall?.1 == true, "\(name): a tall picture is cut by its height")
        // 4096 x 4096 = 16.7 MP is over the 8.4 MP frame limit: scaled by sqrt(8388608/16777216) = 0.7071 -> 2896.
        let big = canvas([size(4096, 4096), size(4096, 4096)])
        suite.expect(big?.0 == size(2896, 2896), "\(name): a frame over 8388608 pixels is scaled to just under it")
        // Eight frames of 2896 x 2896 = 67 MP total, over 33554432: scaled by sqrt(33554432 / 67108864) -> 2048.
        let many = canvas(Array(repeating: size(2896, 2896), count: 8))
        suite.expect(many?.0 == size(2048, 2048), "\(name): eight big frames share the total pixel budget")
        if let many { suite.expect(many.0.width * many.0.height * 8 <= 33_554_432, "\(name): and the total is within the limit") }
        let fewer = canvas(Array(repeating: size(2896, 2896), count: 4))
        suite.expect(fewer?.0 == size(2896, 2896) && fewer?.1 == false, "\(name): four of them fit as they are (33.5 MP)")
        let sliver = canvas([size(100_000, 1), size(100_000, 1)])
        suite.expect(sliver?.0 == size(4096, 1), "\(name): a sliver keeps at least one pixel of height")
    }

    private static func testGIFHold(_ suite: TestSuite) {
        let name = "GIFPlanTests.testHoldIsClampedAndStoredInCentiseconds"
        suite.expect(LuskoGIFPlan.centiseconds(forHold: 1) == 100, "\(name): one second is 100")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: 0.755) == 76, "\(name): rounded to the nearest hundredth")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: 0) == 2, "\(name): zero is raised to 0.02 s")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: -4) == 2, "\(name): negative is raised to 0.02 s")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: 600) == 3000, "\(name): ten minutes is cut to 30 s")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: .nan) == 100, "\(name): NaN becomes the default second")
        suite.expect(LuskoGIFPlan.centiseconds(forHold: .infinity) == 100, "\(name): infinity becomes the default second")
    }

    private static func testGIFByteCap(_ suite: TestSuite) {
        let name = "GIFPlanTests.testOutputOverTheByteCapIsRefused"
        let image = noisy(120, 90)
        guard case .success(let data) = LuskoGIFEncoder.beforeAfter(before: image, after: image) else {
            suite.expect(false, "\(name): an uncapped encode works")
            return
        }
        suite.expect(data.count > 2_000, "\(name): noise makes a file of a few thousand bytes at least (\(data.count))")
        suite.expect(LuskoGIFEncoder.beforeAfter(before: image, after: image, maxBytes: data.count) == .success(data),
                     "\(name): a cap exactly the file size allows it")
        suite.expect(LuskoGIFEncoder.beforeAfter(before: image, after: image, maxBytes: data.count - 1) == .failure(.outputTooLarge),
                     "\(name): one byte under is refused")
        suite.expect(LuskoGIFPlan.maxOutputBytes == 67_108_864, "\(name): the real cap is 64 MiB")
    }

    private static func testGIFMetadata(_ suite: TestSuite) {
        let name = "GIFPlanTests.testFileCarriesNoMetadataBeyondTheGIFBlock"
        guard case .success(let data) = LuskoGIFEncoder.beforeAfter(before: solid(8, 8, (9, 9, 9)), after: solid(8, 8, (200, 9, 9))),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let top = CGImageSourceCopyProperties(source, nil) as? [String: Any],
              let frame = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            suite.expect(false, "\(name): a GIF was encoded and read back")
            return
        }
        for forbidden in ["{Exif}", "{TIFF}", "{IPTC}", "{GPS}", "{JFIF}", "{MakerApple}"] {
            suite.expect(top[forbidden] == nil && frame[forbidden] == nil, "\(name): no \(forbidden) block")
        }
        let text = String(decoding: data, as: UTF8.self)
        suite.expect(!text.contains("/Users/") && !text.contains(NSUserName()) || NSUserName().count < 3,
                     "\(name): no path or user name in the bytes")
    }

    // MARK: Hostile numbers (resource bounds, no traps)

    private static func testCanvasHostile(_ suite: TestSuite) {
        let name = "ImageOpsTests.testCanvasRefusalsAreNamedAndOverflowSafe"
        let big = Int.max / 2 + 1   // two of these overflow Int
        func refusal(_ base: LuskoPixelSize, _ added: LuskoPixelSize, bs: CGFloat = 1, ads: CGFloat = 1, gap: Int = 0) -> LuskoCanvasRefusal? {
            if case .failure(let r) = LuskoCanvasOps.combine(base: base, baseScale: bs, added: added, addedScale: ads, edge: .right, gap: gap) { return r }
            return nil
        }
        func expandRefusal(_ size: LuskoPixelSize, _ padding: LuskoCanvasOps.Padding) -> LuskoCanvasRefusal? {
            if case .failure(let r) = LuskoCanvasOps.expanded(size, padding: padding) { return r }
            return nil
        }
        suite.expect(refusal(size(0, 5), size(5, 5)) == .emptyPicture, "\(name): zero width base")
        suite.expect(refusal(size(5, 5), size(5, -3)) == .emptyPicture, "\(name): negative added height")
        suite.expect(refusal(size(5, 5), size(5, 5), bs: .nan) == .badScale, "\(name): NaN scale")
        suite.expect(refusal(size(5, 5), size(5, 5), ads: .infinity) == .badScale, "\(name): infinite scale")
        suite.expect(refusal(size(5, 5), size(5, 5), bs: -1) == .badScale, "\(name): negative scale")
        suite.expect(refusal(size(5, 5), size(5, 5), gap: -1) == .negativeAmount, "\(name): negative gap")
        suite.expect(refusal(size(big, big), size(big, big)) == .overLimit, "\(name): two sizes whose sum overflows Int")
        suite.expect(refusal(size(Int.max, Int.max), size(1, 1)) == .overLimit, "\(name): Int.max base")
        suite.expect(refusal(size(5, 5), size(Int.max, Int.max)) == .overLimit, "\(name): Int.max added")
        suite.expect(refusal(size(5, 5), size(5, 5), gap: Int.max) == .overLimit, "\(name): Int.max gap")
        suite.expect(refusal(size(5, 5), size(5, 5), bs: 1e300, ads: 1e-300) == .overLimit, "\(name): a scale ratio that overflows Double")
        suite.expect(refusal(size(5, 5), size(1_000_000, 5)) == .overLimit, "\(name): an added picture past the side limit")
        suite.expect(refusal(size(16_384, 100), size(1, 100)) == .overLimit, "\(name): 16385 wide")
        suite.expect(refusal(size(8_192, 100), size(8_192, 100)) == nil, "\(name): exactly 16384 wide is allowed")
        suite.expect(refusal(size(8_192, 16_384), size(1, 1)) == .overLimit, "\(name): 8193 x 16384 is one column over the pixel limit")
        suite.expect(LuskoCanvasOps.withinLimits(size(8_192, 16_384)), "\(name): exactly 134217728 pixels is allowed")
        suite.expect(!LuskoCanvasOps.withinLimits(size(8_193, 16_384)), "\(name): one column more is not")
        suite.expect(!LuskoCanvasOps.withinLimits(size(Int.max, Int.max)), "\(name): the product of two Int.max is refused")
        suite.expect(!LuskoCanvasOps.withinLimits(size(0, 5)) && !LuskoCanvasOps.withinLimits(size(5, -1)), "\(name): zero and negative sizes")
        suite.expect(expandRefusal(size(0, 5), .all(1)) == .emptyPicture, "\(name): expand an empty picture")
        suite.expect(expandRefusal(size(5, 5), .init(left: -1)) == .negativeAmount, "\(name): negative padding")
        suite.expect(expandRefusal(size(5, 5), .init()) == .noChange, "\(name): no padding")
        suite.expect(expandRefusal(size(5, 5), .init(top: Int.max, bottom: Int.max)) == .overLimit, "\(name): padding that overflows Int")
        suite.expect(expandRefusal(size(Int.max, 5), .all(1)) == .overLimit, "\(name): Int.max picture")
        suite.expect(expandRefusal(size(16_380, 5), .init(left: 2, right: 2)) == nil, "\(name): expand to exactly 16384")
        suite.expect(expandRefusal(size(16_380, 5), .init(left: 2, right: 3)) == .overLimit, "\(name): expand to 16385")
        suite.expect(expandRefusal(size(16_384, 16_384), .init(right: 1)) == .overLimit, "\(name): one column over")
        suite.expect(LuskoCanvasOps.render(layers: [], size: size(Int.max, 2), fill: .white) == nil, "\(name): render refuses before allocating")
        suite.expect(LuskoCanvasOps.render(layers: [], size: size(16_384, 16_384), fill: .white) == nil, "\(name): render refuses a canvas over the pixel limit")
    }

    private static func testGIFHandBuilt(_ suite: TestSuite) {
        let name = "GIFPlanTests.testHandBuiltLayoutsPastTheLimitsAreRefusedBeforeAnyBitmap"
        let image = solid(4, 4, (0, 0, 0))
        func layout(_ canvas: LuskoPixelSize, frames: Int) -> LuskoGIFLayout {
            LuskoGIFLayout(canvas: canvas, frames: Array(repeating: .init(fit: rect(0, 0, 4, 4), delayCentiseconds: 10), count: frames),
                           loopCount: 0, downscaled: false)
        }
        func result(_ canvas: LuskoPixelSize, frames: Int) -> Result<Data, LuskoGIFRefusal> {
            LuskoGIFEncoder.data(images: Array(repeating: image, count: frames), layout: layout(canvas, frames: frames))
        }
        suite.expect(result(size(Int.max, Int.max), frames: 2) == .failure(.overLimit), "\(name): Int.max canvas")
        suite.expect(result(size(4097, 10), frames: 2) == .failure(.overLimit), "\(name): one over the side limit")
        suite.expect(result(size(0, 10), frames: 2) == .failure(.overLimit), "\(name): zero width")
        suite.expect(result(size(-5, 10), frames: 2) == .failure(.overLimit), "\(name): negative width")
        suite.expect(result(size(4096, 2049), frames: 2) == .failure(.overLimit), "\(name): 4096 x 2049 is one row over the frame pixel limit")
        suite.expect(result(size(4096, 2048), frames: 5) == .failure(.overLimit), "\(name): five frames of 8388608 pixels are over the total limit")
        suite.expect(LuskoGIFPlan.layoutIsWithinLimits(layout(size(4096, 2048), frames: 4)), "\(name): four of them are exactly the total limit, 33554432, and allowed")
        suite.expect(LuskoGIFPlan.layoutIsWithinLimits(layout(size(4096, 2048), frames: 3)), "\(name): three frames of exactly 8388608 pixels are within 33554432 in total")
        suite.expect(LuskoGIFPlan.layoutIsWithinLimits(layout(size(2896, 2896), frames: 4)), "\(name): four frames of 2896 x 2896 are within the limits")
        suite.expect(!LuskoGIFPlan.layoutIsWithinLimits(layout(size(2896, 2896), frames: 5)), "\(name): five of them are over the total")
        suite.expect(!LuskoGIFPlan.layoutIsWithinLimits(layout(size(10, 10), frames: 9)), "\(name): nine frames are over the count limit")
        suite.expect(!LuskoGIFPlan.layoutIsWithinLimits(layout(size(10, 10), frames: 1)), "\(name): one frame is under the count minimum")
        suite.expect(LuskoGIFPlan.layoutIsWithinLimits(layout(size(10, 10), frames: 8)), "\(name): eight small frames are fine")
    }

    private static func testGIFHostile(_ suite: TestSuite) {
        let name = "GIFPlanTests.testHostileSizesDoNotTrap"
        if case .success(let planned) = LuskoGIFPlan.plan(sizes: [size(Int.max, Int.max), size(1, 1)], holds: [.nan, .infinity]) {
            suite.expect(LuskoGIFPlan.layoutIsWithinLimits(planned), "\(name): an Int.max picture is scaled down into the limits")
            suite.expect(planned.frames.allSatisfy { $0.delayCentiseconds == 100 }, "\(name): non-finite holds become the default")
        } else {
            suite.expect(false, "\(name): an Int.max picture plans")
        }
        suite.expect(LuskoGIFPlan.plan(sizes: [size(5, 5), size(-1, 5)], holds: []) == .failure(.emptyFrame), "\(name): negative frame refused")
        suite.expect(LuskoGIFPlan.plan(sizes: Array(repeating: size(Int.max, 1), count: 9), holds: []) == .failure(.tooManyFrames), "\(name): the count is checked first")
    }

    private static func testBufferLimits(_ suite: TestSuite) {
        let name = "SmartSelectTests.testBuffersRefuseOverflowAndOversizeBeforeAllocating"
        suite.expect(LuskoPixelBuffer(width: Int.max, height: 2, rgba: []) == nil, "\(name): a width x height that overflows Int is refused, not trapped")
        suite.expect(LuskoPixelBuffer(width: Int.max / 2, height: Int.max / 2, rgba: [0, 0, 0, 0]) == nil, "\(name): huge pair")
        suite.expect(LuskoPixelBuffer(width: 0, height: 2, rgba: []) == nil && LuskoPixelBuffer(width: -1, height: 2, rgba: []) == nil, "\(name): zero and negative")
        suite.expect(LuskoPixelBuffer.byteCount(width: 8_192, height: 16_384) == 536_870_912, "\(name): exactly 134217728 pixels is 512 MiB and allowed")
        suite.expect(LuskoPixelBuffer.byteCount(width: 8_193, height: 16_384) == nil, "\(name): one column more is refused")
        suite.expect(LuskoPixelBuffer.byteCount(width: Int.max, height: Int.max) == nil, "\(name): Int.max squared")
        suite.expect(LuskoPixelBuffer.byteCount(width: 3, height: 2) == 24, "\(name): the ordinary case")
    }

    private static func testSmartHostile(_ suite: TestSuite) {
        let name = "SmartSelectTests.testHostileNumbersNeverTrap"
        let image = buffer(10, 10, paint: [(px(2, 2, 3, 3), dark)])
        let nan = CGFloat.nan, inf = CGFloat.infinity
        let view = CGSize(width: 100, height: 50)
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(nan, 0, 5, 5), viewSize: view, imageWidth: 200, imageHeight: 100) == nil, "\(name): NaN rectangle")
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(0, 0, inf, 5), viewSize: view, imageWidth: 200, imageHeight: 100) == nil, "\(name): infinite rectangle")
        suite.expect(LuskoSmartSelect.pixelRect(fromView: rect(-1e30, -1e30, 3e30, 3e30), viewSize: view, imageWidth: 200, imageHeight: 100) == px(0, 0, 200, 100),
                     "\(name): a rectangle of 1e30 is clipped to the image")
        suite.expect(LuskoSmartSelect.pixel(fromView: CGPoint(x: nan, y: 1), viewSize: view, imageWidth: 200, imageHeight: 100) == nil, "\(name): NaN point")
        suite.expect(LuskoSmartSelect.pixel(fromView: CGPoint(x: 1e300, y: 1), viewSize: view, imageWidth: 200, imageHeight: 100) == nil, "\(name): point at 1e300")
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: px(Int.max, Int.max, Int.max, Int.max)) == nil, "\(name): a rectangle at Int.max")
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: px(-5, -5, Int.max, Int.max)) == px(2, 2, 3, 3), "\(name): a rectangle whose far edge overflows is clipped")
        suite.expect(LuskoSmartSelect.trimUniformBorder(image, rect: px(0, 0, -4, 5)) == nil, "\(name): negative width")
        suite.expect(LuskoSmartSelect.propose(image, selection: px(0, 0, 10, 10), elements: [px(Int.max, Int.max, Int.max, Int.max), px(Int.min, 0, 5, 5), px(1, 1, Int.max, Int.max), px(1, 1, 2, -1)]) == px(2, 2, 3, 3),
                     "\(name): element rectangles near Int.max or Int.min are ignored, not summed")
        suite.expect(LuskoSmartSelect.analysisWindow(around: (x: 0, y: 0), imageWidth: Int.max, imageHeight: Int.max)?.width == 2048, "\(name): an Int.max image still gets a 2048 window")
        suite.expect(LuskoSelectionKeys.apply(.nudge(dx: 1, dy: 1), to: rect(nan, 0, 5, 5), within: rect(0, 0, 100, 100)).minX.isNaN, "\(name): a NaN selection is returned as it came")
        suite.expect(LuskoSelectionKeys.dragRect(from: CGPoint(x: nan, y: 0), to: CGPoint(x: 5, y: 5), square: true, fromCenter: false, within: rect(0, 0, 10, 10)) == .zero, "\(name): a NaN drag is nothing")
        suite.expect(LuskoEraseSelection.area(draft: rect(nan, 0, 10, 10), imageSize: CGSize(width: 50, height: 50)) == nil, "\(name): a NaN erase selection")
        suite.expect(LuskoEraseSelection.area(draft: rect(0, 0, 10, 10), imageSize: CGSize(width: inf, height: 50)) == nil, "\(name): an infinite image size")
        suite.expect(LuskoWindowShadow.with.captureSize(frame: CGSize(width: 1e30, height: 1e30), contentRect: nil, scale: 1e30) == size(16_384, 16_384),
                     "\(name): a window of 1e30 points is clamped, not converted to Int")
    }

    // MARK: Window shadow, delay text, erase

    private static func testShadowModes(_ suite: TestSuite) {
        let name = "WindowShadowTests.testParsingAndWhichModesTakeOver"
        suite.expect(LuskoWindowShadow.default == .system, "\(name): the default leaves capture alone")
        suite.expect(LuskoWindowShadow.system.ignoresShadow == nil, "\(name): system does not take over")
        suite.expect(LuskoWindowShadow.with.ignoresShadow == false, "\(name): with keeps the shadow")
        suite.expect(LuskoWindowShadow.without.ignoresShadow == true, "\(name): without drops the shadow")
        suite.expect(LuskoWindowShadow.parse(" With ") == .with, "\(name): case and spaces are ignored")
        suite.expect(LuskoWindowShadow.parse("no shadow") == .without, "\(name): 'no shadow'")
        suite.expect(LuskoWindowShadow.parse("WITHOUT") == .without, "\(name): 'WITHOUT'")
        suite.expect(LuskoWindowShadow.parse("shadow") == .with, "\(name): 'shadow'")
        suite.expect(LuskoWindowShadow.parse("default") == .system, "\(name): 'default'")
        suite.expect(LuskoWindowShadow.parse("heavy") == nil, "\(name): an unknown word is nil, not a mode")
        suite.expect(LuskoWindowShadow.parse(nil) == nil, "\(name): nothing is nil")
    }

    private static func testShadowSize(_ suite: TestSuite) {
        let name = "WindowShadowTests.testCaptureSizeUsesTheContentRectOnlyWithShadow"
        let frame = CGSize(width: 800, height: 600)
        let content = rect(-40, -20, 880, 680)
        suite.expect(LuskoWindowShadow.without.captureSize(frame: frame, contentRect: content, scale: 2) == size(1600, 1200),
                     "\(name): without the shadow the frame is exact, at 2x")
        suite.expect(LuskoWindowShadow.with.captureSize(frame: frame, contentRect: content, scale: 2) == size(1760, 1360),
                     "\(name): with the shadow the content rectangle sets the size")
        suite.expect(LuskoWindowShadow.with.captureSize(frame: frame, contentRect: nil, scale: 1) == size(800, 600),
                     "\(name): an unknown content rectangle falls back to the frame")
        suite.expect(LuskoWindowShadow.with.captureSize(frame: frame, contentRect: rect(0, 0, 700, 500), scale: 1) == size(800, 600),
                     "\(name): a content rectangle smaller than the frame is not trusted")
        suite.expect(LuskoWindowShadow.without.captureSize(frame: CGSize(width: 0, height: 0), contentRect: nil, scale: 2) == size(1, 1),
                     "\(name): never zero")
        suite.expect(LuskoWindowShadow.without.captureSize(frame: CGSize(width: 50_000, height: 100), contentRect: nil, scale: 2) == size(16_384, 200),
                     "\(name): never past 16384 a side")
        suite.expect(LuskoWindowShadow.without.captureSize(frame: frame, contentRect: nil, scale: .nan) == size(800, 600),
                     "\(name): a broken scale is treated as 1")
    }

    private static func testShadowConfig(_ suite: TestSuite) {
        let name = "WindowShadowTests.testConfigKeyRoundTripsAndWrongValuesAreReported"
        var config = LuskoCapturePlusConfig()
        suite.expect(config.windowShadow == .system, "\(name): the default mode is system")
        config.windowShadow = .without
        let json = config.json
        suite.expect(json.objectValue?["windowShadow"]?.stringValue == "without", "\(name): written as the word")
        suite.expect(LuskoCapturePlusConfig(json: json).windowShadow == .without, "\(name): read back")
        let unknown = LuskoJSONValue.object(["windowShadow": .string("heavy")])
        let decoded = LuskoCapturePlusConfig(json: unknown)
        suite.expect(decoded.windowShadow == .system, "\(name): an unknown word falls back to system")
        suite.expect(LuskoCapturePlusConfig(json: .object(["windowShadow": .bool(true)])).windowShadow == .system,
                     "\(name): a wrong type falls back too")
        suite.expect(LuskoCapturePlusConfig(json: json).extras["windowShadow"] == nil, "\(name): and is not kept as an unknown key")
    }

    private static func testShadowCommand(_ suite: TestSuite) {
        let name = "WindowShadowTests.testScriptsNameTheShadowOnlyForWindowCaptures"
        let config = LuskoCapturePlusConfig()
        func plan(_ kind: LuskoCaptureKind, shadow: String?) -> Result<LuskoCapturePlan, LuskoCommandError> {
            LuskoCaptureCommand.plan(kind: kind, delay: nil, then: nil, destination: nil, windowID: nil, app: nil,
                                     title: nil, config: config, shadow: shadow)
        }
        if case .success(let planned) = plan(.window, shadow: "without") {
            suite.expect(planned.windowShadow == .without, "\(name): capture window with shadow \"without\" is carried into the plan")
        } else {
            suite.expect(false, "\(name): a window capture with a shadow word plans")
        }
        if case .success(let planned) = plan(.window, shadow: nil) {
            suite.expect(planned.windowShadow == nil, "\(name): no word means the setting decides")
        } else {
            suite.expect(false, "\(name): a window capture with no shadow word plans")
        }
        if case .failure(let error) = plan(.window, shadow: "heavy") {
            suite.expect(error.message.contains("shadow"), "\(name): an unknown word is an error that says what to use")
        } else {
            suite.expect(false, "\(name): an unknown shadow word is an error")
        }
        if case .failure(let error) = plan(.area, shadow: "with") {
            suite.expect(error.message.contains("window"), "\(name): a shadow on an area capture is an error")
        } else {
            suite.expect(false, "\(name): a shadow word on a non-window capture is an error")
        }
    }

    private static func testTakeNext(_ suite: TestSuite) {
        let name = "CaptureHookTests.testTakeNextTakesExactlyOneCaptureAheadOfTheScriptedHook"
        let image = solid(2, 2, (1, 2, 3))
        let savedHook = LuskoCaptureHook.onCapture
        defer { LuskoCaptureHook.onCapture = savedHook; LuskoCaptureHook.takeNext = nil }
        var scripted = 0
        LuskoCaptureHook.onCapture = { _, _, _ in scripted += 1; return true }
        var taken: [CGFloat] = []
        LuskoCaptureHook.takeNext = { _, scale in taken.append(scale) }
        suite.expect(LuskoCaptureHook.intercepts(image, scale: 2, anchor: .zero), "\(name): the first capture is taken")
        suite.expect(taken == [2] && scripted == 0, "\(name): the taker got it and the scripted hook did not")
        suite.expect(LuskoCaptureHook.takeNext == nil, "\(name): the taker clears itself")
        suite.expect(LuskoCaptureHook.intercepts(image, scale: 1, anchor: .zero), "\(name): the next capture reaches the scripted hook")
        suite.expect(taken == [2] && scripted == 1, "\(name): and only that")
        LuskoCaptureHook.onCapture = nil
        suite.expect(!LuskoCaptureHook.intercepts(image, scale: 1, anchor: .zero), "\(name): with neither set nothing is intercepted")
    }

    private static func testDelayText(_ suite: TestSuite) {
        let name = "DelayTextTests.testParsesWholeSecondsAndRefusesTheRest"
        suite.expect(LuskoDelayText.parse("5") == 5, "\(name): 5")
        suite.expect(LuskoDelayText.parse("  12 ") == 12, "\(name): spaces around")
        suite.expect(LuskoDelayText.parse("7s") == 7, "\(name): 7s")
        suite.expect(LuskoDelayText.parse("30 sec") == 30, "\(name): 30 sec")
        suite.expect(LuskoDelayText.parse("300 Seconds") == 300, "\(name): 300 Seconds is the maximum")
        suite.expect(LuskoDelayText.parse("0") == 0, "\(name): zero is allowed")
        suite.expect(LuskoDelayText.parse("0005") == 5, "\(name): leading zeros")
        suite.expect(LuskoDelayText.parse("301") == nil, "\(name): 301 is over the limit")
        suite.expect(LuskoDelayText.parse("-1") == nil, "\(name): negative")
        suite.expect(LuskoDelayText.parse("1.5") == nil, "\(name): a fraction")
        suite.expect(LuskoDelayText.parse("5m") == nil, "\(name): minutes are not a unit here")
        suite.expect(LuskoDelayText.parse("five") == nil, "\(name): words")
        suite.expect(LuskoDelayText.parse("") == nil, "\(name): empty")
        suite.expect(LuskoDelayText.parse("99999") == nil, "\(name): five digits")
        suite.expect(LuskoDelayText.parse("٥") == nil, "\(name): non-ASCII digits")
    }

    private static func testErase(_ suite: TestSuite) {
        let name = "EraseSelectionTests.testAreaSnapsClampsAndRefusesWholeImageAndSlips"
        let image = CGSize(width: 400, height: 300)
        suite.expect(LuskoEraseSelection.area(draft: rect(10.4, 20.6, 100.2, 50.1), imageSize: image) == rect(10, 20, 101, 51),
                     "\(name): snapped outward to whole pixels")
        suite.expect(LuskoEraseSelection.area(draft: rect(-20, -20, 100, 100), imageSize: image) == rect(0, 0, 80, 80),
                     "\(name): clamped to the image")
        suite.expect(LuskoEraseSelection.area(draft: rect(0, 0, 400, 300), imageSize: image) == nil,
                     "\(name): the whole image is refused (the editor opens its selection that way)")
        suite.expect(LuskoEraseSelection.area(draft: rect(-5, -5, 500, 400), imageSize: image) == nil,
                     "\(name): a selection past the whole image is the whole image")
        suite.expect(LuskoEraseSelection.area(draft: rect(0, 0, 400, 299), imageSize: image) == rect(0, 0, 400, 299),
                     "\(name): one row short of the whole image is a real selection")
        suite.expect(LuskoEraseSelection.area(draft: rect(10, 10, 3, 50), imageSize: image) == nil, "\(name): under 4 wide is a slip")
        suite.expect(LuskoEraseSelection.area(draft: rect(10, 10, 4, 4), imageSize: image) == rect(10, 10, 4, 4), "\(name): 4 x 4 is allowed")
        suite.expect(LuskoEraseSelection.area(draft: nil, imageSize: image) == nil, "\(name): no selection")
        suite.expect(LuskoEraseSelection.area(draft: rect(60, 80, -50, -40), imageSize: image) == rect(10, 40, 50, 40),
                     "\(name): a backwards rectangle is standardised")
        suite.expect(LuskoEraseSelection.area(draft: rect(1, 1, 50, 50), imageSize: .zero) == nil, "\(name): no image")
    }
}
