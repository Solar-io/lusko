// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The logic behind the screens finished after Slices 5 and 6: History's words, a folder's Auto standing, the panel, counts-only notifications, and carrying on a run that ended early.
// Called from LuskoFilerTests.run. Expected values are HARDCODED and replies are scripted. The Continue cases run the real Workbench engine against scratch folders under /tmp.

import Foundation

/// Reads and organizes the way a model would, and can be stopped partway.
private final class ContinueProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    /// Called before each answer, with the stage and how many of that stage came before it.
    var onRequest: (@Sendable (String, Int) -> Void)?

    func count(_ stage: String) -> Int { lock.lock(); defer { lock.unlock() }; return seen.filter { $0.trace.stage == stage }.count }
    func askedAbout(_ stage: String) -> [String] { lock.lock(); defer { lock.unlock() }; return seen.filter { $0.trace.stage == stage }.flatMap(\.trace.fileIDs) }
    func reset() { lock.lock(); seen = []; lock.unlock() }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let stage = request.trace.stage
        onRequest?(stage, count(stage))
        lock.lock(); seen.append(request); lock.unlock()
        let value: LuskoJSONValue
        if stage == "read" {
            value = .object(["records": .array(request.trace.fileIDs.map { .object(["id": .string($0), "record": .string("Read \($0)"), "date": "2026-07-22", "dateFrom": "the document", "attention": .array([]), "fields": .object([:]), "unreadable": false]) })])
        } else if stage == "design" {
            value = .object(["folders": .array([.object(["place": "o1", "folder": "Other", "holds": "everything"])])])
        } else if stage == "tidy" {
            value = .object(["merges": .array([])])
        } else {
            let rows: [LuskoJSONValue] = request.trace.fileIDs.map { .object(["id": .string($0), "do": "place", "place": "o1", "folder": "Other", "name": .string("\($0).txt"), "why": "It fits."]) }
            value = .object(["files": .array(rows), "notes": .object(["summary": "A summary.", "attention": .array([])])])
        }
        return LuskoAIResponse(text: "", json: value, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 20, cachedInputTokens: 0), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
    func set() { lock.lock(); on = true; lock.unlock() }
}

