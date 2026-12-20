// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G7: auto-scrolling capture (docs/lusko/WPG-SHOTTR.md section 24):
// the matcher that says how far a page moved, the stitcher that joins what was
// revealed, the policy that decides the next step, and the pieces that wire them
// to Settings and AppleScript.
//
// Every picture here is built from a function of (x, y) so the right answer is
// known BEFORE the code under test runs: a "page" is sampled through a window at an
// offset the test chose. Every expectation is a hard-coded number worked out by hand,
// never read back from the constant it pins.
//
// Run with `./build.sh --test-suite=lusko-capture-plus`.

import CoreGraphics
import Foundation

enum LuskoCapturePlusScrollTests {
    static func run(_ suite: TestSuite) {
        suite.run("ScrollMatcherTests.testKnownOffsetsDown") { testKnownOffsetsDown(suite) }
        suite.run("ScrollMatcherTests.testKnownOffsetsUp") { testKnownOffsetsUp(suite) }
        suite.run("ScrollMatcherTests.testLargeFramesUseTheCoarsePassAndStillLandExactly") { testLargeFrames(suite) }
        suite.run("ScrollMatcherTests.testRepeatedPatternIsAmbiguousUnlessTheHintPicksOne") { testRepeatedPattern(suite) }
        suite.run("ScrollMatcherTests.testUniformContentIsUnchangedOrUnmatchedNeverGuessed") { testUniform(suite) }
        suite.run("ScrollMatcherTests.testFixedHeaderAndFooterAreDetectedAndExcluded") { testFixedBands(suite) }
        suite.run("ScrollMatcherTests.testFlatRowsAreNotChrome") { testFlatRowsAreNotBands(suite) }
        suite.run("ScrollMatcherTests.testHalfPixelOffsetStaysWithinOneRowAndIsNotAmbiguous") { testSubPixel(suite) }
        suite.run("ScrollMatcherTests.testUnchangedToleratesAFewPixelsNotAShiftedLineOfText") { testUnchangedTolerance(suite) }
        suite.run("ScrollMatcherTests.testAFadingScrollBarAtTheEdgeIsIgnored") { testScrollBarEdge(suite) }
        suite.run("ScrollMatcherTests.testBadInputIsUnmatched") { testBadInput(suite) }
        suite.run("ScrollMatcherTests.testMaxShiftAndMinimumOverlapBoundTheSearch") { testShiftBounds(suite) }
        suite.run("ScrollMatcherTests.testALiveRegionInTheMiddleDoesNotBreakTheMatch") { testLiveRegion(suite) }
        suite.run("ScrollMatcherTests.testUnrelatedPicturesAreUnmatched") { testUnrelated(suite) }
        suite.run("ScrollMatcherTests.testBlankOverlapDoesNotOutvoteTheRealShift") { testBlankOverlap(suite) }
        suite.run("ScrollMatcherTests.testSizesAreCheckedBeforeAnyBufferIsBuilt") { testLumaLimits(suite) }
        suite.run("ScrollMatcherTests.testScatteredAgreementIsNotAMatch") { testScattered(suite) }
        suite.run("ScrollMatcherTests.testAFewBlankRowsThatAgreeDoNotCountAsAnotherAnswer") { testBlankSpurious(suite) }
        suite.run("ScrollMatcherTests.testFaintThinLinesAreFollowedAndNearMissesAreNotRivals") { testFaintLines(suite) }
        suite.run("ScrollMatcherTests.testAGentleRepeatIsAmbiguousUntilTheHintChoosesAndTheHintFindsEveryPeak") { testGentleRepeat(suite) }
        suite.run("ScrollMatcherTests.testBandsAreCappedAtFortyPercentAndUpUsesTheSwappedBands") { testBandCapsAndUp(suite) }
        suite.run("ScrollMatcherTests.testUnchangedFallsBackToTheWholePictureWhenBandsLeaveNothing") { testNarrowBandFallback(suite) }
        suite.run("ScrollMatcherTests.testASingleIdenticalRowIsNotAHeader") { testOneRowBand(suite) }
        suite.run("ScrollStitcherTests.testDownRebuildsThePageExactlyWithFixedBands") { testStitchDownBands(suite) }
        suite.run("ScrollStitcherTests.testUpRebuildsThePageExactlyWithFixedBands") { testStitchUpBands(suite) }
        suite.run("ScrollStitcherTests.testNoBandsInBothDirections") { testStitchPlain(suite) }
        suite.run("ScrollStitcherTests.testTheCapCutsTheLastStripExactly") { testHeightCap(suite) }
        suite.run("ScrollStitcherTests.testThePixelLimitBindsBeforeACapThatIsTooTall") { testPixelLimit(suite) }
        suite.run("ScrollStitcherTests.testACapBelowOnePictureStillGivesThatPicture") { testCapBelowFrame(suite) }
        suite.run("ScrollStitcherTests.testRefusalsAreNamedAndHappenBeforeAnyCopy") { testRefusals(suite) }
        suite.run("ScrollStitcherTests.testRowLimitArithmeticIsChecked") { testRowLimit(suite) }
        suite.run("ScrollStitcherTests.testTransparentEdgesAreTrimmedOnlyWhenFullyClear") { testTrim(suite) }
        suite.run("ScrollStitcherTests.testLumaUsesIntegerRec601Weights") { testLuma(suite) }
        suite.run("AutoScrollPolicyTests.testStepSizeStartsSmallThenFollowsTheMeasuredRate") { testStepSize(suite) }
        suite.run("AutoScrollPolicyTests.testCalibrationAveragesAndIgnoresNonsense") { testCalibration(suite) }
        suite.run("AutoScrollPolicyTests.testWheelChunksSumToTheStepAndSignFollowsDirection") { testChunks(suite) }
        suite.run("AutoScrollPolicyTests.testEventPointFlipsCocoaToQuartz") { testEventPoint(suite) }
        suite.run("AutoScrollPolicyTests.testPointerMovedHasATolerance") { testPointer(suite) }
        suite.run("AutoScrollPolicyTests.testTheEndNeedsTwoNudgesThatMoveNothing") { testEndOfContent(suite) }
        suite.run("AutoScrollPolicyTests.testAnAppThatIgnoresScrollingFailsAfterThreeAttempts") { testIgnored(suite) }
        suite.run("AutoScrollPolicyTests.testLosingThePageBacktracksThenGivesUp") { testLost(suite) }
        suite.run("AutoScrollPolicyTests.testChangingContentStopsAfterTwoUnsettledSteps") { testUnsettled(suite) }
        suite.run("AutoScrollPolicyTests.testPrecheckOrderAndLimits") { testPrecheck(suite) }
        suite.run("AutoScrollPolicyTests.testOutcomeMappingAndMessages") { testOutcome(suite) }
        suite.run("AutoScrollPolicyTests.testRequestResolutionAndTheHook") { testRequest(suite) }
        suite.run("ScrollConfigTests.testDefaultsRoundTripClampAndWrongTypes") { testConfig(suite) }
        suite.run("ScrollCommandTests.testScrollOptionsApplyOnlyToScrollingAndAreValidated") { testCommand(suite) }
        suite.run("ScrollCommandTests.testCaptureReplyCarriesANoteOnlyWhenThereIsOne") { testReplyNote(suite) }
        suite.run("ScrollPipelineTests.testMatcherPolicyAndStitcherRebuildAPageScrolledInSteps") { testPipeline(suite) }
    }

    // MARK: Fixtures

    private static func hash(_ a: Int, _ b: Int) -> Int {
        var h = (a &* 73_856_093) ^ (b &* 19_349_663)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return abs(h ^ (h >> 16)) & 0x7fff_ffff
    }

    /// Text-like: lines 16 rows tall with blank gaps; every inked row is different.
    private static func blocky(_ x: Int, _ y: Int) -> UInt8 {
        let inLine = y % 16
        if inLine < 4 || inLine >= 13 { return 238 }
        if hash(y / 16, x / 6) % 5 == 0 { return 238 }
        return UInt8(40 + hash(y, x / 5) % 180)
    }

    /// Smooth and aperiodic, so a fraction of a row moves every value only a little.
    private static func smooth(_ x: Int, _ y: Double) -> UInt8 {
        let block = Double(x / 8)
        let v = 128 + 40 * sin(0.131 * y + block * 1.7) + 30 * sin(0.0719 * y + block * 0.9 + 2)
        return UInt8(max(0, min(255, v.rounded())))
    }

    private static func stripes(_ x: Int, _ y: Int) -> UInt8 { y % 20 < 10 ? 40 : 200 }

    private static func headerPixel(_ x: Int, _ r: Int) -> UInt8 { UInt8(20 + hash(r + 5_000, x / 4) % 200) }
    private static func footerPixel(_ x: Int, _ r: Int) -> UInt8 { UInt8(60 + hash(r + 9_000, x / 4) % 180) }

    /// The region as a window at `offset` onto `page`, with `header` rows and
    /// `footer` rows that do not move.
    private static func window(width: Int, height: Int, offset: Int, header: Int = 0, footer: Int = 0,
                               page: @escaping (Int, Int) -> UInt8) -> LuskoLumaFrame {
        LuskoLumaFrame(width: width, height: height) { x, r in
            if r < header { return headerPixel(x, r) }
            if r >= height - footer { return footerPixel(x, r - (height - footer)) }
            return page(x, offset + r)
        }!
    }

