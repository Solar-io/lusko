// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M5: background mode and restoring the previous session
// (docs/lusko/MEASURE.md §2 rows 17-18). Hand-worked numbers; see `LuskoMeasureTests`.
//
// Pictures: `LuskoMeasureFixtures.blockPicture()` is 40 x 30 with a grey block at
// x 12...21, y 9...14 on a 1x display whose frame is (0, 0, 40, 30). Hovering (15, 10)
// gives a run whose horizontal line is x 12...21 and whose vertical line is y 9...14.

import CoreGraphics
import Foundation

enum LuskoMeasureRestoreTests {
    static func run(_ suite: TestSuite) {
        suite.run("MeasureRestoreTests.testHotkeyActsPerState") { testHotkey(suite) }
        suite.run("MeasureRestoreTests.testBKeyKeepsMarksInTheBackground") { testBackgroundKey(suite) }
        suite.run("MeasureRestoreTests.testEscLadderIsUnchangedAndNeverBackgrounds") { testEscLadder(suite) }
        suite.run("MeasureRestoreTests.testSnapshotRoundTripsEveryKindAndIsBounded") { testRoundTrip(suite) }
        suite.run("MeasureRestoreTests.testBadFilesAndBadMarksAreRefused") { testRefusals(suite) }
        suite.run("MeasureRestoreTests.testOnlyTheSameDisplayLayoutFits") { testLayout(suite) }
        suite.run("MeasureRestoreTests.testStartMarksPrecedenceAndSetting") { testStartMarks(suite) }
        suite.run("MeasureRestoreTests.testEndOfSessionSavesOrForgets") { testPersist(suite) }
        suite.run("MeasureRestoreTests.testTheFileIsAtomicPrivateAndBounded") { testFile(suite) }
        suite.run("MeasureRestoreTests.testSeededMarksAreOrdinaryHeldMarks") { testSeed(suite) }
        suite.run("MeasureRestoreTests.testBackgroundAndRestoreSettings") { testSettings(suite) }
    }

    private static let picture = LuskoMeasureFixtures.blockPicture()
    private static let buffer: (UInt32) -> LuskoPixelBuffer? = { _ in picture }
    private static let display = LuskoMeasureFixtures.display()

    private static func session() -> LuskoMeasureSession {
        LuskoMeasureSession(displays: [display], units: .logical, sensitivity: 12)
    }

    private static func key(_ s: inout LuskoMeasureSession, _ c: String, command: Bool = false,
                            option: Bool = false) -> LuskoMeasureEffect {
        s.handle(.key(characters: c, command: command, option: option, control: false), buffer: buffer)
    }

    private static func click(_ s: inout LuskoMeasureSession, _ x: Int, _ y: Int) {
        let p = LuskoMeasureFixtures.global(x, y)
        _ = s.handle(.mouseDown(p, secondary: false, command: false), buffer: buffer)
        _ = s.handle(.mouseUp(p), buffer: buffer)
    }

    private static func area(_ x: Int, _ y: Int, _ w: Int, _ h: Int, on id: UInt32 = 1) -> LuskoMeasureMark {
        LuskoMeasureMark(displayID: id, kind: .area(LuskoPixelRect(x: x, y: y, width: w, height: h)))
    }

    private static func runMark(_ x: Int = 15, _ y: Int = 10) -> LuskoMeasureMark {
        let m = LuskoRuler.measure(picture, x: x, y: y, sensitivity: 12)!
        return LuskoMeasureMark(displayID: 1, kind: .run(m))
    }

