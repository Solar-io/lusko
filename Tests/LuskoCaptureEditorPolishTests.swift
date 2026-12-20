// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Capture+ editor polish: a fill for rectangles and ellipses, Shift-Return for a new
// line in text, and named tips on every icon (drawn by Lusko on macOS 27, where the
// system tooltip is off).
//
// The fill and the multi-line text are checked as real pixels through the editor's own
// exporter, which the canvas draws with too. The tip's placement and the Return rule are
// checked as numbers. The text view and the tip panel themselves are app-only.
//
// Every expectation is a hard-coded value worked out by hand, never read back from the
// constant it pins. Run with `./build.sh --test-suite=lusko-capture-plus`.

import AppKit
import CoreGraphics
import Foundation

enum LuskoCaptureEditorPolishTests {
    typealias Annotation = ScreenshotSupport.Annotation

    static func run(_ suite: TestSuite) {
        suite.run("ShapeFillTests.testOnlyRectangleAndEllipseTakeAFill") { testTakesFill(suite) }
        suite.run("ShapeFillTests.testOpacitySnapsToTheOfferedStepsAndColorReadsNone") { testSanitizers(suite) }
        suite.run("ShapeFillTests.testNoFillIsTheRememberedDefault") { testDefaults(suite) }
        suite.run("ShapeFillTests.testPickedShapeReportsItsFill") { testSelectionStyle(suite) }
        suite.run("ShapeFillTests.testFilledRectanglePaintsItsInsideUnderTheBorder") { testRectFillPixels(suite) }
        suite.run("ShapeFillTests.testUnfilledShapesStayEmpty") { testNoFillPixels(suite) }
        suite.run("ShapeFillTests.testHalfOpacityLetsTheImageThrough") { testHalfOpacityPixels(suite) }
        suite.run("ShapeFillTests.testEllipseFillStaysInsideTheEllipse") { testEllipseFillPixels(suite) }
        suite.run("ShapeFillTests.testFillSurvivesCopyAndPaste") { testClipboardKeepsFill(suite) }
        suite.run("TextNewlineTests.testShiftReturnIsANewLineAndReturnFinishes") { testReturnRule(suite) }
        suite.run("TextNewlineTests.testTwoLinesMeasureTwiceAsTall") { testTwoLineBounds(suite) }
        suite.run("TextNewlineTests.testTypingBoxHugsTheTextAndMakesRoomForTheCaret") { testTypingBox(suite) }
        suite.run("TextNewlineTests.testSecondLineIsDrawnInTheExport") { testTwoLinePixels(suite) }
        suite.run("HoverTipTests.testTipSitsCenteredBelowItsControl") { testTipBelow(suite) }
        suite.run("HoverTipTests.testTipStaysOnScreenAndFlipsAboveAtTheBottom") { testTipClamped(suite) }
        suite.run("HoverTipTests.testShortcutSplitsFromTheName") { testTipSplit(suite) }
        suite.run("HoverTipTests.testEveryLanguageNamesEveryControl") { testStrings(suite) }
    }

    // MARK: Helpers