    private static func rgbPixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let v = blocky(x, y)
        return (v, UInt8((Int(v) * 3 + x) & 255), UInt8(hash(y, x / 3) & 255))
    }

    private static func rgbWindow(width: Int, height: Int, offset: Int, header: Int = 0, footer: Int = 0) -> LuskoRGBAFrame {
        LuskoRGBAFrame(width: width, height: height) { x, r in
            if r < header { return (headerPixel(x, r), 7, UInt8(r & 255)) }
            if r >= height - footer { return (footerPixel(x, r - (height - footer)), 9, UInt8(x & 255)) }
            return rgbPixel(x, offset + r)
        }!
    }

    /// The page as the stitcher should hand it back: `rows` rows from `start`.
    private static func rgbPageRows(width: Int, start: Int, rows: Int) -> [UInt8] {
        var out = [UInt8]()
        for y in start..<(start + rows) {
            for x in 0..<width {
                let (r, g, b) = rgbPixel(x, y)
                out.append(contentsOf: [r, g, b, 255])
            }
        }
        return out
    }

    private static func headerRows(width: Int, rows: Int) -> [UInt8] {
        var out = [UInt8]()
        for r in 0..<rows { for x in 0..<width { out.append(contentsOf: [headerPixel(x, r), 7, UInt8(r & 255), 255]) } }
        return out
    }

    private static func footerRows(width: Int, rows: Int) -> [UInt8] {
        var out = [UInt8]()
        for r in 0..<rows { for x in 0..<width { out.append(contentsOf: [footerPixel(x, r), 9, UInt8(x & 255), 255]) } }
        return out
    }

    private static func shift(_ match: LuskoScrollMatch) -> Int? {
        if case .advanced(let s, _) = match { return s }
        return nil
    }

    // MARK: Matcher

    private static func testKnownOffsetsDown(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testKnownOffsetsDown"
        // (from offset, to offset): shifts of 1, 2, 37, 63, 60 and 180 rows.
        let steps = [(0, 1), (1, 3), (3, 40), (40, 103), (103, 163), (163, 343)]
        let expected = [1, 2, 37, 63, 60, 180]
        for (i, step) in steps.enumerated() {
            let a = window(width: 96, height: 240, offset: step.0, page: blocky)
            let b = window(width: 96, height: 240, offset: step.1, page: blocky)
            let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
            suite.expect(shift(got) == expected[i], "\(name): offset \(step.0) -> \(step.1) is a shift of \(expected[i]): got \(got)")
            if case .advanced(_, let residual) = got {
                // Only the first and last rows differ (the smoothing clamps at the edge).
                suite.expect(residual < 0.5, "\(name): an exact move leaves almost no residual: got \(residual)")
            }
        }
    }

    private static func testKnownOffsetsUp(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testKnownOffsetsUp"
        // The page travels toward its start: the new picture shows EARLIER rows.
        let steps = [(500, 499), (499, 462), (462, 399), (399, 219)]
        let expected = [1, 37, 63, 180]
        for (i, step) in steps.enumerated() {
            let a = window(width: 96, height: 240, offset: step.0, page: blocky)
            let b = window(width: 96, height: 240, offset: step.1, page: blocky)
            let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .up)
            suite.expect(shift(got) == expected[i], "\(name): offset \(step.0) -> \(step.1) going up is a shift of \(expected[i]): got \(got)")
            // The same pair read the wrong way round must not be taken for a match at that shift.
            let wrong = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
            suite.expect(shift(wrong) != expected[i] || expected[i] == 0,
                         "\(name): going up is not read as going down: got \(wrong)")
        }
    }

    private static func testLargeFrames(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testLargeFramesUseTheCoarsePassAndStillLandExactly"
        // 700 rows: the coarse pass samples every third row.
        let a = window(width: 120, height: 700, offset: 0, page: blocky)
        let b = window(width: 120, height: 700, offset: 431, page: blocky)
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(shift(got) == 431, "\(name): a 700-row picture moved 431: got \(got)")
        let c = window(width: 120, height: 700, offset: 600, page: blocky)
        let small = LuskoScrollMatcher.estimate(previous: b, current: c, direction: .down)
        suite.expect(shift(small) == 169, "\(name): and then 169 more: got \(small)")
    }

    private static func testRepeatedPattern(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testRepeatedPatternIsAmbiguousUnlessTheHintPicksOne"
        // Stripes with a period of 20 rows, moved by 37: it fits at 17, 37, 57, 77 and on.
        let a = window(width: 96, height: 240, offset: 0, page: stripes)
        let b = window(width: 96, height: 240, offset: 37, page: stripes)
        let bare = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(bare == .ambiguous, "\(name): nothing says which of the equal fits is right: got \(bare)")
        let near = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, hint: 38)
        suite.expect(shift(near) == 37, "\(name): a hint of 38 picks 37: got \(near)")
        let between = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, hint: 47)
        suite.expect(between == .ambiguous, "\(name): a hint halfway between two fits picks neither: got \(between)")
        let far = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, hint: 4)
        suite.expect(far == .ambiguous, "\(name): a hint too far from every fit picks none: got \(far)")
        let up = LuskoScrollMatcher.estimate(previous: b, current: a, direction: .up, hint: 38)
        suite.expect(shift(up) == 37, "\(name): the hint works going up too: got \(up)")
        // A move of exactly one period or two looks like no move at all.
        let same = window(width: 96, height: 240, offset: 40, page: stripes)
        suite.expect(LuskoScrollMatcher.estimate(previous: a, current: same, direction: .down) == .unchanged,
                     "\(name): 40 rows of 20-row stripes is the same picture")
    }

    private static func testUniform(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testUniformContentIsUnchangedOrUnmatchedNeverGuessed"
        let flatA = LuskoLumaFrame(width: 96, height: 240) { _, _ in 238 }!
        let flatB = LuskoLumaFrame(width: 96, height: 240) { _, _ in 238 }!
        suite.expect(LuskoScrollMatcher.estimate(previous: flatA, current: flatB, direction: .down) == .unchanged,
                     "\(name): two blank pictures are unchanged")
        // A blank page that moved: there is nothing to follow, and nothing may be invented.
        let dark = LuskoLumaFrame(width: 96, height: 240) { _, _ in 30 }!
        let got = LuskoScrollMatcher.estimate(previous: flatA, current: dark, direction: .down)
        suite.expect(shift(got) == nil, "\(name): two different flat colours have no shift: got \(got)")
        // One thin line on an otherwise blank page, moved by 20 rows, is still found.
        let line = { (offset: Int) in
            window(width: 96, height: 240, offset: offset, page: { x, y in y == 100 ? 20 : 238 })
        }
        let found = LuskoScrollMatcher.estimate(previous: line(0), current: line(20), direction: .down)
        suite.expect(shift(found) == 20, "\(name): a single line is enough to follow: got \(found)")
    }

    private static func testFixedBands(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testFixedHeaderAndFooterAreDetectedAndExcluded"
        let a = window(width: 96, height: 240, offset: 0, header: 30, footer: 24, page: blocky)
        let b = window(width: 96, height: 240, offset: 50, header: 30, footer: 24, page: blocky)
        let bands = LuskoScrollMatcher.detectBands(previous: a, current: b)
        suite.expect(bands == LuskoFixedBands(header: 30, footer: 24), "\(name): header 30 and footer 24: got \(bands)")
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, bands: bands)
        suite.expect(shift(got) == 50, "\(name): with the bands out of the way the shift is 50: got \(got)")
        let up = LuskoScrollMatcher.estimate(previous: b, current: a, direction: .up, bands: bands)
        suite.expect(shift(up) == 50, "\(name): and 50 going up: got \(up)")
        // Without the bands, 22 percent of the rows can never agree.
        let blind = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(shift(blind) == nil, "\(name): chrome left in the comparison is not matched around: got \(blind)")
        // Only a header.
        let c = window(width: 96, height: 240, offset: 0, header: 40, page: blocky)
        let d = window(width: 96, height: 240, offset: 70, header: 40, page: blocky)
        suite.expect(LuskoScrollMatcher.detectBands(previous: c, current: d) == LuskoFixedBands(header: 40, footer: 0),
                     "\(name): a header alone")
        // The bands are the same in the flipped view.
        let flipped = LuskoScrollMatcher.detectBands(previous: a.flippedVertically(), current: b.flippedVertically())
        suite.expect(flipped == LuskoFixedBands(header: 24, footer: 30), "\(name): flipping swaps them: got \(flipped)")
    }

    private static func testFlatRowsAreNotBands(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testFlatRowsAreNotChrome"
        // The top 90 rows of both pictures are blank page: identical, but not chrome.
        let blankTop = { (offset: Int) in
            LuskoLumaFrame(width: 96, height: 240) { x, r in r < 90 ? 238 : blocky(x, offset + r) }!
        }
        let got = LuskoScrollMatcher.detectBands(previous: blankTop(0), current: blankTop(30))
        suite.expect(got.header == 0, "\(name): 90 blank rows are not a header: got \(got)")
        // Two pictures that are the same everywhere have no moving part to speak of: no bands.
        let same = window(width: 96, height: 240, offset: 0, page: blocky)
        suite.expect(LuskoScrollMatcher.detectBands(previous: same, current: same) == .none,
                     "\(name): identical pictures have no bands")
        // Chrome with a flat strip at its edge: only the part with something in it counts.
        let barred = { (offset: Int) in
            LuskoLumaFrame(width: 96, height: 240) { x, r in
                if r < 20 { return headerPixel(x, r) }
                if r < 30 { return 60 }      // 10 flat rows under the toolbar
                return blocky(x, offset + r)
            }!
        }
        let bars = LuskoScrollMatcher.detectBands(previous: barred(0), current: barred(41))
        suite.expect(bars.header == 20, "\(name): the flat rows under a toolbar are not part of it: got \(bars)")
    }

    private static func testSubPixel(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testHalfPixelOffsetStaysWithinOneRowAndIsNotAmbiguous"
        func frame(_ offset: Double) -> LuskoLumaFrame {
            LuskoLumaFrame(width: 96, height: 240) { x, r in smooth(x, offset + Double(r)) }!
        }
        for (from, to, low) in [(0.0, 37.5, 37), (37.5, 75.0, 37), (75.0, 140.5, 65), (0.0, 60.25, 60)] {
            let got = LuskoScrollMatcher.estimate(previous: frame(from), current: frame(to), direction: .down)
            let s = shift(got)
            suite.expect(s == low || s == low + 1, "\(name): \(from) -> \(to) is \(low) or \(low + 1): got \(got)")
        }
    }

    private static func testUnchangedTolerance(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testUnchangedToleratesAFewPixelsNotAShiftedLineOfText"
        let base = window(width: 200, height: 240, offset: 0, page: { x, y in (y / 20) % 2 == 0 && y % 20 < 12 && x > 20 && x < 180 ? 30 : 238 })
        var noisy = base.pixels
        for i in 0..<5 { noisy[(100 + i) * 200 + 100] = 0 }   // five dark pixels: a caret
        let withCaret = LuskoLumaFrame(width: 200, height: 240, pixels: noisy)!
        suite.expect(LuskoScrollMatcher.isUnchanged(base, withCaret), "\(name): a caret blinking is not movement")
        let moved = window(width: 200, height: 240, offset: 3, page: { x, y in (y / 20) % 2 == 0 && y % 20 < 12 && x > 20 && x < 180 ? 30 : 238 })
        suite.expect(!LuskoScrollMatcher.isUnchanged(base, moved), "\(name): lines of text slid 3 rows is movement")
        suite.expect(LuskoScrollMatcher.isUnchanged(base, base), "\(name): identical is unchanged")
        let other = LuskoLumaFrame(width: 200, height: 241) { _, _ in 238 }!
        suite.expect(!LuskoScrollMatcher.isUnchanged(base, other), "\(name): different sizes are never unchanged")
        // Fixed bands may change (a clock in a toolbar) without counting.
        var toolbar = base.pixels
        for x in 0..<200 { for r in 0..<20 { toolbar[r * 200 + x] = 0 } }
        let changedBar = LuskoLumaFrame(width: 200, height: 240, pixels: toolbar)!
        suite.expect(!LuskoScrollMatcher.isUnchanged(base, changedBar), "\(name): a changed header counts when no band is known")
        suite.expect(LuskoScrollMatcher.isUnchanged(base, changedBar, bands: LuskoFixedBands(header: 20, footer: 0)),
                     "\(name): and is ignored once it is known to be a band")
    }

    private static func testScrollBarEdge(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testAFadingScrollBarAtTheEdgeIsIgnored"
        let a = window(width: 200, height: 240, offset: 0, page: blocky)
        var pixels = a.pixels
        for y in 40..<200 { for x in 194..<200 { pixels[y * 200 + x] = 0 } }   // an overlay scroll bar thumb
        let withBar = LuskoLumaFrame(width: 200, height: 240, pixels: pixels)!
        suite.expect(LuskoScrollMatcher.isUnchanged(a, withBar), "\(name): a scroll bar appearing is not movement")
        let moved = window(width: 200, height: 240, offset: 45, page: blocky)
        var movedPixels = moved.pixels
        for y in 10..<150 { for x in 194..<200 { movedPixels[y * 200 + x] = 0 } }
        let movedWithBar = LuskoLumaFrame(width: 200, height: 240, pixels: movedPixels)!
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: withBar, current: movedWithBar, direction: .down)) == 45,
                     "\(name): and does not stop the shift being found")
        let columns = LuskoScrollMatcher.interiorColumns(width: 200)
        suite.expect(columns == 12..<188, "\(name): 200 columns keep 12 to 187: got \(columns)")
        suite.expect(LuskoScrollMatcher.interiorColumns(width: 40) == 2..<38, "\(name): 40 columns keep 2 to 37")
        suite.expect(LuskoScrollMatcher.interiorColumns(width: 10) == 0..<10, "\(name): a narrow picture keeps everything")
    }

    private static func testBadInput(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testBadInputIsUnmatched"
        let a = window(width: 96, height: 240, offset: 0, page: blocky)
        let wider = window(width: 100, height: 240, offset: 10, page: blocky)
        let taller = window(width: 96, height: 250, offset: 10, page: blocky)
        suite.expect(LuskoScrollMatcher.estimate(previous: a, current: wider, direction: .down) == .unmatched,
                     "\(name): different widths")
        suite.expect(LuskoScrollMatcher.estimate(previous: a, current: taller, direction: .down) == .unmatched,
                     "\(name): different heights")
        let tiny = window(width: 96, height: 40, offset: 0, page: blocky)
        let tiny2 = window(width: 96, height: 40, offset: 5, page: blocky)
        suite.expect(LuskoScrollMatcher.estimate(previous: tiny, current: tiny2, direction: .down) == .unmatched,
                     "\(name): too short to mean anything")
        suite.expect(LuskoScrollMatcher.estimate(previous: a, current: a, direction: .down,
                                                 bands: LuskoFixedBands(header: 130, footer: 100)) == .unmatched,
                     "\(name): bands that leave nothing")
        let narrow = LuskoLumaFrame(width: 4, height: 240) { _, _ in 1 }!
        suite.expect(LuskoScrollMatcher.estimate(previous: narrow, current: narrow, direction: .down) == .unmatched,
                     "\(name): too narrow")
        suite.expect(LuskoScrollMatcher.detectBands(previous: a, current: wider) == .none, "\(name): no bands across sizes")
    }

    private static func testShiftBounds(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testMaxShiftAndMinimumOverlapBoundTheSearch"
        let a = window(width: 96, height: 240, offset: 0, page: blocky)
        let far = window(width: 96, height: 240, offset: 100, page: blocky)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: far, direction: .down, maxShift: 100)) == 100,
                     "\(name): a shift equal to the maximum is allowed")
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: far, direction: .down, maxShift: 99)) == nil,
                     "\(name): one past the maximum is not")
        // 240 rows need at least 28 rows of overlap: the largest findable shift is 212.
        let edge = window(width: 96, height: 240, offset: 212, page: blocky)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: edge, direction: .down)) == 212,
                     "\(name): 28 rows of overlap is enough")
        let past = window(width: 96, height: 240, offset: 213, page: blocky)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: past, direction: .down)) == nil,
                     "\(name): 27 rows of overlap is not")
        suite.expect(LuskoScrollMatcher.minimumOverlap(bandHeight: 100) == 16, "\(name): never under 16 rows")
        suite.expect(LuskoScrollMatcher.minimumOverlap(bandHeight: 1000) == 120, "\(name): 12 percent of the band")
    }

    private static func testLiveRegion(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testALiveRegionInTheMiddleDoesNotBreakTheMatch"
        let a = window(width: 96, height: 240, offset: 0, page: blocky)
        let b = window(width: 96, height: 240, offset: 37, page: blocky)
        var pixels = b.pixels
        for y in 100..<125 { for x in 0..<96 { pixels[y * 96 + x] = UInt8(hash(y, x) & 255) } }   // a ticking clock
        let live = LuskoLumaFrame(width: 96, height: 240, pixels: pixels)!
        let got = LuskoScrollMatcher.estimate(previous: a, current: live, direction: .down)
        suite.expect(shift(got) == 37, "\(name): 25 changed rows out of 203 still give 37: got \(got)")
        // Half the rows changed is a different page, not a live region.
        var wrecked = b.pixels
        for y in 20..<160 { for x in 0..<96 { wrecked[y * 96 + x] = UInt8(hash(y, x) & 255) } }
        let bad = LuskoLumaFrame(width: 96, height: 240, pixels: wrecked)!
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: bad, direction: .down)) == nil,
                     "\(name): too much changed to trust")
    }

    private static func testUnrelated(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testUnrelatedPicturesAreUnmatched"
        let a = window(width: 96, height: 240, offset: 0, page: blocky)
        let b = LuskoLumaFrame(width: 96, height: 240) { x, y in UInt8(hash(y + 77, x) % 256) }!
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(got == .unmatched, "\(name): noise is not a page: got \(got)")
    }

    private static func testBlankOverlap(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testBlankOverlapDoesNotOutvoteTheRealShift"
        // Text in the first 150 rows of the page, blank beyond: a picture that is mostly blank,
        // with 20 rows of text that moved by 30. Shifts that line the blank parts up agree on most
        // rows too, but only the real one agrees on the text.
        let page = { (x: Int, y: Int) -> UInt8 in y < 150 ? blocky(x, y) : 238 }
        let a = window(width: 96, height: 240, offset: 100, page: page)
        let b = window(width: 96, height: 240, offset: 130, page: page)
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(shift(got) == 30, "\(name): the shift that explains the text wins: got \(got)")
        let c = window(width: 96, height: 240, offset: 20, page: page)
        let d = window(width: 96, height: 240, offset: 90, page: page)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: c, current: d, direction: .down)) == 70,
                     "\(name): and 70 with more text in view")
    }

    private static func testLumaLimits(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testSizesAreCheckedBeforeAnyBufferIsBuilt"
        suite.expect(LuskoLumaFrame(width: 40_000, height: 2, pixels: []) == nil, "\(name): too wide")
        suite.expect(LuskoLumaFrame(width: 20_000, height: 20_000) { _, _ in 0 } == nil,
                     "\(name): 400 million pixels is refused before the buffer exists")
        suite.expect(LuskoLumaFrame(width: Int.max, height: 2, pixels: []) == nil, "\(name): Int.max")
        suite.expect(LuskoLumaFrame(width: 0, height: 5, pixels: []) == nil, "\(name): empty")
        suite.expect(LuskoLumaFrame(width: 4, height: 4, pixels: [1, 2, 3]) == nil, "\(name): count must match")
        suite.expect(LuskoLumaFrame.isValidSize(width: 10_000, height: 10_000), "\(name): 100 million is the limit and allowed")
        suite.expect(!LuskoLumaFrame.isValidSize(width: 10_000, height: 10_001), "\(name): one row past it is not")
        suite.expect(LuskoRGBAFrame(width: 100_000, height: 100_000, bytes: []) == nil, "\(name): RGBA refuses it too")
        suite.expect(LuskoRGBAFrame(width: 9_000, height: 9_000) { _, _ in (0, 0, 0) } == nil,
                     "\(name): 81 million pixels is over the 80 million limit")
    }

    private static func testScattered(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testScatteredAgreementIsNotAMatch"
        // Thin dark lines on a blank page, 28 to 58 rows apart. Moved by 150 rows, with the search
        // limited to 100, so the true answer is out of reach. Every wrong shift still agrees on about
        // 90 percent of the rows (the blank ones), but never on a long stretch of them.
        let lines: Set<Int> = [26, 55, 91, 124, 162, 210, 250, 284, 340, 390, 436, 470, 520, 556, 608, 640, 677]
        let page = { (_: Int, y: Int) -> UInt8 in lines.contains(y) ? 20 : 238 }
        let a = window(width: 96, height: 240, offset: 0, page: page)
        let b = window(width: 96, height: 240, offset: 150, page: page)
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, maxShift: 100)
        suite.expect(got == .unmatched, "\(name): scattered agreement is no answer at all: got \(got)")
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)) == 150,
                     "\(name): and the real shift is found once the search reaches it")
    }

    private static func testBlankSpurious(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testAFewBlankRowsThatAgreeDoNotCountAsAnotherAnswer"
        // Text at rows 0-30 and 140-180 of the page, blank elsewhere. Moved by 100. The top 28 rows of
        // the new picture and the bottom 28 of the old are both blank, so a shift of 212 agrees
        // perfectly over those 28 rows: far less evidence than the 140 rows the real shift explains.
        let page = { (x: Int, y: Int) -> UInt8 in (y < 30 || (y >= 140 && y < 180)) ? blocky(x, y) : 238 }
        let a = window(width: 96, height: 240, offset: 0, page: page)
        let b = window(width: 96, height: 240, offset: 100, page: page)
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(shift(got) == 100, "\(name): the shift with the evidence is not called ambiguous: got \(got)")
    }

    private static func testFaintLines(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testFaintThinLinesAreFollowedAndNearMissesAreNotRivals"
        // Thin lines 28 grey levels darker than the page, irregularly spaced. A wrong shift disagrees on
        // about 4 percent of the rows, by little: it fits almost as well but not equally well.
        let lines: Set<Int> = [33, 105, 171, 241, 312, 358, 416, 461, 523, 562, 600, 648, 684]
        let page = { (_: Int, y: Int) -> UInt8 in lines.contains(y) ? 210 : 238 }
        let a = window(width: 96, height: 240, offset: 0, page: page)
        let b = window(width: 96, height: 240, offset: 37, page: page)
        let got = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down)
        suite.expect(shift(got) == 37, "\(name): the exact fit wins over the near misses: got \(got)")
    }

    private static func testGentleRepeat(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testAGentleRepeatIsAmbiguousUntilTheHintChoosesAndTheHintFindsEveryPeak"
        // A smooth wave of 12 grey levels with a period of 100 rows: shifts 30 and 130 fit equally well,
        // and every shift within a few rows of 30 fits within the tolerance too, so a search that kept
        // only the best few shifts would never see the second peak.
        func wave(_ x: Int, _ y: Int) -> UInt8 {
            UInt8((128 + 12 * sin(0.062_831_853 * Double(y) + Double(x / 8) * 0.7)).rounded())
        }
        let a = window(width: 96, height: 240, offset: 0, page: { x, y in wave(x, y) })
        let b = window(width: 96, height: 240, offset: 30, page: { x, y in wave(x, y) })
        suite.expect(LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down) == .ambiguous,
                     "\(name): 30 and 130 fit alike")
        let hinted = LuskoScrollMatcher.estimate(previous: a, current: b, direction: .down, hint: 32)
        // So gentle a wave fits within the tolerance anywhere near 30, so the answer is the peak, not a row.
        suite.expect(abs((shift(hinted) ?? 1_000) - 30) <= 8,
                     "\(name): a hint of 32 chooses the peak near 30, not the one near 130: got \(hinted)")
    }

    private static func testBandCapsAndUp(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testBandsAreCappedAtFortyPercentAndUpUsesTheSwappedBands"
        // A header of 110 rows out of 240 (46 percent) is reported as at most 96 (40 percent).
        let a = window(width: 96, height: 240, offset: 0, header: 110, page: blocky)
        let b = window(width: 96, height: 240, offset: 40, header: 110, page: blocky)
        suite.expect(LuskoScrollMatcher.detectBands(previous: a, current: b).header == 96,
                     "\(name): capped at 96: got \(LuskoScrollMatcher.detectBands(previous: a, current: b))")
        // Going up with a header of 60 and no footer: the header must stay out of the comparison.
        let c = window(width: 96, height: 240, offset: 200, header: 60, page: blocky)
        let d = window(width: 96, height: 240, offset: 160, header: 60, page: blocky)
        let bands = LuskoFixedBands(header: 60, footer: 0)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: c, current: d, direction: .up, bands: bands)) == 40,
                     "\(name): up with a 60-row header is still 40: got \(LuskoScrollMatcher.estimate(previous: c, current: d, direction: .up, bands: bands))")
        // And a footer of 60 and no header, going up.
        let e = window(width: 96, height: 240, offset: 200, footer: 60, page: blocky)
        let f = window(width: 96, height: 240, offset: 160, footer: 60, page: blocky)
        suite.expect(shift(LuskoScrollMatcher.estimate(previous: e, current: f, direction: .up,
                                                        bands: LuskoFixedBands(header: 0, footer: 60))) == 40,
                     "\(name): up with a 60-row footer is still 40")
    }

    private static func testNarrowBandFallback(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testUnchangedFallsBackToTheWholePictureWhenBandsLeaveNothing"
        // Rows 120 and 121 are blank in both pictures, everything else differs. With bands that leave
        // only those two rows, "unchanged" must look at the whole picture, not at them.
        let a = LuskoLumaFrame(width: 96, height: 240) { x, y in (120..<122).contains(y) ? 238 : blocky(x, y) }!
        let b = LuskoLumaFrame(width: 96, height: 240) { x, y in (120..<122).contains(y) ? 238 : blocky(x, y + 31) }!
        suite.expect(!LuskoScrollMatcher.isUnchanged(a, b, bands: LuskoFixedBands(header: 120, footer: 118)),
                     "\(name): bands with 2 rows left are ignored")
        suite.expect(LuskoScrollMatcher.isUnchanged(a, b, bands: LuskoFixedBands(header: 120, footer: 100)) == false,
                     "\(name): and 20 rows left that differ are changed")
    }

    private static func testOneRowBand(_ suite: TestSuite) {
        let name = "ScrollMatcherTests.testASingleIdenticalRowIsNotAHeader"
        // Only the very first row has ink and is identical; the second row already differs.
        let a = LuskoLumaFrame(width: 96, height: 240) { x, y in y == 0 ? headerPixel(x, 0) : blocky(x, y) }!
        let b = LuskoLumaFrame(width: 96, height: 240) { x, y in y == 0 ? headerPixel(x, 0) : blocky(x, y + 41) }!
        let bands = LuskoScrollMatcher.detectBands(previous: a, current: b)
        suite.expect(bands.header == 0, "\(name): one identical row is not chrome: got \(bands)")
    }

    // MARK: Stitcher

    private static let sw = 64
    private static let sh = 200

    private static func stitch(direction: LuskoScrollDirection, offsets: [Int], header: Int, footer: Int,
                               cap: Int = 200_000, pixelLimit: Int = LuskoRGBAFrame.maxPixels,
                               shifts: [Int]) -> (LuskoScrollStitcher, [LuskoScrollStop?])? {
        guard var stitcher = LuskoScrollStitcher(
            first: rgbWindow(width: sw, height: sh, offset: offsets[0], header: header, footer: footer),
            direction: direction, heightCap: cap, pixelLimit: pixelLimit) else { return nil }
        var stops: [LuskoScrollStop?] = []
        for (i, s) in shifts.enumerated() {
            let frame = rgbWindow(width: sw, height: sh, offset: offsets[i + 1], header: header, footer: footer)
            guard case .success(let stop) = stitcher.advance(current: frame, shift: s,
                                                             bands: LuskoFixedBands(header: header, footer: footer)) else { return nil }
            stops.append(stop)
        }
        return (stitcher, stops)
    }

    private static func testStitchDownBands(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testDownRebuildsThePageExactlyWithFixedBands"
        // Offsets 0, 90, 150, 290: shifts 90, 60 and 140. Header 20, footer 16.
        guard let (stitcher, stops) = stitch(direction: .down, offsets: [0, 90, 150, 290], header: 20, footer: 16, shifts: [90, 60, 140]),
              let done = stitcher.finish() else {
            suite.expect(false, "\(name): the stitcher built a picture")
            return
        }
        suite.expect(stops.allSatisfy { $0 == nil }, "\(name): no limit was reached: got \(stops)")
        // Page rows 20..<(290 + 200 - 16) = 474, between the header (first picture) and the footer (last).
        let pageRows = (290 + sh - 16) - 20
        var expected = headerRows(width: sw, rows: 20)
        expected += rgbPageRows(width: sw, start: 20, rows: pageRows)
        expected += footerRows(width: sw, rows: 16)
        suite.expect(done.height == 20 + pageRows + 16, "\(name): height 490: got \(done.height)")
        suite.expect(stitcher.height == done.height, "\(name): the running height is the finished height")
        suite.expect(done.bytes == expected, "\(name): every byte of the page, the header once, the footer once")
    }

    private static func testStitchUpBands(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testUpRebuildsThePageExactlyWithFixedBands"
        // Start low and travel toward the start: offsets 400, 310, 250, 110.
        guard let (stitcher, _) = stitch(direction: .up, offsets: [400, 310, 250, 110], header: 20, footer: 16, shifts: [90, 60, 140]),
              let done = stitcher.finish() else {
            suite.expect(false, "\(name): the stitcher built a picture")
            return
        }
        // Header from the LAST picture, page rows (110 + 20)..<(400 + 200 - 16), footer from the FIRST.
        let start = 110 + 20, end = 400 + sh - 16
        var expected = headerRows(width: sw, rows: 20)
        expected += rgbPageRows(width: sw, start: start, rows: end - start)
        expected += footerRows(width: sw, rows: 16)
        suite.expect(done.height == 20 + (end - start) + 16, "\(name): height \(20 + (end - start) + 16): got \(done.height)")
        suite.expect(done.bytes == expected, "\(name): the page read top to bottom, with each band once")
    }

    private static func testStitchPlain(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testNoBandsInBothDirections"
        guard let (down, _) = stitch(direction: .down, offsets: [10, 80, 190], header: 0, footer: 0, shifts: [70, 110]),
              let downDone = down.finish(),
              let (up, _) = stitch(direction: .up, offsets: [190, 80, 10], header: 0, footer: 0, shifts: [110, 70]),
              let upDone = up.finish() else {
            suite.expect(false, "\(name): both stitchers built a picture")
            return
        }
        suite.expect(downDone.bytes == rgbPageRows(width: sw, start: 10, rows: 190 + sh - 10), "\(name): down is the page from 10 to 390")
        suite.expect(upDone.bytes == rgbPageRows(width: sw, start: 10, rows: 190 + sh - 10), "\(name): up is the same page")
        // One picture, no step: handed back as it was.
        let single = rgbWindow(width: sw, height: sh, offset: 5)
        let alone = LuskoScrollStitcher(first: single, direction: .down, heightCap: 20_000)
        suite.expect(alone?.finish() == single, "\(name): a capture with no step is the first picture")
        suite.expect(alone?.height == sh, "\(name): and has its height")
    }

    private static func testHeightCap(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testTheCapCutsTheLastStripExactly"
        // The smallest cap is 2000 rows: a 100-row picture and steps of 60 rows get there on step 32.
        var stitcher = LuskoScrollStitcher(first: rgbWindow(width: 16, height: 100, offset: 0), direction: .down, heightCap: 2_000)!
        suite.expect(stitcher.rowLimit == 2_000, "\(name): the limit is the cap: got \(stitcher.rowLimit)")
        var offset = 0
        var stop: LuskoScrollStop?
        var steps = 0
        while stop == nil, steps < 100 {
            offset += 60
            let frame = rgbWindow(width: 16, height: 100, offset: offset)
            guard case .success(let result) = stitcher.advance(current: frame, shift: 60, bands: .none) else {
                suite.expect(false, "\(name): an advance was refused")
                return
            }
            stop = result
            steps += 1
        }
        suite.expect(stop == .heightCap, "\(name): stopped by the cap: got \(String(describing: stop))")
        suite.expect(stitcher.height == 2_000, "\(name): exactly the cap: got \(stitcher.height)")
        let done = stitcher.finish()
        suite.expect(done?.height == 2_000, "\(name): the finished picture has the cap's rows: got \(String(describing: done?.height))")
        // 100 first + 60 per step: 2000 = 100 + 31 * 60 + 40, so the 32nd step is cut to 40 rows.
        suite.expect(steps == 32, "\(name): after 32 steps, the last cut short: got \(steps)")
        var expected = [UInt8]()
        for y in 0..<2_000 { for x in 0..<16 { let (r, g, b) = rgbPixel(x, y); expected += [r, g, b, 255] } }
        suite.expect(done?.bytes == expected, "\(name): the kept rows are the first 2000 rows of the page, in order")
        let again = stitcher.advance(current: rgbWindow(width: 16, height: 100, offset: offset + 60), shift: 60, bands: .none)
        suite.expect(again == .failure(.alreadyStopped), "\(name): nothing is added after a stop: got \(again)")
        // Going up cuts the OTHER end of the strip.
        var up = LuskoScrollStitcher(first: rgbWindow(width: 16, height: 100, offset: 5_000), direction: .up, heightCap: 2_000)!
        var upOffset = 5_000
        var upStop: LuskoScrollStop?
        while upStop == nil {
            upOffset -= 60
            guard case .success(let r) = up.advance(current: rgbWindow(width: 16, height: 100, offset: upOffset), shift: 60, bands: .none) else { break }
            upStop = r
        }
        suite.expect(upStop == .heightCap && up.height == 2_000, "\(name): up stops at the cap too: got \(up.height)")
        var upExpected = [UInt8]()
        for y in (5_100 - 2_000)..<5_100 { for x in 0..<16 { let (r, g, b) = rgbPixel(x, y); upExpected += [r, g, b, 255] } }
        suite.expect(up.finish()?.bytes == upExpected, "\(name): up keeps the rows nearest where it started")

        // A step that lands exactly on the cap is the last one, with nothing cut: 100 + 38 * 50 = 2000.
        var exact = LuskoScrollStitcher(first: rgbWindow(width: 16, height: 100, offset: 0), direction: .down, heightCap: 2_000)!
        var exactSteps = 0
        var exactStop: LuskoScrollStop?
        while exactStop == nil, exactSteps < 100 {
            exactSteps += 1
            guard case .success(let r) = exact.advance(current: rgbWindow(width: 16, height: 100, offset: 50 * exactSteps),
                                                       shift: 50, bands: .none) else { break }
            exactStop = r
        }
        suite.expect(exactStop == .heightCap && exactSteps == 38 && exact.height == 2_000,
                     "\(name): a step that fills the cap exactly stops there: got step \(exactSteps), height \(exact.height)")

        // With fixed bands the header and footer count toward the cap: 2000 rows in all.
        var banded = LuskoScrollStitcher(first: rgbWindow(width: 16, height: 100, offset: 0, header: 10, footer: 8),
                                         direction: .down, heightCap: 2_000)!
        var bandedSteps = 0
        var bandedStop: LuskoScrollStop?
        while bandedStop == nil, bandedSteps < 100 {
            bandedSteps += 1
            guard case .success(let r) = banded.advance(
                current: rgbWindow(width: 16, height: 100, offset: 40 * bandedSteps, header: 10, footer: 8),
                shift: 40, bands: LuskoFixedBands(header: 10, footer: 8)) else { break }
            bandedStop = r
        }
        suite.expect(bandedStop == .heightCap && banded.height == 2_000 && bandedSteps == 48,
                     "\(name): banded: 100 + 47 * 40 + 20 cut = 2000 on step 48: got step \(bandedSteps), height \(banded.height)")
        var bandedExpected = headerRows(width: 16, rows: 10)
        bandedExpected += rgbPageRows(width: 16, start: 10, rows: 2_000 - 18)
        bandedExpected += footerRows(width: 16, rows: 8)
        suite.expect(banded.finish()?.bytes == bandedExpected, "\(name): banded: header once, 1982 page rows, footer once")
    }

    private static func testPixelLimit(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testThePixelLimitBindsBeforeACapThatIsTooTall"
        // 16 columns, a pixel limit of 16 * 300 = 4800: no more than 300 rows whatever the cap says.
        guard var stitcher = LuskoScrollStitcher(first: rgbWindow(width: 16, height: 100, offset: 0), direction: .down,
                                                 heightCap: 200_000, pixelLimit: 4_800) else {
            suite.expect(false, "\(name): built")
            return
        }
        suite.expect(stitcher.rowLimit == 300, "\(name): 4800 / 16 = 300 rows: got \(stitcher.rowLimit)")
        var stop: LuskoScrollStop?
        var offset = 0
        while stop == nil {
            offset += 80
            guard case .success(let r) = stitcher.advance(current: rgbWindow(width: 16, height: 100, offset: offset), shift: 80, bands: .none) else { break }
            stop = r
        }
        suite.expect(stop == .pixelLimit, "\(name): the pixel limit, not the cap, stopped it: got \(String(describing: stop))")
        suite.expect(stitcher.height == 300, "\(name): 300 rows: got \(stitcher.height)")
        suite.expect((stitcher.finish()?.width ?? 0) * (stitcher.finish()?.height ?? 0) <= 4_800, "\(name): never past the pixel limit")
    }

    private static func testCapBelowFrame(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testACapBelowOnePictureStillGivesThatPicture"
        // A 2500-row picture with the smallest cap (2000): the picture still comes back whole.
        var stitcher = LuskoScrollStitcher(first: rgbWindow(width: 4, height: 2_500, offset: 0), direction: .down, heightCap: 2_000)!
        suite.expect(stitcher.rowLimit == 2_500, "\(name): the limit is never below one picture: got \(stitcher.rowLimit)")
        let result = stitcher.advance(current: rgbWindow(width: 4, height: 2_500, offset: 600), shift: 600, bands: .none)
        suite.expect(result == .success(.heightCap), "\(name): the first step is already over: got \(result)")
        suite.expect(stitcher.height == 2_500, "\(name): and adds nothing: got \(stitcher.height)")
        suite.expect(LuskoScrollLimits.clampedHeightCap(1) == 2_000 && LuskoScrollLimits.clampedHeightCap(9_000_000) == 200_000,
                     "\(name): the cap clamps to 2000...200000")
        suite.expect(LuskoScrollLimits.clampedHeightCap(Int.max) == 200_000 && LuskoScrollLimits.clampedHeightCap(Int.min) == 2_000,
                     "\(name): and survives the extremes")
    }

    private static func testRefusals(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testRefusalsAreNamedAndHappenBeforeAnyCopy"
        let first = rgbWindow(width: 32, height: 100, offset: 0)
        var stitcher = LuskoScrollStitcher(first: first, direction: .down, heightCap: 20_000)!
        let ok = rgbWindow(width: 32, height: 100, offset: 30)
        suite.expect(stitcher.advance(current: rgbWindow(width: 30, height: 100, offset: 30), shift: 30, bands: .none)
                        == .failure(.sizeMismatch), "\(name): a different width")
        suite.expect(stitcher.advance(current: rgbWindow(width: 32, height: 90, offset: 30), shift: 30, bands: .none)
                        == .failure(.sizeMismatch), "\(name): a different height")
        suite.expect(stitcher.advance(current: ok, shift: 0, bands: .none) == .failure(.badShift), "\(name): shift 0")
        suite.expect(stitcher.advance(current: ok, shift: -5, bands: .none) == .failure(.badShift), "\(name): negative shift")
        suite.expect(stitcher.advance(current: ok, shift: 100, bands: .none) == .failure(.badShift), "\(name): the whole picture")
        suite.expect(stitcher.advance(current: ok, shift: 90, bands: LuskoFixedBands(header: 10, footer: 0)) == .failure(.badShift),
                     "\(name): as much as the moving part")
        suite.expect(stitcher.advance(current: ok, shift: 30, bands: LuskoFixedBands(header: 60, footer: 40)) == .failure(.badBands),
                     "\(name): bands that fill the picture")
        suite.expect(stitcher.advance(current: ok, shift: 30, bands: LuskoFixedBands(header: -1, footer: 0)) == .failure(.badBands),
                     "\(name): a negative band")
        suite.expect(stitcher.advance(current: ok, shift: Int.max, bands: .none) == .failure(.badShift), "\(name): Int.max")
        suite.expect(stitcher.height == 100, "\(name): nothing was added by any of them: got \(stitcher.height)")
        suite.expect(stitcher.advance(current: ok, shift: 30, bands: .none) == .success(nil), "\(name): and a good step still works")
        suite.expect(stitcher.advance(current: rgbWindow(width: 32, height: 100, offset: 60), shift: 30,
                                      bands: LuskoFixedBands(header: 10, footer: 5)) == .success(nil),
                     "\(name): bands are fixed by the first good step; later ones are ignored")
        suite.expect(stitcher.bands == LuskoFixedBands(), "\(name): and stay as they were")
        suite.expect(LuskoScrollStitcher(first: rgbWindow(width: 32, height: 20, offset: 0), direction: .down, heightCap: 20_000) == nil,
                     "\(name): a picture under 48 rows is not scrollable")
    }

    private static func testRowLimit(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testRowLimitArithmeticIsChecked"
        suite.expect(LuskoScrollLimits.rowLimit(width: 4_000, frameHeight: 100, heightCap: 200_000) == 20_000,
                     "\(name): 80 million / 4000 = 20000")
        suite.expect(LuskoScrollLimits.rowLimit(width: 1_000, frameHeight: 100, heightCap: 30_000) == 30_000,
                     "\(name): the cap when it is lower")
        suite.expect(LuskoScrollLimits.rowLimit(width: 1_000, frameHeight: 100, heightCap: 200_000) == 80_000,
                     "\(name): the pixel limit when it is lower")
        suite.expect(LuskoScrollLimits.rowLimit(width: 1, frameHeight: 100, heightCap: Int.max) == 200_000,
                     "\(name): never past the cap's own maximum")
        suite.expect(LuskoScrollLimits.rowLimit(width: 0, frameHeight: 100, heightCap: 5_000) == 100, "\(name): zero width")
        suite.expect(LuskoScrollLimits.rowLimit(width: 100_000_000, frameHeight: 100, heightCap: 5_000) == 100,
                     "\(name): a row wider than the whole pixel limit: one picture")
        suite.expect(LuskoScrollLimits.rowLimit(width: 10, frameHeight: 100, heightCap: 5_000, pixelLimit: 0) == 100,
                     "\(name): no pixel budget")
    }

    private static func testTrim(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testTransparentEdgesAreTrimmedOnlyWhenFullyClear"
        // 6 x 5: the top row and the left column fully transparent, one interior pixel transparent.
        let framed = LuskoRGBAFrame(width: 6, height: 5) { _, _ in (10, 20, 30) }!
        var bytes = framed.bytes
        for x in 0..<6 { bytes[(0 * 6 + x) * 4 + 3] = 0 }
        for y in 0..<5 { bytes[(y * 6 + 0) * 4 + 3] = 0 }
        bytes[(2 * 6 + 3) * 4 + 3] = 0
        let padded = LuskoRGBAFrame(width: 6, height: 5, bytes: bytes)!
        let trimmed = padded.trimmingTransparentEdges()
        suite.expect(trimmed?.width == 5 && trimmed?.height == 4, "\(name): 5 x 4 remains: got \(String(describing: trimmed?.width)) x \(String(describing: trimmed?.height))")
        suite.expect(trimmed?.bytes[((1 * 5) + 2) * 4 + 3] == 0, "\(name): the interior transparent pixel stays")
        suite.expect(framed.trimmingTransparentEdges() == framed, "\(name): an opaque picture is untouched")
        let clear = LuskoRGBAFrame(width: 4, height: 4, bytes: [UInt8](repeating: 0, count: 64))!
        suite.expect(clear.trimmingTransparentEdges() == nil, "\(name): a fully clear picture has nothing")
        var bottomRight = framed.bytes
        for x in 0..<6 { bottomRight[(4 * 6 + x) * 4 + 3] = 0 }
        for y in 0..<5 { bottomRight[(y * 6 + 5) * 4 + 3] = 0 }
        let trimmed2 = LuskoRGBAFrame(width: 6, height: 5, bytes: bottomRight)!.trimmingTransparentEdges()
        suite.expect(trimmed2?.width == 5 && trimmed2?.height == 4, "\(name): the bottom row and right column too")
    }

    private static func testLuma(_ suite: TestSuite) {
        let name = "ScrollStitcherTests.testLumaUsesIntegerRec601Weights"
        let f = LuskoRGBAFrame(width: 4, height: 1, bytes: [255, 255, 255, 255, 255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255])!
        let luma = f.luma?.pixels ?? []
        // (77*255 + 150*255 + 29*255) >> 8 = 65280 >> 8 = 255; red 19635 >> 8 = 76; green 38250 >> 8 = 149; blue 7395 >> 8 = 28
        suite.expect(luma == [255, 76, 149, 28], "\(name): white, red, green, blue: got \(luma)")
    }

    // MARK: Policy

    private static func testStepSize(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testStepSizeStartsSmallThenFollowsTheMeasuredRate"
        var calibration = LuskoScrollCalibration()
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: calibration, boost: 0, shrink: 0) == 75,
                     "\(name): the first step is 15 percent of 1000 px at 2 px per point: 75 points")
        calibration.observe(points: 75, shift: 150)
        suite.expect(calibration.pixelsPerPoint == 2, "\(name): 150 px for 75 points is 2 px per point")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: calibration, boost: 0, shrink: 0) == 350,
                     "\(name): then 70 percent: 700 px = 350 points")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: calibration, boost: 1, shrink: 0) == 400,
                     "\(name): one nudge doubles but never past 80 percent: 800 px = 400 points")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: calibration, boost: 0, shrink: 1) == 175,
                     "\(name): a lost page halves it")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: calibration, boost: 0, shrink: 99) >= 1,
                     "\(name): never under one point")
        // A page that moves 3 px per point (acceleration): the step shrinks to match.
        var fast = LuskoScrollCalibration()
        fast.observe(points: 50, shift: 150)
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 2, calibration: fast, boost: 0, shrink: 0) == 234,
                     "\(name): 700 px at 3 px per point = 234 points (rounded up)")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 100_000_000, scale: 2, calibration: calibration, boost: 0, shrink: 0) == 4_000,
                     "\(name): never more than 4000 points in one step")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 0, scale: 2, calibration: calibration, boost: 0, shrink: 0) == 1
                        && LuskoAutoScrollPolicy.points(bandHeightPixels: 500, scale: .nan, calibration: calibration, boost: 0, shrink: 0) == 1
                        && LuskoAutoScrollPolicy.points(bandHeightPixels: 500, scale: 0, calibration: calibration, boost: 0, shrink: 0) == 1,
                     "\(name): nonsense gives one point, not a trap")
        suite.expect(LuskoAutoScrollPolicy.points(bandHeightPixels: 1_000, scale: 1, calibration: LuskoScrollCalibration(), boost: 0, shrink: 0) == 150,
                     "\(name): at 1x the first step is 150 points")
    }

    private static func testCalibration(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testCalibrationAveragesAndIgnoresNonsense"
        var c = LuskoScrollCalibration()
        c.observe(points: 100, shift: 200)
        c.observe(points: 100, shift: 400)
        suite.expect(c.pixelsPerPoint == 3, "\(name): the mean of 2 and 4: got \(String(describing: c.pixelsPerPoint))")
        c.observe(points: 0, shift: 100)
        c.observe(points: 10, shift: 0)
        c.observe(points: 10, shift: -5)
        c.observe(points: 1, shift: 1_000)
        c.observe(points: 1_000, shift: 1)
        suite.expect(c.pixelsPerPoint == 3, "\(name): zero, negative and implausible steps change nothing")
        suite.expect(c.expectedShift(points: 100) == 300, "\(name): 100 points = 300 px")
        suite.expect(LuskoScrollCalibration().expectedShift(points: 100) == nil, "\(name): nothing learned, nothing expected")
        suite.expect(c.expectedShift(points: 0) == nil, "\(name): no points")
    }

    private static func testChunks(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testWheelChunksSumToTheStepAndSignFollowsDirection"
        suite.expect(LuskoScrollWheel.chunks(points: 100, direction: .down) == [-40, -40, -20], "\(name): 100 down")
        suite.expect(LuskoScrollWheel.chunks(points: 100, direction: .up) == [40, 40, 20], "\(name): 100 up")
        suite.expect(LuskoScrollWheel.chunks(points: 40, direction: .down) == [-40], "\(name): exactly one event")
        suite.expect(LuskoScrollWheel.chunks(points: 41, direction: .down) == [-40, -1], "\(name): 41")
        suite.expect(LuskoScrollWheel.chunks(points: 1, direction: .up) == [1], "\(name): 1")
        suite.expect(LuskoScrollWheel.chunks(points: 0, direction: .down).isEmpty && LuskoScrollWheel.chunks(points: -5, direction: .up).isEmpty,
                     "\(name): nothing for zero or negative")
        let big = LuskoScrollWheel.chunks(points: 4_000, direction: .down)
        suite.expect(big.count == 100 && big.reduce(0, { $0 + Int($1) }) == -4_000, "\(name): 4000 is 100 events summing to -4000")
        let huge = LuskoScrollWheel.chunks(points: 2_000_000, direction: .up)
        suite.expect(huge.reduce(0, { $0 + Int($1) }) == 2_000_000 && huge.allSatisfy { abs(Int($0)) <= 40 },
                     "\(name): a huge step is still small events")
    }

    private static func testEventPoint(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testEventPointFlipsCocoaToQuartz"
        let p = LuskoScrollGeometry.eventPoint(anchor: CGRect(x: 100, y: 200, width: 400, height: 300), primaryScreenHeight: 1_000)
        suite.expect(p == CGPoint(x: 300, y: 650), "\(name): midX 300; midY 350 flips to 1000 - 350 = 650: got \(String(describing: p))")
        let above = LuskoScrollGeometry.eventPoint(anchor: CGRect(x: -500, y: 900, width: 200, height: 400), primaryScreenHeight: 1_000)
        suite.expect(above == CGPoint(x: -400, y: -100), "\(name): a display above the primary has negative y: got \(String(describing: above))")
        suite.expect(LuskoScrollGeometry.eventPoint(anchor: .zero, primaryScreenHeight: 1_000) == nil, "\(name): empty")
        suite.expect(LuskoScrollGeometry.eventPoint(anchor: CGRect(x: 0, y: 0, width: 10, height: 10), primaryScreenHeight: 0) == nil,
                     "\(name): no screen")
        suite.expect(LuskoScrollGeometry.eventPoint(anchor: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), primaryScreenHeight: 100) == nil,
                     "\(name): NaN")
        suite.expect(LuskoScrollGeometry.eventPoint(anchor: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10), primaryScreenHeight: 100) == nil,
                     "\(name): infinity")
    }

    private static func testPointer(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testPointerMovedHasATolerance"
        let parked = CGPoint(x: 100, y: 100)
        suite.expect(!LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: 100, y: 100)), "\(name): not moved")
        suite.expect(!LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: 112, y: 120)), "\(name): 23.3 points is within 24")
        suite.expect(LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: 100, y: 125)), "\(name): 25 points is a move")
        suite.expect(!LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: 100, y: 124)), "\(name): 24 exactly is not")
        suite.expect(LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: CGFloat.nan, y: 0)), "\(name): NaN counts as moved")
        suite.expect(LuskoScrollGeometry.pointerMoved(parked: parked, now: CGPoint(x: 100, y: 100), tolerance: -1), "\(name): a negative tolerance")
    }

    private static func testEndOfContent(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testTheEndNeedsTwoNudgesThatMoveNothing"
        var m = LuskoAutoScrollMachine()
        suite.expect(m.consume(.moved(shift: 300, points: 150)) == .scroll(backtrack: 0), "\(name): a move goes on")
        suite.expect(m.consume(.unchanged) == .scroll(backtrack: 0), "\(name): one nothing is a nudge, not the end")
        suite.expect(m.boost == 1, "\(name): the nudge is bigger: boost 1, got \(m.boost)")
        suite.expect(m.consume(.unchanged) == .stop(.endOfContent), "\(name): two in a row are the end")
        var other = LuskoAutoScrollMachine()
        _ = other.consume(.moved(shift: 300, points: 150))
        _ = other.consume(.unchanged)
        _ = other.consume(.moved(shift: 250, points: 300))
        suite.expect(other.boost == 0, "\(name): a move resets the nudge")
        suite.expect(other.consume(.unchanged) == .scroll(backtrack: 0), "\(name): and the count: one nothing again is not the end")
        suite.expect(LuskoScrollOutcome.kind(for: .endOfContent, progressed: true) == .success, "\(name): the end is a success")
    }

    private static func testIgnored(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testAnAppThatIgnoresScrollingFailsAfterThreeAttempts"
        var m = LuskoAutoScrollMachine()
        suite.expect(m.consume(.unchanged) == .scroll(backtrack: 0), "\(name): first attempt")
        suite.expect(m.consume(.unchanged) == .scroll(backtrack: 0), "\(name): second attempt")
        suite.expect(m.boost == 2, "\(name): each attempt asks for more: got \(m.boost)")
        suite.expect(m.consume(.unchanged) == .stop(.scrollIgnored), "\(name): the third is the verdict")
        suite.expect(!m.progressed, "\(name): nothing moved")
        suite.expect(LuskoScrollOutcome.kind(for: .scrollIgnored, progressed: false) == .failed, "\(name): a failure")
        suite.expect(LuskoScrollStrings.message(for: .scrollIgnored, progressed: false)?.contains("ignore scrolling") == true,
                     "\(name): and says what to suspect")
    }

    private static func testLost(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testLosingThePageBacktracksThenGivesUp"
        var m = LuskoAutoScrollMachine()
        _ = m.nextPoints(bandHeightPixels: 1_000, scale: 2)
        _ = m.consume(.moved(shift: 150, points: 75))
        let big = m.nextPoints(bandHeightPixels: 1_000, scale: 2)
        suite.expect(big == 350, "\(name): the second step is 350 points: got \(big)")
        suite.expect(m.consume(.lost) == .scroll(backtrack: 350), "\(name): lost once: go back the 350 points just taken")
        let smaller = m.nextPoints(bandHeightPixels: 1_000, scale: 2)
        suite.expect(smaller == 175, "\(name): and try half: got \(smaller)")
        suite.expect(m.consume(.lost) == .scroll(backtrack: 175), "\(name): lost twice: back 175")
        suite.expect(m.consume(.lost) == .stop(.lostTrack), "\(name): the third time is the end")
        suite.expect(LuskoScrollOutcome.kind(for: .lostTrack, progressed: true) == .partial, "\(name): kept as partial when something was captured")
        suite.expect(LuskoScrollOutcome.kind(for: .lostTrack, progressed: false) == .failed, "\(name): a failure when nothing was")
        var recovered = LuskoAutoScrollMachine()
        _ = recovered.nextPoints(bandHeightPixels: 1_000, scale: 2)
        _ = recovered.consume(.lost)
        _ = recovered.consume(.lost)
        _ = recovered.consume(.moved(shift: 100, points: 40))
        suite.expect(recovered.consume(.lost) == .scroll(backtrack: recovered.lastPoints), "\(name): a good step resets the count")
    }

    private static func testUnsettled(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testChangingContentStopsAfterTwoUnsettledSteps"
        var m = LuskoAutoScrollMachine()
        suite.expect(m.consume(.unsettled) == .scroll(backtrack: 0), "\(name): once is tried again")
        suite.expect(m.consume(.unsettled) == .stop(.contentChanging), "\(name): twice is a video")
        var other = LuskoAutoScrollMachine()
        _ = other.consume(.unsettled)
        _ = other.consume(.moved(shift: 10, points: 5))
        suite.expect(other.consume(.unsettled) == .scroll(backtrack: 0), "\(name): a move resets the count")
        suite.expect(LuskoScrollOutcome.kind(for: .contentChanging, progressed: true) == .partial, "\(name): partial")
    }

    private static func testPrecheck(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testPrecheckOrderAndLimits"
        func check(cancelled: Bool = false, ax: Bool = true, moved: Bool = false, done: Bool = false,
                   elapsed: TimeInterval = 1, frames: Int = 1) -> LuskoScrollEnd? {
            LuskoAutoScrollMachine.precheck(cancelled: cancelled, accessibilityGranted: ax, pointerMoved: moved,
                                            doneRequested: done, elapsed: elapsed, frames: frames)
        }
        suite.expect(check() == nil, "\(name): nothing wrong")
        suite.expect(check(cancelled: true, ax: false, moved: true, done: true, elapsed: 999, frames: 999) == .cancelled, "\(name): cancel beats everything")
        suite.expect(check(ax: false, moved: true, done: true, elapsed: 999, frames: 999) == .accessibilityLost, "\(name): then Accessibility")
        suite.expect(check(moved: true, done: true, elapsed: 999, frames: 999) == .pointerMoved, "\(name): then the pointer")
        suite.expect(check(done: true, elapsed: 999, frames: 999) == .userDone, "\(name): then Done")
        suite.expect(check(elapsed: 999, frames: 999) == .timeLimit, "\(name): then time")
        suite.expect(check(frames: 999) == .frameLimit, "\(name): then pictures")
        suite.expect(check(elapsed: 179.9) == nil && check(elapsed: 180) == .timeLimit, "\(name): the limit is 180 seconds")
        suite.expect(check(frames: 511) == nil && check(frames: 512) == .frameLimit, "\(name): the limit is 512 pictures")
        suite.expect(check(elapsed: .nan) == .timeLimit, "\(name): a clock that is NaN stops the run")
    }

    private static func testOutcome(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testOutcomeMappingAndMessages"
        let all: [LuskoScrollEnd] = [.endOfContent, .heightCap, .pixelLimit, .userDone, .cancelled, .lostTrack, .contentChanging,
                                     .pointerMoved, .timeLimit, .frameLimit, .accessibilityLost, .scrollIgnored]
        let wantedWith: [LuskoScrollResultKind] = [.success, .limited, .limited, .success, .cancelled, .partial, .partial,
                                                   .partial, .partial, .partial, .partial, .failed]
        let wantedWithout: [LuskoScrollResultKind] = [.success, .limited, .limited, .success, .cancelled, .failed, .failed,
                                                      .failed, .failed, .failed, .failed, .failed]
        for (i, end) in all.enumerated() {
            suite.expect(LuskoScrollOutcome.kind(for: end, progressed: true) == wantedWith[i], "\(name): \(end) with progress is \(wantedWith[i])")
            suite.expect(LuskoScrollOutcome.kind(for: end, progressed: false) == wantedWithout[i], "\(name): \(end) without is \(wantedWithout[i])")
            let message = LuskoScrollStrings.message(for: end, progressed: true)
            let quiet = end == .endOfContent || end == .userDone || end == .cancelled
            suite.expect((message == nil) == quiet, "\(name): \(end) \(quiet ? "says nothing" : "says why it stopped")")
            if let message { suite.expect(!message.contains("\n") && message.count < 110, "\(name): \(end) is one short line") }
        }
        suite.expect(LuskoScrollStrings.message(for: .pointerMoved, progressed: true)?.contains("kept") == true
                        && LuskoScrollStrings.message(for: .pointerMoved, progressed: false)?.contains("kept") == false,
                     "\(name): only says kept when something was")
    }

    private static func testRequest(_ suite: TestSuite) {
        let name = "AutoScrollPolicyTests.testRequestResolutionAndTheHook"
        let base = LuskoScrollSettings(automatic: true, reverse: false, heightCap: 20_000)
        suite.expect(LuskoScrollRequest().resolved(over: base) == base, "\(name): an empty request changes nothing")
        suite.expect(LuskoScrollRequest().isEmpty && !LuskoScrollRequest(reverse: true).isEmpty, "\(name): emptiness")
        var up = LuskoScrollRequest(); up.reverse = true
        suite.expect(up.resolved(over: base).direction == .up, "\(name): reverse true scrolls up")
        let manual = LuskoScrollSettings(automatic: false, reverse: false, heightCap: 20_000)
        suite.expect(up.resolved(over: manual).automatic, "\(name): reverse forces automatic on")
        suite.expect(LuskoScrollRequest(automatic: false).resolved(over: base).automatic == false, "\(name): automatic false is honoured")
        suite.expect(LuskoScrollRequest(heightCap: 50_000).resolved(over: base).heightCap == 50_000, "\(name): a cap")
        suite.expect(LuskoScrollRequest(heightCap: 1).resolved(over: base).heightCap == 2_000
                        && LuskoScrollRequest(heightCap: 9_999_999).resolved(over: base).heightCap == 200_000, "\(name): clamped")
        suite.expect(LuskoScrollSettings().direction == .down && LuskoScrollSettings().automatic && LuskoScrollSettings().heightCap == 20_000,
                     "\(name): defaults are automatic, down, 20000")
        LuskoScrollHook.request = LuskoScrollRequest(reverse: true)
        suite.expect(LuskoScrollHook.takeRequest() == LuskoScrollRequest(reverse: true), "\(name): the hook gives the request")
        suite.expect(LuskoScrollHook.takeRequest() == nil, "\(name): once")
        LuskoScrollHook.notice = "Stopped at the height limit."
        suite.expect(LuskoScrollHook.takeNotice() == "Stopped at the height limit.", "\(name): the notice is handed over")
        suite.expect(LuskoScrollHook.takeNotice() == nil, "\(name): once")
    }

    // MARK: Config and command

    private static func testConfig(_ suite: TestSuite) {
        let name = "ScrollConfigTests.testDefaultsRoundTripClampAndWrongTypes"
        let fresh = LuskoCapturePlusConfig(json: nil)
        suite.expect(fresh.scrolling == LuskoScrollSettings(), "\(name): defaults")
        var config = LuskoCapturePlusConfig()
        config.scrolling = LuskoScrollSettings(automatic: false, reverse: true, heightCap: 50_000)
        let back = LuskoCapturePlusConfig(json: config.json)
        suite.expect(back.scrolling == LuskoScrollSettings(automatic: false, reverse: true, heightCap: 50_000), "\(name): round trip")
        let object = config.json.objectValue ?? [:]
        suite.expect(object["autoScroll"] == .bool(false) && object["scrollReverse"] == .bool(true) && object["scrollHeightCap"] == .int(50_000),
                     "\(name): the keys on disk: got \(object["autoScroll"] as Any), \(object["scrollReverse"] as Any), \(object["scrollHeightCap"] as Any)")
        suite.expect(back.extras["autoScroll"] == nil, "\(name): known keys are not kept as extras")
        let clamped = LuskoCapturePlusConfig(json: .object(["scrollHeightCap": .int(5_000_000)]))
        suite.expect(clamped.scrolling.heightCap == 200_000, "\(name): clamped high")
        suite.expect(clamped.problems(resolves: { _ in true }).contains { $0.scope == "capturePlus.scrollHeightCap" },
                     "\(name): and reported")
        let low = LuskoCapturePlusConfig(json: .object(["scrollHeightCap": .int(10)]))
        suite.expect(low.scrolling.heightCap == 2_000, "\(name): clamped low")
        let wrong = LuskoCapturePlusConfig(json: .object(["autoScroll": .string("yes"), "scrollReverse": .int(1), "scrollHeightCap": .string("tall")]))
        suite.expect(wrong.scrolling == LuskoScrollSettings(), "\(name): wrong types fall back to defaults")
        let scopes = wrong.problems(resolves: { _ in true }).map(\.scope)
        for key in ["autoScroll", "scrollReverse", "scrollHeightCap"] {
            suite.expect(scopes.contains("capturePlus.\(key)"), "\(name): \(key) wrong type is reported: got \(scopes)")
        }
        let fractional = LuskoCapturePlusConfig(json: .object(["scrollHeightCap": .double(20_000.5)]))
        suite.expect(fractional.scrolling.heightCap == 20_000 && fractional.problems(resolves: { _ in true }).contains { $0.scope == "capturePlus.scrollHeightCap" },
                     "\(name): a fractional cap is a wrong type")
        let huge = LuskoCapturePlusConfig(json: .object(["scrollHeightCap": .double(1e30)]))
        suite.expect(huge.scrolling.heightCap == 20_000, "\(name): a number past Int does not trap")
    }

    private static func testCommand(_ suite: TestSuite) {
        let name = "ScrollCommandTests.testScrollOptionsApplyOnlyToScrollingAndAreValidated"
        let config = LuskoCapturePlusConfig()
        func plan(_ kind: LuskoCaptureKind, _ scroll: LuskoScrollRequest?) -> Result<LuskoCapturePlan, LuskoCommandError> {
            LuskoCaptureCommand.plan(kind: kind, delay: nil, then: nil, destination: nil, windowID: nil, app: nil,
                                     title: nil, config: config, scroll: scroll)
        }
        if case .success(let p) = plan(.scrolling, LuskoScrollRequest(reverse: true, heightCap: 30_000)) {
            suite.expect(p.scroll == LuskoScrollRequest(reverse: true, heightCap: 30_000), "\(name): carried into the plan")
        } else { suite.expect(false, "\(name): reverse with a cap is a plan") }
        if case .success(let p) = plan(.scrolling, nil) { suite.expect(p.scroll == nil, "\(name): none asked, none planned") }
        if case .success(let p) = plan(.scrolling, LuskoScrollRequest()) { suite.expect(p.scroll == nil, "\(name): an empty request is none") }
        for kind in [LuskoCaptureKind.area, .fullScreen, .window, .repeatArea] {
            if case .failure(let e) = plan(kind, LuskoScrollRequest(reverse: true)) {
                suite.expect(e.message.contains("only apply to"), "\(name): \(kind) refuses it: got \(e.message)")
            } else { suite.expect(false, "\(name): \(kind) must refuse scroll options") }
        }
        for (cap, ok) in [(1_999, false), (2_000, true), (200_000, true), (200_001, false), (-5, false), (Int.max, false)] {
            let result = plan(.scrolling, LuskoScrollRequest(heightCap: cap))
            if case .success = result { suite.expect(ok, "\(name): cap \(cap) was accepted but should not be") }
            else { suite.expect(!ok, "\(name): cap \(cap) was refused but should be allowed") }
        }
        if case .failure(let e) = plan(.scrolling, LuskoScrollRequest(automatic: false, reverse: true)) {
            suite.expect(e.message.contains("Reverse needs automatic"), "\(name): reverse by hand is impossible: got \(e.message)")
        } else { suite.expect(false, "\(name): reverse with automatic false must fail") }
        if case .failure(let e) = plan(.scrolling, LuskoScrollRequest(automatic: false, heightCap: 5_000)) {
            suite.expect(e.message.contains("height cap needs automatic"), "\(name): a cap by hand is impossible: got \(e.message)")
        } else { suite.expect(false, "\(name): a cap with automatic false must fail") }
        if case .success = plan(.scrolling, LuskoScrollRequest(automatic: false)) {} else { suite.expect(false, "\(name): automatic false alone is fine") }
        // Through the front door, the gate still comes first.
        let gated = LuskoCaptureCommand.prepare(kind: .scrolling, installed: true, config: config, delay: nil, then: nil,
                                                destination: nil, windowID: nil, app: nil, title: nil,
                                                scroll: LuskoScrollRequest(reverse: true))
        if case .failure(let e) = gated { suite.expect(e.message.contains("Scripting is off"), "\(name): scripting off is said before anything else") }
        else { suite.expect(false, "\(name): scripting is off by default") }
        var on = config
        on.automation.enabled = true
        let open = LuskoCaptureCommand.prepare(kind: .scrolling, installed: true, config: on, delay: nil, then: nil,
                                               destination: nil, windowID: nil, app: nil, title: nil,
                                               scroll: LuskoScrollRequest(reverse: true))
        if case .success(let p) = open { suite.expect(p.scroll?.reverse == true, "\(name): and with scripting on the plan carries it") }
        else { suite.expect(false, "\(name): scripting on allows it") }
    }

    private static func testReplyNote(_ suite: TestSuite) {
        let name = "ScrollCommandTests.testCaptureReplyCarriesANoteOnlyWhenThereIsOne"
        var reply = LuskoCaptureReply.Captured(id: "x", kind: .scrolling, width: 10, height: 20, path: nil, link: nil, actions: [])
        suite.expect(LuskoCaptureReply.captured(reply) == "{\"actions\":[],\"height\":20,\"id\":\"x\",\"kind\":\"scrolling\",\"width\":10}",
                     "\(name): no note, no key: got \(LuskoCaptureReply.captured(reply))")
        reply.note = "Stopped at the height limit."
        suite.expect(LuskoCaptureReply.captured(reply) == "{\"actions\":[],\"height\":20,\"id\":\"x\",\"kind\":\"scrolling\",\"note\":\"Stopped at the height limit.\",\"width\":10}",
                     "\(name): a note sits between kind and width, keys sorted: got \(LuskoCaptureReply.captured(reply))")
        reply.note = String(repeating: "a", count: 400) + "\nsecond line"
        let long = LuskoCaptureReply.captured(reply)
        suite.expect(!long.contains("second line") && long.count < 400, "\(name): a long or multi-line note is cut to one short line: got \(long.count) characters")
    }

    // MARK: Pipeline

    /// A page scrolled in steps by the pure pieces together: the policy picks the
    /// wheel points, a stand-in "app" moves the window by points x its own rate
    /// (clamped to the ends of the page), the matcher reads each pair, the machine
    /// decides, the stitcher joins. This replicates the loop's logic, not the loop.
    private static func testPipeline(_ suite: TestSuite) {
        let name = "ScrollPipelineTests.testMatcherPolicyAndStitcherRebuildAPageScrolledInSteps"
        let pageHeight = 1_150
        let viewHeight = 240
        for (direction, header, footer) in [(LuskoScrollDirection.down, 0, 0), (.down, 22, 18), (.up, 0, 0), (.up, 22, 18)] {
            let maxOffset = pageHeight - viewHeight
            var offset = direction == .down ? 0 : maxOffset
            func frame() -> LuskoRGBAFrame { rgbWindow(width: 64, height: viewHeight, offset: offset, header: header, footer: footer) }
            let startOffset = offset
            var stitcher = LuskoScrollStitcher(first: frame(), direction: direction, heightCap: 200_000)!
            var reference = frame()
            var machine = LuskoAutoScrollMachine()
            var end: LuskoScrollEnd?
            var steps = 0
            var learnedEarly: Double?
            let rate = 1.5   // the app moves the page 1.5 px per wheel point
            while end == nil, steps < 60 {
                steps += 1
                let band = viewHeight - (stitcher.bands?.header ?? 0) - (stitcher.bands?.footer ?? 0)
                let points = machine.nextPoints(bandHeightPixels: band, scale: 2)
                let move = Int((Double(points) * rate).rounded())
                offset = direction == .down ? min(maxOffset, offset + move) : max(0, offset - move)
                let current = frame()
                let bands = stitcher.bands ?? LuskoScrollMatcher.detectBands(previous: reference.luma!, current: current.luma!)
                let match = LuskoScrollMatcher.estimate(previous: reference.luma!, current: current.luma!, direction: direction,
                                                        bands: bands, hint: machine.expectedShift, maxShift: band * 88 / 100)
                var decision: LuskoScrollDecision
                switch match {
                case .unchanged: decision = machine.consume(.unchanged)
                case .ambiguous, .unmatched: decision = machine.consume(.lost)
                case .advanced(let shift, _):
                    guard case .success = stitcher.advance(current: current, shift: shift, bands: bands) else {
                        suite.expect(false, "\(name): \(direction) \(header)/\(footer): the stitcher refused shift \(shift)")
                        return
                    }
                    reference = current
                    decision = machine.consume(.moved(shift: shift, points: points))
                    if steps == 3 { learnedEarly = machine.calibration.pixelsPerPoint }
                }
                if case .stop(let reason) = decision { end = reason }
            }
            let label = "\(direction) header \(header) footer \(footer)"
            suite.expect(end == .endOfContent, "\(name): \(label) ends at the end of the content: got \(String(describing: end)) after \(steps) steps")
            guard let done = stitcher.finish() else { suite.expect(false, "\(name): \(label) built nothing"); continue }
            // The page between the bands, whole; the header once and the footer once.
            let first = direction == .down ? header : 0 + header
            let lastOffset = direction == .down ? maxOffset : 0
            let pageStart = direction == .down ? startOffset + first : lastOffset + header
            let pageEnd = direction == .down ? lastOffset + viewHeight - footer : startOffset + viewHeight - footer
            var expected = headerRows(width: 64, rows: header)
            expected += rgbPageRows(width: 64, start: pageStart, rows: pageEnd - pageStart)
            expected += footerRows(width: 64, rows: footer)
            suite.expect(done.height == header + (pageEnd - pageStart) + footer, "\(name): \(label) height \(header + (pageEnd - pageStart) + footer): got \(done.height)")
            suite.expect(done.bytes == expected, "\(name): \(label) is the page byte for byte")
            suite.expect(learnedEarly.map { abs($0 - 1.5) < 0.2 } == true,
                         "\(name): \(label) learned the app's rate of 1.5 px per point by the third step: got \(String(describing: learnedEarly))")
        }
    }
}
