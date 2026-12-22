// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import Foundation

/// What a video opened with Edit File does differently from a recording, where it can be checked without a window: what the
/// saved copy is called, what each undo takes back, and which part the scissors pick.
enum RecorderOpenedFileTests {
    static func run(_ suite: TestSuite) {
        savedName(suite)
        originalName(suite)
        undoOrder(suite)
        recordingsUndo(suite)
        cutting(suite)
    }

    // MARK: The name of the saved copy

    private static func savedName(_ suite: TestSuite) {
        let folder = URL(fileURLWithPath: "/Videos", isDirectory: true)
        func name(_ original: String, _ fileExtension: String = "mp4", taken: Set<String> = []) -> String {
            let copy = LuskoVideoEditPlan.copy(of: original, in: folder, word: "edited", fileExtension: fileExtension,
                                               isTaken: { taken.contains($0.lastPathComponent) })
            return copy.deletingLastPathComponent().path == "/Videos" ? copy.lastPathComponent : copy.path
        }
        suite.expect(name("Beach walk.mp4") == "Beach walk edited.mp4", "the copy is named after the opened video")
        suite.expect(name("Beach walk.mov") == "Beach walk edited.mp4", "a .mov is saved as the .mp4 it becomes")
        suite.expect(name("Beach walk.mov", "gif") == "Beach walk edited.gif", "a GIF is named after the video too")
        suite.expect(name("Beach walk.mp4", taken: ["Beach walk edited.mp4"]) == "Beach walk edited 2.mp4",
                     "a second copy counts on instead of replacing the first")
        suite.expect(name("Beach walk.mp4", taken: ["Beach walk edited.mp4", "Beach walk edited 2.mp4"])
                        == "Beach walk edited 3.mp4", "and the third after that")
        suite.expect(name("Beach walk.mp4", "gif", taken: ["Beach walk edited.mp4"]) == "Beach walk edited.gif",
                     "a video copy does not take the GIF's name")
        suite.expect(name("Beach walk edited.mp4", taken: ["Beach walk edited.mp4"]) == "Beach walk edited 2.mp4",
                     "editing a copy again never writes over that copy")
    }

