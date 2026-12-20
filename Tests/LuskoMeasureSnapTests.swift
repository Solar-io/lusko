// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: what a drag measures (docs/lusko/MEASURE.md §4.4, §4.6).
// Hand-worked numbers; see `LuskoMeasureTests`. Linear-light values used to size
// the antialias case: sRGB 248 -> 0.9387, 241 -> 0.8795 (distance 0.1025 over
// three channels, under the default tolerance 0.2323, over a tolerance of 0).

import Foundation

enum LuskoMeasureSnapTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureSnapTests.testDragAroundObjectSnapsToIt") { testSnapsToObject(suite) }
        suite.run("MeasureSnapTests.testCommandOrSecondaryButtonDoesNotSnap") { testFreeModes(suite) }
        suite.run("MeasureSnapTests.testFlatDragKeepsTheRawRect") { testFlat(suite) }
        suite.run("MeasureSnapTests.testAntialiasRingAtDefaultSensitivity") { testAntialias(suite) }
        suite.run("MeasureSnapTests.testDragClampedToImage") { testClamp(suite) }
    }

    private static func raw(_ a: (Int, Int), _ b: (Int, Int)) -> LuskoPixelRect {
        LuskoMeasureSnap.dragRect(from: (x: a.0, y: a.1), to: (x: b.0, y: b.1), imageWidth: 40, imageHeight: 30)!
    }

    private static func testSnapsToObject(_ suite: TestSuite) {
        let name = "MeasureSnapTests.testDragAroundObjectSnapsToIt"
        let picture = LuskoMeasureFixtures.blockPicture()
        let drag = raw((5, 5), (30, 25))
        suite.expect(drag == LuskoPixelRect(x: 5, y: 5, width: 26, height: 21),
                     "\(name): the raw drag is 26 x 21 from (5, 5): \(drag)")
        let snapped = LuskoMeasureSnap.measured(picture, drag: drag, mode: .snap,
                                                sensitivity: LuskoRulerSensitivity.default)
        suite.expect(snapped == LuskoPixelRect(x: 12, y: 9, width: 10, height: 6),
                     "\(name): snapping lands on the grey block (12, 9, 10 x 6): \(snapped)")
        suite.expect(LuskoRulerUnitMath.sizeText(width: snapped.width, height: snapped.height, scale: 2, units: .logical) == "5 \u{00D7} 3 pt",
                     "\(name): at 2x that is 5 \u{00D7} 3 pt")
        suite.expect(LuskoRulerUnitMath.sizeText(width: snapped.width, height: snapped.height, scale: 2, units: .physical) == "10 \u{00D7} 6 px",
                     "\(name): and 10 \u{00D7} 6 px")
    }

    private static func testFreeModes(_ suite: TestSuite) {
        let name = "MeasureSnapTests.testCommandOrSecondaryButtonDoesNotSnap"
        suite.expect(LuskoMeasureSnap.mode(commandHeld: true, secondaryButton: false) == .free,
                     "\(name): Command alone is free")
        suite.expect(LuskoMeasureSnap.mode(commandHeld: false, secondaryButton: true) == .free,
                     "\(name): the secondary button alone is free")
        suite.expect(LuskoMeasureSnap.mode(commandHeld: true, secondaryButton: true) == .free,
                     "\(name): both is free")
        suite.expect(LuskoMeasureSnap.mode(commandHeld: false, secondaryButton: false) == .snap,
                     "\(name): neither snaps")
        let picture = LuskoMeasureFixtures.blockPicture()
        let drag = raw((5, 5), (30, 25))
        let free = LuskoMeasureSnap.measured(picture, drag: drag, mode: .free,
                                             sensitivity: LuskoRulerSensitivity.default)
        suite.expect(free == drag, "\(name): a free drag is exactly the raw drag: \(free)")
    }

    private static func testFlat(_ suite: TestSuite) {
        let name = "MeasureSnapTests.testFlatDragKeepsTheRawRect"
        let flat = LuskoMeasureFixtures.grid(40, 30) { _, _ in LuskoMeasureFixtures.grey(255) }
        let measured = LuskoMeasureSnap.measured(flat, drag: raw((2, 2), (9, 9)), mode: .snap,
                                                 sensitivity: LuskoRulerSensitivity.default)
        suite.expect(measured == LuskoPixelRect(x: 2, y: 2, width: 8, height: 8),
                     "\(name): one flat colour leaves the drag as drawn: \(measured)")
    }

    private static func testAntialias(_ suite: TestSuite) {
        let name = "MeasureSnapTests.testAntialiasRingAtDefaultSensitivity"
        let picture = LuskoMeasureFixtures.ringPicture()
        let drag = raw((5, 5), (30, 25))
        let loose = LuskoMeasureSnap.measured(picture, drag: drag, mode: .snap, sensitivity: 12)
        suite.expect(loose == LuskoPixelRect(x: 12, y: 9, width: 10, height: 6),
                     "\(name): at the default the faint ring is backdrop, the block is 10 x 6: \(loose)")
        let strict = LuskoMeasureSnap.measured(picture, drag: drag, mode: .snap, sensitivity: 100)
        suite.expect(strict == LuskoPixelRect(x: 11, y: 8, width: 12, height: 8),
                     "\(name): at 100 the ring counts, 12 x 8: \(strict)")
    }

    private static func testClamp(_ suite: TestSuite) {
        let name = "MeasureSnapTests.testDragClampedToImage"
        let a = LuskoMeasureSnap.dragRect(from: (x: 10, y: 10), to: (x: -5, y: 100), imageWidth: 40, imageHeight: 30)
        suite.expect(a == LuskoPixelRect(x: 0, y: 10, width: 11, height: 20),
                     "\(name): x runs from 0, y ends at 29: \(String(describing: a))")
        let b = LuskoMeasureSnap.dragRect(from: (x: -9, y: -9), to: (x: 400, y: 400), imageWidth: 40, imageHeight: 30)
        suite.expect(b == LuskoPixelRect(x: 0, y: 0, width: 40, height: 30),
                     "\(name): a drag past every edge is the whole picture: \(String(describing: b))")
        suite.expect(LuskoMeasureSnap.dragRect(from: (x: 0, y: 0), to: (x: 1, y: 1), imageWidth: 0, imageHeight: 30) == nil,
                     "\(name): a picture with no width has no drag")
    }
}
