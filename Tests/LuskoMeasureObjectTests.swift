// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M2: Shift object size, arrow nudge, colours and units on labels
// (docs/lusko/MEASURE.md §2 rows 7, 8 and 10). Hand-worked numbers; see
// `LuskoMeasureTests`.

import CoreGraphics
import Foundation

enum LuskoMeasureObjectTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureObjectTests.testShiftAsksForTheObjectAndDropsStaleAnswers") { testShiftObject(suite) }
        suite.run("MeasureObjectTests.testObjectBoundsOverALargeCapture") { testBoundsLarge(suite) }
        suite.run("MeasureObjectTests.testArrowsNudgeByOneOrTenAndClamp") { testNudge(suite) }
        suite.run("MeasureAppearanceTests.testColoursUnitsAndContrast") { testAppearance(suite) }
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }
    private static func g(_ x: Int, _ y: Int) -> CGPoint { LuskoMeasureFixtures.global(x, y) }
    private static let block = LuskoPixelRect(x: 12, y: 9, width: 10, height: 6)

    private static func newSession(showUnits: Bool = true) -> LuskoMeasureSession {
        LuskoMeasureSession(displays: [LuskoMeasureFixtures.display()], units: .logical, sensitivity: 12,
                            showUnits: showUnits)
    }

    private static func testShiftObject(_ suite: TestSuite) {
        let name = "MeasureObjectTests.testShiftAsksForTheObjectAndDropsStaleAnswers"
        var s = newSession()
        let moved = s.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        suite.expect(moved == .redraw, "\(name): without Shift a move only redraws: \(moved)")

        let shift = s.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        suite.expect(shift == .objectRequest(displayID: 1, x: 15, y: 10),
                     "\(name): Shift asks for the object at the pointer: \(shift)")
        if case .run? = s.currentMark(buffer: buffer)?.kind {} else {
            suite.expect(false, "\(name): until the answer lands the hover run stays on screen")
        }

        let stale = s.handle(.objectResolved(displayID: 1, x: 16, y: 10, sensitivity: 12, bounds: block), buffer: buffer)
        suite.expect(stale == .nothing, "\(name): an answer for another pixel is dropped: \(stale)")
        let wrongSensitivity = s.handle(.objectResolved(displayID: 1, x: 15, y: 10, sensitivity: 99, bounds: block), buffer: buffer)
        suite.expect(wrongSensitivity == .nothing, "\(name): so is one computed at another sensitivity: \(wrongSensitivity)")

        let fresh = s.handle(.objectResolved(displayID: 1, x: 15, y: 10, sensitivity: 12, bounds: block), buffer: buffer)
        let mark = s.currentMark(buffer: buffer)
        suite.expect(fresh == .redraw && mark?.kind == .object(block) && mark?.size.width == 10 && mark?.size.height == 6,
                     "\(name): the answer shows the object's outer box, 10 x 6: \(String(describing: mark?.kind))")
        suite.expect(mark.map { s.dimensionLabels(for: $0) } == LuskoMeasureDimensions(width: "10 pt", height: "6 pt"),
                     "\(name): and its width and height as labels")
        let copied = s.handle(.key(characters: "m", command: false, option: false, control: false), buffer: buffer)
        suite.expect(copied == .copy("10 \u{00D7} 6 pt"), "\(name): M copies the object size: \(copied)")

        let again = s.handle(.pointerMoved(g(16, 10)), buffer: buffer)
        suite.expect(again == .objectRequest(displayID: 1, x: 16, y: 10),
                     "\(name): moving to another pixel asks again: \(again)")
        let same = s.handle(.pointerMoved(g(16, 10)), buffer: buffer)
        suite.expect(same == .redraw, "\(name): the same pixel again does not re-ask: \(same)")

        _ = s.handle(.objectResolved(displayID: 1, x: 16, y: 10, sensitivity: 12, bounds: block), buffer: buffer)
        let release = s.handle(.flagsChanged(command: false, shift: false), buffer: buffer)
        if case .run? = s.currentMark(buffer: buffer)?.kind, release == .redraw {} else {
            suite.expect(false, "\(name): releasing Shift goes back to the hover run: \(release)")
        }

        // Nothing there to flood (open space): the hover run stays.
        var open = newSession()
        _ = open.handle(.pointerMoved(g(30, 25)), buffer: buffer)
        _ = open.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        _ = open.handle(.objectResolved(displayID: 1, x: 30, y: 25, sensitivity: 12, bounds: nil), buffer: buffer)
        if case .run? = open.currentMark(buffer: buffer)?.kind {} else {
            suite.expect(false, "\(name): an answer of no object leaves the hover run")
        }
    }

    private static func testBoundsLarge(_ suite: TestSuite) {
        let name = "MeasureObjectTests.testObjectBoundsOverALargeCapture"
        // 2100 x 60 white with a grey block x 2000...2049, y 10...29 (50 x 20): wider than the
        // 2048 analysis window, so the flood runs on a crop that starts at x = 52.
        let big = LuskoMeasureFixtures.grid(2100, 60) { x, y in
            (2000...2049).contains(x) && (10...29).contains(y) ? LuskoMeasureFixtures.grey(128) : LuskoMeasureFixtures.grey(255)
        }
        let found = LuskoMeasureObject.bounds(big, at: (2020, 20), sensitivity: 12)
        suite.expect(found == LuskoPixelRect(x: 2000, y: 10, width: 50, height: 20),
                     "\(name): the block is found in the capture's own coordinates: \(String(describing: found))")
        suite.expect(LuskoMeasureObject.bounds(big, at: (500, 30), sensitivity: 12) == nil,
                     "\(name): the backdrop is not an object")
        suite.expect(LuskoMeasureObject.bounds(big, at: (2100, 30), sensitivity: 12) == nil,
                     "\(name): a point outside the capture is nil")

        let small = LuskoMeasureObject.bounds(LuskoMeasureFixtures.blockPicture(), at: (15, 10), sensitivity: 12)
        suite.expect(small == block, "\(name): a capture smaller than the window floods whole: \(String(describing: small))")

        let crop = LuskoMeasureObject.crop(big, to: LuskoPixelRect(x: 2000, y: 10, width: 3, height: 2))
        suite.expect(crop?.width == 3 && crop?.height == 2 && crop?.rgba.count == 24 && crop?.rgba.first == 128,
                     "\(name): a crop is its own buffer of the window's pixels")
        suite.expect(LuskoMeasureObject.crop(big, to: LuskoPixelRect(x: 2099, y: 0, width: 2, height: 1)) == nil,
                     "\(name): a crop past the edge is nil")
    }

    private static func testNudge(_ suite: TestSuite) {
        let name = "MeasureObjectTests.testArrowsNudgeByOneOrTenAndClamp"
        suite.expect(LuskoMeasureObject.nudged((20, 15), dx: 1, dy: 0, step: 1, imageWidth: 40, imageHeight: 30) == (21, 15),
                     "\(name): one pixel right")
        suite.expect(LuskoMeasureObject.nudged((20, 15), dx: 0, dy: -1, step: 10, imageWidth: 40, imageHeight: 30) == (20, 5),
                     "\(name): Shift moves ten, up")
        suite.expect(LuskoMeasureObject.nudged((35, 25), dx: 1, dy: 1, step: 10, imageWidth: 40, imageHeight: 30) == (39, 29),
                     "\(name): clamped to the last pixel")
        suite.expect(LuskoMeasureObject.nudged((3, 4), dx: -1, dy: -1, step: 10, imageWidth: 40, imageHeight: 30) == (0, 0),
                     "\(name): clamped to the first pixel")

        var s = newSession()
        let start = s.handle(.arrow(dx: 1, dy: 0, shift: false), buffer: buffer)
        suite.expect(start == .redraw && s.pointer == LuskoMeasurePixel(displayID: 1, x: 21, y: 15),
                     "\(name): with no pointer the point starts at the middle (20, 15) and moves: \(String(describing: s.pointer))")
        _ = s.handle(.arrow(dx: 0, dy: 1, shift: true), buffer: buffer)
        suite.expect(s.pointer == LuskoMeasurePixel(displayID: 1, x: 21, y: 25),
                     "\(name): Shift-down moves ten: \(String(describing: s.pointer))")
        _ = s.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        _ = s.handle(.arrow(dx: -1, dy: 0, shift: false), buffer: buffer)
        suite.expect(s.pointer == LuskoMeasurePixel(displayID: 1, x: 14, y: 10),
                     "\(name): from the real pointer, one pixel left: \(String(describing: s.pointer))")
        suite.expect(s.currentMark(buffer: buffer)?.size.width == 10,
                     "\(name): and the measurement follows the nudged point")

        // Mid-drag the arrows do nothing.
        _ = s.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        suite.expect(s.handle(.arrow(dx: 1, dy: 0, shift: false), buffer: buffer) == .nothing,
                     "\(name): arrows are ignored mid-drag")

        // With Shift down a nudge asks for the object at the new pixel.
        var withShift = newSession()
        _ = withShift.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        _ = withShift.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        let nudged = withShift.handle(.arrow(dx: 1, dy: 0, shift: true), buffer: buffer)
        suite.expect(nudged == .objectRequest(displayID: 1, x: 25, y: 10),
                     "\(name): Shift-arrow moves ten and asks for the object there: \(nudged)")
    }

    private static func testAppearance(_ suite: TestSuite) {
        let name = "MeasureAppearanceTests.testColoursUnitsAndContrast"
        let green = LuskoMeasureAppearance.color(hex: "#00FF00", fallback: "#FF375F")
        suite.expect(green == LuskoMeasureColor(r: 0, g: 1, b: 0), "\(name): #00FF00 is pure green")
        let garbage = LuskoMeasureAppearance.color(hex: "banana", fallback: "#FF375F")
        suite.expect(garbage.hex == "#FF375F", "\(name): garbage falls back to the default: \(garbage.hex)")
        suite.expect(LuskoMeasureAppearance.color(hex: nil, fallback: "#1C1C1E").hex == "#1C1C1E", "\(name): nothing saved falls back too")
        suite.expect(LuskoMeasureColor(r: 0.5, g: 0.5, b: 0.5).hex == "#808080",
                     "\(name): 0.5 per channel is 128 each, #808080: \(LuskoMeasureColor(r: 0.5, g: 0.5, b: 0.5).hex)")
        suite.expect(LuskoMeasureColor(r: 1, g: 0.2157, b: 0.3725).hex == "#FF375F",
                     "\(name): the default line colour survives a round trip")

        suite.expect(LuskoMeasureAppearance.labelTextIsLight(on: LuskoMeasureAppearance.color(hex: "#1C1C1E", fallback: "#000000")),
                     "\(name): white text on the dark default label")
        suite.expect(!LuskoMeasureAppearance.labelTextIsLight(on: LuskoMeasureAppearance.color(hex: "#FFFFFF", fallback: "#000000")),
                     "\(name): dark text on a white label")
        suite.expect(!LuskoMeasureAppearance.labelTextIsLight(on: LuskoMeasureAppearance.color(hex: "#FFE066", fallback: "#000000")),
                     "\(name): dark text on yellow")

        suite.expect(LuskoMeasureAppearance.withoutUnit("20 pt", units: .logical) == "20", "\(name): 20 pt reads 20")
        suite.expect(LuskoMeasureAppearance.withoutUnit("20 \u{00D7} 10 px", units: .physical) == "20 \u{00D7} 10",
                     "\(name): a size loses its px")
        suite.expect(LuskoMeasureAppearance.withoutUnit("20 pt", units: .physical) == "20 pt",
                     "\(name): text in the other unit is left alone")

        var plain = newSession(showUnits: false)
        _ = plain.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        let mark = plain.currentMark(buffer: buffer)!
        suite.expect(plain.labelText(for: mark) == "10 \u{00D7} 6", "\(name): the pill has no unit: \(plain.labelText(for: mark))")
        suite.expect(plain.dimensionLabels(for: mark) == LuskoMeasureDimensions(width: "10", height: "6"),
                     "\(name): neither do the width and height")
        suite.expect(plain.copyText(for: mark) == "10 \u{00D7} 6 pt", "\(name): but copied text keeps its unit")
        _ = plain.handle(.pointerMoved(g(30, 25)), buffer: buffer)
        let edge = plain.currentMark(buffer: buffer)!
        suite.expect(plain.labelText(for: edge) == "40 \u{00D7} 30 (screen edge)",
                     "\(name): the screen-edge note survives with units off: \(plain.labelText(for: edge))")
        let labels = plain.labels(for: mark)
        suite.expect(labels.pill != nil && labels.dimensions == nil, "\(name): a run carries a pill, not a width and height")

        let (d, domain) = LuskoMeasureFixtures.scratchDefaults()
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoMeasureDefaults.appearance(defaults: d) == LuskoMeasureAppearance.standard,
                     "\(name): nothing saved gives the standard appearance")
        d.set("#00ff00", forKey: "mixer.measure.lineColor")
        d.set(false, forKey: "mixer.measure.showUnits")
        d.set("not a colour", forKey: "mixer.measure.labelColor")
        let saved = LuskoMeasureDefaults.appearance(defaults: d)
        suite.expect(saved.line.hex == "#00FF00" && !saved.showUnits && saved.label.hex == "#1C1C1E",
                     "\(name): saved values apply and garbage falls back: \(saved.line.hex) \(saved.showUnits) \(saved.label.hex)")
        d.set("yes", forKey: "mixer.measure.showUnits")
        suite.expect(LuskoMeasureDefaults.appearance(defaults: d).showUnits, "\(name): a non-Bool show-units reads as on")
    }
}