    private static func originalName(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("opened-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        try? manager.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("Strand, März 7:30.mov")
        try? Data("a video".utf8).write(to: source)

        func take() -> RecorderTakeStore.Take {
            let id = UUID()
            let folder = root.appendingPathComponent(RecorderSupport.takeFolderName(id: id), isDirectory: true)
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            return RecorderTakeStore.Take(id: id, folder: folder)
        }

        let opened = take()
        suite.expect(RecorderTakeStore.shared.importVideo(at: source, into: opened), "the video opens")
        suite.expect(opened.isImported && opened.originalName == "Strand, März 7:30.mov",
                     "an opened video remembers what it is called: \(opened.originalName ?? "nothing")")

        let link = take()
        suite.expect(RecorderTakeStore.shared.importVideo(at: source, named: "Holiday.mov", into: link), "a link opens")
        suite.expect(link.originalName == "Holiday.mov", "a link's own name is the one kept")
        suite.expect(opened.originalFolder == nil, "a video opened elsewhere has no folder to go back to")

        let edited = take()
        let films = URL(fileURLWithPath: "/Volumes/Films", isDirectory: true)
        suite.expect(RecorderTakeStore.shared.importVideo(at: source, from: films, into: edited), "Edit File opens it")
        suite.expect(edited.originalName == "Strand, März 7:30.mov" && edited.originalFolder?.path == "/Volumes/Films",
                     "a video from Edit File remembers its name and its folder")

        let usual = URL(fileURLWithPath: "/Users/tester/Desktop", isDirectory: true)
        func folder(_ from: URL?, _ options: LuskoEditFileOptions, writable: Bool = true) -> String {
            LuskoVideoEditPlan.folder(for: "Beach.mov", from: from, options: options, otherwise: usual) { _ in writable }.path
        }
        let one = LuskoEditFileOptions(place: .folder, folder: "/Users/tester/Copies")
        suite.expect(folder(films, LuskoEditFileOptions()) == "/Volumes/Films", "the copy goes next to the original")
        suite.expect(folder(films, one) == "/Users/tester/Copies", "or in the one folder that was picked")
        suite.expect(folder(films, LuskoEditFileOptions(), writable: false) == usual.path, "or where recordings go when it cannot")
        suite.expect(folder(nil, one) == usual.path, "a video opened elsewhere ignores Edit File's setting")

        let recording = take()
        suite.expect(!recording.isImported && recording.originalName == nil, "a recording has no original name")

        // Opened by the build before this one, which wrote a single byte.
        let older = take()
        try? Data([1]).write(to: older.folder.appendingPathComponent(RecorderSupport.takeImportedName))
        suite.expect(older.isImported && older.originalName == nil, "a file opened by an older build still opens")
    }

    // MARK: Undo

    private static func undoOrder(_ suite: TestSuite) {
        let empty = RecorderEditDocument()
        var added = empty
        let caption = RecorderTextOverlay(text: "Your text", start: 0, end: 2)
        added.texts = [caption]
        var typed = added
        typed.texts[0].text = "Hello"
        var smaller = typed
        smaller.quality = RecorderSupport.Quality.allCases.first { $0.rawValue != typed.quality }?.rawValue ?? ""
        suite.expect(smaller.quality != typed.quality, "the quality step changes something")

        // Add text, type into it, then change the quality with the cursor still in the field.
        var history = RecorderEditHistory(landsOpenStepFirst: true)
        history.beginSeparately(empty)
        history.commit(added)
        history.begin(added)
        history.begin(typed)
        suite.expect(history.canUndo(typed), "words still being typed can be undone")
        history.beginSeparately(typed)
        history.commit(smaller)

        let first = history.undo(smaller)
        suite.expect(first == typed, "the first undo takes back the quality and nothing else")
        let second = history.undo(typed)
        suite.expect(second == added, "the second takes back the words")
        let third = history.undo(added)
        suite.expect(third == empty, "the third takes the text away")
        suite.expect(!history.canUndo(empty) && history.undo(empty) == nil, "and that is all there was")
        suite.expect(history.redo(empty) == added && history.redo(added) == typed && history.redo(typed) == smaller,
                     "redo puts the three back in order")
        suite.expect(!history.canRedo, "and stops there")

        // Undo right after typing, with nothing landed yet.
        var typing = RecorderEditHistory(landsOpenStepFirst: true)
        typing.beginSeparately(empty)
        typing.commit(added)
        typing.begin(added)
        suite.expect(typing.undo(typed) == added, "undo right after typing takes back the words, not the text")
        suite.expect(typing.undo(added) == empty, "and then the text")
        suite.expect(typing.redo(empty) == added && typing.redo(added) == typed, "both come back")

        // The field gets the focus and nothing is typed.
        var untouched = RecorderEditHistory(landsOpenStepFirst: true)
        untouched.begin(added)
        suite.expect(!untouched.canUndo(added) && untouched.undo(added) == nil,
                     "a field that only had the focus is not a step")

        // A menu choice made while the words are open.
        var menu = RecorderEditHistory(landsOpenStepFirst: true)
        menu.begin(added)
        menu.record(typed)
        suite.expect(menu.undo(smaller) == typed && menu.undo(typed) == added,
                     "a change made all at once also comes after the words")

        // Dragging a trim end changes the document once per mouse move.
        for landsFirst in [true, false] {
            var drag = RecorderEditHistory(landsOpenStepFirst: landsFirst)
            var steps = [empty]
            for end in [5.0, 4.5, 4.0] {
                var next = steps[steps.count - 1]
                next.trimEnd = end
                drag.beginDrag(steps[steps.count - 1])
                drag.record(steps[steps.count - 1])
                steps.append(next)
            }
            drag.endDrag(steps[3])
            suite.expect(drag.undoStack.count == 1, "a whole drag is one step")
            suite.expect(drag.undo(steps[3]) == empty, "one undo takes back the whole drag")
            suite.expect(drag.redo(empty) == steps[3], "and one redo brings it back")
            drag.record(steps[3])
            suite.expect(drag.undoStack.count == 2, "a change after the drag is its own step")
        }

        // Undo pressed with the handle still held.
        var held = RecorderEditHistory(landsOpenStepFirst: false)
        held.beginDrag(empty)
        held.record(empty)
        suite.expect(held.undo(added) == empty && !held.isDragging, "undo ends the drag and takes it back")
    }

    /// A recording's undo is left as it was: the open step swallows what happens before it lands.
    private static func recordingsUndo(_ suite: TestSuite) {
        let empty = RecorderEditDocument()
        var typed = empty
        typed.texts = [RecorderTextOverlay(text: "Hello", start: 0, end: 2)]
        var after = typed
        after.quality = RecorderSupport.Quality.allCases.first { $0.rawValue != typed.quality }?.rawValue ?? ""
        var history = RecorderEditHistory(landsOpenStepFirst: false)
        history.begin(empty)
        suite.expect(!history.canUndo(typed), "a recording's open step is not offered yet")
        history.beginSeparately(typed)
        history.commit(after)
        suite.expect(history.undo(after) == empty, "and lands with the change after it, as before")
    }

    // MARK: Cutting out a part

    private static func cutting(_ suite: TestSuite) {
        typealias Plan = LuskoVideoEditPlan
        func same(_ cut: ClosedRange<Double>, _ lower: Double, _ upper: Double) -> Bool {
            abs(cut.lowerBound - lower) < 1e-9 && abs(cut.upperBound - upper) < 1e-9
        }
        suite.expect(same(Plan.firstCut(playhead: 0, kept: 0...10), 4, 6), "with the playhead at the start, the middle")
        suite.expect(same(Plan.firstCut(playhead: 10, kept: 0...10), 4, 6), "and at the end")
        suite.expect(same(Plan.firstCut(playhead: 7, kept: 0...10), 6, 8), "otherwise around the playhead")
        suite.expect(same(Plan.firstCut(playhead: 0.5, kept: 0...10), 0, 2), "never before the start")
        suite.expect(same(Plan.firstCut(playhead: 9.5, kept: 0...10), 8, 10), "never past the end")
        suite.expect(same(Plan.firstCut(playhead: 3, kept: 3...8), 5, 6), "inside what trimming has kept")

        suite.expect(same(Plan.moving(.start, of: 4...6, to: 2, shortest: 0.1, inside: 0...10), 2, 6), "the start moves")
        suite.expect(same(Plan.moving(.end, of: 4...6, to: 9, shortest: 0.1, inside: 0...10), 4, 9), "the end moves")
        suite.expect(same(Plan.moving(.start, of: 4...6, to: 8, shortest: 0.1, inside: 0...10), 5.9, 6),
                     "the start stops before the end")
        suite.expect(same(Plan.moving(.end, of: 4...6, to: 1, shortest: 0.1, inside: 0...10), 4, 4.1),
                     "the end stops after the start")
        suite.expect(same(Plan.moving(.start, of: 4...6, to: -3, shortest: 0.1, inside: 1...10), 1, 6)
                        && same(Plan.moving(.end, of: 4...6, to: 30, shortest: 0.1, inside: 1...10), 4, 10),
                     "neither leaves the kept part")
        suite.expect(same(Plan.sliding(4...6, to: 7, inside: 0...10), 7, 9)
                        && same(Plan.sliding(4...6, to: 9.5, inside: 0...10), 8, 10)
                        && same(Plan.sliding(4...6, to: -1, inside: 0...10), 0, 2),
                     "the whole part slides and keeps its length")
    }
}
