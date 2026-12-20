// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M2: held measurements, picking one of many, removing it, undo
// (docs/lusko/MEASURE.md §2 rows 6-7 and the owner's delete requirement).
// Hand-worked numbers; see `LuskoMeasureTests`.
//
// Pictures: `LuskoMeasureFixtures.blockPicture()` is 40 x 30 white with a grey
// block at x 12...21, y 9...14 (10 x 6), on a 1x display whose frame is
// (0, 0, 40, 30), so `g(x, y)` is the centre of pixel (x, y). Hovering the block
// at (15, 10) gives a run whose horizontal line is y = 10, x 12...21, so its
// delete badge is centred at pixel coordinates (22, 10.5); hovering open space
// gives a run across the whole 40 x 30 picture, badge at x = 40.

import CoreGraphics
import Foundation

enum LuskoMeasureHeldTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureHeldTests.testClickHoldsManyAcrossDisplaysAndDedupes") { testClickHolds(suite) }
        suite.run("MeasureHeldTests.testBadgeClickRemovesJustThatOne") { testBadge(suite) }
        suite.run("MeasureHeldTests.testDeleteKeyRemovesTheSmallestMarkUnderThePointer") { testDeleteKey(suite) }
        suite.run("MeasureHeldTests.testUndoPutsBackWhereItWasAndOnlyOnce") { testUndo(suite) }
        suite.run("MeasureHeldTests.testEscapeClearsHeldBeforeClosing") { testEscape(suite) }
        suite.run("MeasureHeldTests.testCapacityAndPillText") { testCapacityAndPill(suite) }
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }
    private static func g(_ x: Int, _ y: Int, originX: Double = 0) -> CGPoint {
        LuskoMeasureFixtures.global(x, y, originX: originX)
    }

    private static func newSession(displays: [LuskoMeasureDisplay]? = nil) -> LuskoMeasureSession {
        LuskoMeasureSession(displays: displays ?? [LuskoMeasureFixtures.display()], units: .logical, sensitivity: 12)
    }

    /// A press and release in one spot: a click.
    private static func click(_ s: inout LuskoMeasureSession, _ p: CGPoint) {
        _ = s.handle(.mouseDown(p, secondary: false, command: false), buffer: buffer)
        _ = s.handle(.mouseUp(p), buffer: buffer)
    }

    private static func key(_ s: inout LuskoMeasureSession, _ c: String, command: Bool = false) -> LuskoMeasureEffect {
        s.handle(.key(characters: c, command: command, option: false, control: false), buffer: buffer)
    }

    private static func originXs(_ s: LuskoMeasureSession) -> [Int] {
        s.held.items.compactMap { item in
            if case .run(let m) = item.mark.kind { return m.originX }
            return nil
        }
    }

    // MARK: Cases

    private static func testClickHolds(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testClickHoldsManyAcrossDisplaysAndDedupes"
        var s = newSession()
        click(&s, g(15, 10))
        suite.expect(s.held.count == 1 && s.held.items.dropFirst(0).first?.mark.size.width == 10 && s.held.items.dropFirst(0).first?.mark.size.height == 6,
                     "\(name): a click holds the 10 x 6 hover run under it: \(s.held.count)")
        click(&s, g(30, 25))
        click(&s, g(2, 2))
        suite.expect(s.held.count == 3 && originXs(s) == [15, 30, 2],
                     "\(name): three clicks hold three marks, in order: \(originXs(s))")
        click(&s, g(30, 25))
        suite.expect(s.held.count == 3, "\(name): a second click on the same spot does not stack a copy: \(s.held.count)")

        // Marks from two displays are held together.
        let a = LuskoMeasureFixtures.display(id: 1, originX: 0)
        let b = LuskoMeasureFixtures.display(id: 2, originX: 40)
        var two = LuskoMeasureSession(displays: [a, b])
        click(&two, g(15, 10))
        click(&two, g(15, 10, originX: 40))
        suite.expect(two.held.items.map(\.mark.displayID) == [1, 2],
                     "\(name): a mark on each display is held: \(two.held.items.map(\.mark.displayID))")

        // Return holds what is on screen without the mouse.
        var keyboard = newSession()
        _ = keyboard.handle(.pointerMoved(g(15, 10)), buffer: buffer)
        let held = key(&keyboard, "\r")
        suite.expect(held == .redraw && keyboard.held.count == 1,
                     "\(name): Return holds the current mark: \(held), \(keyboard.held.count)")
        suite.expect(key(&keyboard, "\r") == .nothing && keyboard.held.count == 1,
                     "\(name): and holding the same thing twice does nothing")

        // A completed drag is held when the next press begins, and a click while an
        // area is on screen holds that area.
        var drag = newSession()
        _ = drag.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        _ = drag.handle(.mouseUp(g(30, 25)), buffer: buffer)
        suite.expect(drag.held.isEmpty && drag.committed != nil, "\(name): a fresh area is on screen, not yet held")
        click(&drag, g(30, 25))
        suite.expect(drag.held.count == 1 && drag.committed == nil
                        && drag.held.items.dropFirst(0).first?.mark.kind == .area(LuskoPixelRect(x: 5, y: 5, width: 26, height: 21)),
                     "\(name): a click while an area is on screen holds that area: \(drag.held.count)")

        // Dragging a second area while the first is on screen holds the first and shows the second.
        var second = newSession()
        _ = second.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        _ = second.handle(.mouseUp(g(30, 25)), buffer: buffer)
        _ = second.handle(.mouseDown(g(8, 8), secondary: false, command: false), buffer: buffer)
        _ = second.handle(.mouseUp(g(18, 18)), buffer: buffer)
        suite.expect(second.held.items.map(\.mark.kind) == [.area(LuskoPixelRect(x: 5, y: 5, width: 26, height: 21))]
                        && second.committed?.raw == LuskoPixelRect(x: 8, y: 8, width: 11, height: 11),
                     "\(name): the first area is held and the second is on screen: \(second.held.count), \(String(describing: second.committed?.raw))")
    }

    private static func testBadge(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testBadgeClickRemovesJustThatOne"
        var s = newSession()
        click(&s, g(15, 10))
        click(&s, g(30, 25))
        click(&s, g(2, 2))
        suite.expect(s.held.count == 3, "\(name): three held to start: \(s.held.count)")

        // The block run's badge is at pixel (22, 10.5).
        _ = s.handle(.pointerMoved(g(22, 10)), buffer: buffer)
        suite.expect(s.heldTarget() == s.held.items.first.map { LuskoMeasureHeldTarget.badge($0.id) },
                     "\(name): the pointer on (22, 10) is on the first mark's badge: \(String(describing: s.heldTarget()))")
        let down = s.handle(.mouseDown(g(22, 10), secondary: false, command: false), buffer: buffer)
        let up = s.handle(.mouseUp(g(22, 10)), buffer: buffer)
        suite.expect(down == .redraw && up == .nothing && originXs(s) == [30, 2],
                     "\(name): pressing the badge removes exactly that mark and holds nothing: \(originXs(s)), \(up)")

        // Far from every badge a press holds instead of removing.
        click(&s, g(20, 20))
        suite.expect(originXs(s) == [30, 2, 20],
                     "\(name): a click 18 px from any badge holds a new mark: \(originXs(s))")
        suite.expect(s.drag == nil, "\(name): the badge press started no drag")

        // On a 2x display the badge is still 9 points wide: 18 pixels.
        let retina = LuskoMeasureDisplay(id: 5, frame: CGRect(x: 0, y: 0, width: 20, height: 10),
                                         scale: 2, pixelWidth: 40, pixelHeight: 20)
        let flat = LuskoMeasureFixtures.grid(40, 20) { _, _ in LuskoMeasureFixtures.grey(255) }
        let flatBuffer: (UInt32) -> LuskoPixelBuffer? = { _ in flat }
        var r = LuskoMeasureSession(displays: [retina])
        _ = r.handle(.pointerMoved(CGPoint(x: 5, y: 5)), buffer: flatBuffer)
        _ = r.handle(.mouseDown(CGPoint(x: 5, y: 5), secondary: false, command: false), buffer: flatBuffer)
        _ = r.handle(.mouseUp(CGPoint(x: 5, y: 5)), buffer: flatBuffer)
        // The run is 40 px wide, so its badge is at pixel x = 40, y = 10 + 0.5 (the press is pixel (10, 10)).
        // 17 px left of it is inside the 18 px radius, 19 px is outside.
        _ = r.handle(.pointerMoved(CGPoint(x: (40 - 17.5) / 2, y: 5)), buffer: flatBuffer)
        let near = r.heldTarget()
        _ = r.handle(.pointerMoved(CGPoint(x: (40 - 19.5) / 2, y: 4)), buffer: flatBuffer)
        let far = r.heldTarget()
        var nearIsBadge = false
        if case .badge? = near { nearIsBadge = true }
        var farIsBadge = false
        if case .badge? = far { farIsBadge = true }
        suite.expect(nearIsBadge && !farIsBadge,
                     "\(name): the 9 pt badge radius is 18 px on a 2x display: near \(String(describing: near)), far \(String(describing: far))")
    }

    private static func testDeleteKey(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testDeleteKeyRemovesTheSmallestMarkUnderThePointer"
        var s = newSession()
        // Hold the big area (5, 5, 26 x 21), then the block run inside it.
        _ = s.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        _ = s.handle(.mouseUp(g(30, 25)), buffer: buffer)
        click(&s, g(15, 10))
        click(&s, g(15, 10))
        suite.expect(s.held.count == 2, "\(name): the area and the run are both held: \(s.held.count)")

        _ = s.handle(.pointerMoved(g(12, 10)), buffer: buffer)
        suite.expect(s.heldTarget() == s.held.items.dropFirst(1).first.map { LuskoMeasureHeldTarget.body($0.id) },
                     "\(name): under the pointer the small run beats the large area: \(String(describing: s.heldTarget()))")
        let first = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(first == .redraw && s.held.count == 1 && s.held.items.dropFirst(0).first?.mark.kind == .area(LuskoPixelRect(x: 5, y: 5, width: 26, height: 21)),
                     "\(name): Delete removes the run, not the area: \(s.held.count)")

        _ = s.handle(.pointerMoved(g(35, 28)), buffer: buffer)
        let nothing = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(nothing == .nothing && s.held.count == 1,
                     "\(name): Delete with the pointer on nothing held changes nothing: \(nothing)")

        _ = s.handle(.pointerMoved(g(7, 20)), buffer: buffer)
        let second = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(second == .redraw && s.held.isEmpty, "\(name): inside the area only, Delete removes the area")
        suite.expect(s.handle(.delete(option: false), buffer: buffer) == .nothing, "\(name): and with none held nothing happens")
    }

    private static func testUndo(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testUndoPutsBackWhereItWasAndOnlyOnce"
        var s = newSession()
        click(&s, g(15, 10))
        click(&s, g(30, 25))
        click(&s, g(2, 2))
        _ = s.handle(.pointerMoved(g(12, 10)), buffer: buffer)
        _ = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(originXs(s) == [30, 2], "\(name): the first mark is deleted: \(originXs(s))")
        suite.expect(s.held.canUndo, "\(name): and the delete can be undone")

        let undone = key(&s, "z", command: true)
        suite.expect(undone == .redraw && originXs(s) == [15, 30, 2],
                     "\(name): Command-Z puts it back at the front, where it was: \(originXs(s))")
        let again = key(&s, "z", command: true)
        suite.expect(again == .nothing && originXs(s) == [15, 30, 2],
                     "\(name): a second Command-Z has nothing to restore: \(again), \(originXs(s))")

        let all = s.handle(.delete(option: true), buffer: buffer)
        suite.expect(all == .redraw && s.held.isEmpty && s.held.canUndo,
                     "\(name): Option-Delete clears everything and can be undone")
        _ = key(&s, "z", command: true)
        suite.expect(originXs(s) == [15, 30, 2], "\(name): one Command-Z brings all three back in order: \(originXs(s))")

        // Clearing nothing is not an undoable step: the last real removal stays undoable.
        var fresh = newSession()
        suite.expect(fresh.handle(.delete(option: true), buffer: buffer) == .nothing && !fresh.held.canUndo,
                     "\(name): clearing an empty set does nothing")
        // A press on Command-Z with other keys' modifiers is not an undo.
        suite.expect(s.handle(.key(characters: "z", command: true, option: true, control: false), buffer: buffer) == .nothing,
                     "\(name): Option-Command-Z is not Measure's")
    }

    private static func testEscape(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testEscapeClearsHeldBeforeClosing"
        var s = newSession()
        click(&s, g(15, 10))
        // An area completed after one mark is held.
        _ = s.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        _ = s.handle(.mouseUp(g(30, 25)), buffer: buffer)
        let area = LuskoPixelRect(x: 5, y: 5, width: 26, height: 21)
        suite.expect(s.committed?.raw == area && s.held.count == 1, "\(name): an area on screen and one mark held")

        let first = s.handle(.escape, buffer: buffer)
        suite.expect(first == .redraw && s.committed == nil && s.held.count == 1,
                     "\(name): the first Esc clears the area and keeps what is held: \(first)")
        let second = s.handle(.escape, buffer: buffer)
        suite.expect(second == .redraw && s.held.isEmpty,
                     "\(name): the second Esc clears the held marks, it does not close: \(second)")
        let third = s.handle(.escape, buffer: buffer)
        suite.expect(third == .close, "\(name): the third Esc closes: \(third)")

        // Esc during a new drag cancels the drag and brings the area that was on screen back.
        var d = newSession()
        _ = d.handle(.mouseDown(g(5, 5), secondary: false, command: false), buffer: buffer)
        _ = d.handle(.mouseUp(g(30, 25)), buffer: buffer)
        _ = d.handle(.mouseDown(g(10, 10), secondary: false, command: false), buffer: buffer)
        suite.expect(d.committed == nil, "\(name): a press takes the area off the screen while it is down")
        _ = d.handle(.mouseDragged(g(20, 20)), buffer: buffer)
        let cancelled = d.handle(.escape, buffer: buffer)
        suite.expect(cancelled == .redraw && d.committed?.raw == area && d.drag == nil && d.held.isEmpty,
                     "\(name): Esc mid-drag cancels it and the earlier area is back, not lost: \(String(describing: d.committed))")
    }

    private static func area(_ i: Int) -> LuskoMeasureMark {
        LuskoMeasureMark(displayID: 1, kind: .area(LuskoPixelRect(x: i, y: 0, width: 1, height: 1)))
    }

    private static func testCapacityAndPill(_ suite: TestSuite) {
        let name = "MeasureHeldTests.testCapacityAndPillText"
        var set = LuskoMeasureHeldSet()
        for i in 0..<200 { set.add(area(i)) }
        suite.expect(set.count == 200, "\(name): 200 marks fit: \(set.count)")
        suite.expect(set.add(area(500)) == nil && set.count == 200, "\(name): the 201st is refused: \(set.count)")
        suite.expect(set.add(area(3)) == nil, "\(name): and so is a duplicate")

        var s = newSession()
        click(&s, g(15, 10))
        click(&s, g(30, 25))
        suite.expect(s.heldPillText == "2 held  \u{00D7} Clear all", "\(name): the pill counts them: \(String(describing: s.heldPillText))")
        let cleared = s.handle(.clearHeld, buffer: buffer)
        suite.expect(cleared == .redraw && s.held.isEmpty, "\(name): clicking the pill clears them all")
        suite.expect(s.heldPillText == "\u{2318}Z Undo delete", "\(name): with only an undo left the pill says so: \(String(describing: s.heldPillText))")
        _ = key(&s, "z", command: true)
        suite.expect(s.heldPillText == "2 held  \u{00D7} Clear all",
                     "\(name): after the undo the count is back and there is nothing left to undo: \(String(describing: s.heldPillText))")
        _ = s.handle(.delete(option: true), buffer: buffer)
        _ = key(&s, "z", command: true)
        _ = s.handle(.pointerMoved(g(12, 10)), buffer: buffer)
        _ = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(s.heldPillText == "1 held  \u{00D7} Clear all  \u{2318}Z Undo",
                     "\(name): one removal leaves a count and the undo hint: \(String(describing: s.heldPillText))")
        var empty = newSession()
        suite.expect(empty.heldPillText == nil && empty.handle(.clearHeld, buffer: buffer) == .nothing,
                     "\(name): with nothing held and nothing to undo there is no pill")
    }
}
