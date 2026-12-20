// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M4: live mode's refresh schedule and saving the measurement as an image
// (docs/lusko/MEASURE.md §2 rows 15 and 16). Hand-worked numbers; see `LuskoMeasureTests`.

import CoreGraphics
import Foundation

enum LuskoMeasureSaveTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureSaveTests.testPlanPadsUnionsAndClampsTheCrop") { testPlan(suite) }
        suite.run("MeasureSaveTests.testOneXDownscalesOnlyAHighDensityDisplay") { testOneX(suite) }
        suite.run("MeasureSaveTests.testWhichMarksAreExported") { testMarks(suite) }
        suite.run("MeasureSaveTests.testSaveKeysAskTheSessionForAnExport") { testKeys(suite) }
        suite.run("MeasureSaveTests.testFileNameIsDatedAndUnique") { testFileName(suite) }
        suite.run("MeasureSaveTests.testSendNeedsCapturePlusAndADestination") { testSendDecision(suite) }
        suite.run("MeasureLiveTests.testFrozenNeverRefreshes") { testFrozen(suite) }
        suite.run("MeasureLiveTests.testOnlyTheNewestActivityCaptures") { testNewestWins(suite) }
        suite.run("MeasureLiveTests.testActivityDuringACaptureIsPickedUpAfterIt") { testDuringCapture(suite) }
        suite.run("MeasureLiveTests.testOnlyPeopleCauseActivity") { testIsActivity(suite) }
        suite.run("MeasureLiveTests.testRefreshedContentForgetsTheObject") { testContentRefreshed(suite) }
    }

    /// 200 x 150 points at 2x: a 400 x 300 capture.
    private static let retina = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 150),
                                                    scale: 2, pixelWidth: 400, pixelHeight: 300)

    private static func area(_ display: UInt32, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> LuskoMeasureMark {
        LuskoMeasureMark(displayID: display, kind: .area(LuskoPixelRect(x: x, y: y, width: w, height: h)))
    }

    private static func testPlan(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testPlanPadsUnionsAndClampsTheCrop"
        let box = area(1, 100, 80, 50, 40)
        let padded = LuskoMeasureSave.plan(marks: [box], display: retina, padding: 10, oneX: false)
        suite.expect(padded == LuskoMeasureSave.Plan(crop: LuskoPixelRect(x: 80, y: 60, width: 90, height: 80),
                                                     outputWidth: 90, outputHeight: 80, outputScale: 2),
                     "\(name): 10 pt is 20 px on a 2x display: \(String(describing: padded))")
        let tight = LuskoMeasureSave.plan(marks: [box], display: retina, padding: 0, oneX: false)
        suite.expect(tight?.crop == LuskoPixelRect(x: 100, y: 80, width: 50, height: 40),
                     "\(name): no padding crops to the mark exactly: \(String(describing: tight?.crop))")

        let corner = LuskoMeasureSave.plan(marks: [area(1, 5, 3, 20, 10)], display: retina, padding: 10, oneX: false)
        suite.expect(corner?.crop == LuskoPixelRect(x: 0, y: 0, width: 45, height: 33),
                     "\(name): padding stops at the capture's edge: \(String(describing: corner?.crop))")

        let two = LuskoMeasureSave.plan(marks: [box, area(1, 10, 20, 30, 30)], display: retina, padding: 0, oneX: false)
        suite.expect(two?.crop == LuskoPixelRect(x: 10, y: 20, width: 140, height: 100),
                     "\(name): several marks crop to their union: \(String(describing: two?.crop))")

        let guide = LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .vertical, position: 50)))
        let guides = LuskoMeasureSave.plan(marks: [guide], display: retina, padding: 10, oneX: false)
        suite.expect(guides?.crop == LuskoPixelRect(x: 0, y: 0, width: 400, height: 300),
                     "\(name): guides alone export the whole display: \(String(describing: guides?.crop))")
        let withGuide = LuskoMeasureSave.plan(marks: [guide, box], display: retina, padding: 0, oneX: false)
        suite.expect(withGuide?.crop == LuskoPixelRect(x: 100, y: 80, width: 50, height: 40),
                     "\(name): a guide does not widen the crop of a box")

        // Padding is capped at 200 pt: 900 on a 1x 2000 px display reaches 800...1210, not 100...1910.
        let big = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 2000, height: 2000),
                                      scale: 1, pixelWidth: 2000, pixelHeight: 2000)
        let capped = LuskoMeasureSave.plan(marks: [area(1, 1000, 1000, 10, 10)], display: big, padding: 900, oneX: false)
        suite.expect(capped?.crop == LuskoPixelRect(x: 800, y: 800, width: 410, height: 410),
                     "\(name): 900 pt of padding is capped at 200: \(String(describing: capped?.crop))")
        suite.expect(LuskoMeasureSave.clampedPadding(-4) == 0 && LuskoMeasureSave.clampedPadding(900) == 200
                        && LuskoMeasureSave.clampedPadding(40) == 40, "\(name): padding clamps to 0...200")

        let hover = LuskoRuler.measure(LuskoMeasureFixtures.blockPicture(), x: 15, y: 10, sensitivity: 12)
        let runMark = hover.map { LuskoMeasureMark(displayID: 1, kind: .run($0)) }
        suite.expect(runMark.flatMap(LuskoMeasureSave.extent(of:)) == LuskoPixelRect(x: 12, y: 9, width: 10, height: 6),
                     "\(name): a hover run covers the pixels it measured: \(String(describing: runMark.flatMap(LuskoMeasureSave.extent(of:))))")
        suite.expect(LuskoMeasureSave.plan(marks: [box], display: LuskoMeasureDisplay(id: 1, frame: .zero, scale: 2, pixelWidth: 0, pixelHeight: 0),
                                           padding: 0, oneX: false) == nil,
                     "\(name): a display with no pixels has no plan")
    }

    private static func testOneX(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testOneXDownscalesOnlyAHighDensityDisplay"
        let box = area(1, 100, 80, 50, 40)
        let half = LuskoMeasureSave.plan(marks: [box], display: retina, padding: 10, oneX: true)
        suite.expect(half == LuskoMeasureSave.Plan(crop: LuskoPixelRect(x: 80, y: 60, width: 90, height: 80),
                                                   outputWidth: 45, outputHeight: 40, outputScale: 1),
                     "\(name): a 90 x 80 px crop at 2x becomes 45 x 40 at 1x: \(String(describing: half))")
        let odd = LuskoMeasureSave.plan(marks: [area(1, 100, 80, 51, 40)], display: retina, padding: 10, oneX: true)
        suite.expect(odd?.outputWidth == 46, "\(name): 91 px at 2x rounds to 46: \(String(describing: odd?.outputWidth))")
        let sliver = LuskoMeasureSave.plan(marks: [area(1, 100, 80, 1, 1)], display: retina, padding: 0, oneX: true)
        let triple = LuskoMeasureDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 200, height: 150), scale: 3, pixelWidth: 600, pixelHeight: 450)
        let thin = LuskoMeasureSave.plan(marks: [area(1, 100, 80, 1, 1)], display: triple, padding: 0, oneX: true)
        suite.expect(sliver?.outputWidth == 1 && sliver?.outputHeight == 1
                        && thin?.outputWidth == 1 && thin?.outputHeight == 1,
                     "\(name): the file is never 0 pixels wide, even for 1 px at 3x")
        let one = LuskoMeasureFixtures.display()
        let flat = LuskoMeasureSave.plan(marks: [area(1, 5, 5, 10, 10)], display: one, padding: 0, oneX: true)
        suite.expect(flat == LuskoMeasureSave.Plan(crop: LuskoPixelRect(x: 5, y: 5, width: 10, height: 10),
                                                   outputWidth: 10, outputHeight: 10, outputScale: 1),
                     "\(name): a 1x display has nothing to downscale: \(String(describing: flat))")
        let kept = LuskoMeasureSave.plan(marks: [box], display: retina, padding: 10, oneX: false)
        suite.expect(kept?.outputWidth == 90 && kept?.outputScale == 2, "\(name): off keeps the display's own pixels")
    }

    private static func testMarks(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testWhichMarksAreExported"
        let a1 = area(1, 0, 0, 5, 5), a2 = area(1, 10, 10, 5, 5), b1 = area(2, 1, 1, 4, 4), c = area(2, 20, 20, 3, 3)
        let current = LuskoMeasureSave.marksToExport(held: [a1, a2, b1], current: c, pointerDisplay: 1)
        suite.expect(current?.displayID == 2 && current?.marks == [b1, c],
                     "\(name): the measurement on screen picks its display and joins what is held there")
        let dup = LuskoMeasureSave.marksToExport(held: [a1, b1], current: b1, pointerDisplay: 1)
        suite.expect(dup?.displayID == 2 && dup?.marks == [b1], "\(name): a held mark that is also on screen is drawn once")
        let pointer = LuskoMeasureSave.marksToExport(held: [a1, a2, b1], current: nil, pointerDisplay: 1)
        suite.expect(pointer?.displayID == 1 && pointer?.marks == [a1, a2],
                     "\(name): with no measurement, the pointer's display when it holds something")
        let elsewhere = LuskoMeasureSave.marksToExport(held: [a1, a2, b1], current: nil, pointerDisplay: 3)
        suite.expect(elsewhere?.displayID == 2 && elsewhere?.marks == [b1],
                     "\(name): a pointer over nothing held falls back to the last held mark's display")
        let noPointer = LuskoMeasureSave.marksToExport(held: [a1], current: nil, pointerDisplay: nil)
        suite.expect(noPointer?.displayID == 1 && noPointer?.marks == [a1], "\(name): and so does no pointer at all")
        suite.expect(LuskoMeasureSave.marksToExport(held: [], current: nil, pointerDisplay: 1) == nil,
                     "\(name): nothing held and nothing on screen is nothing to export")
        let onlyCurrent = LuskoMeasureSave.marksToExport(held: [], current: c, pointerDisplay: nil)
        suite.expect(onlyCurrent?.marks == [c], "\(name): the measurement alone is enough")
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }

    private static func newSession() -> LuskoMeasureSession {
        LuskoMeasureSession(displays: [LuskoMeasureFixtures.display()], units: .logical, sensitivity: 12)
    }

    private static func key(_ s: inout LuskoMeasureSession, _ c: String, command: Bool = false,
                            option: Bool = false) -> LuskoMeasureEffect {
        s.handle(.key(characters: c, command: command, option: option, control: false), buffer: buffer)
    }

    private static func testKeys(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testSaveKeysAskTheSessionForAnExport"
        var s = newSession()
        _ = s.handle(.pointerMoved(LuskoMeasureFixtures.global(15, 10)), buffer: buffer)
        let mark = s.currentMark(buffer: buffer)
        suite.expect(mark != nil, "\(name): the hover run exists")
        guard let mark else { return }
        suite.expect(key(&s, "s") == .export(.file, displayID: 1, marks: [mark]), "\(name): S saves to a file")
        suite.expect(key(&s, "S") == .export(.file, displayID: 1, marks: [mark]), "\(name): shifted S too")
        suite.expect(key(&s, "i") == .export(.clipboard, displayID: 1, marks: [mark]), "\(name): I copies the image")
        suite.expect(key(&s, "t") == .export(.send, displayID: 1, marks: [mark]), "\(name): T sends it")
        suite.expect(key(&s, "s", command: true) == .nothing, "\(name): Command-S is not a Measure key")

        // Option-S is still the vertical guide, not a save.
        let guide = key(&s, "s", option: true)
        suite.expect(guide == .redraw && s.held.count == 1, "\(name): Option-S still places a guide: \(guide)")

        // A held mark exports even when the pointer has left every display.
        var held = newSession()
        _ = held.handle(.pointerMoved(LuskoMeasureFixtures.global(15, 10)), buffer: buffer)
        _ = held.handle(.key(characters: "\r", command: false, option: false, control: false), buffer: buffer)
        _ = held.handle(.pointerLeft, buffer: buffer)
        let fromHeld = key(&held, "s")
        if case .export(.file, let id, let marks) = fromHeld {
            suite.expect(id == 1 && marks == [mark], "\(name): the held mark is what gets saved: \(marks.count)")
        } else {
            suite.expect(false, "\(name): a held mark saves with the pointer away: \(fromHeld)")
        }

        var empty = newSession()
        suite.expect(key(&empty, "s") == .flash("Nothing to save: hover or measure something first"),
                     "\(name): with nothing to draw the overlay says so instead of saving a blank")
    }

    private static func testFileName(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testFileNameIsDatedAndUnique"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 14, minute: 3, second: 22))!
        let base = "Measure 2026-10-18 at 14.03.22"
        suite.expect(LuskoMeasureSave.fileName(date: date, calendar: calendar) { _ in false } == base + ".png",
                     "\(name): dated, no clash")
        suite.expect(LuskoMeasureSave.fileName(date: date, calendar: calendar) { $0 == base + ".png" } == base + " 2.png",
                     "\(name): a taken name gets 2")
        let taken: Set<String> = [base + ".png", base + " 2.png"]
        suite.expect(LuskoMeasureSave.fileName(date: date, calendar: calendar) { taken.contains($0) } == base + " 3.png",
                     "\(name): and then 3")
        let early = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 3, minute: 4, second: 5))!
        suite.expect(LuskoMeasureSave.fileName(date: early, calendar: calendar) { _ in false } == "Measure 2026-01-02 at 03.04.05.png",
                     "\(name): fields are zero padded")
    }

    private static func testSendDecision(_ suite: TestSuite) {
        let name = "MeasureSaveTests.testSendNeedsCapturePlusAndADestination"
        suite.expect(LuskoMeasureSave.sendDecision(capturePlusInstalled: false, destinationCount: 3) == .notInstalled,
                     "\(name): not installed means no send, whatever is configured")
        suite.expect(LuskoMeasureSave.sendDecision(capturePlusInstalled: true, destinationCount: 0) == .noDestination,
                     "\(name): installed with no destination has nowhere to send")
        suite.expect(LuskoMeasureSave.sendDecision(capturePlusInstalled: true, destinationCount: 1) == .send,
                     "\(name): installed with a destination sends")
    }

    // MARK: Live mode

    private static func testFrozen(_ suite: TestSuite) {
        let name = "MeasureLiveTests.testFrozenNeverRefreshes"
        var r = LuskoMeasureLiveRefresh(live: false)
        suite.expect(r.activity() == .none && r.settled(token: 0) == .none && r.settled(token: 1) == .none
                        && r.finished() == .none, "\(name): the default mode never schedules or captures")
        var live = LuskoMeasureLiveRefresh(live: true)
        suite.expect(live.activity() == .schedule(token: 1, after: 0.15),
                     "\(name): live mode schedules a capture 150 ms after activity")
    }

    private static func testNewestWins(_ suite: TestSuite) {
        let name = "MeasureLiveTests.testOnlyTheNewestActivityCaptures"
        var r = LuskoMeasureLiveRefresh(live: true)
        suite.expect(r.activity() == .schedule(token: 1, after: 0.15), "\(name): first move")
        suite.expect(r.activity() == .schedule(token: 2, after: 0.15), "\(name): second move replaces it")
        suite.expect(r.activity() == .schedule(token: 3, after: 0.15), "\(name): third move replaces that")
        suite.expect(r.settled(token: 1) == .none && r.settled(token: 2) == .none,
                     "\(name): the older delayed calls do nothing")
        suite.expect(r.settled(token: 3) == .capture, "\(name): the newest one captures")
        suite.expect(r.finished() == .none, "\(name): and when it is done nothing more is asked: idle costs nothing")
    }

    private static func testDuringCapture(_ suite: TestSuite) {
        let name = "MeasureLiveTests.testActivityDuringACaptureIsPickedUpAfterIt"
        var r = LuskoMeasureLiveRefresh(live: true)
        _ = r.activity()
        suite.expect(r.settled(token: 1) == .capture, "\(name): capture starts")
        suite.expect(r.activity() == .schedule(token: 2, after: 0.15), "\(name): the pointer moves while it runs")
        suite.expect(r.settled(token: 2) == .none && r.pending,
                     "\(name): the next call does not start a second capture while one is in flight")
        suite.expect(r.finished() == .schedule(token: 3, after: 0.15),
                     "\(name): when the first ends the waiting one is scheduled afresh")
        suite.expect(!r.pending && r.settled(token: 3) == .capture, "\(name): and runs")
        suite.expect(r.finished() == .none, "\(name): then it is idle again")
    }

    private static func testIsActivity(_ suite: TestSuite) {
        let name = "MeasureLiveTests.testOnlyPeopleCauseActivity"
        let p = CGPoint(x: 1, y: 1)
        let people: [LuskoMeasureInput] = [
            .pointerMoved(p), .pointerLeft, .mouseDown(p, secondary: false, command: false), .mouseDragged(p), .mouseUp(p),
            .flagsChanged(command: false), .space(down: true),
            .key(characters: "u", command: false, option: false, control: false), .escape, .delete(option: false),
            .arrow(dx: 1, dy: 0, shift: false), .clearHeld]
        suite.expect(people.allSatisfy(LuskoMeasureLiveRefresh.isActivity), "\(name): what a person does counts")
        let rect = LuskoPixelRect(x: 0, y: 0, width: 1, height: 1)
        let machine: [LuskoMeasureInput] = [
            .snapResolved(displayID: 1, raw: rect, snapped: rect),
            .objectResolved(displayID: 1, x: 0, y: 0, sensitivity: 12, bounds: nil),
            .contentRefreshed]
        suite.expect(machine.allSatisfy { !LuskoMeasureLiveRefresh.isActivity($0) },
                     "\(name): background answers and the refresh itself do not, or each capture would schedule the next")
    }

    private static func testContentRefreshed(_ suite: TestSuite) {
        let name = "MeasureLiveTests.testRefreshedContentForgetsTheObject"
        var s = newSession()
        _ = s.handle(.pointerMoved(LuskoMeasureFixtures.global(15, 10)), buffer: buffer)
        _ = s.handle(.flagsChanged(command: false, shift: true), buffer: buffer)
        let block = LuskoPixelRect(x: 12, y: 9, width: 10, height: 6)
        _ = s.handle(.objectResolved(displayID: 1, x: 15, y: 10, sensitivity: 12, bounds: block), buffer: buffer)
        suite.expect(s.currentMark(buffer: buffer)?.kind == .object(block), "\(name): the object is showing")
        let again = s.handle(.contentRefreshed, buffer: buffer)
        suite.expect(again == .objectRequest(displayID: 1, x: 15, y: 10),
                     "\(name): a new picture asks for the object again: \(again)")
        if case .run? = s.currentMark(buffer: buffer)?.kind {} else {
            suite.expect(false, "\(name): until the new answer lands the hover run shows, not the old object")
        }
        var plain = newSession()
        _ = plain.handle(.pointerMoved(LuskoMeasureFixtures.global(15, 10)), buffer: buffer)
        suite.expect(plain.handle(.contentRefreshed, buffer: buffer) == .redraw,
                     "\(name): without Shift it only redraws")
    }
}