private final class Holder<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoFilerScreensTests {
    static let caseNames = [
        "testHistorySaysWhenAndWhat", "testHistoryBandAndButtons", "testHistoryLineTags", "testAutoStanding", "testAutoWords", "testPanelWords", "testNoticesAreCountsOnly",
        "testStoppedRunWords", "testContinueIsTheSameRun", "testContinueKeepsASample", "testFinishedChunksAreNotAskedAgain", "testARunLuskoClosedUnderCanContinue", "testARunThatCannotFitIsNotOffered",
        "testANewerRunClearsAStoppedOne", "testTrashAndNoteRowsInHistory", "testTheRunListCountsNotesApart", "testAutoWordsFollowNotes", ]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerScreensTests"
        suite.run("\(t).testHistorySaysWhenAndWhat") { historyWhen(suite) }
        suite.run("\(t).testHistoryBandAndButtons") { historyBand(suite) }
        suite.run("\(t).testHistoryLineTags") { historyTags(suite) }
        suite.run("\(t).testAutoStanding") { autoStanding(suite) }
        suite.run("\(t).testAutoWords") { autoWords(suite) }
        suite.run("\(t).testPanelWords") { panelWords(suite) }
        suite.run("\(t).testNoticesAreCountsOnly") { notices(suite) }
        suite.run("\(t).testStoppedRunWords") { stoppedWords(suite) }
        suite.run("\(t).testContinueIsTheSameRun") { sameRun(suite) }
        suite.run("\(t).testContinueKeepsASample") { keepsSample(suite) }
        suite.run("\(t).testFinishedChunksAreNotAskedAgain") { chunks(suite) }
        suite.run("\(t).testARunLuskoClosedUnderCanContinue") { closedUnder(suite) }
        suite.run("\(t).testARunThatCannotFitIsNotOffered") { tooLarge(suite) }
        suite.run("\(t).testANewerRunClearsAStoppedOne") { newerClears(suite) }
        suite.run("\(t).testTrashAndNoteRowsInHistory") { trashAndNotes(suite) }
        suite.run("\(t).testTheRunListCountsNotesApart") { noteCounts(suite) }
        suite.run("\(t).testAutoWordsFollowNotes") { autoNotesWords(suite) }
        return caseNames.count
    }

    // MARK: History

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// 2026-10-28 10:42:00 UTC, a Wednesday.
    private static let now = Date(timeIntervalSince1970: 1_793_184_120)

    private static func info(_ id: Int64, ago: Double, done: Int = 0, undone: Int = 0, failed: Int = 0, kind: String = "approved", source: String = "inbox") -> FilerRunInfo {
        FilerRunInfo(id: id, kind: kind, title: "Run \(id)", source: source, startedAt: now.timeIntervalSince1970 - ago, files: done + undone + failed, done: done, failed: failed, undone: undone)
    }

    private static func historyWhen(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testHistorySaysWhenAndWhat"
        let day = 86_400.0
        suite.expect(FilerHistoryLook.dayLabel(now, now: now, calendar: utc) == "Today", "\(name): today")
        suite.expect(FilerHistoryLook.dayLabel(now - day, now: now, calendar: utc) == "Yesterday", "\(name): yesterday")
        suite.expect(FilerHistoryLook.dayLabel(now - 2 * day, now: now, calendar: utc) == "Monday 26 October", "\(name): a day this year is named (\(FilerHistoryLook.dayLabel(now - 2 * day, now: now, calendar: utc)))")
        suite.expect(FilerHistoryLook.dayLabel(now - 400 * day, now: now, calendar: utc) == "23 September 2025", "\(name): another year says so (\(FilerHistoryLook.dayLabel(now - 400 * day, now: now, calendar: utc)))")
        let runs = [info(4, ago: 60), info(3, ago: 3_600), info(2, ago: day), info(1, ago: 2 * day)].map { FilerHistoryLook.run($0, now: now, calendar: utc) }
        let days = FilerHistoryLook.days(runs, now: now, calendar: utc)
        suite.expect(days.map(\.label) == ["Today", "Yesterday", "Monday 26 October"], "\(name): runs group by day, newest first")
        suite.expect(days.map { $0.runs.map(\.id) } == [[4, 3], [2], [1]], "\(name): and stay in their order")
        suite.expect(FilerHistoryLook.shortWhen(now - day, now: now, calendar: utc) == "Yesterday" && FilerHistoryLook.shortWhen(now - 2 * day, now: now, calendar: utc) == "26 Oct", "\(name): a line with no day above it says the day")
        suite.expect(FilerHistoryLook.shortWhen(now, now: now, calendar: utc) == FilerHistoryLook.clock(now, calendar: utc), "\(name): and the clock today")
        suite.expect(FilerHistoryLook.summary(info(1, ago: 0, done: 3)) == "3 files", "\(name): a plain run")
        suite.expect(FilerHistoryLook.summary(info(1, ago: 0, undone: 4)) == "4 files, all put back", "\(name): all undone")
        suite.expect(FilerHistoryLook.summary(info(1, ago: 0, done: 5, undone: 2, failed: 1)) == "7 files, 2 put back, 1 did not move", "\(name): every count that applies")
        suite.expect(FilerHistoryLook.summary(info(1, ago: 0)) == "Nothing moved", "\(name): nothing")
        suite.expect(FilerHistoryLook.origin(info(1, ago: 0, source: "preview:12")) == "Applied from Preview.", "\(name): a Preview run says so")
        suite.expect(FilerHistoryLook.run(info(1, ago: 0, done: 3, source: "preview:12"), now: now, calendar: utc).listLine == "From Preview", "\(name): a plain run's list line says where it came from, because its title has the count")
        suite.expect(FilerHistoryLook.run(info(1, ago: 0, done: 3, undone: 2), now: now, calendar: utc).listLine == "5 files, 2 put back", "\(name): and one with news says the news")
        suite.expect(FilerHistoryLook.origin(info(1, ago: 0, kind: "automatic", source: "f1")).contains("Auto switch"), "\(name): an Auto run says why it happened")
        suite.expect(FilerHistoryLook.listWidth(pageWidth: 600) == 250 && FilerHistoryLook.listWidth(pageWidth: 900) == 297, "\(name): the list is narrower in a small window")
        suite.expect(FilerHistoryLook.listWidth(pageWidth: 1_400) == 316, "\(name): and stops at the board's width")
    }

    private static func line(_ id: Int64, state: String = "done", op: String = "move", blocked: String? = nil, redoable: Bool = false) -> FilerHistoryLine {
        FilerHistoryLine(id: id, fromName: "a.pdf", fromFolder: "Old", toName: "b.pdf", toFolder: "New", fromPath: "/x/Old/a.pdf", toPath: "/x/New/b.pdf", state: state, op: op, description: "", note: "", blocked: blocked, redoable: redoable)
    }

    private static func historyBand(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testHistoryBandAndButtons"
        let run = FilerHistoryLook.run(info(1, ago: 0, done: 3), now: now, calendar: utc)
        suite.expect(FilerHistoryLook.blockedBanner(lines: [line(1), line(2)]) == nil, "\(name): no band while everything can go back")
        suite.expect(FilerHistoryLook.blockedBanner(lines: [line(1, blocked: "gone"), line(2, blocked: "gone"), line(3), line(4), line(5), line(6), line(7)])
                     == "2 of 7 files can’t be put back. They stay where Filer moved them. Everything else can be undone.", "\(name): the board's sentence")
        suite.expect(FilerHistoryLook.blockedBanner(lines: [line(1, blocked: "gone")]) == "1 of 1 file can’t be put back. They stay where Filer moved them.", "\(name): with nothing else to undo it does not offer anything")
        suite.expect(FilerHistoryLook.blockedBanner(lines: [line(1, blocked: "gone"), line(2), line(3, op: "mapping", blocked: "gone")]) == "1 of 2 files can’t be put back. They stay where Filer moved them. Everything else can be undone.", "\(name): the list a run wrote is not a file of the run")
        suite.expect(FilerHistoryLook.ordered([line(1), line(2, blocked: "gone"), line(3), line(4, blocked: "gone")]).map(\.id) == [2, 4, 1, 3], "\(name): files that cannot go back come first, the rest in order")
        suite.expect(FilerHistoryLook.canUndo(lines: [line(1, blocked: "gone"), line(2)]), "\(name): a run with one file left to undo can be undone")
        suite.expect(!FilerHistoryLook.canUndo(lines: [line(1, blocked: "gone")]), "\(name): a run with none cannot")
        suite.expect(!FilerHistoryLook.canUndo(lines: [line(1, state: "undone"), line(2, state: "failed")]), "\(name): nor one already undone")
        suite.expect(FilerHistoryLook.undoLabel(lines: [line(1)], run: run) == "Undo Run", "\(name): Undo Run")
        let undone = FilerHistoryLook.run(info(1, ago: 0, undone: 3), now: now, calendar: utc)
        suite.expect(FilerHistoryLook.undoLabel(lines: [line(1, state: "undone")], run: undone) == "Run Undone", "\(name): and it says so once done")
        suite.expect(FilerHistoryLook.undoLabel(lines: [], run: undone) == "Undo Run", "\(name): lines still loading do not claim anything")
        suite.expect(FilerHistoryLook.canRedo(lines: [line(1, state: "undone", redoable: true)]), "\(name): Redo while a file is where it was")
        suite.expect(!FilerHistoryLook.canRedo(lines: [line(1, state: "undone")]), "\(name): and not once it has gone")
        suite.expect(FilerHistoryLook.undoHelp(isCopy: true).contains("Trash"), "\(name): a copy's undo says where the copies go")
        suite.expect(FilerHistoryLook.emptyFoldersLine(1) == "1 empty folder this run made is still there." && FilerHistoryLook.emptyFoldersLine(7) == "7 empty folders this run made are still there.", "\(name): decision 18's list")
    }

    private static func historyTags(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testHistoryLineTags"
        suite.expect(line(1).tag == nil, "\(name): a file that went where the run says carries no tag")
        suite.expect(line(1, state: "undone").tag == "PUT BACK", "\(name): put back")
        suite.expect(line(1, state: "undone", op: "copy").tag == "IN TRASH", "\(name): a copy's undo")
        suite.expect(line(1, state: "failed").tag == "NOT MOVED", "\(name): not moved")
        suite.expect(line(1, state: "planned").tag == "UNSETTLED", "\(name): cut short")
        suite.expect(line(1).whereItIs == "/x/New/b.pdf" && line(1, state: "undone").whereItIs == "/x/Old/a.pdf", "\(name): Show finds it where it is now")
        var file = FilerRunFile(id: 9, runID: 1, fileID: 2, name: "scan.pdf", description: "A scan.", fromPath: "/Users/s/Downloads/scan.pdf", toPath: "/Users/s/Sorted/Bank/2026-scan.pdf", op: "move", state: "done", tx: "", note: "", at: 0)
        let made = FilerHistoryLook.line(file, blocked: "Can't put this back.", home: "/Users/s")
        suite.expect(made.fromName == "scan.pdf" && made.fromFolder == "Downloads" && made.toName == "2026-scan.pdf" && made.toFolder == "Sorted/Bank", "\(name): both places, shown as the Inbox shows paths (\(made.fromFolder), \(made.toFolder))")
        suite.expect(made.blocked == "Can't put this back." && made.ext == "PDF", "\(name): the reason and the type")
        file.op = "mapping"
        suite.expect(FilerHistoryLook.line(file, blocked: nil, home: "/Users/s").isMapping, "\(name): the list a run wrote")
        var counted = FilerHistoryLook.run(info(1, ago: 0, done: 1, undone: 2), now: now, calendar: utc)
        suite.expect(counted.tag == "2 UNDONE", "\(name): part undone")
        counted = FilerHistoryLook.run(info(1, ago: 0, undone: 3), now: now, calendar: utc)
        suite.expect(counted.tag == "UNDONE" && !counted.canUndo, "\(name): all undone")
        suite.expect(FilerHistoryLook.run(info(1, ago: 0, done: 3), now: now, calendar: utc).tag == nil, "\(name): nothing to report says nothing")
    }

    private static func trashAndNotes(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testTrashAndNoteRowsInHistory"
        let trashed = FilerRunFile(id: 1, runID: 1, fileID: 2, name: "old.pdf", description: "An old scan.", fromPath: "/Users/s/Downloads/old.pdf", toPath: "/Users/s/.Trash/old 2.pdf", op: "trash", state: "done", tx: "", note: "", at: 0)
        let trash = FilerHistoryLook.line(trashed, blocked: nil, home: "/Users/s")
        suite.expect(trash.toName == "old 2.pdf" && trash.toFolder == "Trash" && trash.fromFolder == "Downloads", "\(name): a file in the Trash says so, not .Trash (\(trash.toFolder))")
        suite.expect(trash.tag == nil && trash.whereItIs == "/Users/s/.Trash/old 2.pdf" && trash.showable, "\(name): and Show finds it there")
        var back = trashed
        back.state = "undone"
        let restored = FilerHistoryLook.line(back, blocked: nil, home: "/Users/s")
        suite.expect(restored.tag == "PUT BACK" && restored.whereItIs == "/Users/s/Downloads/old.pdf", "\(name): out of the Trash is put back, unlike a copy's undo (\(restored.tag ?? ""))")
        var copy = trashed
        copy.op = "copy"
        copy.state = "undone"
        suite.expect(FilerHistoryLook.line(copy, blocked: nil, home: "/Users/s").tag == "IN TRASH", "\(name): a copy's undo stays in the Trash")
        var gone = trash
        gone.blocked = FilerApplier.notInTheTrash
        suite.expect(FilerHistoryLook.blockedBanner(lines: [gone]) == "1 of 1 file can’t be put back. They are no longer in the Trash.", "\(name): a file gone from the Trash did not stay anywhere (\(FilerHistoryLook.blockedBanner(lines: [gone]) ?? ""))")
        var refused = trash
        refused.blocked = "Can't put this back: macOS would not let it out."
        suite.expect(FilerHistoryLook.blockedBanner(lines: [gone, refused]) == "2 of 2 files can’t be put back. They stay where they are.", "\(name): one still in the Trash is not called gone (\(FilerHistoryLook.blockedBanner(lines: [gone, refused]) ?? ""))")
        var other = trash
        other.id = 5
        suite.expect(FilerHistoryLook.blockedBanner(lines: [gone, other]) == "1 of 2 files can’t be put back. They are no longer in the Trash. Everything else can be undone.", "\(name): with others left to undo")

        let made = FilerRunFile(id: 3, runID: 1, fileID: 0, name: "Lemon cake", description: "# Lemon cake", fromPath: "", toPath: "The sync server: Recipes", op: "note", state: "done", tx: "", note: "", at: 0)
        let note = FilerHistoryLook.line(made, blocked: nil, home: "/Users/s")
        suite.expect(note.fromName == "Lemon cake" && note.fromFolder == "The sync server: Recipes", "\(name): a note names itself and where it went (\(note.fromFolder))")
        suite.expect(note.hasOnePlace && note.ext == "NOTE" && note.tag == nil && !note.showable, "\(name): one place, its own tile, and no Show: it is not in Finder")
        var archived = made
        archived.state = "undone"
        suite.expect(FilerHistoryLook.line(archived, blocked: nil, home: "/Users/s").tag == "ARCHIVED", "\(name): undone is archived, never deleted")
        var failed = made
        failed.state = "failed"
        suite.expect(FilerHistoryLook.line(failed, blocked: nil, home: "/Users/s").tag == "NOT MADE", "\(name): a note that failed was not made")
        suite.expect(FilerHistoryLook.blockedBanner(lines: [note, gone]) == "1 of 1 file can’t be put back. They are no longer in the Trash.", "\(name): a note is not a file of the band's count")
        suite.expect(FilerHistoryLook.canUndo(lines: [note]), "\(name): a run of one note can be undone")
        suite.expect(FilerHistoryLook.undoHelp(isCopy: false, hasNotes: true).hasSuffix("Its notes are archived in the sync server, never deleted."), "\(name): Undo Run says so")
    }

    private static func noteCounts(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testTheRunListCountsNotesApart"
        guard let e = env("counts", files: 0) else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        guard let id = try? e.store.createRun(kind: "approved", title: "Approved 3 files", source: "inbox") else { suite.expect(false, "\(name): a run"); return }
        let tx = FilerRunFileTx(request: FilerMoveRequest(fileID: 0, fromPath: "", fileKey: "", forHash: "", contentSHA: nil, placePath: "The sync server", folder: "", name: "n", op: .copy))
        func row(_ op: String, _ state: String) { _ = try? e.store.addRunFile(runID: id, fileID: 0, name: "n", description: "", fromPath: "", toPath: "", op: op, tx: tx, state: state) }
        row("move", "done"); row("move", "undone"); row("trash", "undone"); row("note", "done"); row("note", "undone"); row("note", "failed"); row("mapping", "done")
        guard let info = e.store.runInfo(id: id) else { suite.expect(false, "\(name): it is listed"); return }
        suite.expect(info.notes == 2 && info.notesUndone == 1 && info.notesFailed == 1, "\(name): notes are counted apart (\(info.notes), \(info.notesUndone), \(info.notesFailed))")
        suite.expect(info.redoable == 1, "\(name): Redo counts neither a note nor the Trash (\(info.redoable))")
        suite.expect(FilerHistoryLook.summary(info) == "3 files, 2 put back, 2 notes (1 archived), 1 note not made", "\(name): the summary keeps them apart (\(FilerHistoryLook.summary(info)))")
        let run = FilerHistoryLook.run(info, now: now, calendar: utc)
        suite.expect(run.canRedo, "\(name): one file can be redone")
        var trashOnly = info
        trashOnly.redoable = 0
        suite.expect(!FilerHistoryLook.run(trashOnly, now: now, calendar: utc).canRedo, "\(name): a run with only Trash undone has no Redo")
    }

    // MARK: Auto

    private static func autoNotesWords(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testAutoWordsFollowNotes"
        suite.expect(FilerAutoLook.waits(makesNotes: false, autoNotes: false).count == 3, "\(name): a template with no notes does not mention them")
        suite.expect(FilerAutoLook.waits(makesNotes: true, autoNotes: false).contains("Files that would make a synced note."), "\(name): a note waits by default, as the gate has it")
        suite.expect(!FilerAutoLook.waits(makesNotes: true, autoNotes: true).contains("Files that would make a synced note."), "\(name): autoNotes takes that line away")
        suite.expect(FilerAutoLook.waits(makesNotes: true, autoNotes: true).last == "Anything that needs a person. Trash always does.", "\(name): Trash waits whatever else is set")
        suite.expect(FilerAutoLook.notes(makesNotes: true, autoNotes: true)?.text == "Made without asking", "\(name): the sheet says notes go without asking")
        suite.expect(FilerAutoLook.notes(makesNotes: true, autoNotes: false) == nil && FilerAutoLook.notes(makesNotes: false, autoNotes: true) == nil, "\(name): and only then")
    }

    private static func autoStanding(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testAutoStanding"
        suite.expect(FilerAutoStanding.of(mode: .ask, stopped: true, pinned: 2, latest: 3, limit: 100) == .off, "\(name): off is off, whatever else is true")
        suite.expect(FilerAutoStanding.of(mode: .auto, stopped: false, pinned: 2, latest: 2, limit: 100) == .on(version: 2), "\(name): on, at the version it was turned on with")
        suite.expect(FilerAutoStanding.of(mode: .auto, stopped: false, pinned: 2, latest: 3, limit: 100) == .behind(pinned: 2, latest: 3), "\(name): behind a newer prompt")
        suite.expect(FilerAutoStanding.of(mode: .auto, stopped: true, pinned: 2, latest: 3, limit: 50) == .stopped(limit: 50), "\(name): a stop outranks a newer prompt, because nothing runs until it is resumed")
        suite.expect(FilerAutoStanding.of(mode: .auto, stopped: false, pinned: nil, latest: 3, limit: 100) == .on(version: nil), "\(name): a folder with no pin follows along")
        suite.expect(!FilerAutoStanding.off.isOn && FilerAutoStanding.stopped(limit: 1).isOn, "\(name): a stopped folder's switch stays on")
    }

    private static func autoWords(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testAutoWords"
        suite.expect(FilerAutoLook.line(.off, mode: "copies", places: ["Sorted"]) == "Off. New files wait in Inbox.", "\(name): off")
        suite.expect(FilerAutoLook.line(.on(version: 2), mode: "copies", places: ["Sorted"]) == "New files are copied into Sorted on their own, with prompt version 2.", "\(name): on, copying")
        suite.expect(FilerAutoLook.line(.on(version: nil), mode: "moves", places: ["Sorted", "Archive"]) == "New files are moved into Sorted and 1 other place on their own.", "\(name): on, moving")
        suite.expect(FilerAutoLook.band(.off) == nil && FilerAutoLook.band(.on(version: 1)) == nil, "\(name): no band while all is well")
        suite.expect(FilerAutoLook.band(.stopped(limit: 100)) == "Auto stopped at this folder’s limit of 100 files an hour.", "\(name): the limit")
        suite.expect(FilerAutoLook.band(.behind(pinned: 2, latest: 3)) == "The prompt is at version 3. This folder keeps running version 2 until you update it.", "\(name): behind")
        suite.expect(FilerAutoLook.hourly(moved: 0, limit: 100) == nil && FilerAutoLook.hourly(moved: 12, limit: 100) == "12 of 100 this hour", "\(name): the hour's count")
        suite.expect(FilerAutoLook.sentence(folder: "Downloads", mode: "moves", places: ["Sorted"], perHour: 1_000) == "New files in Downloads will be moved into Sorted without asking, up to 1,000 an hour.", "\(name): the sheet's first sentence")
        suite.expect(FilerAutoLook.promptWords(4) == "Version 4" && FilerAutoLook.promptWords(nil) == "The latest version", "\(name): the prompt")
    }

    // MARK: outside the window

    private static func panelWords(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testPanelWords"
        suite.expect(FilerPanelLook.status(folders: 3, paused: false, problem: nil) == "Watching 3 folders", "\(name): watching")
        suite.expect(FilerPanelLook.status(folders: 1, paused: false, problem: nil) == "Watching 1 folder", "\(name): one")
        suite.expect(FilerPanelLook.status(folders: 3, paused: true, problem: nil) == "Paused", "\(name): paused")
        suite.expect(FilerPanelLook.status(folders: 0, paused: false, problem: nil) == "No folders yet", "\(name): none")
        suite.expect(FilerPanelLook.status(folders: 3, paused: false, problem: "bad") == "Needs a look", "\(name): a problem comes first")
        suite.expect(FilerPanelLook.busy(.reading(left: 3)) == "Reading 3 files", "\(name): reading")
        suite.expect(FilerPanelLook.busy(.deciding(left: 1)) == "Choosing places for 1 file", "\(name): deciding")
        suite.expect(FilerPanelLook.busy(.idle) == nil && FilerPanelLook.busy(.reading(left: 0)) == nil, "\(name): free")
        suite.expect(FilerPanelLook.review(12) == "12 to review" && FilerPanelLook.review(0) == "Nothing to review", "\(name): to review")
        suite.expect(FilerPanelLook.needLook(2) == "2 need a look" && FilerPanelLook.needLook(1) == "1 needs a look" && FilerPanelLook.needLook(0) == nil, "\(name): need a look")
        suite.expect(FilerPanelLook.when(now - 5, now: now) == "Just now", "\(name): just now")
    }

    private static func notices(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testNoticesAreCountsOnly"
        var tally = FilerNoticeTally()
        suite.expect(tally.isEmpty && tally.body == nil, "\(name): nothing happened, nothing is said")
        tally.add(filed: 4)
        suite.expect(tally.body == "Filed 4 files.", "\(name): filed")
        tally.add(waiting: 1)
        suite.expect(tally.body == "Filed 4 files. 1 file waits in Inbox.", "\(name): and one waits")
        tally.add(filed: 1, waiting: 2, stopped: 1)
        suite.expect(tally.body == "Filed 5 files. 3 files wait in Inbox. A folder stopped at its hourly limit.", "\(name): a burst adds up to one sentence each")
        tally.add(stopped: 1)
        suite.expect(tally.body?.hasSuffix("2 folders stopped at their hourly limit.") == true, "\(name): two folders")
        // The tally's only inputs are integers: the type is what keeps a name out. Pinned here so a field that holds a name fails this case.
        tally = FilerNoticeTally()
        tally.add(filed: 1, notes: 2)
        suite.expect(tally.body == "Filed 1 file. Made 2 notes in the sync server.", "\(name): notes are a count too (\(tally.body ?? ""))")
        let fields = Mirror(reflecting: FilerNoticeTally()).children.map { "\($0.label ?? ""):\(type(of: $0.value))" }
        suite.expect(fields == ["filed:Int", "waiting:Int", "stopped:Int", "notes:Int"], "\(name): a tally holds four counts and nothing else (\(fields))")
    }

    // MARK: stopped runs

    private static func stoppedWords(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testStoppedRunWords"
        let reading = FilerStoppedRun(runID: 14, state: "stopped", total: 20, read: 6, placed: 0)
        suite.expect(reading.headline == "Run 14 stopped after reading 6 of 20 files.", "\(name): stopped reading (\(reading.headline))")
        suite.expect(reading.left == "14 files left to read, then the organize pass. What was read is kept.", "\(name): what is left (\(reading.left))")
        let organizing = FilerStoppedRun(runID: 14, state: "stopped", total: 20, read: 20, placed: 0)
        suite.expect(organizing.headline == "Run 14 stopped while organizing." && organizing.left == "Every file is read, so only the organize pass is left.", "\(name): stopped organizing")
        let chunks = FilerStoppedRun(runID: 14, state: "stopped", total: 1_200, read: 1_200, placed: 300)
        suite.expect(chunks.headline == "Run 14 stopped with 300 of 1,200 files placed." && chunks.left == "900 files left to place. Finished chunks are not asked for again.", "\(name): stopped between chunks")
        let failed = FilerStoppedRun(runID: 14, state: "failed", total: 20, read: 20, placed: 0)
        suite.expect(failed.headline == "Run 14 did not finish.", "\(name): failed")
        let closed = FilerStoppedRun(runID: 14, state: "stopped", total: 20, read: 3, placed: 0, closed: true)
        suite.expect(closed.headline == "Run 14 stopped when Lusko closed.", "\(name): closed")
        let none = FilerStoppedRun(runID: 14, state: "stopped", total: 3, read: 0, placed: 0)
        suite.expect(none.left == "3 files left to read, then the organize pass.", "\(name): nothing read means nothing is said to be kept")
    }

    private struct Env {
        var dir: URL
        var store: FilerStore
        var source: URL
        var bench: FilerWorkbench
        var inner: ContinueProvider
        var providers: FilerWorkbenchProviders
        var setup: FilerWorkbenchSetup
    }

    private static func env(_ label: String, files: Int = 6) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-screens-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let source = dir.appendingPathComponent("Everything", isDirectory: true), output = dir.appendingPathComponent("Sorted", isDirectory: true)
        try? FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for n in 0..<files { try? "words of file \(n), a few of them".write(to: source.appendingPathComponent(String(format: "file-%03d.txt", n)), atomically: true, encoding: .utf8) }
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        let inner = ContinueProvider()
        var config = LuskoAIProviderConfig(id: "fake", kind: .openAICompatible, baseURL: "http://localhost:1/v1", models: ["text": "fake-model"])
        config.recordConsent()
        let gated = LuskoAIGatedProvider(inner: inner, config: config, privacy: LuskoAIPrivacy(), keys: LuskoInMemoryAIKeyStore(), log: nil, enforced: true, recorder: nil)
        let bench = FilerWorkbench(store: store, recorder: nil, home: dir.path, account: "samtest")
        var setup = FilerWorkbenchSetup()
        setup.folder = source.path
        setup.output = output.path
        setup.organizing = "ORGANIZE {source} into {output}"
        setup.reading = "READ"
        setup.providerID = "fake"
        setup.readModel = "fake-model"
        setup.pictureModel = "fake-model"
        setup.organizeModel = "fake-model"
        setup.read.concurrent = 1
        return Env(dir: dir, store: store, source: source, bench: bench, inner: inner, providers: FilerWorkbenchProviders(read: gated, organize: gated, picturesAllowed: false), setup: setup)
    }

    private static func cleanup(_ e: Env) { try? FileManager.default.removeItem(at: e.dir) }

    private static func start(_ e: Env, files: [FilerFileFacts]? = nil, setup: FilerWorkbenchSetup? = nil, purpose: String = FilerWorkbench.purpose, stop: Flag? = nil) -> FilerWorkbenchResult {
        let made = setup ?? e.setup
        let list = files ?? e.bench.files(of: made)
        let box = Holder<FilerWorkbenchResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await e.bench.run(made, files: list, providers: e.providers, rules: [], purpose: purpose, isCancelled: { stop?.value ?? false }); done.signal() }
        done.wait()
        return box.value ?? FilerWorkbenchResult(runID: 0, state: .failed, reason: "no result")
    }

    private static func carry(_ e: Env, _ id: Int64, setup: FilerWorkbenchSetup? = nil) -> FilerWorkbenchResult {
        let box = Holder<FilerWorkbenchResult?>(nil)
        let done = DispatchSemaphore(value: 0)
        Task { box.value = await e.bench.resume(runID: id, setup: setup ?? e.setup, providers: e.providers, rules: []); done.signal() }
        done.wait()
        return box.value ?? FilerWorkbenchResult(runID: 0, state: .failed, reason: "no result")
    }

    private static func sameRun(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testContinueIsTheSameRun"
        guard let e = env("same") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let stop = Flag()
        e.inner.onRequest = { stage, before in if stage == "read", before == 1 { stop.set() } }
        let first = start(e, stop: stop)
        suite.expect(first.state == .stopped, "\(name): the run stops partway (\(first.state))")
        guard let found = e.bench.stoppedRun(first.runID) else { suite.expect(false, "\(name): it can be carried on"); return }
        suite.expect(found.run.total == 6 && found.run.read == 2 && found.run.placed == 0, "\(name): it knows how far it got (\(found.run))")
        suite.expect(found.rows.count == 6 && found.rows.filter { $0.read == .read }.count == 2, "\(name): and every file has a row to show, with no plan saved")
        let estimate = e.bench.continueEstimate(first.runID, setup: e.setup, picturesAllowed: false)
        suite.expect(estimate.files == 6 && estimate.toRead == 4 && estimate.readRequests == 4, "\(name): the estimate is what is left (\(estimate.toRead) to read, \(estimate.readRequests) requests)")
        let readBefore = Set(e.inner.askedAbout("read"))
        let spent = e.store.planRun(id: first.runID)?.tokensIn ?? 0
        e.inner.onRequest = nil
        e.inner.reset()
        let second = carry(e, first.runID)
        suite.expect(second.runID == first.runID && second.state == .done, "\(name): the same run finishes (\(second.state))")
        suite.expect(e.inner.count("read") == 4, "\(name): only the unread files are read (\(e.inner.count("read")))")
        suite.expect(Set(e.inner.askedAbout("read")).isDisjoint(with: readBefore), "\(name): what was read is not read again")
        suite.expect(second.rows.count == 6 && second.rows.allSatisfy { $0.doing == .place }, "\(name): and the plan covers all six")
        guard let finished = e.store.planRun(id: first.runID) else { suite.expect(false, "\(name): the run is stored"); return }
        suite.expect(finished.state == "done" && finished.notes.stopped.isEmpty, "\(name): stored done, with no stop note (\(finished.state))")
        suite.expect(finished.tokensIn >= spent, "\(name): its totals keep what the first sitting spent")
        suite.expect(e.bench.stoppedRun(first.runID) == nil, "\(name): a finished run is not offered again")
        suite.expect(e.store.meta(FilerRunContinue.filesKey(first.runID)) == nil, "\(name): and it forgets its list of files")
        suite.expect(e.store.planRuns(purpose: FilerWorkbench.purpose).count == 1, "\(name): no second run was made")
    }

    private static func keepsSample(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testContinueKeepsASample"
        guard let e = env("sample", files: 8) else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let all = e.bench.files(of: e.setup)
        let sample = Array(all.prefix(3))
        let stop = Flag()
        e.inner.onRequest = { stage, before in if stage == "read", before == 0 { stop.set() } }
        let first = start(e, files: sample, stop: stop)
        suite.expect(first.state == .stopped, "\(name): a sample stops partway")
        e.inner.onRequest = nil
        e.inner.reset()
        let second = carry(e, first.runID)
        suite.expect(second.state == .done && second.rows.count == 3, "\(name): carrying on covers the sample, not the folder (\(second.rows.count))")
    }

    private static func chunks(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testFinishedChunksAreNotAskedAgain"
        guard let e = env("chunks", files: 40) else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        var made = e.setup
        made.organize.chunkFiles = 10
        made.organize.inputTokens = 2_400
        let stop = Flag()
        e.inner.onRequest = { stage, before in if stage == "assign", before == 1 { stop.set() } }
        let first = start(e, setup: made, stop: stop)
        suite.expect(first.state == .stopped, "\(name): a staged run stops between chunks (\(first.state), \(first.reason))")
        guard let found = e.bench.stoppedRun(first.runID) else { suite.expect(false, "\(name): it can be carried on"); return }
        suite.expect(found.run.read == 40 && found.run.placed > 0 && found.run.placed < 40, "\(name): it counts what is placed (\(found.run.placed) of 40)")
        let placed = e.store.planRows(runID: first.runID).map { String($0.fileID) }
        suite.expect(e.bench.continueEstimate(first.runID, setup: made, picturesAllowed: false).files == 40 - placed.count, "\(name): the estimate leaves them out")
        e.inner.onRequest = nil
        e.inner.reset()
        let second = carry(e, first.runID, setup: made)
        suite.expect(second.state == .done && second.rows.count == 40, "\(name): the run finishes with all 40 (\(second.state), \(second.rows.count))")
        suite.expect(e.inner.count("read") == 0, "\(name): nothing is read again")
        suite.expect(Set(e.inner.askedAbout("assign")).isDisjoint(with: Set(placed)), "\(name): no finished chunk is asked again")
    }

    private static func closedUnder(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testARunLuskoClosedUnderCanContinue"
        guard let e = env("closed") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        // A run in the state a kill leaves: its row says running, and its list of files is written.
        let files = e.bench.files(of: e.setup)
        _ = try? e.store.upsert(files, folderID: nil, origin: "bench", arrival: false, generation: e.store.currentGeneration, now: 1)
        let rows = files.compactMap { e.store.row(path: $0.path) }
        guard let id = try? e.store.createPlanRun(purpose: FilerWorkbench.purpose, planHash: "h", snapshot: e.setup.snapshot, fileCount: rows.count, provider: "fake", model: "fake-model"),
              let arrival = try? e.store.createPlanRun(purpose: "arrival", planHash: "h", snapshot: e.setup.snapshot, fileCount: 1, provider: "fake", model: "fake-model") else { suite.expect(false, "\(name): runs are stored"); return }
        e.store.setMeta(FilerRunContinue.filesKey(id), FilerRunContinue.encode(rows.map(\.id)))
        suite.expect(e.bench.stoppedRun(id) == nil, "\(name): a run that looks live is not offered")
        suite.expect(e.store.stopInterruptedPlanRuns(now: 5) == 1, "\(name): one run is marked, at the next start")
        suite.expect(e.store.planRun(id: id)?.state == "stopped" && e.store.planRun(id: id)?.notes.stopped == FilerStoppedRun.closedWords, "\(name): it says what happened")
        suite.expect(e.store.planRun(id: arrival)?.state == "running", "\(name): an arrival pass is nobody's to carry on, so it is left")
        suite.expect(e.bench.stoppedRun(id)?.run.closed == true, "\(name): and the page can say Lusko closed")
        suite.expect(e.store.stopInterruptedPlanRuns(now: 6) == 0, "\(name): marking it twice marks nothing")
        let second = carry(e, id)
        suite.expect(second.state == .done && second.rows.count == 6, "\(name): it carries on to the end")
    }

    private static func tooLarge(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testARunThatCannotFitIsNotOffered"
        guard let e = env("large") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        var made = e.setup
        made.organize.inputTokens = 10
        let first = start(e, setup: made)
        suite.expect(first.state == .failed, "\(name): it fails (\(first.state))")
        suite.expect(e.bench.stoppedRun(first.runID) == nil, "\(name): the same refusal would come back, so Continue is not offered")
    }

    private static func newerClears(_ suite: TestSuite) {
        let name = "LuskoFilerScreensTests.testANewerRunClearsAStoppedOne"
        guard let e = env("newer") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        var made = e.setup
        made.folderID = "f1"
        let stop = Flag()
        e.inner.onRequest = { stage, before in if stage == "read", before == 1 { stop.set() } }
        let first = start(e, setup: made, purpose: FilerFolderRun.purpose, stop: stop)
        suite.expect(e.bench.stoppedFolderRuns()["f1"]?.runID == first.runID, "\(name): the folder's newest run stopped, so it is offered")
        e.inner.onRequest = nil
        let second = start(e, setup: made, purpose: FilerFolderRun.purpose)
        suite.expect(second.state == .done, "\(name): a new run finishes")
        suite.expect(e.bench.stoppedFolderRuns().isEmpty, "\(name): and the older stopped run stops being offered")
    }
}