    private static func solid(_ width: Int, _ height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
        func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let index = (y * width + x) * 4
            return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
        }
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r > 250 && p.g > 250 && p.b > 250
        }
        /// The palette's blue at full strength: sRGB (0.04, 0.52, 1.00), about (10, 133, 255).
        func isBlue(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r < 45 && p.g > 105 && p.g < 165 && p.b > 230
        }
        /// The palette's red: sRGB (0.93, 0.26, 0.21), about (237, 66, 54).
        func isRed(_ x: Int, _ y: Int) -> Bool {
            let p = at(x, y)
            return p.r > 200 && p.g < 110 && p.b < 100
        }
        /// Rows holding at least one clearly dark pixel.
        func darkRows(in rows: ClosedRange<Int>) -> Int {
            rows.filter { y in (0..<width).contains { x in at(x, y).r < 128 } }.count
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
        return drawn ? Pixels(width: width, height: height, bytes: bytes) : nil
    }

    /// Through the editor's own exporter. Row 0 of the result is the top.
    private static func render(_ width: Int, _ height: Int, _ marks: [Annotation]) -> Pixels? {
        guard let base = solid(width, height) else { return nil }
        var blur = ScreenshotRenderer.BlurSources.none
        blur.image = base
        guard let export = ScreenshotRenderer.renderExport(
            baseImage: base, annotations: marks, blurSources: blur, scale: 1,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(),
            watermarkImage: nil, style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0),
            fill: .none, downscaleTo1x: false) else { return nil }
        return read(export.image)
    }

    private static let square = CGRect(x: 10, y: 10, width: 40, height: 40)

    // MARK: Shape fill

    private static func testTakesFill(_ suite: TestSuite) {
        let name = "ShapeFillTests.testOnlyRectangleAndEllipseTakeAFill"
        let filled = Set(ScreenshotSupport.Tool.allCases.filter(\.takesFill).map(\.rawValue))
        suite.expect(filled == ["rect", "ellipse"], "\(name): got \(filled.sorted())")
    }

    private static func testSanitizers(_ suite: TestSuite) {
        let name = "ShapeFillTests.testOpacitySnapsToTheOfferedStepsAndColorReadsNone"
        let fill = ScreenshotSupport.FillOpacity.self
        suite.expect(fill.levels == [0.25, 0.5, 0.75, 1], "\(name): four steps: got \(fill.levels)")
        suite.expect(fill.defaultLevel == 1, "\(name): a fill starts solid: got \(fill.defaultLevel)")
        let cases: [(Double, Double)] = [(0.5, 0.5), (0.6, 0.5), (0.7, 0.75), (0.1, 0.25), (3, 1),
                                         (0, 1), (-1, 1), (.nan, 1), (.infinity, 1)]
        for (raw, expected) in cases {
            let got = fill.sanitized(raw)
            suite.expect(got == expected, "\(name): \(raw) reads as \(expected): got \(got)")
        }
        suite.expect(ScreenshotSupport.noFillStorage == "none", "\(name): no fill is stored as \"none\"")
        suite.expect(ScreenshotSupport.sanitizedFillColor("none") == nil
                        && ScreenshotSupport.sanitizedFillColor(nil) == nil
                        && ScreenshotSupport.sanitizedFillColor("") == nil
                        && ScreenshotSupport.sanitizedFillColor("teal") == nil,
                     "\(name): none, missing, empty and unknown colours all read as no fill")
        suite.expect(ScreenshotSupport.sanitizedFillColor("blue") == .blue,
                     "\(name): a known colour reads back")
        let mark = Annotation(tool: .rect, rect: square, fillColor: .blue, fillOpacity: 0.6)
        suite.expect(mark.fillOpacity == 0.5, "\(name): a mark keeps only an offered step: got \(mark.fillOpacity)")
        let plain = Annotation(tool: .rect, rect: square)
        suite.expect(plain.fillColor == nil && plain.fillOpacity == 1,
                     "\(name): a new mark has no fill: got \(String(describing: plain.fillColor)) \(plain.fillOpacity)")
    }

    private static func testDefaults(_ suite: TestSuite) {
        let name = "ShapeFillTests.testNoFillIsTheRememberedDefault"
        let color = Defaults.registeredDefaults[DefaultsKey.screenshotLastFillColor] as? String
        let opacity = Defaults.registeredDefaults[DefaultsKey.screenshotLastFillOpacity] as? Double
        suite.expect(color == "none", "\(name): shapes start without a fill: got \(String(describing: color))")
        suite.expect(opacity == 1, "\(name): a first fill is solid: got \(String(describing: opacity))")
        suite.expect(DefaultsKey.screenshotLastFillColor == "screenshotLastFillColor"
                        && DefaultsKey.screenshotLastFillOpacity == "screenshotLastFillOpacity",
                     "\(name): the stored key names are stable")
    }

    private static func testSelectionStyle(_ suite: TestSuite) {
        let name = "ShapeFillTests.testPickedShapeReportsItsFill"
        typealias Fill = ScreenshotSupport.Fill
        let rect = ScreenshotSupport.selectionStyle(
            for: Annotation(tool: .rect, rect: square, fillColor: .green, fillOpacity: 0.5))
        suite.expect(rect.fill == Fill(color: .green, opacity: 0.5),
                     "\(name): a filled rectangle: got \(String(describing: rect.fill))")
        let ellipse = ScreenshotSupport.selectionStyle(for: Annotation(tool: .ellipse, rect: square))
        suite.expect(ellipse.fill == Fill(color: nil, opacity: 1),
                     "\(name): an empty ellipse still offers the fill: got \(String(describing: ellipse.fill))")
        for tool in [ScreenshotSupport.Tool.arrow, .line, .freehand, .text, .highlight, .counter] {
            let style = ScreenshotSupport.selectionStyle(for: Annotation(tool: tool, rect: square, fillColor: .green))
            suite.expect(style.fill == nil, "\(name): \(tool.rawValue) has no fill: got \(String(describing: style.fill))")
        }
    }

    private static func testRectFillPixels(_ suite: TestSuite) {
        let name = "ShapeFillTests.testFilledRectanglePaintsItsInsideUnderTheBorder"
        let mark = Annotation(tool: .rect, rect: square, color: .red, stroke: .medium, fillColor: .blue)
        guard let pixels = render(60, 60, [mark]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(pixels.isBlue(30, 30), "\(name): the middle is blue: got \(pixels.at(30, 30))")
        suite.expect(pixels.isBlue(14, 14), "\(name): inside the corner is blue: got \(pixels.at(14, 14))")
        suite.expect(pixels.isRed(10, 30), "\(name): the border is drawn over the fill: got \(pixels.at(10, 30))")
        suite.expect(pixels.isWhite(3, 3) && pixels.isWhite(56, 56),
                     "\(name): outside stays white: got \(pixels.at(3, 3)) \(pixels.at(56, 56))")
    }

    private static func testNoFillPixels(_ suite: TestSuite) {
        let name = "ShapeFillTests.testUnfilledShapesStayEmpty"
        let marks = [Annotation(tool: .rect, rect: square, color: .red, stroke: .medium),
                     Annotation(tool: .ellipse, rect: square.offsetBy(dx: 60, dy: 0), color: .red, stroke: .medium),
                     // A fill on a tool that takes none (left over from a picked shape) draws nothing.
                     Annotation(tool: .line, points: [CGPoint(x: 10, y: 80), CGPoint(x: 110, y: 80)],
                                color: .red, stroke: .medium, fillColor: .blue)]
        guard let pixels = render(120, 100, marks) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(pixels.isWhite(30, 30), "\(name): the rectangle stays empty: got \(pixels.at(30, 30))")
        suite.expect(pixels.isWhite(90, 30), "\(name): the ellipse stays empty: got \(pixels.at(90, 30))")
        suite.expect(pixels.isRed(10, 30), "\(name): the rectangle's border is still drawn: got \(pixels.at(10, 30))")
        suite.expect(pixels.isWhite(60, 70) && pixels.isWhite(60, 90),
                     "\(name): a line ignores a fill: got \(pixels.at(60, 70)) \(pixels.at(60, 90))")
    }

    private static func testHalfOpacityPixels(_ suite: TestSuite) {
        let name = "ShapeFillTests.testHalfOpacityLetsTheImageThrough"
        let mark = Annotation(tool: .rect, rect: square, color: .red, stroke: .medium,
                              fillColor: .blue, fillOpacity: 0.5)
        guard let pixels = render(60, 60, [mark]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        // Half blue (10, 133, 255) over white (255, 255, 255) is about (132, 194, 255).
        let p = pixels.at(30, 30)
        suite.expect(p.r > 110 && p.r < 155 && p.g > 175 && p.g < 215 && p.b > 240,
                     "\(name): the middle is half blue: got \(p)")
    }

    private static func testEllipseFillPixels(_ suite: TestSuite) {
        let name = "ShapeFillTests.testEllipseFillStaysInsideTheEllipse"
        let mark = Annotation(tool: .ellipse, rect: square, color: .red, stroke: .medium, fillColor: .blue)
        guard let pixels = render(60, 60, [mark]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(pixels.isBlue(30, 30), "\(name): the middle is blue: got \(pixels.at(30, 30))")
        suite.expect(pixels.isBlue(30, 16) && pixels.isBlue(16, 30),
                     "\(name): near the edge inside is blue: got \(pixels.at(30, 16)) \(pixels.at(16, 30))")
        // (11, 11) is about 27 points from the centre; the ellipse and its 2-point half border end at 22.
        suite.expect(pixels.isWhite(11, 11) && pixels.isWhite(48, 48),
                     "\(name): the box's corners stay white: got \(pixels.at(11, 11)) \(pixels.at(48, 48))")
    }

    private static func testClipboardKeepsFill(_ suite: TestSuite) {
        let name = "ShapeFillTests.testFillSurvivesCopyAndPaste"
        let mark = Annotation(tool: .ellipse, rect: square, fillColor: .yellow, fillOpacity: 0.25)
        guard let copy = LuskoAnnotationClipboard.pasted(mark, sourceScale: 1, targetScale: 1, step: 1,
                                                         imageSize: CGSize(width: 200, height: 200)) else {
            suite.expect(false, "\(name): a filled ellipse can be pasted")
            return
        }
        suite.expect(copy.fillColor == .yellow && copy.fillOpacity == 0.25,
                     "\(name): got \(String(describing: copy.fillColor)) \(copy.fillOpacity)")
        suite.expect(copy.id != mark.id, "\(name): the copy is a new mark")
    }

    // MARK: Text

    private static func testReturnRule(_ suite: TestSuite) {
        let name = "TextNewlineTests.testShiftReturnIsANewLineAndReturnFinishes"
        let keys = LuskoInlineTextKeys.self
        let newline = #selector(NSResponder.insertNewline(_:))
        suite.expect(keys.action(for: newline, shift: true) == .newLine, "\(name): Shift-Return breaks the line")
        suite.expect(keys.action(for: newline, shift: false) == .commit, "\(name): Return still finishes the text")
        suite.expect(keys.action(for: #selector(NSResponder.insertLineBreak(_:)), shift: false) == .newLine,
                     "\(name): Control-Return breaks the line")
        suite.expect(keys.action(for: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), shift: false)
                        == .newLine,
                     "\(name): Option-Return breaks the line")
        suite.expect(keys.action(for: #selector(NSResponder.cancelOperation(_:)), shift: false) == .commit,
                     "\(name): Escape finishes the text, as before")
        suite.expect(keys.action(for: #selector(NSResponder.insertTab(_:)), shift: false) == .passThrough
                        && keys.action(for: #selector(NSResponder.deleteBackward(_:)), shift: true) == .passThrough,
                     "\(name): other keys are left to the text view")
    }

    private static func testTwoLineBounds(_ suite: TestSuite) {
        let name = "TextNewlineTests.testTwoLinesMeasureTwiceAsTall"
        let one = ScreenshotRenderer.textBounds("Before", at: .zero, textSize: 24, scale: 1)
        let two = ScreenshotRenderer.textBounds("Before\nAfter", at: .zero, textSize: 24, scale: 1)
        suite.expect(two.height >= one.height * 1.8 && two.height <= one.height * 2.2,
                     "\(name): two lines are about twice one line: got \(one.height) and \(two.height)")
        suite.expect(abs(two.width - one.width) <= 4,
                     "\(name): the box is as wide as the longest line, not both lines: got \(one.width) and \(two.width)")
    }

    private static func testTypingBox(_ suite: TestSuite) {
        let name = "TextNewlineTests.testTypingBoxHugsTheTextAndMakesRoomForTheCaret"
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let box = LuskoInlineTextBox.self
        let empty = box.size(for: "", font: font, minWidth: 130)
        let one = box.size(for: "then the toggles", font: font, minWidth: 0)
        let two = box.size(for: "Check the panel\nthen the toggles", font: font, minWidth: 0)
        let trailing = box.size(for: "Check the panel\n", font: font, minWidth: 0)
        suite.expect(empty.width == 130 && empty.height > 10 && empty.height < 20,
                     "\(name): an empty box is the minimum wide and one line tall: got \(empty)")
        suite.expect(one.width > 60 && one.width < 130,
                     "\(name): a short line is narrower than the old fixed field: got \(one)")
        suite.expect(two.width == one.width && two.height == one.height * 2,
                     "\(name): two lines are as wide as the wider one and twice as tall: got \(one) and \(two)")
        suite.expect(trailing.height == one.height * 2,
                     "\(name): a line break just typed opens the next line for the caret: got \(trailing)")
        suite.expect(box.size(for: "Hi", font: font, minWidth: 130).width == 130,
                     "\(name): short text keeps the minimum width")
    }

    private static func testTwoLinePixels(_ suite: TestSuite) {
        let name = "TextNewlineTests.testSecondLineIsDrawnInTheExport"
        // Size 24 sets a line about 29 points tall: from y = 4 the first line's capitals sit
        // in rows 10 to 27 and the second line's in rows 39 to 56.
        func text(_ string: String) -> Annotation {
            let bounds = ScreenshotRenderer.textBounds(string, at: CGPoint(x: 4, y: 4), textSize: 24, scale: 1)
            return Annotation(tool: .text, rect: bounds, text: string, color: .black, textSize: 24)
        }
        guard let single = render(140, 90, [text("HH")]), let double = render(140, 90, [text("HH\nHH")]) else {
            suite.expect(false, "\(name): could not render")
            return
        }
        suite.expect(single.darkRows(in: 8...30) >= 12 && double.darkRows(in: 8...30) >= 12,
                     "\(name): the first line is drawn: got \(single.darkRows(in: 8...30)) and \(double.darkRows(in: 8...30))")
        suite.expect(single.darkRows(in: 36...70) == 0,
                     "\(name): one line leaves the second row empty: got \(single.darkRows(in: 36...70))")
        suite.expect(double.darkRows(in: 36...70) >= 12,
                     "\(name): the second line is drawn below the first: got \(double.darkRows(in: 36...70))")
    }

    // MARK: Hover tips

    private static func testTipBelow(_ suite: TestSuite) {
        let name = "HoverTipTests.testTipSitsCenteredBelowItsControl"
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Screen points grow upward: "below" is a smaller y.
        let tip = LuskoHoverTipLayout.frame(size: CGSize(width: 80, height: 24),
                                            anchor: CGRect(x: 100, y: 500, width: 28, height: 28), visible: screen)
        suite.expect(tip == CGRect(x: 74, y: 470, width: 80, height: 24),
                     "\(name): centred, 6 points under the control: got \(tip)")
        let rounded = LuskoHoverTipLayout.frame(size: CGSize(width: 80, height: 24),
                                                anchor: CGRect(x: 100.3, y: 500.4, width: 27, height: 28),
                                                visible: screen)
        suite.expect(rounded == CGRect(x: 74, y: 470, width: 80, height: 24),
                     "\(name): lands on whole points: got \(rounded)")
    }

    private static func testTipClamped(_ suite: TestSuite) {
        let name = "HoverTipTests.testTipStaysOnScreenAndFlipsAboveAtTheBottom"
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 80, height: 24)
        let left = LuskoHoverTipLayout.frame(size: size, anchor: CGRect(x: 0, y: 500, width: 20, height: 20),
                                             visible: screen)
        suite.expect(left.minX == 4, "\(name): kept 4 points from the left edge: got \(left)")
        let right = LuskoHoverTipLayout.frame(size: size, anchor: CGRect(x: 1420, y: 500, width: 20, height: 20),
                                              visible: screen)
        suite.expect(right.minX == 1356, "\(name): kept 4 points from the right edge: got \(right)")
        let bottom = LuskoHoverTipLayout.frame(size: size, anchor: CGRect(x: 100, y: 10, width: 28, height: 28),
                                               visible: screen)
        suite.expect(bottom == CGRect(x: 74, y: 44, width: 80, height: 24),
                     "\(name): no room below, so it sits 6 points above: got \(bottom)")
        let offset = CGRect(x: 1440, y: 25, width: 1920, height: 1055)
        let second = LuskoHoverTipLayout.frame(size: size, anchor: CGRect(x: 1450, y: 600, width: 28, height: 28),
                                               visible: offset)
        suite.expect(second == CGRect(x: 1444, y: 570, width: 80, height: 24),
                     "\(name): a second screen clamps to its own edge: got \(second)")
    }

    private static func testTipSplit(_ suite: TestSuite) {
        let name = "HoverTipTests.testShortcutSplitsFromTheName"
        let undo = LuskoHoverTipLayout.split("Undo  (⌘Z)")
        suite.expect(undo.title == "Undo" && undo.shortcut == "⌘Z", "\(name): got \(undo)")
        let zoom = LuskoHoverTipLayout.split("Zoom  (⌃ scroll · ⌘+ ⌘−)")
        suite.expect(zoom.title == "Zoom" && zoom.shortcut == "⌃ scroll · ⌘+ ⌘−", "\(name): got \(zoom)")
        let plain = LuskoHoverTipLayout.split("Border color")
        suite.expect(plain.title == "Border color" && plain.shortcut == nil, "\(name): got \(plain)")
        let bracket = LuskoHoverTipLayout.split("Opacity (50%)")
        suite.expect(bracket.title == "Opacity (50%)" && bracket.shortcut == nil,
                     "\(name): a bracket after one space is part of the name: got \(bracket)")
        let bare = LuskoHoverTipLayout.split("  (⌘Z)")
        suite.expect(bare.title == "  (⌘Z)" && bare.shortcut == nil, "\(name): no name, nothing split: got \(bare)")
        let built = LuskoCaptureEditorStrings.withShortcut("Redo", "⇧⌘Z")
        suite.expect(built == "Redo  (⇧⌘Z)", "\(name): tips are built in the shape split reads: got \(built)")
    }

    private static func testStrings(_ suite: TestSuite) {
        let name = "HoverTipTests.testEveryLanguageNamesEveryControl"
        let english = FeatureStrings.captureEditor(.enUS)
        suite.expect(english.undo == "Undo" && english.redo == "Redo" && english.fillColor == "Fill color"
                        && english.borderColor == "Border color" && english.noFill == "No fill"
                        && english.saveMore == "More ways to save" && english.zoomToFit == "Fit to window",
                     "\(name): English reads as written: got \(english.all)")
        suite.expect(english.strokeName(.small) == "Thin" && english.strokeName(.medium) == "Medium"
                        && english.strokeName(.large) == "Thick",
                     "\(name): the three line weights are named")
        for language in AppLanguage.allCases {
            let strings = FeatureStrings.captureEditor(language)
            suite.expect(strings.all.count == 14, "\(name): \(language.rawValue) has 14 names: got \(strings.all.count)")
            suite.expect(strings.all.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                         "\(name): \(language.rawValue) has no empty name")
            suite.expect(Set(strings.all).count == strings.all.count,
                         "\(name): \(language.rawValue) names each control differently: got \(strings.all)")
            if language != .enUS {
                suite.expect(strings.fillColor != english.fillColor && strings.undo != english.undo,
                             "\(name): \(language.rawValue) is translated: got \(strings.fillColor), \(strings.undo)")
            }
        }
    }
}
