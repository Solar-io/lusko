// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M3: guides, the distances between them, gaps between held objects,
// Shift-square, Space-move and crosshair mode (docs/lusko/MEASURE.md §2 rows
// 11-14). Hand-worked numbers; see `LuskoMeasureTests`.
//
// Pictures: `LuskoMeasureFixtures.blockPicture()` is 40 x 30 white with a grey
// block at x 12...21, y 9...14 (10 x 6) on a 1x display whose frame is (0, 0, 40,
// 30), so `g(x, y)` is the centre of pixel (x, y). A guide's position is the pixel
// column (or row) whose LEADING edge it runs along: the block's left edge is 12 and
// the edge just past its right side is 22.

import CoreGraphics
import Foundation

enum LuskoMeasureGuideTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureGuideTests.testGuideSnapsToTheNearestEdgeWithinRadius") { testSnap(suite) }
        suite.run("MeasureGuideTests.testSpansBetweenGuidesAndToTheDisplayEdges") { testSpans(suite) }
        suite.run("MeasureGuideTests.testGapBetweenTwoRects") { testGap(suite) }
        suite.run("MeasureGuideTests.testNearestFacingNeighbourOrGuideInEachDirection") { testNeighbours(suite) }
        suite.run("MeasureGuideTests.testGuidesAreHeldMarksThatDeleteClearAndUndo") { testHeldGuides(suite) }
        suite.run("MeasureGuideTests.testGuideBadgeSitsInsetFromTheEdgeAtTheDisplayScale") { testGuideBadge(suite) }
        suite.run("MeasureGuideTests.testSessionDimensionsAreLabelledAndFollowTheReference") { testDimensions(suite) }
        suite.run("MeasureGuideTests.testShiftMakesASquareAndNeverTrimsIt") { testSquare(suite) }
        suite.run("MeasureGuideTests.testSpaceSlidesTheAreaAndStaysOnTheImage") { testSpace(suite) }
        suite.run("MeasureGuideTests.testCrosshairKeyToggles") { testCrosshair(suite) }
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }
    private static func g(_ x: Int, _ y: Int) -> CGPoint { LuskoMeasureFixtures.global(x, y) }

    private static func newSession() -> LuskoMeasureSession {
        LuskoMeasureSession(displays: [LuskoMeasureFixtures.display()], units: .logical, sensitivity: 12)
    }

    private static func key(_ s: inout LuskoMeasureSession, _ c: String, option: Bool = false,
                            command: Bool = false) -> LuskoMeasureEffect {
        s.handle(.key(characters: c, command: command, option: option, control: false), buffer: buffer)
    }

    private static func guideMarks(_ s: LuskoMeasureSession) -> [LuskoMeasureMark.Kind] {
        s.held.items.map(\.mark.kind)
    }

    // MARK: Guide snapping

    private static func testSnap(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testGuideSnapsToTheNearestEdgeWithinRadius"
        func v(_ x: Int, _ y: Int = 10, radius: Int = 6) -> Int {
            LuskoMeasureGuides.position(axis: .vertical, buffer: picture, at: (x, y), sensitivity: 12, radius: radius)
        }
        func h(_ x: Int, _ y: Int, radius: Int = 6) -> Int {
            LuskoMeasureGuides.position(axis: .horizontal, buffer: picture, at: (x, y), sensitivity: 12, radius: radius)
        }
        suite.expect(v(14) == 12, "\(name): inside the block at x 14 the left edge (2 away) wins over the right edge (8): \(v(14))")
        suite.expect(v(20) == 22, "\(name): at x 20 the edge just past the block (22, 2 away) wins; 22 is right.stop + 1, not 21: \(v(20))")
        suite.expect(v(16) == 12, "\(name): at x 16, 12 is 4 away and 22 is 6 away: \(v(16))")
        suite.expect(v(17) == 12, "\(name): a tie (5 and 5) goes to the lower edge: \(v(17))")
        suite.expect(v(23) == 22, "\(name): on the white to the right, at x 23, the block's right edge (22) is 1 away: \(v(23))")
        suite.expect(v(30) == 30, "\(name): 8 pixels from the nearest edge (22) is out of range, the guide stays at 30: \(v(30))")
        suite.expect(v(36) == 36,
                     "\(name): the run reaches the right edge (candidate 40, 4 away) but column 40 is off the 40 px capture: \(v(36))")
        suite.expect(v(14, radius: 1) == 14, "\(name): with a radius of 1 the edge 2 away is too far: \(v(14, radius: 1))")
        suite.expect(h(14, 10) == 9, "\(name): a horizontal guide at y 10 snaps to the block's top (9): \(h(14, 10))")
        suite.expect(h(14, 13) == 15, "\(name): at y 13 the edge just below the block (15 = down.stop + 1) is 2 away: \(h(14, 13))")
        suite.expect(h(14, 12) == 9, "\(name): at y 12 (3 and 3) the tie goes to the top: \(h(14, 12))")
    }

    // MARK: Distances

    private static func span(_ direction: LuskoMeasureDimension.Direction, _ from: Int, _ to: Int, _ cross: Int) -> LuskoMeasureDimension {
        LuskoMeasureDimension(kind: .guideSpan, direction: direction, from: from, to: to, cross: cross)
    }

    private static func testSpans(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testSpansBetweenGuidesAndToTheDisplayEdges"
        let guides = [LuskoGuide(axis: .vertical, position: 900), LuskoGuide(axis: .horizontal, position: 100),
                      LuskoGuide(axis: .vertical, position: 300), LuskoGuide(axis: .vertical, position: 300)]
        let out = LuskoMeasureGuides.spans(of: guides, imageWidth: 1920, imageHeight: 1080, crossX: 500, crossY: 400)
        suite.expect(out == [span(.horizontal, 0, 300, 400), span(.horizontal, 300, 900, 400), span(.horizontal, 900, 1920, 400),
                             span(.vertical, 0, 100, 500), span(.vertical, 100, 1080, 500)],
                     "\(name): verticals at 300 and 900 (given out of order, one twice) and a horizontal at 100 on 1920 x 1080: \(out)")
        suite.expect(out.map(\.length) == [300, 600, 1020, 100, 980],
                     "\(name): lengths 300, 600 and 1020 across; 100 and 980 down: \(out.map(\.length))")

        let onEdge = LuskoMeasureGuides.spans(of: [LuskoGuide(axis: .vertical, position: 0), LuskoGuide(axis: .vertical, position: 300)],
                                              imageWidth: 1920, imageHeight: 1080, crossX: 0, crossY: 7)
        suite.expect(onEdge == [span(.horizontal, 0, 300, 7), span(.horizontal, 300, 1920, 7)],
                     "\(name): a guide on the display edge makes no zero-length distance: \(onEdge)")
        suite.expect(LuskoMeasureGuides.spans(of: [], imageWidth: 1920, imageHeight: 1080, crossX: 0, crossY: 0).isEmpty,
                     "\(name): no guides, no distances")
        let off = LuskoMeasureGuides.spans(of: [LuskoGuide(axis: .vertical, position: 2000)],
                                           imageWidth: 1920, imageHeight: 1080, crossX: 0, crossY: 0)
        suite.expect(off.isEmpty, "\(name): a guide past the display is ignored: \(off)")
    }

    private static func testGap(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testGapBetweenTwoRects"
        let a = LuskoPixelRect(x: 10, y: 10, width: 20, height: 20)
        let b = LuskoPixelRect(x: 50, y: 12, width: 10, height: 10)
        let ab = LuskoMeasureGap.between(a, b)
        suite.expect(ab.horizontal == LuskoMeasureGap.Gap(from: 30, to: 50) && ab.vertical == nil,
                     "\(name): b starts 20 px right of a's right edge (30) and overlaps it vertically: \(ab)")
        suite.expect(ab.horizontal?.length == 20, "\(name): length 20")
        let ba = LuskoMeasureGap.between(b, a)
        suite.expect(ba.horizontal == ab.horizontal && ba.vertical == nil, "\(name): the order does not matter: \(ba)")
        let diagonal = LuskoMeasureGap.between(a, LuskoPixelRect(x: 40, y: 40, width: 5, height: 5))
        suite.expect(diagonal.horizontal == LuskoMeasureGap.Gap(from: 30, to: 40)
                        && diagonal.vertical == LuskoMeasureGap.Gap(from: 30, to: 40),
                     "\(name): a diagonal neighbour has a gap on both axes: \(diagonal)")
        let overlap = LuskoMeasureGap.between(a, LuskoPixelRect(x: 20, y: 20, width: 20, height: 20))
        suite.expect(overlap.horizontal == nil && overlap.vertical == nil, "\(name): overlapping rects have no gap: \(overlap)")
        let touching = LuskoMeasureGap.between(a, LuskoPixelRect(x: 30, y: 10, width: 5, height: 5))
        suite.expect(touching.horizontal == nil, "\(name): rects that touch have no (zero) gap: \(touching)")
    }

    private static func gap(_ direction: LuskoMeasureDimension.Direction, _ from: Int, _ to: Int, _ cross: Int) -> LuskoMeasureDimension {
        LuskoMeasureDimension(kind: .gap, direction: direction, from: from, to: to, cross: cross)
    }

    private static func testNeighbours(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testNearestFacingNeighbourOrGuideInEachDirection"
        let r = LuskoPixelRect(x: 100, y: 100, width: 50, height: 50)
        let others = [
            LuskoPixelRect(x: 200, y: 110, width: 20, height: 20),   // right, 50 away
            LuskoPixelRect(x: 170, y: 100, width: 10, height: 10),   // right, 20 away: nearer
            LuskoPixelRect(x: 160, y: 300, width: 10, height: 10),   // 10 right but far below: not facing
            LuskoPixelRect(x: 110, y: 200, width: 10, height: 10),   // below, 50 away
            LuskoPixelRect(x: 20, y: 120, width: 30, height: 10),    // left, 50 away
        ]
        let guides = [LuskoGuide(axis: .vertical, position: 60),     // left, 40 away: nearer than the box
                      LuskoGuide(axis: .vertical, position: 150),    // on the right edge: a zero gap, no distance
                      LuskoGuide(axis: .horizontal, position: 130),  // through the box: no distance
                      LuskoGuide(axis: .horizontal, position: 40)]   // above, 60 away
        let out = LuskoMeasureGap.dimensions(reference: r, others: others, guides: guides)
        suite.expect(out == [gap(.horizontal, 150, 170, 105), gap(.horizontal, 60, 100, 125),
                             gap(.vertical, 150, 200, 115), gap(.vertical, 40, 100, 125)],
                     "\(name): right = the 20 px box, left = the guide at 60, below = the box 50 down, above = the guide at 40: \(out)")
        let none = LuskoMeasureGap.dimensions(reference: r, others: [], guides: [])
        suite.expect(none.isEmpty, "\(name): with nothing to face there is nothing to draw: \(none)")
    }

    // MARK: Guides join the held-mark model

    private static func testHeldGuides(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testGuidesAreHeldMarksThatDeleteClearAndUndo"
        var s = newSession()
        _ = s.handle(.pointerMoved(g(14, 10)), buffer: buffer)
        let v = key(&s, "s", option: true)
        suite.expect(v == .redraw && guideMarks(s) == [.guide(LuskoGuide(axis: .vertical, position: 12))]
                        && s.held.items.first?.mark.displayID == 1,
                     "\(name): Option-S holds a vertical guide snapped to the block's left edge (12): \(v), \(guideMarks(s))")
        suite.expect(key(&s, "s", option: true) == .nothing && s.held.count == 1,
                     "\(name): the same guide again is not stacked: \(s.held.count)")
        let hz = key(&s, "d", option: true)
        suite.expect(hz == .redraw && guideMarks(s).last == .guide(LuskoGuide(axis: .horizontal, position: 9)),
                     "\(name): Option-D holds a horizontal guide snapped to the block's top (9): \(hz), \(guideMarks(s))")
        suite.expect(s.heldPillText == "2 held  \u{00D7} Clear all", "\(name): guides count in the held pill: \(String(describing: s.heldPillText))")

        // The pointer is 18 px from the vertical guide and 1 px from the horizontal one.
        _ = s.handle(.pointerMoved(g(30, 10)), buffer: buffer)
        let del = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(del == .redraw && guideMarks(s) == [.guide(LuskoGuide(axis: .vertical, position: 12))],
                     "\(name): Delete removes just the guide under the pointer: \(del), \(guideMarks(s))")
        let undo = key(&s, "z", command: true)
        suite.expect(undo == .redraw && guideMarks(s) == [.guide(LuskoGuide(axis: .vertical, position: 12)),
                                                          .guide(LuskoGuide(axis: .horizontal, position: 9))],
                     "\(name): Command-Z puts it back where it was: \(undo), \(guideMarks(s))")

        let clear = s.handle(.delete(option: true), buffer: buffer)
        suite.expect(clear == .redraw && s.held.isEmpty, "\(name): Option-Delete clears every guide: \(clear), \(s.held.count)")
        _ = key(&s, "z", command: true)
        suite.expect(s.held.count == 2, "\(name): and Command-Z brings the whole clear back: \(s.held.count)")
        let esc = s.handle(.escape, buffer: buffer)
        suite.expect(esc == .redraw && s.held.isEmpty, "\(name): Esc clears held guides before it closes: \(esc), \(s.held.count)")
        _ = key(&s, "z", command: true)

        // The key Capture+ binds to "remove every guide" does the same here.
        let fromKey = key(&s, "\u{7F}", option: true)
        suite.expect(fromKey == .redraw && s.held.isEmpty, "\(name): Option-Backspace as a key clears them: \(fromKey)")

        // No pointer, no guide.
        var blind = newSession()
        suite.expect(key(&blind, "s", option: true) == .nothing && blind.held.isEmpty, "\(name): without a pointer nothing is placed")
    }

    private static func testGuideBadge(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testGuideBadgeSitsInsetFromTheEdgeAtTheDisplayScale"
        var set = LuskoMeasureHeldSet()
        let vertical = set.add(LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .vertical, position: 300))))
        let horizontal = set.add(LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .horizontal, position: 700))))
        func target(_ x: Int, _ y: Int, scale: Double) -> LuskoMeasureHeldTarget? {
            set.target(at: LuskoMeasurePixel(displayID: 1, x: x, y: y)) { _ in scale }
        }
        // 1x: vertical badge at (300.5, 96), horizontal badge at (96, 700.5).
        suite.expect(target(300, 96, scale: 1) == vertical.map { LuskoMeasureHeldTarget.badge($0.id) },
                     "\(name): a vertical guide's badge is 96 pt down its line: \(String(describing: target(300, 96, scale: 1)))")
        suite.expect(target(96, 700, scale: 1) == horizontal.map { LuskoMeasureHeldTarget.badge($0.id) },
                     "\(name): a horizontal guide's badge is 96 pt in from the left: \(String(describing: target(96, 700, scale: 1)))")
        suite.expect(target(300, 400, scale: 1) == vertical.map { LuskoMeasureHeldTarget.body($0.id) },
                     "\(name): elsewhere on the line is its body: \(String(describing: target(300, 400, scale: 1)))")
        suite.expect(target(500, 500, scale: 1) == nil, "\(name): off every guide is nothing")
        // 2x: the inset and the badge radius double, so the badge is at (300.5, 192).
        suite.expect(target(300, 192, scale: 2) == vertical.map { LuskoMeasureHeldTarget.badge($0.id) },
                     "\(name): at 2x the badge is 192 px down: \(String(describing: target(300, 192, scale: 2)))")
        suite.expect(target(300, 96, scale: 2) == vertical.map { LuskoMeasureHeldTarget.body($0.id) },
                     "\(name): and 96 px down at 2x is only the line: \(String(describing: target(300, 96, scale: 2)))")
        // A guide is one thin line, so where it crosses a held box the guide is what Delete picks.
        var mixed = LuskoMeasureHeldSet()
        mixed.add(LuskoMeasureMark(displayID: 1, kind: .area(LuskoPixelRect(x: 250, y: 350, width: 100, height: 100))))
        let crossing = mixed.add(LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .vertical, position: 300))))
        suite.expect(mixed.target(at: LuskoMeasurePixel(displayID: 1, x: 300, y: 400)) { _ in 1 }
                        == crossing.map { LuskoMeasureHeldTarget.body($0.id) },
                     "\(name): on a held box AND a guide through it, the guide wins")
        // The line is within 3 pt of its pixel column and no further.
        suite.expect(target(303, 400, scale: 1) == vertical.map { LuskoMeasureHeldTarget.body($0.id) } && target(304, 400, scale: 1) == nil,
                     "\(name): 3 px from a 1x guide still hits it, 4 px does not")
    }

    // MARK: Labelled distances

    private static func testDimensions(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testSessionDimensionsAreLabelledAndFollowTheReference"
        // A guide at x 25, then a free area (2,2)-(6,6) held, then a second free area
        // (20,3)-(30,7) on screen.
        var s = newSession()
        _ = s.handle(.pointerMoved(g(25, 20)), buffer: buffer)
        _ = key(&s, "s", option: true)
        for (from, to) in [((2, 2), (6, 6)), ((20, 3), (30, 7))] {
            _ = s.handle(.mouseDown(g(from.0, from.1), secondary: true, command: false), buffer: buffer)
            _ = s.handle(.mouseUp(g(to.0, to.1)), buffer: buffer)
        }
        suite.expect(s.committed?.raw == LuskoPixelRect(x: 20, y: 3, width: 11, height: 5) && s.held.count == 2,
                     "\(name): the second area is on screen and the first is held beside the guide: \(String(describing: s.committed)), \(s.held.count)")
        let live = s.dimensions(on: 1, buffer: buffer)
        func labelled(_ d: LuskoMeasureDimension, _ text: String) -> LuskoMeasureDimension {
            var d = d; d.text = text; return d
        }
        suite.expect(live == [labelled(span(.horizontal, 0, 25, 7), "25 pt"), labelled(span(.horizontal, 25, 40, 7), "15 pt"),
                              labelled(gap(.horizontal, 7, 20, 5), "13 pt")],
                     "\(name): the guide's two distances on the pointer's row, then the 13 px gap from the area on screen to the held one: \(live)")

        // Esc clears the area on screen; hovering the held box makes IT the reference,
        // and it now faces the guide.
        _ = s.handle(.escape, buffer: buffer)
        _ = s.handle(.pointerMoved(g(3, 3)), buffer: buffer)
        let hover = s.dimensions(on: 1, buffer: buffer).filter { $0.kind == .gap }
        suite.expect(hover == [labelled(gap(.horizontal, 7, 25, 4), "18 pt")],
                     "\(name): hovering the held box measures its gap to the guide at 25 (7 to 25): \(hover)")
        _ = s.handle(.pointerMoved(g(35, 28)), buffer: buffer)
        suite.expect(s.dimensions(on: 1, buffer: buffer).filter { $0.kind == .gap }.isEmpty,
                     "\(name): with the pointer on nothing held there is no reference and no gap")
        suite.expect(s.dimensions(on: 99, buffer: buffer).isEmpty, "\(name): an unknown display has none")

        // A 2x display, all one colour: 200 x 100 pixels, 100 x 50 points.
        let retina = LuskoMeasureDisplay(id: 7, frame: CGRect(x: 0, y: 0, width: 100, height: 50),
                                         scale: 2, pixelWidth: 200, pixelHeight: 100)
        let flat = LuskoMeasureFixtures.grid(200, 100) { _, _ in LuskoMeasureFixtures.grey(255) }
        let flatBuffer: (UInt32) -> LuskoPixelBuffer? = { _ in flat }
        var r = LuskoMeasureSession(displays: [retina], units: .logical, sensitivity: 12)
        for x in [50, 120] {
            // Pixel (x, 40) is the point ((x + 0.25) / 2, 50 - 40.25 / 2) on this display.
            _ = r.handle(.pointerMoved(CGPoint(x: (Double(x) + 0.5) / 2, y: 29.75)), buffer: flatBuffer)
            _ = r.handle(.key(characters: "s", command: false, option: true, control: false), buffer: flatBuffer)
        }
        suite.expect(r.guides(on: 7).map(\.position) == [50, 120],
                     "\(name): two guides on the flat 2x display: \(r.guides(on: 7).map(\.position))")
        let pt = r.dimensions(on: 7, buffer: flatBuffer)
        suite.expect(pt.map(\.text) == ["25 pt", "35 pt", "40 pt"] && pt.map(\.length) == [50, 70, 80],
                     "\(name): 50, 70 and 80 px are 25, 35 and 40 pt at 2x: \(pt.map(\.text))")
        r.units = .physical
        suite.expect(r.dimensions(on: 7, buffer: flatBuffer).map(\.text) == ["50 px", "70 px", "80 px"],
                     "\(name): in pixels they are 50, 70 and 80 px")
        r.showUnits = false
        suite.expect(r.dimensions(on: 7, buffer: flatBuffer).map(\.text) == ["50", "70", "80"],
                     "\(name): with units off the labels drop them")
    }

    // MARK: Shift, Space, X

    private static func testSquare(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testShiftMakesASquareAndNeverTrimsIt"
        func sq(_ a: (Int, Int), _ b: (Int, Int)) -> (x: Int, y: Int) {
            LuskoMeasureSnap.squared(from: (x: a.0, y: a.1), to: (x: b.0, y: b.1), imageWidth: 40, imageHeight: 30)
        }
        suite.expect(sq((10, 10), (14, 25)) == (x: 25, y: 25), "\(name): 4 across and 15 down squares to 15: \(sq((10, 10), (14, 25)))")
        suite.expect(sq((10, 10), (14, 3)) == (x: 17, y: 3), "\(name): up and to the right keeps both directions: \(sq((10, 10), (14, 3)))")
        suite.expect(sq((10, 10), (2, 12)) == (x: 2, y: 18), "\(name): left and down: 8 across wins: \(sq((10, 10), (2, 12)))")
        suite.expect(sq((35, 5), (36, 25)) == (x: 39, y: 9),
                     "\(name): the square is cut back to the room on the image (4 to the right edge): \(sq((35, 5), (36, 25)))")
        suite.expect(sq((10, 10), (10, 10)) == (x: 10, y: 10), "\(name): no travel, no size")

        // In the session: Shift squares the drag, never snaps it, and releasing Shift
        // reshapes the area and asks for the trim.
        var s = newSession()
        _ = s.handle(.mouseDown(g(10, 10), secondary: false, command: false), buffer: buffer)
        _ = s.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        let move = s.handle(.mouseDragged(g(14, 25)), buffer: buffer)
        suite.expect(move == .redraw, "\(name): a square drag asks for no trim (it would undo the square): \(move)")
        suite.expect(s.drag.flatMap { s.rawRect(of: $0) } == LuskoPixelRect(x: 10, y: 10, width: 16, height: 16),
                     "\(name): the drag from (10, 10) to (14, 25) with Shift is 16 x 16: \(String(describing: s.drag.flatMap { s.rawRect(of: $0) }))")
        let release = s.handle(.flagsChanged(command: false, shift: false), buffer: buffer)
        suite.expect(release == .snapRequest(displayID: 1, rect: LuskoPixelRect(x: 10, y: 10, width: 5, height: 16)),
                     "\(name): releasing Shift goes back to the 5 x 16 rectangle and asks to snap it: \(release)")
        _ = s.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        let up = s.handle(.mouseUp(g(14, 25)), buffer: buffer)
        suite.expect(up == .redraw && s.committed?.raw == LuskoPixelRect(x: 10, y: 10, width: 16, height: 16),
                     "\(name): letting go with Shift down leaves the 16 x 16 square, untrimmed: \(up), \(String(describing: s.committed?.raw))")
    }

    private static func testSpace(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testSpaceSlidesTheAreaAndStaysOnTheImage"
        func rect(_ s: LuskoMeasureSession) -> LuskoPixelRect? { s.drag.flatMap { s.rawRect(of: $0) } }

        // Space with no drag is ignored, and does not arm the next drag.
        var idle = newSession()
        suite.expect(idle.handle(.space(down: true), buffer: buffer) == .nothing && !idle.spaceHeld,
                     "\(name): Space before a press does nothing")
        _ = idle.handle(.mouseDown(g(10, 10), secondary: false, command: false), buffer: buffer)
        _ = idle.handle(.mouseDragged(g(14, 14)), buffer: buffer)
        suite.expect(rect(idle) == LuskoPixelRect(x: 10, y: 10, width: 5, height: 5), "\(name): the drag resizes as usual: \(String(describing: rect(idle)))")

        var s = newSession()
        _ = s.handle(.mouseDown(g(10, 10), secondary: false, command: false), buffer: buffer)
        _ = s.handle(.mouseDragged(g(14, 14)), buffer: buffer)
        _ = s.handle(.space(down: true), buffer: buffer)
        suite.expect(s.spaceHeld, "\(name): Space during a drag is held")
        let slide = s.handle(.mouseDragged(g(20, 18)), buffer: buffer)
        suite.expect(rect(s) == LuskoPixelRect(x: 16, y: 14, width: 5, height: 5),
                     "\(name): the pointer moved 6 right and 4 down, so the 5 x 5 area moved 6 and 4: \(String(describing: rect(s)))")
        suite.expect(slide == .snapRequest(displayID: 1, rect: LuskoPixelRect(x: 16, y: 14, width: 5, height: 5)),
                     "\(name): and the moved rectangle is asked to snap again: \(slide)")
        let stay = s.handle(.mouseDragged(g(20, 18)), buffer: buffer)
        suite.expect(stay == .nothing, "\(name): a move that goes nowhere changes nothing: \(stay)")
        _ = s.handle(.space(down: false), buffer: buffer)
        _ = s.handle(.mouseDragged(g(25, 22)), buffer: buffer)
        suite.expect(rect(s) == LuskoPixelRect(x: 16, y: 14, width: 10, height: 9),
                     "\(name): after Space comes up the drag resizes again from the moved corner: \(String(describing: rect(s)))")

        // Against the edge: the area stops with its far side on the image.
        var edge = newSession()
        _ = edge.handle(.mouseDown(g(10, 10), secondary: false, command: false), buffer: buffer)
        _ = edge.handle(.mouseDragged(g(14, 14)), buffer: buffer)
        _ = edge.handle(.space(down: true), buffer: buffer)
        _ = edge.handle(.mouseDragged(g(39, 29)), buffer: buffer)
        suite.expect(rect(edge) == LuskoPixelRect(x: 35, y: 25, width: 5, height: 5),
                     "\(name): a move past the bottom right stops at (35, 25) for a 5 x 5 area: \(String(describing: rect(edge)))")
        _ = edge.handle(.mouseDragged(g(0, 0)), buffer: buffer)
        suite.expect(rect(edge) == LuskoPixelRect(x: 0, y: 0, width: 5, height: 5),
                     "\(name): and back past the top left stops at the corner: \(String(describing: rect(edge)))")

        // Letting go forgets Space.
        _ = edge.handle(.mouseUp(g(0, 0)), buffer: buffer)
        suite.expect(!edge.spaceHeld, "\(name): the button coming up releases Space")
    }

    private static func testCrosshair(_ suite: TestSuite) {
        let name = "MeasureGuideTests.testCrosshairKeyToggles"
        var s = newSession()
        suite.expect(!s.crosshair, "\(name): crosshair starts off")
        let on = key(&s, "x")
        suite.expect(on == .redraw && s.crosshair, "\(name): X turns it on: \(on)")
        let off = key(&s, "X")
        suite.expect(off == .redraw && !s.crosshair, "\(name): X again turns it off: \(off)")
        suite.expect(key(&s, "x", command: true) == .nothing && !s.crosshair, "\(name): Command-X is not Measure's")
        suite.expect(key(&s, "x", option: true) == .nothing && !s.crosshair, "\(name): Option-X is not Measure's")
    }
}
