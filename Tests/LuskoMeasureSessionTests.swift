// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M1: the pure session state machine (docs/lusko/MEASURE.md §4.5,
// §4.6, §5.3). Hand-worked numbers; see `LuskoMeasureTests`.
//
// Pictures: `LuskoMeasureFixtures.blockPicture()` is 40 x 30 white with a grey
// block at x 12...21, y 9...14 (10 x 6), shown on a 1x display whose frame is
// (0, 0, 40, 30), so `global(x, y)` is the centre of pixel (x, y).

import CoreGraphics
import Foundation

enum LuskoMeasureSessionTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureSessionTests.testEscapeOrder") { testEscapeOrder(suite) }
        suite.run("MeasureSessionTests.testClickVersusDragThreshold") { testClickVersusDrag(suite) }
        suite.run("MeasureSessionTests.testKeyMapReusesRulerKeys") { testKeyMap(suite) }
        suite.run("MeasureSessionTests.testCopyTextFollowsUnitsAndScale") { testCopyText(suite) }
        suite.run("MeasureSessionTests.testPointerOnAnotherDisplayDuringDragIsClamped") { testClampedToStartDisplay(suite) }
        suite.run("MeasureSessionTests.testSnapAnswersApplyOnlyToTheDragTheyWereAskedFor") { testSnapAnswers(suite) }
        suite.run("MeasureSessionTests.testHoverRunAndAreaPriority") { testHoverAndPriority(suite) }
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }
    private static func g(_ x: Int, _ y: Int) -> CGPoint { LuskoMeasureFixtures.global(x, y) }

    private static func newSession(sensitivity: Int = 12) -> LuskoMeasureSession {
        LuskoMeasureSession(displays: [LuskoMeasureFixtures.display()], units: .logical, sensitivity: sensitivity)
    }

    private static func press(_ s: inout LuskoMeasureSession, _ p: CGPoint) {
        _ = s.handle(.mouseDown(p, secondary: false, command: false), buffer: buffer)
    }

    /// A completed drag from pixel (5, 5) to (30, 25): raw (5, 5, 26 x 21).
    private static func commitDrag(_ s: inout LuskoMeasureSession) {
        press(&s, g(5, 5))
        _ = s.handle(.mouseDragged(g(30, 25)), buffer: buffer)
        _ = s.handle(.mouseUp(g(30, 25)), buffer: buffer)
    }

    private static func testEscapeOrder(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testEscapeOrder"
        var s = newSession()
        press(&s, g(5, 5))
        suite.expect(s.drag != nil, "\(name): a press starts a drag")
        let first = s.handle(.escape, buffer: buffer)
        suite.expect(first == .redraw && s.drag == nil && s.committed == nil,
                     "\(name): Esc during a drag cancels it and goes back to hovering: \(first)")

        commitDrag(&s)
        suite.expect(s.committed?.raw == LuskoPixelRect(x: 5, y: 5, width: 26, height: 21),
                     "\(name): releasing leaves the area (5, 5, 26 x 21) on screen: \(String(describing: s.committed))")
        let second = s.handle(.escape, buffer: buffer)
        suite.expect(second == .redraw && s.committed == nil,
                     "\(name): Esc clears the area, it does not close: \(second)")
        let third = s.handle(.escape, buffer: buffer)
        suite.expect(third == .close, "\(name): Esc with nothing left closes: \(third)")
    }

    private static func testClickVersusDrag(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testClickVersusDragThreshold"
        // A press that ends 1.1 points away is a click: no area is left, the hover run is held (M2).
        var click = newSession()
        press(&click, g(5, 5))
        let end = CGPoint(x: g(5, 5).x + 1, y: g(5, 5).y + 0.5)
        let up = click.handle(.mouseUp(end), buffer: buffer)
        suite.expect(up == .redraw && click.drag == nil && click.committed == nil,
                     "\(name): ending 1.1 pt from the press is a click, no area: \(up), \(String(describing: click.committed))")
        suite.expect(click.held.count == 1, "\(name): and a click holds the hover run under it (M2): \(click.held.count)")

        // 3 points away is a drag: the area is left and a snap is asked for.
        var drag = newSession()
        press(&drag, g(5, 5))
        let dragUp = drag.handle(.mouseUp(g(8, 5)), buffer: buffer)
        suite.expect(drag.committed?.raw == LuskoPixelRect(x: 5, y: 5, width: 4, height: 1),
                     "\(name): ending 3 pt away leaves the area (5, 5, 4 x 1): \(String(describing: drag.committed))")
        suite.expect(dragUp == .snapRequest(displayID: 1, rect: LuskoPixelRect(x: 5, y: 5, width: 4, height: 1)),
                     "\(name): and asks for it to be snapped: \(dragUp)")

        // Once it is a drag it stays one, even if the pointer comes back.
        var back = newSession()
        press(&back, g(5, 5))
        _ = back.handle(.mouseDragged(g(20, 5)), buffer: buffer)
        _ = back.handle(.mouseDragged(g(5, 5)), buffer: buffer)
        _ = back.handle(.mouseUp(g(5, 5)), buffer: buffer)
        suite.expect(back.committed?.raw == LuskoPixelRect(x: 5, y: 5, width: 1, height: 1),
                     "\(name): going out and back leaves the 1 x 1 pixel, not a click: \(String(describing: back.committed))")
    }

    private static func testKeyMap(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testKeyMapReusesRulerKeys"
        func key(_ s: inout LuskoMeasureSession, _ c: String, command: Bool = false, option: Bool = false,
                 control: Bool = false) -> LuskoMeasureEffect {
            s.handle(.key(characters: c, command: command, option: option, control: control), buffer: buffer)
        }

        var s = newSession(sensitivity: 12)
        let more = key(&s, ".")
        suite.expect(more == .persist && s.sensitivity == 16, "\(name): . is more sensitive by 4: \(more), \(s.sensitivity)")
        let less = key(&s, ",")
        suite.expect(less == .persist && s.sensitivity == 12, "\(name): , is less sensitive by 4: \(less), \(s.sensitivity)")

        var top = newSession(sensitivity: 98)
        let toTop = key(&top, ".")
        suite.expect(toTop == .persist && top.sensitivity == 100, "\(name): 98 + 4 clamps to 100: \(top.sensitivity)")
        let stuck = key(&top, ".")
        suite.expect(stuck == .nothing && top.sensitivity == 100, "\(name): at 100 nothing changes: \(stuck)")

        var bottom = newSession(sensitivity: 2)
        let toBottom = key(&bottom, ",")
        suite.expect(toBottom == .persist && bottom.sensitivity == 0, "\(name): 2 - 4 clamps to 0: \(bottom.sensitivity)")
        suite.expect(key(&bottom, ",") == .nothing, "\(name): at 0 nothing changes")

        var units = newSession()
        let toggled = key(&units, "u")
        suite.expect(toggled == .persist && units.units == .physical, "\(name): U switches to pixels: \(toggled)")
        _ = key(&units, "U")
        suite.expect(units.units == .logical, "\(name): and back")

        // Copy needs something under the pointer: the block is 10 x 6.
        var copy = newSession()
        _ = copy.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        let m = key(&copy, "m")
        suite.expect(m == .copy("10 \u{00D7} 6 pt"), "\(name): M copies the hover size: \(m)")
        let cmdC = key(&copy, "c", command: true)
        suite.expect(cmdC == .copy("10 \u{00D7} 6 pt"), "\(name): Command-C copies it too: \(cmdC)")

        // Chords that are not Measure's are ignored.
        let beforeUnits = copy.units
        suite.expect(key(&copy, "u", command: true) == .nothing && copy.units == beforeUnits,
                     "\(name): Command-U does nothing")
        suite.expect(key(&copy, "u", control: true) == .nothing && copy.units == beforeUnits,
                     "\(name): Control-U does nothing")
        suite.expect(key(&copy, "m", command: true) == .nothing, "\(name): Command-M does nothing")
        suite.expect(key(&copy, "q", option: true) == .nothing, "\(name): Option-Q is not a Measure key")
        suite.expect(key(&copy, "z") == .nothing, "\(name): an unrelated key does nothing")

        var empty = newSession()
        suite.expect(key(&empty, "m") == .nothing, "\(name): with nothing under the pointer M copies nothing")
    }

    private static func testCopyText(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testCopyTextFollowsUnitsAndScale"
        // A 2x display: 20 x 10 points, 40 x 20 pixels, all one colour, so the
        // hover run is the whole picture: 40 x 20 px.
        let retina = LuskoMeasureDisplay(id: 7, frame: CGRect(x: 0, y: 0, width: 20, height: 10),
                                         scale: 2, pixelWidth: 40, pixelHeight: 20)
        let flat = LuskoMeasureFixtures.grid(40, 20) { _, _ in LuskoMeasureFixtures.grey(255) }
        let flatBuffer: (UInt32) -> LuskoPixelBuffer? = { _ in flat }
        var s = LuskoMeasureSession(displays: [retina], units: .logical)
        _ = s.handle(.pointerMoved(CGPoint(x: 5, y: 5)), buffer: flatBuffer)
        let points = s.handle(.key(characters: "m", command: false, option: false, control: false), buffer: flatBuffer)
        suite.expect(points == .copy("20 \u{00D7} 10 pt"), "\(name): 40 x 20 px at 2x is 20 \u{00D7} 10 pt: \(points)")
        _ = s.handle(.key(characters: "u", command: false, option: false, control: false), buffer: flatBuffer)
        let pixels = s.handle(.key(characters: "m", command: false, option: false, control: false), buffer: flatBuffer)
        suite.expect(pixels == .copy("40 \u{00D7} 20 px"), "\(name): in pixels it is 40 \u{00D7} 20 px: \(pixels)")
    }

    private static func testClampedToStartDisplay(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testPointerOnAnotherDisplayDuringDragIsClamped"
        let a = LuskoMeasureFixtures.display(id: 1, originX: 0)
        let b = LuskoMeasureFixtures.display(id: 2, originX: 40)
        var s = LuskoMeasureSession(displays: [a, b])
        press(&s, g(10, 10))
        // The pointer is now on display B, at B's pixel (20, 10). The drag stays on A.
        let moved = s.handle(.mouseDragged(LuskoMeasureFixtures.global(20, 10, originX: 40)), buffer: buffer)
        let expected = LuskoPixelRect(x: 10, y: 10, width: 30, height: 1)
        suite.expect(moved == .snapRequest(displayID: 1, rect: expected),
                     "\(name): the rect runs to display A's last column (39), not into B: \(moved)")
        let up = s.handle(.mouseUp(LuskoMeasureFixtures.global(20, 10, originX: 40)), buffer: buffer)
        suite.expect(s.committed?.displayID == 1 && s.committed?.raw == expected,
                     "\(name): the area is left on display A: \(String(describing: s.committed))")
        _ = up
        // And the hover pointer goes to whichever display it is over.
        var hover = LuskoMeasureSession(displays: [a, b])
        _ = hover.handle(.pointerMoved(LuskoMeasureFixtures.global(20, 10, originX: 40)), buffer: buffer)
        suite.expect(hover.pointer == LuskoMeasurePixel(displayID: 2, x: 20, y: 10),
                     "\(name): hovering over B measures on B: \(String(describing: hover.pointer))")
    }

    private static func testSnapAnswers(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testSnapAnswersApplyOnlyToTheDragTheyWereAskedFor"
        let raw = LuskoPixelRect(x: 5, y: 5, width: 26, height: 21)
        let snapped = LuskoPixelRect(x: 12, y: 9, width: 10, height: 6)
        var s = newSession()
        press(&s, g(5, 5))
        let asked = s.handle(.mouseDragged(g(30, 25)), buffer: buffer)
        suite.expect(asked == .snapRequest(displayID: 1, rect: raw), "\(name): a drag past the slop asks to snap: \(asked)")
        suite.expect(s.currentMark(buffer: buffer)?.kind == .area(raw),
                     "\(name): until the answer arrives the raw drag is drawn")

        let stale = s.handle(.snapResolved(displayID: 1, raw: LuskoPixelRect(x: 5, y: 5, width: 10, height: 10),
                                           snapped: LuskoPixelRect(x: 6, y: 6, width: 2, height: 2)), buffer: buffer)
        suite.expect(stale == .nothing && s.currentMark(buffer: buffer)?.kind == .area(raw),
                     "\(name): an answer for an older drag is dropped: \(stale)")

        let fresh = s.handle(.snapResolved(displayID: 1, raw: raw, snapped: snapped), buffer: buffer)
        suite.expect(fresh == .redraw && s.currentMark(buffer: buffer)?.kind == .area(snapped),
                     "\(name): the answer for this drag is drawn: \(fresh)")

        // Holding Command turns snapping off; letting go asks again.
        let free = s.handle(.flagsChanged(command: true), buffer: buffer)
        suite.expect(free == .redraw && s.currentMark(buffer: buffer)?.kind == .area(raw),
                     "\(name): Command mid-drag goes back to the raw drag: \(free)")
        let again = s.handle(.flagsChanged(command: false), buffer: buffer)
        suite.expect(again == .snapRequest(displayID: 1, rect: raw), "\(name): releasing Command asks to snap again: \(again)")

        // A right-button drag never snaps.
        var right = newSession()
        _ = right.handle(.mouseDown(g(5, 5), secondary: true, command: false), buffer: buffer)
        let rightMove = right.handle(.mouseDragged(g(30, 25)), buffer: buffer)
        suite.expect(rightMove == .redraw, "\(name): a secondary-button drag redraws and never asks to snap: \(rightMove)")

        // After release the answer still lands on the area left on screen.
        var done = newSession()
        commitDrag(&done)
        suite.expect(done.currentMark(buffer: buffer)?.kind == .area(raw), "\(name): the released area starts as the raw drag")
        let landed = done.handle(.snapResolved(displayID: 1, raw: raw, snapped: snapped), buffer: buffer)
        suite.expect(landed == .redraw && done.currentMark(buffer: buffer)?.kind == .area(snapped),
                     "\(name): the answer snaps the released area: \(landed)")
    }

    private static func testHoverAndPriority(_ suite: TestSuite) {
        let name = "MeasureSessionTests.testHoverRunAndAreaPriority"
        var s = newSession()
        suite.expect(s.currentMark(buffer: buffer) == nil, "\(name): nothing under the pointer, nothing shown")
        _ = s.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        let hover = s.currentMark(buffer: buffer)
        suite.expect(hover?.size.width == 10 && hover?.size.height == 6 && hover?.reachedScreenEdge == false,
                     "\(name): hovering the block reads 10 x 6, not at a screen edge: \(String(describing: hover?.size))")
        suite.expect(hover.map { s.labelText(for: $0) } == "10 \u{00D7} 6 pt",
                     "\(name): the label is the size alone when no scan reached an edge")
        _ = s.handle(.pointerMoved(g(30, 25)), buffer: buffer)
        let open = s.currentMark(buffer: buffer)
        suite.expect(open.map { s.labelText(for: $0) } == "40 \u{00D7} 30 pt (screen edge)",
                     "\(name): and says so when one did")
        suite.expect(open?.size.width == 40 && open?.size.height == 30 && open?.reachedScreenEdge == true,
                     "\(name): open space runs to the screen edges, 40 x 30: \(String(describing: open?.size))")

        commitDrag(&s)
        _ = s.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        suite.expect(s.currentMark(buffer: buffer)?.kind == .area(LuskoPixelRect(x: 5, y: 5, width: 26, height: 21)),
                     "\(name): a released area wins over the hover run")
        let dims = s.currentMark(buffer: buffer).map { s.dimensionLabels(for: $0) }
        suite.expect(dims == LuskoMeasureDimensions(width: "26 pt", height: "21 pt"),
                     "\(name): an area carries its width and its height separately: \(String(describing: dims))")
        _ = s.handle(.key(characters: "u", command: false, option: false, control: false), buffer: buffer)
        let physical = s.currentMark(buffer: buffer).map { s.dimensionLabels(for: $0) }
        suite.expect(physical == LuskoMeasureDimensions(width: "26 px", height: "21 px"),
                     "\(name): in pixels they read px: \(String(describing: physical))")
        _ = s.handle(.key(characters: "u", command: false, option: false, control: false), buffer: buffer)
        _ = s.handle(.escape, buffer: buffer)
        suite.expect(s.currentMark(buffer: buffer)?.size.width == 10,
                     "\(name): after Esc the hover run is back")
    }
}