    /// One mark of every kind (two hover runs: one on the block, one that reaches the screen edge).
    private static func everyKind() -> [LuskoMeasureMark] {
        [area(2, 3, 10, 6),
         LuskoMeasureMark(displayID: 1, kind: .object(LuskoPixelRect(x: 12, y: 9, width: 10, height: 6))),
         LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .vertical, position: 12))),
         LuskoMeasureMark(displayID: 1, kind: .guide(LuskoGuide(axis: .horizontal, position: 9))),
         runMark(),
         // Open space: every ray runs into the edge of the capture.
         runMark(2, 2)]
    }

    // MARK: Cases

    private static func testHotkey(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testHotkeyActsPerState"
        suite.expect(LuskoMeasureLifecycle.hotkey(in: .idle) == .open, "\(name): idle opens")
        suite.expect(LuskoMeasureLifecycle.hotkey(in: .interactive) == .close, "\(name): the interactive overlay closes")
        suite.expect(LuskoMeasureLifecycle.hotkey(in: .background) == .resume,
                     "\(name): background marks are brought back, not discarded")
        suite.expect(LuskoMeasureLifecycle.backgroundDecision(enabled: true, heldCount: 3, areaOnScreen: false) == .enter
                        && LuskoMeasureLifecycle.backgroundDecision(enabled: true, heldCount: 0, areaOnScreen: true) == .enter
                        && LuskoMeasureLifecycle.backgroundDecision(enabled: true, heldCount: 0, areaOnScreen: false) == .nothingToKeep
                        && LuskoMeasureLifecycle.backgroundDecision(enabled: false, heldCount: 3, areaOnScreen: true) == .switchedOff,
                     "\(name): held marks or an area enter; nothing keeps nothing; the setting wins over both")
    }

    private static func testBackgroundKey(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testBKeyKeepsMarksInTheBackground"
        var s = session()
        _ = s.handle(.pointerMoved(LuskoMeasureFixtures.global(15, 10)), buffer: buffer)
        suite.expect(key(&s, "b") == .flash(LuskoMeasureStrings.nothingToKeep) && s.held.count == 0,
                     "\(name): with nothing held, B only says so")
        click(&s, 15, 10)
        click(&s, 30, 25)
        suite.expect(key(&s, "b") == .background && s.held.count == 2,
                     "\(name): B with two marks held goes to the background and keeps both: \(s.held.count)")
        suite.expect(key(&s, "B") == .background, "\(name): capital B too")
        suite.expect(key(&s, "b", command: true) == .nothing && key(&s, "b", option: true) == .nothing,
                     "\(name): Command-B and Option-B are not Measure keys")

        // An area left on screen is a measurement the user wants kept: B holds it first.
        var withArea = session()
        _ = withArea.handle(.mouseDown(LuskoMeasureFixtures.global(5, 5), secondary: true, command: false), buffer: buffer)
        _ = withArea.handle(.mouseDragged(LuskoMeasureFixtures.global(30, 25)), buffer: buffer)
        _ = withArea.handle(.mouseUp(LuskoMeasureFixtures.global(30, 25)), buffer: buffer)
        suite.expect(withArea.committed != nil && withArea.held.count == 0, "\(name): the drag left an area on screen")
        suite.expect(key(&withArea, "b") == .background && withArea.held.count == 1 && withArea.committed == nil,
                     "\(name): B holds the area then backgrounds: \(withArea.held.count)")

        var off = session()
        click(&off, 15, 10)
        off.backgroundEnabled = false
        suite.expect(key(&off, "b") == .flash(LuskoMeasureStrings.backgroundOff) && off.held.count == 1,
                     "\(name): with the setting off B does nothing but say so, and keeps the marks")
    }

    private static func testEscLadder(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testEscLadderIsUnchangedAndNeverBackgrounds"
        var s = session()
        click(&s, 15, 10)
        // A drag in progress with an area before it: drag, area, held, close.
        _ = s.handle(.mouseDown(LuskoMeasureFixtures.global(5, 5), secondary: true, command: false), buffer: buffer)
        _ = s.handle(.mouseDragged(LuskoMeasureFixtures.global(30, 25)), buffer: buffer)
        suite.expect(s.drag != nil, "\(name): a drag is in progress")
        _ = s.handle(.escape, buffer: buffer)
        suite.expect(s.drag == nil && s.held.count == 1, "\(name): Esc 1 cancels the drag and keeps the held mark")
        _ = s.handle(.mouseDown(LuskoMeasureFixtures.global(5, 5), secondary: true, command: false), buffer: buffer)
        _ = s.handle(.mouseDragged(LuskoMeasureFixtures.global(30, 25)), buffer: buffer)
        _ = s.handle(.mouseUp(LuskoMeasureFixtures.global(30, 25)), buffer: buffer)
        suite.expect(s.committed != nil, "\(name): an area is on screen")
        _ = s.handle(.escape, buffer: buffer)
        suite.expect(s.committed == nil && s.held.count == 1, "\(name): Esc 2 clears the area, the held mark stays")
        suite.expect(s.handle(.escape, buffer: buffer) == .redraw && s.held.isEmpty,
                     "\(name): Esc 3 clears the held marks (it does not go to the background)")
        suite.expect(s.handle(.escape, buffer: buffer) == .close, "\(name): Esc 4 closes")
    }

    private static func testRoundTrip(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testSnapshotRoundTripsEveryKindAndIsBounded"
        let marks = everyKind()
        let snapshot = LuskoMeasureSnapshot.make(displays: [display], marks: marks, savedAt: 1234)
        let data = snapshot.encoded()
        suite.expect(data != nil, "\(name): it encodes")
        let back = data.flatMap(LuskoMeasureSnapshot.decode)
        suite.expect(back == snapshot, "\(name): it decodes to the same snapshot")
        suite.expect(back?.marks() == marks, "\(name): area, object, two guides and two hover runs (one at the screen edge) come back exactly, in order")
        suite.expect(back?.savedAt == 1234 && back?.version == 1, "\(name): the version and the time are kept")

        // Bounded: 250 marks keep the newest 200.
        let many = (0..<250).map { area($0 % 30, 0, 1, 1 + ($0 / 30)) }
        let capped = LuskoMeasureSnapshot.make(displays: [display], marks: many, savedAt: 0)
        suite.expect(capped.items.count == 200, "\(name): at most 200 marks are written: \(capped.items.count)")
        suite.expect(capped.marks().first == many[50] && capped.marks().last == many[249],
                     "\(name): and they are the NEWEST 200, in order")
    }

    private static func testRefusals(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testBadFilesAndBadMarksAreRefused"
        let good = LuskoMeasureSnapshot.make(displays: [display], marks: [area(2, 3, 10, 6)], savedAt: 1)
        let goodData = good.encoded()!
        suite.expect(LuskoMeasureSnapshot.decode(goodData) != nil, "\(name): the control decodes")
        suite.expect(LuskoMeasureSnapshot.decode(Data("not json".utf8)) == nil
                        && LuskoMeasureSnapshot.decode(Data()) == nil,
                     "\(name): garbage and an empty file are refused")
        var future = good
        future.version = 2
        suite.expect(future.encoded().flatMap(LuskoMeasureSnapshot.decode) == nil, "\(name): another version is refused")
        var tooMany = good
        tooMany.items = Array(repeating: good.items[0], count: 201)
        suite.expect(tooMany.encoded().flatMap(LuskoMeasureSnapshot.decode) == nil,
                     "\(name): more than 200 marks in a file is refused")
        // Valid JSON, padded with spaces past the cap: only the size check can refuse it.
        suite.expect(LuskoMeasureSnapshot.decode(goodData + Data(repeating: 0x20, count: 262_144)) == nil,
                     "\(name): a file over 256 KiB is refused")
        var noDisplay = good
        noDisplay.displays = []
        suite.expect(noDisplay.encoded().flatMap(LuskoMeasureSnapshot.decode) == nil, "\(name): a session with no displays is refused")
        var zeroScale = good
        zeroScale.displays[0].scale = 0
        suite.expect(zeroScale.encoded().flatMap(LuskoMeasureSnapshot.decode) == nil, "\(name): a zero scale is refused")

        // Individual marks that do not fit their display are skipped, the rest survive.
        var odd = good
        let ok = good.items[0]
        var outside = ok; outside.rect = [35, 3, 10, 6]            // runs past x = 40
        var negative = ok; negative.rect = [-1, 3, 10, 6]
        var empty = ok; empty.rect = [2, 3, 0, 6]
        var short = ok; short.rect = [2, 3, 10]
        var unknownDisplay = ok; unknownDisplay.displayID = 99
        var badGuide = LuskoMeasureSnapshot.Mark(displayID: 1, kind: .guide, axis: "vertical", position: 40)
        var badAxis = badGuide; badAxis.axis = "diagonal"; badAxis.position = 3
        badGuide.position = 40                                      // one past the last column
        let wrongRun = LuskoMeasureSnapshot.Mark(displayID: 1, kind: .run, run: .init(
            originX: 5, originY: 5, leftStop: 6, rightStop: 9, upStop: 0, downStop: 9,
            leftEdge: false, rightEdge: false, upEdge: false, downEdge: false))
        odd.items = [outside, negative, empty, short, unknownDisplay, badGuide, badAxis, wrongRun, ok]
        suite.expect(odd.marks() == [area(2, 3, 10, 6)],
                     "\(name): only the one valid mark of nine survives: \(odd.marks().count)")
    }

    private static func testLayout(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testOnlyTheSameDisplayLayoutFits"
        let a = LuskoMeasureFixtures.display(id: 1, originX: 0)
        let b = LuskoMeasureFixtures.display(id: 2, originX: 40)
        let saved = LuskoMeasureSnapshot.make(displays: [a, b], marks: [area(1, 1, 2, 2)], savedAt: 0)
        suite.expect(saved.fits([a, b]) && saved.fits([b, a]), "\(name): the same two displays, in any order, fit")
        suite.expect(!saved.fits([a]), "\(name): a display unplugged does not fit")
        suite.expect(!saved.fits([a, b, LuskoMeasureFixtures.display(id: 3, originX: 80)]), "\(name): a display added does not fit")
        suite.expect(!saved.fits([a, LuskoMeasureFixtures.display(id: 7, originX: 40)]), "\(name): a different display id does not fit")
        let moved = LuskoMeasureDisplay(id: 2, frame: CGRect(x: 41, y: 0, width: 40, height: 30), scale: 1, pixelWidth: 40, pixelHeight: 30)
        suite.expect(!saved.fits([a, moved]), "\(name): a display moved by one point does not fit")
        let rescaled = LuskoMeasureDisplay(id: 2, frame: b.frame, scale: 2, pixelWidth: 40, pixelHeight: 30)
        suite.expect(!saved.fits([a, rescaled]), "\(name): a different scale does not fit")
        let resized = LuskoMeasureDisplay(id: 2, frame: b.frame, scale: 1, pixelWidth: 41, pixelHeight: 30)
        suite.expect(!saved.fits([a, resized]), "\(name): a different capture size does not fit")
        let shifted = LuskoMeasureDisplay(id: 2, frame: b.frame.offsetBy(dx: 0.2, dy: 0), scale: 1, pixelWidth: 40, pixelHeight: 30)
        suite.expect(saved.fits([a, shifted]), "\(name): a rounding difference under half a point still fits")
    }

    private static func testStartMarks(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testStartMarksPrecedenceAndSetting"
        let kept = [area(1, 1, 5, 5)]
        let savedMarks = [area(2, 2, 6, 6), area(3, 3, 7, 7)]
        let saved = LuskoMeasureSnapshot.make(displays: [display], marks: savedMarks, savedAt: 0)

        var r = LuskoMeasureRestore.startMarks(background: ([display], kept), saved: saved, restoreEnabled: true, current: [display])
        suite.expect(r.marks == kept && r.source == .background, "\(name): marks kept in the background beat the saved session")
        r = LuskoMeasureRestore.startMarks(background: ([display], kept), saved: nil, restoreEnabled: false, current: [display])
        suite.expect(r.marks == kept && r.source == .background, "\(name): the background resumes even with restore off")
        let other = LuskoMeasureFixtures.display(id: 5)
        r = LuskoMeasureRestore.startMarks(background: ([display], kept), saved: nil, restoreEnabled: false, current: [other])
        suite.expect(r.marks.isEmpty && r.source == .none, "\(name): background marks on another layout are dropped")

        r = LuskoMeasureRestore.startMarks(background: nil, saved: saved, restoreEnabled: true, current: [display])
        suite.expect(r.marks == savedMarks && r.source == .restored, "\(name): with the setting on, the last session comes back")
        r = LuskoMeasureRestore.startMarks(background: nil, saved: saved, restoreEnabled: false, current: [display])
        suite.expect(r.marks.isEmpty && r.source == .none, "\(name): with the setting off it is ignored")
        r = LuskoMeasureRestore.startMarks(background: nil, saved: saved, restoreEnabled: true, current: [other])
        suite.expect(r.marks.isEmpty && r.source == .none, "\(name): a changed display layout ignores it")
        r = LuskoMeasureRestore.startMarks(background: nil, saved: nil, restoreEnabled: true, current: [display])
        suite.expect(r.marks.isEmpty && r.source == .none, "\(name): nothing saved is nothing")
        suite.expect(LuskoMeasureStrings.restored(1) == "Restored 1 mark from the last session"
                        && LuskoMeasureStrings.restored(3) == "Restored 3 marks from the last session",
                     "\(name): the banner counts")
    }

    private static func testPersist(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testEndOfSessionSavesOrForgets"
        suite.expect(LuskoMeasureRestore.persistAction(restoreEnabled: true, markCount: 2) == .save, "\(name): on, with marks: save")
        suite.expect(LuskoMeasureRestore.persistAction(restoreEnabled: true, markCount: 0) == .clear,
                     "\(name): on, with none: forget, so the last session is the last one")
        suite.expect(LuskoMeasureRestore.persistAction(restoreEnabled: false, markCount: 2) == .clear,
                     "\(name): off: nothing is kept, and an old file is removed")
    }

    private static func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lusko-measure-restore-\(UUID().uuidString)/Measure/last-session.json")
    }

    private static func testFile(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testTheFileIsAtomicPrivateAndBounded"
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        suite.expect(LuskoMeasureRestoreStore.load(from: url) == nil, "\(name): no file is no session")
        LuskoMeasureRestoreStore.apply(.save, displays: [display], marks: everyKind(), now: Date(timeIntervalSince1970: 50), at: url)
        let loaded = LuskoMeasureRestoreStore.load(from: url)
        suite.expect(loaded?.marks() == everyKind() && loaded?.savedAt == 50,
                     "\(name): save then load gives the marks back, creating the folders")
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        suite.expect(mode == 0o600, "\(name): the file is readable only by the user: \(String(describing: mode))")
        LuskoMeasureRestoreStore.apply(.clear, displays: [display], marks: [], at: url)
        suite.expect(LuskoMeasureRestoreStore.load(from: url) == nil
                        && !FileManager.default.fileExists(atPath: url.path),
                     "\(name): clear removes it")
        // A file over the cap is refused by size, not parsed.
        try? Data(repeating: 0x20, count: 300_000).write(to: url)
        suite.expect(LuskoMeasureRestoreStore.load(from: url) == nil, "\(name): a 300 KB file is refused")
        try? Data("{\"version\":1}".utf8).write(to: url)
        suite.expect(LuskoMeasureRestoreStore.load(from: url) == nil, "\(name): a file missing its fields is refused")
    }

    private static func testSeed(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testSeededMarksAreOrdinaryHeldMarks"
        var s = session()
        let taken = s.seed(everyKind() + [area(1, 1, 2, 2, on: 77), area(2, 3, 10, 6)])
        suite.expect(taken == 6 && s.held.count == 6,
                     "\(name): six are taken; the mark on an unknown display and the duplicate are not: \(taken)")
        suite.expect(s.heldPillText == LuskoMeasureStrings.heldCount(6, canUndo: false), "\(name): the pill counts them")
        _ = s.handle(.delete(option: true), buffer: buffer)
        suite.expect(s.held.isEmpty && s.held.canUndo, "\(name): Option-Delete clears them")
        suite.expect(s.handle(.key(characters: "z", command: true, option: false, control: false), buffer: buffer) == .redraw
                        && s.held.count == 6, "\(name): and Command-Z brings them all back")
        // One of them can be deleted on its own, as any held mark can.
        _ = s.handle(.pointerMoved(LuskoMeasureFixtures.global(4, 4)), buffer: buffer)
        _ = s.handle(.delete(option: false), buffer: buffer)
        suite.expect(s.held.count == 5, "\(name): Delete under the pointer removes just one: \(s.held.count)")
    }

    private static func testSettings(_ suite: TestSuite) {
        let name = "MeasureRestoreTests.testBackgroundAndRestoreSettings"
        let (d, domain) = LuskoMeasureFixtures.scratchDefaults()
        defer { d.removePersistentDomain(forName: domain) }
        suite.expect(LuskoMeasureDefaults.background(defaults: d) && !LuskoMeasureDefaults.restoreSession(defaults: d),
                     "\(name): background is on and restore is off until chosen")
        d.set(false, forKey: "mixer.measure.background")
        d.set(true, forKey: "mixer.measure.restoreSession")
        suite.expect(!LuskoMeasureDefaults.background(defaults: d) && LuskoMeasureDefaults.restoreSession(defaults: d),
                     "\(name): the saved choices are read back")
        d.set("banana", forKey: "mixer.measure.background")
        d.set("banana", forKey: "mixer.measure.restoreSession")
        suite.expect(LuskoMeasureDefaults.background(defaults: d) && !LuskoMeasureDefaults.restoreSession(defaults: d),
                     "\(name): garbage falls back to the defaults")
    }
}
