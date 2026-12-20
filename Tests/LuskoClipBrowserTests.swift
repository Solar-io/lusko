// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 (docs/lusko/WPQ-CLIPBOARD.md §9.3, §10.3, §10.4, §13.2 Q45): the browser model, and the two things Q2 left for this package, the
// five-second `collections.json` write and retention within five seconds of its setting changing (§4.2, §6.1). Run with
// `./build.sh --test-suite=lusko-clip-browser`. The model runs against a real store on a real queue; the host that pastes and writes through
// upstream is a recording fake, because that is the one thing the model is not allowed to do itself. Expectations are hand-worked values. The
// mutation record is `Tests/LuskoClipBrowserMutations.sh`; each case is named for the mutation it kills.

import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

enum LuskoClipBrowserTests {
    /// The number of cases `run` starts; the suite fails if it started a different number (a runner that skipped cases reports success).
    static let expectedCases = 128

    private static var ran = 0

    static func run(_ suite: TestSuite) {
        ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipBrowser.pagingStaysBounded") { pagingStaysBounded(suite) }
        named("ClipBrowser.columnsByPosition") { columnsByPosition(suite) }
        named("ClipBrowser.searchDropsStaleAnswers") { searchDropsStaleAnswers(suite) }
        named("ClipBrowser.chordTable") { chordTable(suite) }
        named("ClipBrowser.selectionAndEscapeLayers") { selectionAndEscapeLayers(suite) }
        named("ClipBrowser.pasteActionsReachTheHost") { pasteActionsReachTheHost(suite) }
        named("ClipBrowser.filingPickerFilesAndCreates") { filingPickerFilesAndCreates(suite) }
        named("ClipBrowser.reorderInACollectionAndTheList") { reorderInACollectionAndTheList(suite) }
        named("ClipBrowser.upstreamOwnsItsOwnPinAndDelete") { upstreamOwnsItsOwnPinAndDelete(suite) }
        named("ClipBrowser.selectionNeverHoldsARowOffScreen") { selectionNeverHoldsARowOffScreen(suite) }
        named("ClipBrowser.snippetsAndTitles") { snippetsAndTitles(suite) }
        named("ClipBrowser.deleteCollectionNamesWhatIsOnlyThere") { deleteCollectionNamesWhatIsOnlyThere(suite) }
        named("ClipBrowser.dragOutCarriesRealFlavours") { dragOutCarriesRealFlavours(suite) }
        named("ClipBrowser.missingFileIsMarkedAndKept") { missingFileIsMarkedAndKept(suite) }
        named("ClipBrowser.previewHoldsOnlyTheSelectedItem") { previewHoldsOnlyTheSelectedItem(suite) }
        named("ClipBrowser.sidebarWorksFromTheKeyboard") { sidebarWorksFromTheKeyboard(suite) }
        named("ClipBrowser.deleteInACollectionLeavesHistory") { deleteInACollectionLeavesHistory(suite) }
        named("ClipBrowser.rowsNeverCarryTheFullText") { rowsNeverCarryTheFullText(suite) }
        named("ClipBrowser.clearShowsTheTrueCountAndKeepsProtected") { clearShowsTheTrueCountAndKeepsProtected(suite) }
        named("ClipBrowser.clearWithEmptyUpstreamClearsTheStore") { clearWithEmptyUpstreamClearsTheStore(suite) }
        named("ClipBrowser.rowsAreLetGoWhenTheWindowStaysClosed") { rowsAreLetGoWhenTheWindowStaysClosed(suite) }
        named("ClipEngine.collectionsFileWaitsFiveSecondsFromTheLastChange") { collectionsFileWaitsFiveSecondsFromTheLastChange(suite) }
        named("ClipEngine.collectionsFileIsWrittenWhenStopped") { collectionsFileIsWrittenWhenStopped(suite) }
        named("ClipEngine.retentionFollowsTheSettingWithinFiveSeconds") { retentionFollowsTheSettingWithinFiveSeconds(suite) }
        named("ClipBrowser.reviewIsAPlaceWithNoRows") { reviewIsAPlaceWithNoRows(suite) }
        named("ClipBrowser.marksFollowTheHeldRows") { marksFollowTheHeldRows(suite) }
        named("ClipBrowser.gridKeysMoveByTheRow") { gridKeysMoveByTheRow(suite) }
        named("ClipBrowser.aQuestionHoldsBackReturn") { aQuestionHoldsBackReturn(suite) }
        named("ClipBrowser.previewButtonNeedsNoArrowKey") { previewButtonNeedsNoArrowKey(suite) }
        named("ClipBrowser.columnMoveSticks") { columnMoveSticks(suite) }
        named("ClipRow.wordsOfARow") { wordsOfARow(suite) }
        named("ClipBrowser.emptyIsNotSaidBeforeTheAnswer") { emptyIsNotSaidBeforeTheAnswer(suite) }
        named("ClipBrowser.reopeningSelectsTheFirstRow") { reopeningSelectsTheFirstRow(suite) }
        named("ClipBrowser.relativeTimesFollowTheClock") { relativeTimesFollowTheClock(suite) }
        named("ClipBrowser.openWindowShowsANewCopy") { openWindowShowsANewCopy(suite) }
        named("ClipBrowser.hiddenWindowIgnoresTheStore") { hiddenWindowIgnoresTheStore(suite) }
        named("ClipBrowser.aBurstIsOneRefresh") { aBurstIsOneRefresh(suite) }
        named("ClipBrowser.scrolledListWaitsForTheTop") { scrolledListWaitsForTheTop(suite) }
        named("ClipBrowser.replacedFirstRowKeepsTheListAtTop") { replacedFirstRowKeepsTheListAtTop(suite) }
        named("ClipBrowser.refreshKeepsTheHeldPages") { refreshKeepsTheHeldPages(suite) }
        named("ClipBrowser.reopeningRevealsTheSelectedRow") { reopeningRevealsTheSelectedRow(suite) }
        named("ClipEngine.commitsReachTheObserverOnlyWhileSet") { commitsReachTheObserverOnlyWhileSet(suite) }
        named("ClipDrag.everyFileTravels") { dragEveryFileTravels(suite) }
        named("ClipDrag.batchTravels") { dragBatchTravels(suite) }
        named("ClipDrag.imageIsATemporaryCopy") { dragImageIsATemporaryCopy(suite) }
        named("ClipDrag.linkTravelsAsTheRowShowsIt") { dragLinkTravelsAsTheRowShowsIt(suite) }
        named("ClipDrag.copiesOutliveTheSession") { dragCopiesOutliveTheSession(suite) }
        named("ClipPointer.gesturesReachTheModel") { pointerGesturesReachTheModel(suite) }
        named("ClipLink.pasteMatchesRow") { linkPasteMatchesRow(suite) }
        named("ClipLink.everyLineCleaned") { linkEveryLineCleaned(suite) }
        named("ClipLink.cleanedLinkArmsNothing") { linkCleanedLinkArmsNothing(suite) }
        named("ClipLink.settingAndClassifierRules") { linkSettingAndClassifierRules(suite) }
        ran += LuskoClipPanelTests.run(suite)
        ran += LuskoClipCardTests.run(suite)
        ran += LuskoClipCodeTests.run(suite)
        ran += LuskoClipSettingsTests.run(suite)
        LuskoClipPanelFormTests.register(named, suite)
        named("ClipBrowser.testSuiteRanTheExpectedCases") { suite.expect(ran == expectedCases, "the suite started \(ran) cases, expected \(expectedCases)") }
    }

    // MARK: Fixtures

    static let base = Date(timeIntervalSince1970: 1_700_000_000)

    final class RecordingHost: LuskoClipBrowserHost {
        var pasted: [(ids: [String], plain: Bool)] = []
        var copied: [[String]] = []
        var pinned: [String] = []
        var removed: [String] = []
        var closed = 0
        var upstreamKnows = true
        var keepsPanelOpen = false
        func paste(rows ids: [String], plain: Bool) { pasted.append((ids, plain)) }
        func copyOnly(rows ids: [String]) { copied.append(ids) }
        func togglePinUpstream(_ upstreamID: String) -> Bool { pinned.append(upstreamID); return upstreamKnows }
        func removeUpstream(_ upstreamID: String) -> Bool { removed.append(upstreamID); return upstreamKnows }
        func close() { closed += 1 }
        var snapshot: [UUID: Date] = [:]
        var cleared: [[UUID: Date]] = []
        func clearSnapshot() -> [UUID: Date] { snapshot }
        func clearHistory(_ snapshot: [UUID: Date]) { cleared.append(snapshot) }
        func chooseFiles(_ completion: @escaping ([URL]) -> Void) { completion([]) }
    }

    final class Rig {
        let root: URL
        let store: LuskoClipStore
        let queue = DispatchQueue(label: "lusko-clip-browser-test")
        let host = RecordingHost()
        let model: LuskoClipBrowserModel

        init() {
            root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-browser-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            // swiftlint:disable:next force_try
            store = try! LuskoClipStore(directory: root.appendingPathComponent("clipboard-organizer", isDirectory: true))
            model = LuskoClipBrowserModel(store: store, queue: queue, host: host)
            model.searchDebounce = 0
            model.refreshWindow = 0.01
        }

        deinit {
            store.close()
            try? FileManager.default.removeItem(at: root)
        }

        func open() { model.opened(); model.settle() }

        /// Seeds text rows "row 0" ... "row N-1" with ascending times, so the last is the newest.
        @discardableResult
        func seed(_ count: Int, column: String = "text", prefix: String = "row", from start: Int = 0) -> [String] {
            var ids: [String] = []
            try? store.transaction {
                for index in start..<(start + count) {
                    if let id = try? store.upsert(LuskoClipBrowserTests.item("\(prefix) \(index)", at: Double(index), column: column)).id { ids.append(id) }
                }
            }
            return ids
        }

        func previews() -> [String] { model.rows.map(\.preview) }
    }

    static func withRig(_ body: (Rig) -> Void) { body(Rig()) }

    static func item(_ text: String, at offset: Double, column: String = "text", upstream: String? = nil, pinned: Bool = false, kind: LuskoClipKind = .text,
                                 paths: [String] = []) -> LuskoClipNewItem {
        LuskoClipNewItem(origin: .capture, kind: kind, column: column, classifierVersion: 1,
                         contentHash: kind == .files ? LuskoClipStore.contentHash(paths: paths) : LuskoClipStore.contentHash(text: text),
                         body: kind == .text ? text : nil, preview: text, filePaths: paths, copiedAt: base.addingTimeInterval(offset),
                         pinnedAt: pinned ? base.addingTimeInterval(offset) : nil, upstreamID: upstream, inUpstream: upstream != nil)
    }

    static func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: Q6: what the styled window asks of the model

    private static func reviewIsAPlaceWithNoRows(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(3)
            rig.open()
            suite.expect(rig.model.reviewCount == 0 && !rig.model.sidebar.contains(.review), "with nothing waiting there is no Ready to review")
            _ = try? rig.store.recordProposal(itemID: ids[0], collectionID: nil, newName: "Travel", confidence: 0.9, reason: "why", model: "m", status: .pending)
            _ = try? rig.store.recordProposal(itemID: ids[1], collectionID: nil, newName: nil, confidence: 0.1, reason: nil, model: "m", status: .none)
            rig.model.reload()
            rig.model.settle()
            suite.expect(rig.model.reviewCount == 1 && rig.model.sidebar == [.review], "a waiting proposal shows the place, got \(rig.model.reviewCount), \(rig.model.sidebar)")
            suite.expect(rig.model.focused.proposalMarks.mapValues(\.name) == [ids[0]: "Travel"], "and marks its row with where it would go, and an answer of no suggestion marks nothing, got \(rig.model.focused.proposalMarks)")
            rig.model.select(source: .review)
            rig.model.settle()
            suite.expect(rig.model.entries.isEmpty && rig.model.selectionIDs.isEmpty, "the page has no rows of the model's, so nothing can be acted on behind it")
            rig.model.perform(.activate(plain: false))
            suite.expect(rig.host.pasted.isEmpty, "Return pastes nothing from it")
        }
    }

    private static func marksFollowTheHeldRows(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(300)
            guard let newest = ids.last, let oldest = ids.first,
                  let alpha = try? rig.store.createCollection(name: "Alpha"), let beta = try? rig.store.createCollection(name: "Beta") else {
                suite.expect(false, "the fixture did not build")
                return
            }
            _ = try? rig.store.addToCollection(itemID: newest, collectionID: alpha)
            _ = try? rig.store.addToCollection(itemID: newest, collectionID: beta)
            _ = try? rig.store.addToCollection(itemID: oldest, collectionID: beta)
            rig.open()
            suite.expect(rig.model.focused.collectionMarks[newest] == ["Alpha", "Beta"], "a listed row names its collections in their order, got \(String(describing: rig.model.focused.collectionMarks[newest]))")
            suite.expect(rig.model.focused.collectionMarks[oldest] == nil, "a row not yet listed costs nothing")
            for _ in 0..<6 {
                rig.model.loadNext()
                rig.model.settle()
            }
            suite.expect(rig.model.focused.collectionMarks[oldest] == ["Beta"], "a later page brings its marks")
            suite.expect(rig.model.focused.collectionMarks[newest] == nil, "a page let go takes its marks with it, so they stay as bounded as the rows")
        }
    }

    private static func gridKeysMoveByTheRow(_ suite: TestSuite) {
        func key(_ code: Int, _ context: LuskoClipKeys.Context) -> LuskoClipCommand? {
            LuskoClipKeys.command(LuskoClipKeyPress(keyCode: UInt16(code), modifiers: [], key: nil), context)
        }
        var grid = LuskoClipKeys.Context()
        grid.gridColumns = 4
        suite.expect(key(kVK_DownArrow, grid) == .move(4) && key(kVK_UpArrow, grid) == .move(-4), "in a grid of four, down and up cross a row")
        suite.expect(key(kVK_RightArrow, grid) == .move(1) && key(kVK_LeftArrow, grid) == .move(-1), "and the side arrows walk the tiles")
        var searching = grid
        searching.queryIsEmpty = false
        suite.expect(key(kVK_DownArrow, searching) == .move(4), "typing in the search does not change what down means")
        suite.expect(key(kVK_LeftArrow, searching) == nil && key(kVK_RightArrow, searching) == nil, "but the side arrows go back to the caret")
        var single = grid
        single.gridColumns = 1
        suite.expect(key(kVK_DownArrow, single) == .move(1), "one tile to a row is one step")
        let list = LuskoClipKeys.Context()
        suite.expect(key(kVK_DownArrow, list) == .move(1) && key(kVK_LeftArrow, list) == nil, "a list is unchanged")
    }

    private static func aQuestionHoldsBackReturn(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(2)
            guard let collection = try? rig.store.createCollection(name: "Keep") else {
                suite.expect(false, "the fixture did not build")
                return
            }
            rig.open()
            rig.model.requestDeleteCollection(collection)
            rig.model.settle()
            suite.expect(rig.model.confirmation != nil, "the question is up")
            rig.model.perform(.activate(plain: false))
            suite.expect(rig.host.pasted.isEmpty && rig.model.confirmation != nil, "Return neither pastes from behind it nor answers it")
            rig.model.perform(.escape)
            rig.host.snapshot = [UUID(): base.addingTimeInterval(10)]
            rig.model.requestClear()
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation != nil, "the question about Clear is up")
            rig.model.perform(.activate(plain: false))
            suite.expect(rig.host.pasted.isEmpty && rig.model.clearConfirmation != nil && rig.host.cleared.isEmpty, "and Return does nothing there either")
        }
    }

    /// The menu's Preview opens the card on the row it was asked about. Space goes by the visible selection, so it needs an arrow key first; this does not.
    private static func previewButtonNeedsNoArrowKey(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(2)
            rig.open()
            rig.model.perform(.preview)
            suite.expect(rig.model.previewTarget == nil, "Space before any arrow key stays with the search field")
            rig.model.openCard(on: ids[0], in: .history)
            rig.model.settle()
            suite.expect(rig.model.previewTarget?.id == ids[0] && rig.model.preview?.row.id == ids[0], "the menu's Preview opens the card and loads that item")
            rig.model.closePreviewCard()
            rig.model.settle()
            suite.expect(rig.model.preview == nil, "and closing it lets the item go")
        }
    }

    private static func columnMoveSticks(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(2)
            rig.open()
            rig.model.prepareAction(on: ids[0])
            rig.model.move(toColumn: .code)
            rig.model.settle()
            suite.expect(rig.store.item(id: ids[0])?.columnUser == "code" && rig.model.pager(for: .code).rows.map(\.id) == [ids[0]], "the person's column is kept, and the row is in that list")
            suite.expect(rig.model.pager(for: .text).rows.map(\.id) == [ids[1]], "and only the row the person chose moved, got \(rig.model.pager(for: .text).rows.count) in Text")
            rig.model.prepareAction(on: ids[0])
            rig.model.move(toColumn: .history)
            rig.model.settle()
            suite.expect(rig.store.item(id: ids[0])?.columnUser == nil && rig.model.pager(for: .text).rows.count == 2, "Automatic gives it back to the classifier")
        }
    }

    private static func emptyIsNotSaidBeforeTheAnswer(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(2)
            suite.expect(!rig.model.hasLoaded, "before any answer the list has said nothing")
            rig.model.opened()
            suite.expect(!rig.model.hasLoaded && rig.model.entries.isEmpty, "and opening alone does not change that, so no empty line flashes up")
            rig.model.settle()
            suite.expect(rig.model.hasLoaded && rig.model.entries.count == 2, "the answer does")
            rig.model.releaseRows()
            suite.expect(!rig.model.hasLoaded, "and letting the rows go puts it back")
        }
    }

    private static func wordsOfARow(_ suite: TestSuite) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let now = Date(timeIntervalSince1970: 1_793_448_000)  // Saturday October 31 2026, 12:00 UTC
        func age(_ seconds: Double) -> String { LuskoClipRowFormat.age(now.addingTimeInterval(-seconds), now: now, calendar: calendar) }
        suite.expect(age(30) == "Now" && age(240) == "4m" && age(7_200) == "2h", "today is counted, got \(age(30)), \(age(240)), \(age(7_200))")
        suite.expect(age(46_800) == "Yesterday", "13 hours ago, across midnight, is yesterday, got \(age(46_800))")
        suite.expect(age(3 * 86_400) == "Wed", "this week is a day's name, got \(age(3 * 86_400))")
        suite.expect(age(19 * 86_400) == "Oct 12", "this year is a date, got \(age(19 * 86_400))")
        suite.expect(age(749 * 86_400) == "Oct 12, 2024", "an older year says so, got \(age(749 * 86_400))")

        func row(_ preview: String, url: String? = nil) -> LuskoClipRow {
            LuskoClipRow(id: "r", kind: .text, column: "link", preview: preview, lastCopiedAt: now, inHistory: true, inUpstream: false, hasRich: false, copyCount: 1, cleanURL: url)
        }
        let link = LuskoClipRowFormat.link(row("x", url: "https://www.github.com/apple/swift?tab=readme#top"))
        suite.expect(link.host == "github.com" && link.path == "/apple/swift?tab=readme#top", "a link reads as host then the rest, got \(link)")
        let bare = LuskoClipRowFormat.link(row("x", url: "https://example.test/"))
        suite.expect(bare.host == "example.test" && bare.path.isEmpty, "a bare host has no rest, got \(bare)")
        let notOne = LuskoClipRowFormat.link(row("two addresses on two lines"))
        suite.expect(notOne.host == "two addresses on two lines" && notOne.path.isEmpty, "text that is no single address stays as it is, got \(notOne)")

        let one = LuskoClipRowFormat.file(row("Contract.pdf"))
        let three = LuskoClipRowFormat.file(row("a.pdf, b.png, c.txt"))
        suite.expect(one.title == "Contract.pdf" && one.detail.isEmpty, "one file is its name, got \(one)")
        suite.expect(three.title == "3 files" && three.detail == "a.pdf, b.png, c.txt", "several say how many and which, got \(three)")

        var picture = row("Image 1280 x 720")
        suite.expect(LuskoClipRowFormat.image(picture) == "Image", "no dimensions, no dimensions in the label")
        picture.imageWidth = 1_280
        picture.imageHeight = 720
        suite.expect(LuskoClipRowFormat.image(picture) == "Image · 1280 × 720" && LuskoClipRowFormat.dimensions(picture) == "1280 × 720", "a picture says its size")
        suite.expect(LuskoClipRowFormat.size(of: "one\ntwo") == "7 characters, 2 lines" && LuskoClipRowFormat.size(of: "one") == "3 characters", "a body says its size")
    }

    // MARK: Q45: paging is keyset, and bounded

    private static func pagingStaysBounded(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(1_500)
            rig.open()
            suite.expect(rig.model.rows.count == 60 && rig.model.heldPageCount == 1 && rig.previews().first == "row 1499", "the first page is the newest 60, got \(rig.model.rows.count) rows from \(rig.previews().first ?? "nil")")
            var seen = Set(rig.model.rows.map(\.id))
            var mostRows = rig.model.rows.count
            var mostPages = rig.model.heldPageCount
            for _ in 0..<30 {
                rig.model.loadNext()
                rig.model.settle()
                seen.formUnion(rig.model.rows.map(\.id))
                mostRows = max(mostRows, rig.model.rows.count)
                mostPages = max(mostPages, rig.model.heldPageCount)
                if rig.model.rows.count != Set(rig.model.rows.map(\.id)).count { suite.expect(false, "a page repeated a row of another held page"); break }
            }
            suite.expect(mostPages <= 3 && mostRows <= 180, "at most three pages (180 rows) are ever held, saw \(mostPages) pages and \(mostRows) rows")
            suite.expect(seen.count == 1_500, "walking to the end visits every one of the 1,500 rows exactly once as a set, saw \(seen.count)")
            suite.expect(rig.previews().last == "row 0" && rig.model.rows.count == 180, "the window ends on the oldest row, holding the last three pages, got \(rig.previews().last ?? "nil") and \(rig.model.rows.count) rows")
            for _ in 0..<30 { rig.model.loadPrevious(); rig.model.settle() }
            suite.expect(rig.previews().first == "row 1499" && rig.model.rows.count <= 180, "scrolling back fetches the dropped pages again, from the newest, got \(rig.previews().first ?? "nil")")
        }
        // Keyset, not offset: rows that arrive while the list is open do not shift the next page.
        withRig { rig in
            rig.seed(1_500)
            rig.open()
            rig.seed(50, prefix: "late", from: 10_000)
            rig.model.loadNext()
            rig.model.settle()
            let previews = rig.previews()
            suite.expect(previews.count == 120 && Set(previews).count == 120, "the second page repeats nothing the first held, got \(previews.count) rows and \(Set(previews).count) distinct")
            suite.expect(previews.count == 120 && previews[59] == "row 1440" && previews[60] == "row 1439",
                         "and continues exactly where the first ended, though 50 newer rows arrived, got \(previews.count == 120 ? "\(previews[59]) then \(previews[60])" : "?")")
        }
    }

    // MARK: Columns and search

    private static func columnsByPosition(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(3, column: "text")
            rig.seed(2, column: "code", prefix: "code", from: 10)
            rig.seed(4, column: "link", prefix: "link", from: 20)
            rig.open()
            suite.expect(rig.model.visibleColumns == [.history, .text, .code, .link] && rig.model.keyStops == 5, "four lists and Collections are the stops, got \(rig.model.visibleColumns)")
            suite.expect(!rig.model.selectionIsVisible, "the panel opens with the quiet first-row highlight")
            rig.model.perform(.nextColumn)
            suite.expect(rig.model.focusedColumn == .text && rig.model.selectionIsVisible, "Tab shows its landing: the focused list's selection is drawn")
            rig.model.perform(.previousColumn)
            rig.model.perform(.jumpColumn(3))
            rig.model.settle()
            suite.expect(rig.model.focusedColumn == .code && rig.previews() == ["code 11", "code 10"], "⌥3 is the third list, Code here, newest first, got \(rig.model.focusedColumn) \(rig.previews())")
            rig.model.perform(.nextColumn)
            rig.model.settle()
            suite.expect(rig.model.focusedColumn == .link && rig.model.rows.count == 4, "Tab is the next list")
            rig.model.perform(.previousColumn)
            rig.model.perform(.previousColumn)
            rig.model.settle()
            suite.expect(rig.model.focusedColumn == .text && rig.model.rows.count == 3, "⇧Tab twice goes back to Text")
            rig.model.perform(.jumpColumn(1))
            rig.model.settle()
            suite.expect(rig.model.focusedColumn == .history && rig.model.rows.count == 9, "⌥1 is History, every column")
            rig.model.perform(.jumpColumn(5))
            suite.expect(rig.model.focus == .sidebar, "the stop after the last list is Collections")
            rig.model.perform(.nextColumn)
            suite.expect(rig.model.focus == .list && rig.model.focusedColumn == .history, "and the stops wrap around")
            rig.model.perform(.jumpColumn(99))
            suite.expect(rig.model.focus == .list && rig.model.focusedColumn == .history, "an Option-digit with no column behind it moves nothing")
        }
    }

    private static func searchDropsStaleAnswers(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(30, prefix: "needle")
            rig.seed(30, prefix: "haystack", from: 100)
            rig.open()
            var published: [[String]] = []
            let watch = rig.model.focused.$entries.dropFirst().sink { published.append($0.map(\.row.preview)) }
            defer { watch.cancel() }
            let gate = DispatchSemaphore(value: 0)
            rig.queue.async { gate.wait() }
            rig.model.setQuery("needle")
            rig.model.setQuery("haystack")
            gate.signal()
            rig.model.settle()
            suite.expect(rig.previews().count == 30 && rig.previews().allSatisfy { $0.hasPrefix("haystack") }, "the last keystroke wins, got \(rig.previews().prefix(2))")
            suite.expect(!published.contains { $0.contains { $0.hasPrefix("needle") } }, "and the answer to the earlier keystroke was never shown")
            rig.model.setQuery("")
            rig.model.settle()
            suite.expect(rig.model.rows.count == 60, "clearing the query lists everything again")
            rig.model.setQuery("thub")
            rig.model.settle()
            suite.expect(rig.model.rows.isEmpty, "a query that matches nothing lists nothing")
            rig.model.setQuery("eedl")
            rig.model.settle()
            suite.expect(rig.model.rows.count == 30 && rig.previews().allSatisfy { $0.hasPrefix("needle") }, "any substring matches, as upstream's search does, got \(rig.model.rows.count) rows")
            rig.model.setQuery("needle 2 ")
            suite.expect(rig.model.queryText == "needle 2 " && rig.model.query == "needle 2", "the field keeps the space just typed while the query looks for the trimmed words")
        }
    }

    // MARK: §10.3: every chord

    private static func chordTable(_ suite: TestSuite) {
        func press(_ code: Int, _ mods: NSEvent.ModifierFlags = [], _ key: String? = nil) -> LuskoClipKeyPress { LuskoClipKeyPress(keyCode: UInt16(code), modifiers: mods, key: key) }
        let plain = LuskoClipKeys.Context()
        let batch = LuskoClipKeys.Context(batchCount: 2, queryIsEmpty: false)
        let visible = LuskoClipKeys.Context(selectionIsVisible: true)
        let stops = LuskoClipKeys.Context(columnCount: 7)
        let table: [(String, LuskoClipKeyPress, LuskoClipKeys.Context, LuskoClipCommand?)] = [
            ("Esc", press(kVK_Escape), plain, .escape),
            ("↓", press(kVK_DownArrow), plain, .move(1)), ("↑", press(kVK_UpArrow), plain, .move(-1)),
            ("⌃N", press(kVK_ANSI_N, [.control], "n"), plain, .move(1)), ("⌃P", press(kVK_ANSI_P, [.control], "p"), plain, .move(-1)),
            ("Tab", press(kVK_Tab), plain, .nextColumn), ("⇧Tab", press(kVK_Tab, [.shift]), plain, .previousColumn),
            ("⌥1", press(kVK_ANSI_1, [.option], "1"), stops, .jumpColumn(1)), ("⌥4", press(kVK_ANSI_4, [.option], "4"), stops, .jumpColumn(4)),
            ("⌥7", press(kVK_ANSI_7, [.option], "7"), stops, .jumpColumn(7)), ("⌥8", press(kVK_ANSI_8, [.option], "8"), stops, .jumpColumn(99)), ("⌥6 of 4 stops", press(kVK_ANSI_6, [.option], "6"), LuskoClipKeys.Context(columnCount: 4), .jumpColumn(99)),
            ("⌘L", press(kVK_ANSI_L, [.command], "l"), plain, .focusCollections),
            ("Return", press(kVK_Return), plain, .activate(plain: false)), ("Enter", press(kVK_ANSI_KeypadEnter), plain, .activate(plain: false)),
            ("⌥Return", press(kVK_Return, [.option]), plain, .activate(plain: true)),
            ("⌘1", press(kVK_ANSI_1, [.command], "1"), plain, .pasteNth(1)), ("⌘9", press(kVK_ANSI_9, [.command], "9"), plain, .pasteNth(9)),
            ("⇧Return", press(kVK_Return, [.shift]), plain, .copyOnly),
            ("⌘C without a batch", press(kVK_ANSI_C, [.command], "c"), plain, nil), ("⌘C with a batch", press(kVK_ANSI_C, [.command], "c"), batch, .copyOnly),
            ("⌘S", press(kVK_ANSI_S, [.command], "s"), plain, .fileSelection),
            ("⌘Return", press(kVK_Return, [.command]), plain, .toggleSelected),
            ("⌘A with an empty query", press(kVK_ANSI_A, [.command], "a"), plain, .selectAll),
            ("⌘A typing in the field", press(kVK_ANSI_A, [.command], "a"), LuskoClipKeys.Context(queryIsEmpty: false), nil),
            ("⌘A with a batch", press(kVK_ANSI_A, [.command], "a"), batch, .selectAll),
            ("Space before navigation", press(kVK_Space), plain, nil), ("Space after navigation", press(kVK_Space), visible, .preview),
            ("⌥P", press(kVK_ANSI_P, [.option], "p"), plain, .pin),
            ("⌥⌫", press(kVK_Delete, [.option]), plain, .delete), ("⌥⌘⌫", press(kVK_Delete, [.option, .command]), plain, .clear),
            ("⌘⌫ without a batch", press(kVK_Delete, [.command]), plain, nil), ("⌘⌫ with a batch", press(kVK_Delete, [.command]), batch, .delete),
            ("⌘N", press(kVK_ANSI_N, [.command], "n"), plain, .newSnippet), ("⌘O", press(kVK_ANSI_O, [.command], "o"), plain, .addItems), ("⌘E", press(kVK_ANSI_E, [.command], "e"), plain, .edit),
            ("a typed letter", press(kVK_ANSI_A, [], "a"), plain, nil), ("a typed space-less digit", press(kVK_ANSI_5, [], "5"), plain, nil),
            ("Return in a form", press(kVK_Return), LuskoClipKeys.Context(formOpen: true), nil), ("Esc in a form", press(kVK_Escape), LuskoClipKeys.Context(formOpen: true), .escape),
            ("Tab in the picker", press(kVK_Tab), LuskoClipKeys.Context(pickerOpen: true), nil)
        ]
        for (name, key, context, expected) in table {
            suite.expect(LuskoClipKeys.command(key, context) == expected, "\(name): expected \(String(describing: expected)), got \(String(describing: LuskoClipKeys.command(key, context)))")
        }
        let covered = table.compactMap { $0.3 }
        let required: [LuskoClipCommand] = [.escape, .move(1), .move(-1), .nextColumn, .previousColumn, .jumpColumn(1), .focusCollections, .activate(plain: false), .activate(plain: true),
                                            .pasteNth(1), .copyOnly, .fileSelection, .toggleSelected, .selectAll, .preview, .pin, .delete, .clear, .newSnippet, .addItems, .edit]
        suite.expect(required.allSatisfy { covered.contains($0) }, "the table presses a chord for every action of §10.3, missing \(required.filter { !covered.contains($0) })")
    }

    // MARK: Selection, and Esc one layer at a time

    private static func selectionAndEscapeLayers(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(10)
            rig.open()
            suite.expect(rig.model.current == rig.model.rows.first?.id && !rig.model.selectionIsVisible, "the newest row starts highlighted, quietly")
            rig.model.perform(.move(1)); rig.model.perform(.move(1))
            suite.expect(rig.model.current == rig.model.rows[2].id && rig.model.selectionIsVisible, "↓ twice highlights the third row")
            rig.model.perform(.move(-9))
            suite.expect(rig.model.current == rig.model.rows[0].id, "the highlight stops at the top")
            rig.model.perform(.move(99))
            suite.expect(rig.model.current == rig.model.rows[9].id, "and at the bottom")
            rig.model.prepareAction(on: rig.model.rows[2].id)
            rig.model.pointer(.extendRange, on: rig.model.rows[5].id)
            suite.expect(rig.model.batch == Set(rig.model.rows[2...5].map(\.id)), "shift-click covers the range from the row last touched, inclusive")
            rig.model.pointer(.toggleBatch, on: rig.model.rows[8].id)
            suite.expect(rig.model.batch.count == 5 && rig.model.batch.contains(rig.model.rows[8].id), "⌘-click adds one row")
            rig.model.pointer(.toggleBatch, on: rig.model.rows[8].id)
            suite.expect(rig.model.batch.count == 4, "and a second ⌘-click takes it away")
            rig.model.perform(.selectAll)
            suite.expect(rig.model.batch.count == 10, "⌘A selects every loaded row")
            suite.expect(rig.model.selectionIDs == rig.model.rows.map(\.id), "the selection is in list order")
            rig.model.perform(.escape)
            suite.expect(rig.model.batch.isEmpty && rig.host.closed == 0, "Esc clears the batch first and the window stays")
            rig.model.perform(.toggleSelected)
            suite.expect(rig.model.batch.count == 1, "⌘Return adds the highlighted row to a batch")
            rig.model.perform(.escape); rig.model.perform(.escape)
            suite.expect(rig.model.batch.isEmpty && rig.host.closed == 1, "Esc again closes the window")
        }
    }

    // MARK: Paste actions

    private static func pasteActionsReachTheHost(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(5)
            rig.open()
            let rows = rig.model.rows
            rig.model.perform(.activate(plain: false))
            suite.expect(rig.host.pasted.count == 1 && rig.host.pasted[0].ids == [rows[0].id] && !rig.host.pasted[0].plain, "Return pastes the highlighted row")
            rig.model.perform(.move(1))
            rig.model.perform(.activate(plain: true))
            suite.expect(rig.host.pasted.count == 2 && rig.host.pasted[1].ids == [rows[1].id] && rig.host.pasted[1].plain, "⌥Return pastes plain")
            rig.model.perform(.pasteNth(3))
            suite.expect(rig.host.pasted.last?.ids == [rows[2].id], "⌘3 pastes the third visible row")
            rig.model.perform(.pasteNth(9))
            suite.expect(rig.host.pasted.count == 3, "⌘9 with five rows pastes nothing")
            rig.model.perform(.copyOnly)
            suite.expect(rig.host.copied == [[rows[1].id]], "⇧Return copies only, without pasting")
            rig.model.prepareAction(on: rows[1].id)
            rig.model.pointer(.extendRange, on: rows[3].id)
            rig.model.perform(.activate(plain: false))
            suite.expect(rig.host.pasted.last?.ids == [rows[1].id, rows[2].id, rows[3].id], "a batch pastes all three, in list order")
            rig.model.perform(.copyOnly)
            suite.expect(rig.host.copied.last == [rows[1].id, rows[2].id, rows[3].id], "and ⌘C copies the batch")
            rig.model.paste(row: rows[4].id)
            suite.expect(rig.host.pasted.last?.ids == [rows[4].id] && rig.model.batch.isEmpty, "a click pastes that row alone")
            // Pinned: a click copies and never pastes, so the panel keeps the keys.
            let pastedBefore = rig.host.pasted.count, copiedBefore = rig.host.copied.count
            rig.host.keepsPanelOpen = true
            rig.model.paste(row: rows[2].id)
            suite.expect(rig.host.pasted.count == pastedBefore && rig.host.copied.count == copiedBefore + 1 && rig.host.copied.last == [rows[2].id], "a click on a pinned panel copies that row alone and pastes nothing")
            suite.expect(rig.host.closed == 0, "and does not close the panel")
            rig.host.keepsPanelOpen = false
            rig.model.paste(row: rows[3].id)
            suite.expect(rig.host.pasted.count == pastedBefore + 1 && rig.host.pasted.last?.ids == [rows[3].id], "unpinned, a click pastes again")
        }
    }

    // MARK: Filing

    private static func filingPickerFilesAndCreates(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(4)
            guard let existing = try? rig.store.createCollection(name: "Work notes") else { suite.expect(false, "a collection was created"); return }
            rig.open()
            rig.model.perform(.fileSelection)
            suite.expect(rig.model.picker?.choices == [.collection(id: existing, name: "Work notes")], "⌘S opens the picker with the collection in it")
            rig.model.setPickerFilter("work")
            suite.expect(rig.model.picker?.choices == [.collection(id: existing, name: "Work notes"), .create(name: "work")], "typing filters, and offers to create what was typed")
            rig.model.setPickerFilter("Work notes")
            suite.expect(rig.model.picker?.choices == [.collection(id: existing, name: "Work notes")], "an exact name is not offered twice")
            rig.model.perform(.activate(plain: false))
            rig.model.settle()
            let first = (try? rig.store.memberships(in: existing)) ?? []
            suite.expect(rig.model.picker == nil && first.count == 1 && first[0].itemID == rig.model.rows[0].id && first[0].confirmed && first[0].addedBy == "user", "Return files the highlighted row, confirmed")
            suite.expect(rig.model.status == "Filed 1 item in Work notes.", "and says so, got \(rig.model.status ?? "nil")")
            rig.model.selectAllForTest()
            rig.model.perform(.fileSelection)
            rig.model.setPickerFilter("Brand new")
            rig.model.perform(.activate(plain: false))
            rig.model.settle()
            let created = ((try? rig.store.collections()) ?? []).first { $0.name == "Brand new" }
            suite.expect(created != nil && created?.itemCount == 4, "typing a new name and Return creates the collection and files the whole batch, got \(String(describing: created))")
            suite.expect(rig.model.collections.map(\.name).sorted() == ["Brand new", "Work notes"], "and the sidebar shows both")
            _ = ids
            rig.model.perform(.fileSelection)
            rig.model.perform(.escape)
            suite.expect(rig.model.picker == nil, "Esc closes the picker")
        }
    }

    private static func reorderInACollectionAndTheList(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(4)
            guard let collection = try? rig.store.createCollection(name: "Ordered") else { suite.expect(false, "a collection was created"); return }
            for id in ids { _ = try? rig.store.addToCollection(itemID: id, collectionID: collection) }
            rig.open()
            rig.model.select(source: .collection(collection))
            rig.model.settle()
            suite.expect(rig.previews() == ["row 0", "row 1", "row 2", "row 3"], "a collection shows in the order it was filed, got \(rig.previews())")
            rig.model.reorder(ids[3], before: ids[0])
            rig.model.settle()
            suite.expect(rig.previews() == ["row 3", "row 0", "row 1", "row 2"], "dragging a row before another moves it, got \(rig.previews())")
            rig.model.reorder(ids[0], before: nil)
            rig.model.settle()
            suite.expect(rig.previews() == ["row 3", "row 1", "row 2", "row 0"], "dropping on the empty end moves it last, got \(rig.previews())")
            // Halving the same gap over and over runs out of numbers; the keys are renumbered and the order is kept.
            let members = (try? rig.store.memberships(in: collection)) ?? []
            let expectedLast = members.map(\.id)
            for _ in 0..<80 { try? rig.store.moveMembership(members[1].id, before: members[2].id); try? rig.store.moveMembership(members[2].id, before: members[1].id) }
            let after = ((try? rig.store.memberships(in: collection)) ?? []).map(\.id)
            suite.expect(Set(after) == Set(expectedLast) && after.count == 4 && Set(((try? rig.store.memberships(in: collection)) ?? []).map(\.sortKey)).count == 4,
                         "many moves in the same gap keep every row and four distinct positions")
            // The collection list reorders too.
            guard let second = try? rig.store.createCollection(name: "Second"), let third = try? rig.store.createCollection(name: "Third") else { return }
            rig.model.reload(); rig.model.settle()
            rig.model.moveCollection(third, before: collection)
            rig.model.settle()
            suite.expect(rig.model.collections.map(\.name) == ["Third", "Ordered", "Second"], "collections reorder, got \(rig.model.collections.map(\.name))")
            _ = second
        }
    }

    // MARK: Upstream owns its own list (§6.4)

    private static func upstreamOwnsItsOwnPinAndDelete(_ suite: TestSuite) {
        withRig { rig in
            let held = try? rig.store.upsert(item("held by upstream", at: 2, upstream: "11111111-1111-1111-1111-111111111111")).id
            let gone = try? rig.store.upsert(item("trimmed upstream", at: 1)).id
            rig.open()
            // Pin: the row upstream holds goes through upstream, and the store is left for the mirror to update.
            rig.model.prepareAction(on: rig.model.rows[0].id)
            rig.model.perform(.pin)
            rig.model.settle()
            suite.expect(rig.host.pinned == ["11111111-1111-1111-1111-111111111111"], "pinning a row upstream holds toggles it in upstream")
            suite.expect(rig.store.item(id: held ?? "")?.row.pinnedAt == nil, "and does not pin it in the store itself, the mirror does that")
            // A row upstream no longer holds is changed here.
            rig.model.prepareAction(on: rig.model.rows[1].id)
            rig.model.perform(.pin)
            rig.model.settle()
            suite.expect(rig.host.pinned.count == 1 && rig.store.item(id: gone ?? "")?.row.pinnedAt != nil, "a trimmed row is pinned in the store, and upstream is not asked")
            rig.model.perform(.pin)
            rig.model.settle()
            suite.expect(rig.store.item(id: gone ?? "")?.row.pinnedAt == nil, "pinning again unpins it")
            // Delete.
            rig.model.prepareAction(on: rig.model.rows[0].id)
            rig.model.perform(.delete)
            rig.model.settle()
            suite.expect(rig.host.removed == ["11111111-1111-1111-1111-111111111111"] && rig.store.item(id: held ?? "") != nil, "deleting a row upstream holds removes it from upstream and leaves the store to the mirror")
            rig.model.prepareAction(on: rig.model.rows[1].id)
            rig.model.perform(.delete)
            rig.model.settle()
            suite.expect(rig.host.removed.count == 1 && rig.store.item(id: gone ?? "") == nil, "a trimmed row is deleted from the store directly")
            // Upstream says it no longer holds the entry: the store takes over.
            rig.host.upstreamKnows = false
            rig.model.reload(); rig.model.settle()
            rig.model.perform(.delete)
            rig.model.settle()
            suite.expect(rig.host.removed.count == 2 && rig.store.item(id: held ?? "") == nil, "if upstream no longer holds the entry the delete falls back to the store")
        }
    }

    // MARK: Snippets, titles, collections

    private static func snippetsAndTitles(_ suite: TestSuite) {
        // A refused drop's reason stays up long enough to be read, then goes: the model times it, because a view that is empty cannot.
        withRig { rig in
            var scheduled: [(delay: TimeInterval, run: () -> Void)] = []
            rig.model.statusTimer = { delay, block in scheduled.append((delay, block)) }
            rig.open()
            rig.model.add(.failure(.tooMany(501)), to: .history)
            let reason = "Nothing was added: 501 items is more than the limit of 500 at a time."
            suite.expect(rig.model.status == reason, "a refused 501-item drop says the whole reason, got \(rig.model.status ?? "nil")")
            suite.expect(scheduled.last.map { $0.delay >= 6 && $0.delay <= 10 } == true, "and holds it for at least six seconds, got \(scheduled.last?.delay ?? -1)")
            rig.model.add(.failure(.concealed), to: .history)
            let first = scheduled.count - 2
            scheduled[first].run()
            suite.expect(rig.model.status != nil, "an expiry from a line that was replaced does not clear the new one")
            scheduled.last?.run()
            suite.expect(rig.model.status == nil, "the line clears when its own time is up")
            suite.expect(LuskoClipBrowserModel.statusLifetime(of: "Added 14") == 2, "a short line keeps its two seconds")
        }
        withRig { rig in
            rig.open()
            rig.model.perform(.newSnippet)
            suite.expect(rig.model.editor == nil && rig.model.status == LuskoClipStrings.openACollectionFirst, "⌘N needs a collection open")
            rig.model.beginNewCollection()
            rig.model.editor?.title = "Replies"
            rig.model.commitEditor()
            rig.model.settle()
            guard let collection = rig.model.collections.first?.id else { suite.expect(false, "the collection was created"); return }
            suite.expect(rig.model.collections.first?.name == "Replies", "a new collection is named in the form")
            rig.model.select(source: .collection(collection))
            rig.model.settle()
            rig.model.perform(.newSnippet)
            suite.expect(rig.model.editor?.kind == .newSnippet(collectionID: collection), "⌘N opens a snippet form in that collection")
            rig.model.editor?.title = "Thanks"
            rig.model.editor?.text = "Thanks for getting in touch."
            rig.model.commitEditor()
            rig.model.settle()
            suite.expect(rig.model.entries.count == 1 && rig.model.entries[0].title == "Thanks" && rig.model.entries[0].row.preview == "Thanks for getting in touch." && !rig.model.entries[0].row.inHistory,
                         "the snippet is a titled text row that lives only in the collection")
            rig.model.perform(.edit)
            rig.model.settle()
            suite.expect(rig.model.editor?.text == "Thanks for getting in touch." && rig.model.editor?.title == "Thanks", "⌘E opens it with its text and its name")
            rig.model.editor?.title = "Thanks (short)"
            rig.model.editor?.text = "Thanks!"
            rig.model.commitEditor()
            rig.model.settle()
            suite.expect(rig.model.entries.count == 1 && rig.model.entries[0].title == "Thanks (short)" && rig.model.entries[0].row.preview == "Thanks!", "saving changes both the text and the name")
            suite.expect(rig.store.count() == 1, "and the old text's row went with it, nothing else holds it")
            rig.model.beginRenameCollection(collection)
            suite.expect(rig.model.editor?.title == "Replies", "rename starts from the current name")
            rig.model.editor?.title = "Canned replies"
            rig.model.commitEditor()
            rig.model.settle()
            suite.expect(rig.model.collections.first?.name == "Canned replies", "and renames it")
        }
    }

    private static func deleteCollectionNamesWhatIsOnlyThere(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(3)
            guard let collection = try? rig.store.createCollection(name: "Doomed"), let other = try? rig.store.createCollection(name: "Other") else { return }
            _ = try? rig.store.createSnippet(title: "only here", text: "snippet text", collectionID: collection, column: "text", classifierVersion: 1)
            _ = try? rig.store.addToCollection(itemID: ids[1], collectionID: collection)
            _ = try? rig.store.addToCollection(itemID: ids[1], collectionID: other)
            rig.open()
            rig.model.requestDeleteCollection(collection)
            rig.model.settle()
            suite.expect(rig.model.confirmation == LuskoClipConfirmation(collectionID: collection, name: "Doomed", onlyHere: 1), "the confirmation names how many items exist only there, got \(String(describing: rig.model.confirmation))")
            rig.model.perform(.escape)
            suite.expect(rig.model.confirmation == nil && rig.model.collections.count == 2, "Esc cancels and nothing was deleted")
            rig.model.requestDeleteCollection(collection)
            rig.model.settle()
            rig.model.confirmDeleteCollection()
            rig.model.settle()
            suite.expect(rig.model.collections.map(\.name) == ["Other"] && rig.store.item(id: ids[1]) != nil && rig.store.count() == 3, "confirming deletes the collection and its only-here snippet, and keeps the shared row")
        }
    }

    // MARK: Dragging out, and what a row carries

    private static func dragOutCarriesRealFlavours(_ suite: TestSuite) {
        withRig { rig in
            let text = try? rig.store.upsert(item("plain words to drag", at: 1)).id
            let files = try? rig.store.upsert(item("two files", at: 2, column: "file", kind: .files, paths: ["/tmp/one.txt", "/tmp/two.txt"])).id
            let png = Data([0x89, 0x50, 0x4E, 0x47])
            let stored = try? rig.store.storeImage(pngData: png)
            var image = item("Image 1 x 1", at: 3, column: "media", kind: .image)
            image.contentHash = stored?.hash ?? ""
            image.imageName = stored?.name
            let imageID = try? rig.store.upsert(image).id
            rig.open()
            suite.expect(rig.model.dragPlan(rows: [text ?? ""]).writers == [.text("plain words to drag")], "a text row drags out its whole text")
            suite.expect(rig.model.dragPlan(rows: [files ?? ""]).writers == [.file(URL(fileURLWithPath: "/tmp/one.txt")), .file(URL(fileURLWithPath: "/tmp/two.txt"))], "a file row drags out its files")
            let writers = rig.model.dragPlan(rows: [imageID ?? ""]).writers
            if case .image(let picture, _)? = writers.first {
                suite.expect(writers.count == 1 && (try? Data(contentsOf: picture)) == png, "an image row drags out its PNG")
            } else {
                suite.expect(false, "an image row drags out an image, got \(writers)")
            }
            suite.expect(rig.model.dragPlan(rows: ["missing"]).writers.isEmpty, "a row that is gone drags nothing")
        }
    }

    // MARK: R1 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.7, §3.9): the drag out, the click table, and links that paste what the row shows

    private static func fixtureRow(id: String = "r", kind: LuskoClipKind = .text, column: String, preview: String, imageName: String? = nil, cleanURL: String? = nil,
                                   hasRich: Bool = false, at offset: Double = 0) -> LuskoClipRow {
        LuskoClipRow(id: id, kind: kind, column: column, preview: preview, imageName: imageName, imageWidth: nil, imageHeight: nil, sourceBundleID: nil,
                     lastCopiedAt: base.addingTimeInterval(offset), pinnedAt: nil, inHistory: true, inUpstream: false, hasRich: hasRich, copyCount: 1,
                     cleanURL: cleanURL, colorRGBA: nil)
    }

    private static func fixtureItem(_ row: LuskoClipRow, body: String? = nil, paths: [String] = []) -> LuskoClipItem {
        LuskoClipItem(row: row, origin: .capture, contentHash: "h", body: body, filePaths: paths, upstreamID: nil, columnAuto: row.column, columnUser: nil,
                      classifierVersion: 1, firstCopiedAt: row.lastCopiedAt, lastPastedAt: nil, aiNever: false)
    }

    private static func linkItem(_ body: String, rich: Bool = false, id: String = "link") -> LuskoClipItem {
        let first = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? body
        let flat = body.split(whereSeparator: \.isNewline).joined(separator: " ")
        return fixtureItem(fixtureRow(id: id, column: "link", preview: flat, cleanURL: URLCleaning.clean(first)?.url, hasRich: rich), body: body)
    }

    /// G34: a row of four files drags four files, not the first.
    private static func dragEveryFileTravels(_ suite: TestSuite) {
        let paths = ["/tmp/a.txt", "/tmp/b.txt", "/tmp/c.txt", "/tmp/d.txt"]
        let item = fixtureItem(fixtureRow(kind: .files, column: "file", preview: "a.txt, b.txt, c.txt, d.txt"), paths: paths)
        let plan = LuskoClipDragPlan.make(rows: [item], cleaning: false, rules: .none, imageURL: { _ in nil })
        suite.expect(plan.writers.count == 4, "four files make four writers, got \(plan.writers.count)")
        suite.expect(plan.writers == paths.map { .file(URL(fileURLWithPath: $0)) }, "and they are those four, in order, got \(plan.writers)")
    }

    /// G34: a batch of three rows drags all three, not the row under the pointer.
    private static func dragBatchTravels(_ suite: TestSuite) {
        let text = fixtureItem(fixtureRow(id: "t", column: "text", preview: "words"), body: "some words")
        let files = fixtureItem(fixtureRow(id: "f", kind: .files, column: "file", preview: "x.txt, y.txt"), paths: ["/tmp/x.txt", "/tmp/y.txt"])
        let image = fixtureItem(fixtureRow(id: "i", kind: .image, column: "media", preview: "Image", imageName: "abc.png"))
        let plan = LuskoClipDragPlan.make(rows: [text, files, image], cleaning: false, rules: .none, imageURL: { URL(fileURLWithPath: "/store/images/" + $0) }, timeZone: TimeZone(identifier: "UTC") ?? .current)
        suite.expect(plan.writers.count == 4, "a text, two files and an image make four writers, got \(plan.writers.count)")
        guard plan.writers.count == 4 else { return }
        suite.expect(plan.writers.first == .text("some words"), "the text goes as its whole body")
        suite.expect(plan.writers[1] == .file(URL(fileURLWithPath: "/tmp/x.txt")) && plan.writers[2] == .file(URL(fileURLWithPath: "/tmp/y.txt")), "the second row's files follow")
        suite.expect(plan.writers.last == .image(store: URL(fileURLWithPath: "/store/images/abc.png"), name: "Image 2023-11-14 at 22.13.20.png"), "and the third row's image, named from when it was copied, got \(String(describing: plan.writers.last))")
        let empty = fixtureItem(fixtureRow(id: "e", column: "text", preview: ""))
        suite.expect(LuskoClipDragPlan.make(rows: [empty], cleaning: false, rules: .none, imageURL: { _ in nil }).writers.isEmpty, "a row with nothing to drag adds nothing")
    }

    /// G35: an image travels as a copy with a readable name in a private folder; the store's own file is never offered, and survives.
    private static func dragImageIsATemporaryCopy(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-drag-test-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let images = root.appendingPathComponent("images", isDirectory: true)
        let out = root.appendingPathComponent("tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D])
        let stored = images.appendingPathComponent("0123abcd.png")
        try? png.write(to: stored)
        let first = fixtureItem(fixtureRow(id: "a", kind: .image, column: "media", preview: "Image", imageName: "0123abcd.png"))
        let second = fixtureItem(fixtureRow(id: "b", kind: .image, column: "media", preview: "Image", imageName: "0123abcd.png"))
        let plan = LuskoClipDragPlan.make(rows: [first, second], cleaning: false, rules: .none, imageURL: { images.appendingPathComponent($0) }, timeZone: TimeZone(identifier: "UTC") ?? .current)
        let staged = plan.stage(in: out)
        let urls: [URL] = staged.items.compactMap { if case .file(let url) = $0 { return url } else { return nil } }
        suite.expect(urls.count == 2, "two image rows make two files to drag, got \(urls.count)")
        suite.expect(!urls.contains(stored), "the store's own file is not one of them")
        suite.expect(urls.map(\.lastPathComponent) == ["Image 2023-11-14 at 22.13.20.png", "Image 2023-11-14 at 22.13.20 2.png"], "they are named for when they were copied, the second told apart, got \(urls.map(\.lastPathComponent))")
        suite.expect(urls.allSatisfy { (try? Data(contentsOf: $0)) == png }, "and hold the picture")
        let folder = staged.folder
        suite.expect(folder != nil && urls.allSatisfy { $0.deletingLastPathComponent().resolvingSymlinksInPath() == folder?.resolvingSymlinksInPath() }, "all in one folder")
        let mode = folder.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.posixPermissions] as? Int }
        suite.expect(mode == 0o700, "the folder is private, got \(String(describing: mode))")
        suite.expect(folder.map { $0.deletingLastPathComponent().resolvingSymlinksInPath() == out.resolvingSymlinksInPath() } ?? false, "under the folder it was told to use")
        staged.finish()
        suite.expect(folder.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false, "the copies go when the session ends")
        suite.expect((try? Data(contentsOf: stored)) == png, "and the store's picture is still there")
    }

    /// A dragged link is what paste sends and the row shows: cleaned with the setting on, as copied with it off.
    private static func dragLinkTravelsAsTheRowShowsIt(_ suite: TestSuite) {
        let item = linkItem(cleanable)
        for enabled in [true, false] {
            let plan = LuskoClipDragPlan.make(rows: [item], cleaning: enabled, rules: .none, imageURL: { _ in nil })
            let shown = LuskoClipLinkPaste.shown(row: item.row, enabled: enabled, rules: .none)
            suite.expect(plan.writers == [.text(enabled ? cleaned : cleanable)], "setting \(enabled): the drag carries \(plan.writers)")
            suite.expect(plan.writers == [.text(shown)], "setting \(enabled): and it is what the row shows, \(shown)")
        }
        let words = fixtureItem(fixtureRow(id: "w", column: "text", preview: "see \(cleanable)"), body: "see \(cleanable)")
        suite.expect(LuskoClipDragPlan.make(rows: [words], cleaning: true, rules: .none, imageURL: { _ in nil }).writers == [.text("see \(cleanable)")], "text that is not a link row is dragged as stored")
    }

    /// The receiver reads a dropped image after the session has ended (Finder failed with -8058 when it was gone), so the copies stay for a while, then go.
    private static func dragCopiesOutliveTheSession(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-drag-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = root.appendingPathComponent("images", isDirectory: true)
        let out = root.appendingPathComponent("tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? Data([0x89, 0x50]).write(to: images.appendingPathComponent("p.png"))
        let image = fixtureItem(fixtureRow(id: "a", kind: .image, column: "media", preview: "Image", imageName: "p.png"))
        let staged = LuskoClipDragPlan.make(rows: [image], cleaning: false, rules: .none, imageURL: { images.appendingPathComponent($0) }).stage(in: out)
        let file: URL? = staged.items.compactMap { if case .file(let url) = $0 { return url } else { return nil } }.first
        suite.expect(LuskoClipDragPlan.Staged.removalDelay >= 30, "the copies outlive the session by at least 30 s, got \(LuskoClipDragPlan.Staged.removalDelay)")
        staged.finishLater(after: 0.6)
        suite.expect(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, "right after the session ends the copy is still there for the receiver")
        Thread.sleep(forTimeInterval: 0.3)
        suite.expect(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false, "and still there a moment later")
        var gone = false
        for _ in 0..<40 where !gone {
            Thread.sleep(forTimeInterval: 0.1)
            gone = !(staged.folder.map { FileManager.default.fileExists(atPath: $0.path) } ?? true)
        }
        suite.expect(gone, "after the delay the copies are removed")
    }

    /// What each gesture of `LuskoClipPointer` does once it reaches the model. The table itself is `ClipPointer.everyGesture`.
    private static func pointerGesturesReachTheModel(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(5)
            rig.open()
            let rows = rig.model.rows.map(\.id)
            rig.model.prepareAction(on: rows[1])
            suite.expect(rig.model.current == rows[1] && rig.model.batch.isEmpty && rig.host.pasted.isEmpty, "a row acted on is highlighted and nothing is pasted")
            rig.model.pointer(.extendRange, on: rows[3])
            suite.expect(rig.model.batch == Set(rows[1...3]), "extend takes the range from the row last touched, got \(rig.model.batch.count)")
            rig.model.pointer(.toggleBatch, on: rows[3])
            suite.expect(rig.model.batch == Set([rows[1], rows[2]]), "toggle takes a batched row out")
            rig.model.pointer(.paste, on: rows[4])
            suite.expect(rig.host.pasted.count == 1 && rig.host.pasted[0].ids == [rows[4]] && !rig.host.pasted[0].plain, "paste pastes that row alone, whatever was batched")
            suite.expect(ids.count == 5, "the fixture seeded five rows")
        }
    }

    private static let cleanable = "https://example.com/page?utm_source=news&id=7&fbclid=abc#top"
    private static let cleaned = "https://example.com/page?id=7#top"

    /// G51: the row shows what Return sends, with the setting on and off, and Option-Return sends the other.
    private static func linkPasteMatchesRow(_ suite: TestSuite) {
        let item = linkItem(cleanable)
        for enabled in [true, false] {
            let shown = LuskoClipLinkPaste.shown(row: item.row, enabled: enabled, rules: .none)
            let sent = LuskoClipLinkPaste.texts(items: [item], enabled: enabled, other: false, rules: .none)[0] ?? item.body ?? ""
            suite.expect(shown == (enabled ? cleaned : cleanable), "setting \(enabled): the row shows \(shown)")
            suite.expect(sent == shown, "setting \(enabled): paste sends \(sent), the row shows \(shown)")
            let other = LuskoClipLinkPaste.texts(items: [item], enabled: enabled, other: true, rules: .none)[0] ?? item.body ?? ""
            suite.expect(other == (enabled ? cleanable : cleaned), "setting \(enabled): Option-Return sends the other, got \(other)")
        }
        let clean = linkItem("https://example.com/plain")
        suite.expect(LuskoClipLinkPaste.texts(items: [clean], enabled: true, other: false, rules: .none) == [nil], "a link with nothing to strip is pasted as stored")
        let words = fixtureItem(fixtureRow(id: "w", column: "text", preview: "see \(cleanable)"), body: "see \(cleanable)")
        suite.expect(LuskoClipLinkPaste.texts(items: [words], enabled: true, other: false, rules: .none) == [nil], "text that is not a link row is never rewritten")
        var rules = URLCleaning.Rules()
        rules.added[URLCleaning.allSites] = ["id"]
        suite.expect(LuskoClipLinkPaste.shown(row: item.row, enabled: true, rules: rules) == "https://example.com/page#top", "the URL Cleaner's own rules apply to what the row shows")
        suite.expect(LuskoClipLinkPaste.texts(items: [item], enabled: true, other: false, rules: rules) == ["https://example.com/page#top"], "and to what is pasted")
    }

    /// G51: every line of a multi-link row is cleaned, and the structure of the text stays.
    private static func linkEveryLineCleaned(_ suite: TestSuite) {
        let body = "https://a.example/x?utm_medium=m&k=1\n\n  https://b.example/y?gclid=g  \nnot a link utm_source=z\r\nhttps://c.example/z?mc_eid=e&q=2"
        let want = "https://a.example/x?k=1\n\n  https://b.example/y  \nnot a link utm_source=z\r\nhttps://c.example/z?q=2"
        suite.expect(LuskoClipLinkPaste.text(body, rules: .none) == want, "each link line is cleaned and the rest is left as it was, got \(LuskoClipLinkPaste.text(body, rules: .none).debugDescription)")
        let rows = linkItem("https://a.example/x?utm_medium=m&k=1\nhttps://b.example/y?gclid=g\nhttps://c.example/z?q=2&fbclid=f")
        suite.expect(LuskoClipLinkPaste.texts(items: [rows], enabled: true, other: false, rules: .none) == ["https://a.example/x?k=1\nhttps://b.example/y\nhttps://c.example/z?q=2"], "a row of three links sends all three cleaned")
        suite.expect(LuskoClipLinkPaste.shown(row: rows.row, enabled: true, rules: .none) == "https://a.example/x?k=1", "and shows the first")
    }

    /// G51: a cleaned link restores no stored formatting, because that HTML would put the trackers back.
    private static func linkCleanedLinkArmsNothing(_ suite: TestSuite) {
        let rich = LuskoClipRichPayload(rtf: Data("rtf".utf8), html: Data("<a href=\"https://example.com/page?utm_source=news\">x</a>".utf8))
        let item = linkItem(cleanable, rich: true)
        let texts = LuskoClipLinkPaste.texts(items: [item], enabled: true, other: false, rules: .none)
        let armed = LuskoClipRichPlan.payload(plain: false, items: [item], textRewritten: texts.contains { $0 != nil }) { _ in rich }
        suite.expect(texts[0] == cleaned && armed == nil, "a link that was cleaned arms nothing")
        let untouched = linkItem("https://example.com/plain", rich: true)
        let none = LuskoClipLinkPaste.texts(items: [untouched], enabled: true, other: false, rules: .none)
        let kept = LuskoClipRichPlan.payload(plain: false, items: [untouched], textRewritten: none.contains { $0 != nil }) { _ in rich }
        suite.expect(none == [nil] && kept?.hasFlavours == true, "a link with nothing to strip still pastes with its formatting")
        suite.expect(LuskoClipRichPlan.payload(plain: false, items: [item], textRewritten: false) { _ in rich }?.hasFlavours == true, "and the formatting is still offered for a row pasted as stored")
    }

    /// S14: the setting is `mixer.clip.cleanLinks`, on until the person turns it off, and the stored clean address follows the URL Cleaner's rules.
    private static func linkSettingAndClassifierRules(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.mixer-clip-links-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "no defaults suite"); return }
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoClipDefaults.cleanLinksKey == "mixer.clip.cleanLinks" && LuskoClipDefaults.cleanLinks(defaults), "cleaning is on when nothing has been chosen")
        defaults.set(false, forKey: "mixer.clip.cleanLinks")
        suite.expect(!LuskoClipDefaults.cleanLinks(defaults), "and off when the person turns it off")
        defaults.set("id", forKey: DefaultsKey.urlCleanerCustomParameters)
        let rules = LuskoClipLinkPaste.currentRules(defaults)
        suite.expect(rules.added[URLCleaning.allSites] == ["id"], "the rules are read from the URL Cleaner's own settings, got \(rules.added)")
        let input = LuskoClipClassifyInput(kind: .text, text: cleanable)
        suite.expect(LuskoClipClassifier.classify(input).cleanURL == cleaned, "the stored address strips the built-in trackers")
        suite.expect(LuskoClipClassifier.classify(input, rules: rules).cleanURL == "https://example.com/page#top", "and the person's own as well, so it agrees with what is pasted")
    }

    // MARK: Criterion 18: a moved file marks its row and the row survives

    private static func missingFileIsMarkedAndKept(_ suite: TestSuite) {
        withRig { rig in
            let file = rig.root.appendingPathComponent("moves.txt")
            try? Data("here".utf8).write(to: file)
            let result = LuskoClipAdd.add(.file(file), to: .history, store: rig.store, filters: LuskoClipImport.Filters(skipSensitive: false, ignoredApps: []))
            suite.expect(result == .added, "the file was added")
            rig.open()
            suite.expect(rig.model.focused.missing.isEmpty && rig.model.rows.count == 1, "a file that is there is not marked")
            let moved = rig.root.appendingPathComponent("moved.txt")
            try? FileManager.default.moveItem(at: file, to: moved)
            rig.model.reload(); rig.model.settle()
            suite.expect(rig.model.rows.count == 1 && rig.model.focused.missing == [rig.model.rows[0].id], "moving the file marks its row missing, and the row survives")
            try? FileManager.default.moveItem(at: moved, to: file)
            rig.model.reload(); rig.model.settle()
            suite.expect(rig.model.focused.missing.isEmpty, "moving it back clears the mark")
        }
    }

    private static func previewHoldsOnlyTheSelectedItem(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(3)
            rig.open()
            rig.model.perform(.preview)
            suite.expect(rig.model.previewTarget == nil, "Space does nothing before an arrow key has made the selection visible")
            rig.model.perform(.move(1))
            rig.model.perform(.preview)
            rig.model.settle()
            suite.expect(rig.model.previewTarget != nil && rig.model.preview?.body == "row 1", "after ↓, Space shows the highlighted item's full text")
            rig.model.perform(.move(1))
            rig.model.settle()
            suite.expect(rig.model.preview?.body == "row 0", "and follows the highlight")
            rig.model.perform(.preview)
            rig.model.settle()
            suite.expect(rig.model.previewTarget == nil && rig.model.preview == nil, "Space again hides it and lets go of the item")
        }
    }

    private static func sidebarWorksFromTheKeyboard(_ suite: TestSuite) {
        withRig { rig in
            let ids = rig.seed(2)
            guard let first = try? rig.store.createCollection(name: "One"), let second = try? rig.store.createCollection(name: "Two") else { return }
            _ = try? rig.store.addToCollection(itemID: ids[0], collectionID: second)
            rig.open()
            suite.expect(rig.model.sidebar == [.collection(first), .collection(second)], "the Collections column lists the collections, got \(rig.model.sidebar)")
            rig.model.perform(.focusCollections)
            suite.expect(rig.model.focus == .sidebar && rig.model.sidebarHighlight == 0, "⌘L focuses the collections, on the first")
            rig.model.perform(.move(1))
            suite.expect(rig.model.sidebarHighlight == 1, "↓ walks them")
            rig.model.perform(.move(5))
            suite.expect(rig.model.sidebarHighlight == 1, "and stops at the end")
            rig.model.perform(.activate(plain: false))
            rig.model.settle()
            suite.expect(rig.model.source == .collection(second) && rig.model.focus == .list && rig.model.rows.count == 1 && rig.host.pasted.isEmpty,
                         "Return opens it and hands the keys back to the list; nothing is pasted")
            rig.model.perform(.focusCollections)
            rig.model.perform(.escape)
            suite.expect(rig.model.focus == .list && rig.host.closed == 0, "Esc leaves the collection list first")
        }
    }

    /// A pin that leaves the screen (History: new copies push it past the last held page; a type column: its band closes) leaves the batch with it, and the keys
    /// only ever walk what is drawn. Otherwise Copy or Delete on a batch would act on rows the person cannot see.
    private static func selectionNeverHoldsARowOffScreen(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(100)
            var pins: [String] = []
            for index in 0..<12 {
                if let id = try? rig.store.upsert(item("pin \(index)", at: 50 + Double(index), pinned: true)).id { pins.append(id) }
            }
            rig.open()
            suite.expect(rig.model.rows.count == 72 && rig.model.pager(for: .history).shown.count == 72, "History shows the 60 newest rows and the 12 pins inside them, got \(rig.model.rows.count)")
            rig.model.pointer(.toggleBatch, on: pins[0])
            suite.expect(rig.model.batch == [pins[0]], "a visible pin can be in the batch")
            rig.seed(30, from: 100)
            rig.model.reload()
            rig.model.settle()
            suite.expect(rig.model.rows.count == 60 && !rig.model.rows.contains { pins.contains($0.id) }, "new copies push the pins past the last held page, got \(rig.model.rows.count) rows")
            suite.expect(rig.model.batch.isEmpty, "and the pin that left the screen left the batch, got \(rig.model.batch.count)")
            var visited = Set<String>()
            for _ in 0..<80 { rig.model.perform(.move(1)); if let id = rig.model.current { visited.insert(id) } }
            suite.expect(visited.isDisjoint(with: Set(pins)) && rig.model.current.map({ id in rig.model.rows.contains { $0.id == id } }) == true, "the arrow keys land only on drawn rows")
            rig.model.select(column: .text)
            rig.model.settle()
            rig.model.togglePins(.text)
            suite.expect(rig.model.pager(for: .text).shown.count == 12 + 60, "an open band shows its pins above the rows, got \(rig.model.pager(for: .text).shown.count)")
            rig.model.pointer(.toggleBatch, on: pins[1])
            suite.expect(rig.model.batch == [pins[1]], "a pin in the open band can be in the batch")
            rig.model.togglePins(.text)
            suite.expect(rig.model.batch.isEmpty, "closing the band takes its pins out of the batch")
            rig.model.perform(.selectAll)
            suite.expect(rig.model.batch.isDisjoint(with: Set(pins)), "and Select all never reaches a closed band's pins")
        }
    }

    /// Deleting inside a collection takes the row out of it. Pinned is no place of its own any more (S9), so a pin stays in its column and in History.
    private static func deleteInACollectionLeavesHistory(_ suite: TestSuite) {
        withRig { rig in
            let pinned = try? rig.store.upsert(item("pinned one", at: 5, pinned: true)).id
            let loose = try? rig.store.upsert(item("loose one", at: 6)).id
            guard let collection = try? rig.store.createCollection(name: "Bin") else { return }
            _ = try? rig.store.addToCollection(itemID: loose ?? "", collectionID: collection)
            rig.open()
            suite.expect(rig.model.pager(for: .text).pinCount == 1 && Set(rig.previews()) == ["pinned one", "loose one"], "a pin is counted by its column and listed in History, got \(rig.previews())")
            rig.model.select(source: .collection(collection))
            rig.model.settle()
            rig.model.perform(.delete)
            rig.model.settle()
            suite.expect(rig.model.rows.isEmpty && rig.store.item(id: loose ?? "") != nil && rig.store.item(id: pinned ?? "") != nil,
                         "deleting inside a collection takes the row out of the collection and leaves History alone")
        }
    }

    private static func rowsNeverCarryTheFullText(_ suite: TestSuite) {
        withRig { rig in
            let long = String(repeating: "x", count: 5_000)
            _ = try? rig.store.upsert(item(long, at: 1))
            rig.open()
            suite.expect(rig.model.rows.count == 1 && rig.model.rows[0].preview.count <= 160, "a 5,000-character item is a row of at most 160 characters, got \(rig.model.rows.first?.preview.count ?? -1)")
            suite.expect(rig.model.preview == nil, "and its full text is not loaded until it is selected for a preview")
        }
    }

    // MARK: Clear (§6.3): the true count first, protected rows kept, one clear path

    private static func clearShowsTheTrueCountAndKeepsProtected(_ suite: TestSuite) {
        withRig { rig in
            // 30 plain rows; upstream's list holds only the newest 10 of them, so its own count would be 10.
            let ids = rig.seed(30)
            let pinned = try? rig.store.upsert(item("pinned", at: 5, pinned: true)).id
            let filed = try? rig.store.upsert(item("filed", at: 6)).id
            guard let collection = try? rig.store.createCollection(name: "Keepers"), let filedID = filed else { return }
            _ = try? rig.store.addToCollection(itemID: filedID, collectionID: collection)
            let upstreamTen = Dictionary(uniqueKeysWithValues: (20..<30).map { (UUID(), base.addingTimeInterval(Double($0))) })
            rig.host.snapshot = upstreamTen
            rig.open()
            rig.model.perform(.clear)
            rig.model.settle()
            // Through the newest of upstream's ten (offset 29): 30 plain rows + the filed one at 6 + the pinned one at 5 are all at or before it.
            let confirmation = rig.model.clearConfirmation
            suite.expect(confirmation?.deleted == 30, "the confirmation names the store's 30 rows, not upstream's 10, got \(String(describing: confirmation?.deleted))")
            suite.expect(confirmation?.keptInCollections == 1 && confirmation?.pinned == 1, "and says one pinned and one collection item are kept, got \(String(describing: confirmation))")
            suite.expect(rig.store.count() == 32 && rig.host.cleared.isEmpty, "asking changes nothing")
            rig.model.perform(.escape)
            suite.expect(rig.model.clearConfirmation == nil && rig.host.cleared.isEmpty, "Esc cancels and upstream is not asked")
            rig.model.requestClear()
            rig.model.settle()
            rig.model.confirmClear()
            suite.expect(rig.host.cleared == [upstreamTen], "confirming clears through upstream's own path with the snapshot it counted, nothing else")
            suite.expect(rig.model.status == "Cleared 30 items. 1 kept in collections. 1 pinned kept.", "and the strip states the real total, got \(rig.model.status ?? "nil")")
            // What upstream's clearRecent does next, line 4, as the engine runs it: the store clears everything unprotected up to the cutoff.
            _ = try? rig.store.clear(throughCopiedAt: upstreamTen.values.max() ?? base)
            rig.model.settle()
            suite.expect(rig.store.item(id: pinned ?? "") != nil && rig.store.item(id: filedID) != nil && rig.store.item(id: ids[0]) == nil && rig.store.count() == 2,
                         "after it only the pinned row and the filed row remain, got \(rig.store.count()) rows")
            rig.host.snapshot = [:]
            rig.model.perform(.clear)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation == nil && rig.model.status == "Nothing to clear.", "with nothing in upstream's list and nothing unprotected in the store there is nothing to confirm")
        }
    }

    /// S1: upstream's list is empty (all pinned, or already cleared there) but the store still holds older rows. Clear says so, with the true count, and
    /// clears the store directly through `now`, keeping what is protected, without asking upstream (whose line 4 would have no cutoff to pass on).
    private static func clearWithEmptyUpstreamClearsTheStore(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(12)
            let pinned = try? rig.store.upsert(item("pinned", at: 5, pinned: true)).id
            let filed = try? rig.store.upsert(item("filed", at: 6)).id
            guard let collection = try? rig.store.createCollection(name: "Keepers"), let filedID = filed, let pinnedID = pinned else { suite.expect(false, "setup"); return }
            _ = try? rig.store.addToCollection(itemID: filedID, collectionID: collection)
            rig.host.snapshot = [:]
            rig.model.now = { base.addingTimeInterval(1_000) }
            rig.open()
            rig.model.perform(.clear)
            rig.model.settle()
            let confirmation = rig.model.clearConfirmation
            suite.expect(confirmation?.deleted == 12 && confirmation?.keptInCollections == 1 && confirmation?.pinned == 1,
                         "an empty upstream list still asks, naming the store's 12 rows, one collection item and one pinned row, got \(String(describing: confirmation))")
            suite.expect(confirmation?.directCutoff == base.addingTimeInterval(1_000) && rig.store.count() == 14 && rig.host.cleared.isEmpty, "asking changes nothing")
            rig.model.confirmClear()
            rig.model.settle()
            suite.expect(rig.host.cleared.isEmpty, "there is no upstream list to clear, so upstream is not asked")
            suite.expect(rig.model.status == "Cleared 12 items. 1 kept in collections. 1 pinned kept.", "the strip states the real total, got \(rig.model.status ?? "nil")")
            suite.expect(rig.store.item(id: pinnedID) != nil && rig.store.item(id: filedID) != nil && rig.store.count() == 2, "after it only the pinned row and the filed row remain, got \(rig.store.count()) rows")
            rig.model.perform(.clear)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation == nil, "with only protected rows left there is nothing to confirm")
        }
    }

    private static func rowsAreLetGoWhenTheWindowStaysClosed(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(500)
            rig.open()
            rig.model.perform(.move(1))
            rig.model.perform(.preview)
            rig.model.settle()
            suite.expect(rig.model.rows.count == 60 && rig.model.preview != nil && rig.model.current != nil, "an open window holds a page, a highlight and a preview")
            rig.model.releaseRows()
            rig.model.settle()
            suite.expect(rig.model.rows.isEmpty && rig.model.heldPageCount == 0 && rig.model.preview == nil && rig.model.current == nil && rig.model.batch.isEmpty,
                         "letting go leaves no rows, no page, no preview and no selection, got \(rig.model.rows.count) rows and \(rig.model.heldPageCount) pages")
            rig.open()
            suite.expect(rig.model.rows.count == 60 && rig.previews().first == "row 499", "and opening again loads the newest page afresh")
        }
    }

    /// D1: opening the window again within the 30 seconds the rows are kept still puts the highlight on the first row, so Return pastes the newest copy.
    private static func reopeningSelectsTheFirstRow(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(10)
            rig.open()
            suite.expect(rig.previews().first == "row 9" && rig.model.current == rig.model.rows.first?.id, "a first opening highlights the newest row")
            rig.model.perform(.move(1)); rig.model.perform(.move(1)); rig.model.perform(.move(1))
            let lowered = rig.model.current
            suite.expect(lowered != nil && lowered != rig.model.rows.first?.id && rig.model.rows.firstIndex { $0.id == lowered } == 3, "the highlight moved down to the fourth row")
            // Something new is copied while the window is closed, and the window opens again (the rows were never let go).
            rig.seed(1, prefix: "newer", from: 100)
            rig.open()
            suite.expect(rig.previews().first == "newer 100", "the newest copy is first, got \(rig.previews().first ?? "nil")")
            suite.expect(rig.model.current == rig.model.rows.first?.id, "the highlight is on it, not on the row the last opening left it on")
            // A reload that is not an opening keeps the highlight where the person put it.
            rig.model.perform(.move(1)); rig.model.perform(.move(1))
            let kept = rig.model.current
            rig.model.reload(); rig.model.settle()
            suite.expect(rig.model.current == kept && kept != rig.model.rows.first?.id, "while a reload that is not an opening does not move it")
        }
    }

    /// D2: the relative times are worked out against a clock that moves while the window is open, so rows from one moment do not read "Now" for good.
    private static func relativeTimesFollowTheClock(_ suite: TestSuite) {
        withRig { rig in
            var clock = base.addingTimeInterval(30)
            rig.model.now = { clock }
            rig.seed(3)
            rig.open()
            let rows = rig.model.rows
            suite.expect(rows.count == 3 && rows.allSatisfy { rig.model.age(of: $0) == "Now" }, "rows copied seconds ago read Now, got \(rows.map { rig.model.age(of: $0) })")
            clock = base.addingTimeInterval(200)
            suite.expect(rows.allSatisfy { rig.model.age(of: $0) == "Now" }, "the label does not change until the clock is moved")
            rig.model.tick()
            suite.expect(rows.map { rig.model.age(of: $0) } == ["3m", "3m", "3m"], "after a tick they read 3m, got \(rows.map { rig.model.age(of: $0) })")
            clock = base.addingTimeInterval(3_800)
            rig.open()
            suite.expect(rows.map { rig.model.age(of: $0) } == ["1h", "1h", "1h"], "and opening the window moves the clock too, got \(rows.map { rig.model.age(of: $0) })")
            clock = base.addingTimeInterval(4_000)
            rig.model.reload(); rig.model.settle()
            suite.expect(rig.model.rows.map { rig.model.age(of: $0) } == ["1h", "1h", "1h"] && rig.model.ageClock == clock, "and so does a reload")
        }
    }

    // MARK: D8 and D9: the open window follows the store, and opens on its selected row

    /// Q89, D8: a copy committed while the window is open appears without reopening. The filter, the search text and the highlighted row stay as they were, and a
    /// row that does not match the filter or the search does not appear.
    private static func openWindowShowsANewCopy(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(5)
            rig.open()
            rig.model.perform(.move(1)); rig.model.perform(.move(1))
            let kept = rig.model.current
            suite.expect(kept != nil && rig.model.rows.firstIndex { $0.id == kept } == 2, "control: the highlight is on the third row")
            rig.seed(1, prefix: "newer", from: 100)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.previews().first == "newer 100", "the new copy is the first row without reopening, got \(rig.previews().first ?? "nil")")
            suite.expect(rig.model.current == kept, "the highlight stayed on its row")
            // A different kind of row: the Text filter does not show it.
            rig.model.select(column: .text); rig.model.settle()
            rig.seed(1, column: "code", prefix: "snippet", from: 101)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(!rig.previews().contains("snippet 101") && rig.model.focusedColumn == .text, "a row of another column does not appear under the Text filter, got \(rig.previews())")
            rig.model.select(column: .history); rig.model.settle()
            suite.expect(rig.previews().first == "snippet 101", "control: History shows it")
            // The search text and its results are kept; only a matching row joins them.
            rig.model.setQuery("row"); rig.model.settle()
            let before = rig.previews()
            suite.expect(!before.isEmpty && before.allSatisfy { $0.contains("row") }, "control: the search shows only rows with 'row' in them")
            rig.seed(1, prefix: "other", from: 102)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.previews() == before && rig.model.queryText == "row", "a row that does not match the search does not appear, and the search text stays")
            rig.seed(1, prefix: "row extra", from: 103)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.previews().contains("row extra 103") && rig.model.queryText == "row", "a row that matches it does")
        }
    }

    /// Q90, D8: a hidden window does nothing about a change, and opening it shows the row.
    private static func hiddenWindowIgnoresTheStore(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(3)
            rig.open()
            rig.model.cancelPendingWork()
            let loads = rig.model.refreshLoads
            rig.seed(1, prefix: "while hidden", from: 100)
            for _ in 0..<5 { rig.model.storeChanged() }
            rig.model.settle()
            suite.expect(rig.model.refreshLoads == loads && !rig.previews().contains("while hidden 100"), "a hidden window reads nothing for a change, \(rig.model.refreshLoads - loads) refresh(es)")
            rig.open()
            suite.expect(rig.previews().first == "while hidden 100", "opening it shows the row")
        }
    }

    /// Q91, D8: thirty changes in a burst are two reads, one at the start and one at the end.
    private static func aBurstIsOneRefresh(_ suite: TestSuite) {
        withRig { rig in
            rig.model.refreshWindow = 0.2
            rig.seed(3)
            rig.open()
            let before = rig.model.refreshLoads
            for index in 0..<30 {
                rig.seed(1, prefix: "burst", from: 100 + index)
                rig.model.storeChanged()
            }
            pump(0.6); rig.model.settle()
            suite.expect(rig.model.refreshLoads - before == 2, "a burst of 30 changes made \(rig.model.refreshLoads - before) reads, expected 2")
            suite.expect(rig.model.rows.count == 33 && rig.previews().first == "burst 129", "and the end of the burst is on screen, got \(rig.model.rows.count) rows, first \(rig.previews().first ?? "nil")")
        }
    }

    /// Q92, D8: while the person has scrolled away from the top the rows do not change under them; a list at its top takes the copy, and this one has it when they come back.
    private static func scrolledListWaitsForTheTop(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(5)
            rig.open()
            let held = rig.model.rows.map(\.id)
            rig.model.focused.setListAtTop(false, shown: true)
            rig.seed(1, prefix: "newer", from: 100)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.model.rows.map(\.id) == held, "the rows did not move while the list was scrolled away")
            suite.expect(rig.model.pager(for: .text).rows.first?.preview == "newer 100", "but a list at its top took the new copy")
            rig.model.focused.setListAtTop(true, shown: true); rig.model.settle()
            suite.expect(rig.previews().first == "newer 100", "back at the top the row is there")
        }
    }

    /// Q100, D10: a search swaps the rows, which says nothing about where the list is scrolled, so a copy that matches arrives.
    private static func replacedFirstRowKeepsTheListAtTop(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(5)
            rig.open()
            let oldFirst = rig.model.rows[0].id
            rig.model.setQuery("row 2"); rig.model.settle()
            suite.expect(rig.model.rows.first?.id != oldFirst, "control: the search changed the first row")
            suite.expect(rig.model.focused.listAtTop, "the replaced row says nothing about the scroll position")
            rig.seed(1, prefix: "row 2 newer", from: 100)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.previews().contains("row 2 newer 100"), "the matching copy arrives, got \(rig.previews())")
        }
    }

    /// Q99, D8: a window that has paged on is refreshed page for page, so nothing is lost or repeated between them.
    private static func refreshKeepsTheHeldPages(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(150)
            rig.open()
            rig.model.loadNext(); rig.model.settle()
            suite.expect(rig.model.heldPageCount == 2 && rig.model.rows.count == 120, "control: two pages are held")
            rig.seed(1, prefix: "newer", from: 1_000)
            rig.model.storeChanged(); rig.model.settle()
            let ids = rig.model.rows.map(\.id)
            suite.expect(rig.model.heldPageCount == 2 && ids.count == 120 && Set(ids).count == 120, "still two pages, with no row repeated, got \(rig.model.heldPageCount) page(s), \(ids.count) rows, \(Set(ids).count) distinct")
            suite.expect(rig.previews().first == "newer 1000" && rig.previews().last == "row 31", "the new row is first and the page boundary moved by one, got last \(rig.previews().last ?? "nil")")
            rig.model.loadNext(); rig.model.settle()
            let more = rig.model.rows.map(\.id)
            suite.expect(Set(more).count == more.count, "and the next page continues without a repeat")
        }
    }

    /// Q94, D9: opening the window starts the list again from its top, wherever it was left. The table scrolls itself on `state.openings`; what the model owes it is the first
    /// row selected and a list that no longer thinks it is scrolled, or a new copy would be held back on an open panel.
    private static func reopeningRevealsTheSelectedRow(_ suite: TestSuite) {
        withRig { rig in
            rig.seed(30)
            rig.open()
            for _ in 0..<22 { rig.model.perform(.move(1)) }
            suite.expect(rig.model.rows.firstIndex { $0.id == rig.model.current } == 22, "control: the highlight is 22 rows down")
            rig.model.focused.setListAtTop(false, shown: true)
            rig.model.cancelPendingWork()
            rig.open()
            suite.expect(rig.model.current == rig.model.rows.first?.id, "control: opening again highlights the first row")
            suite.expect(rig.model.focused.listAtTop, "and the list is at its top again")
            rig.seed(1, prefix: "newer", from: 100)
            rig.model.storeChanged(); rig.model.settle()
            suite.expect(rig.previews().first == "newer 100", "so a copy arrives in it, got \(rig.previews().first ?? "nil")")
        }
    }

    /// Q93, D8: the engine tells its observer after a change is committed, only while one is set.
    private static func commitsReachTheObserverOnlyWhileSet(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-commit-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = engineRig(root)
        defer { engine.stop() }
        var calls = 0
        var rowsSeen = -1
        engine.observeCommits {
            calls += 1
            rowsSeen = engine.store?.count() ?? -2
        }
        engine.mirror?.submit([.capture(ClipboardHistoryEntry(text: "committed text", copiedAt: base))])
        engine.settle(); pump(0.1)
        suite.expect(calls == 1 && rowsSeen == 1, "the observer was told once, with the row already stored, got \(calls) call(s) and \(rowsSeen) row(s)")
        engine.observeCommits(nil)
        engine.mirror?.submit([.capture(ClipboardHistoryEntry(text: "second text", copiedAt: base.addingTimeInterval(1)))])
        engine.settle(); pump(0.1)
        suite.expect(calls == 1 && engine.store?.count() == 2, "with none set it is not told, and the row is stored all the same")
    }

    // MARK: What Q2 left: collections.json five seconds after the LAST change (§4.2)

    static func engineRig(_ root: URL, defaults: UserDefaults = .standard, collectionsDelay: TimeInterval = LuskoClipEngine.collectionsWriteDelay,
                                  settingDelay: TimeInterval = LuskoClipEngine.retentionSettingDelay) -> LuskoClipEngine {
        let engine = LuskoClipEngine(paths: LuskoClipPaths(container: root), defaults: defaults, collectionsDelay: collectionsDelay, settingDelay: settingDelay)
        engine.start(entries: Empty<[ClipboardHistoryEntry], Never>(completeImmediately: false), captured: Empty<ClipboardHistoryEntry, Never>(completeImmediately: false),
                     snapshot: { [] }, routes: LuskoClipRoutes(), openInline: true)
        engine.settle()
        return engine
    }

    private static func collectionsFileWaitsFiveSecondsFromTheLastChange(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-collections-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Hardcoded: the design says five seconds, so the production constant is checked against the number, not against itself.
        suite.expect(LuskoClipEngine.collectionsWriteDelay == 5, "the debounce is five seconds")
        let engine = engineRig(root)
        defer { engine.stop() }
        let file = LuskoClipPaths(container: root).collections
        suite.expect(engine.store != nil && !FileManager.default.fileExists(atPath: file.path), "the store is open and there is no collections.json yet")
        _ = try? engine.store?.createCollection(name: "First")
        pump(1.5)
        suite.expect(!FileManager.default.fileExists(atPath: file.path), "1.5 s after the first change nothing is written yet")
        let second = Date()
        _ = try? engine.store?.createCollection(name: "Second")
        pump(4.0)
        suite.expect(!FileManager.default.fileExists(atPath: file.path), "4 s after the LAST change nothing is written: the second change restarted the wait, though 5.5 s have passed since the first")
        var wrote: Date?
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            pump(0.1)
            if FileManager.default.fileExists(atPath: file.path) { wrote = Date(); break }
        }
        let waited = wrote.map { $0.timeIntervalSince(second) } ?? -1
        suite.expect(wrote != nil && waited >= 4.9 && waited <= 7, "it is written about five seconds after the last change, waited \(waited) s")
        let names = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(LuskoClipStore.PortableFile.self, from: $0) }?.collections.map(\.name).sorted()
        suite.expect(names == ["First", "Second"], "and holds both collections, got \(String(describing: names))")
        var info = stat()
        suite.expect(lstat(file.path, &info) == 0 && (info.st_mode & 0o777) == 0o600, "privately")
    }

    private static func collectionsFileIsWrittenWhenStopped(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-collections-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = engineRig(root)
        let file = LuskoClipPaths(container: root).collections
        _ = try? engine.store?.createCollection(name: "Before quit")
        suite.expect(!FileManager.default.fileExists(atPath: file.path), "a change is waiting out its five seconds")
        engine.stop()
        let names = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(LuskoClipStore.PortableFile.self, from: $0) }?.collections.map(\.name)
        suite.expect(names == ["Before quit"], "stopping (uninstall or quit) writes it at once instead of losing it, got \(String(describing: names))")
    }

    // MARK: What Q2 left: retention within five seconds of its setting changing (§6.1)

    private static func retentionFollowsTheSettingWithinFiveSeconds(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-retention-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let name = "com.vorssaint.tests.mixer-clip-retention-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        suite.expect(LuskoClipEngine.retentionSettingDelay <= 5, "the delay itself is within five seconds")
        let engine = engineRig(root, defaults: defaults)
        defer { engine.stop() }
        guard let store = engine.store else { suite.expect(false, "the store opened"); return }
        let now = Date()
        for index in 0..<3 {
            var old = item("old \(index)", at: 0)
            old.copiedAt = now.addingTimeInterval(-Double(100 + index) * 86_400)
            _ = try? store.upsert(old)
        }
        var fresh = item("fresh", at: 0)
        fresh.copiedAt = now
        _ = try? store.upsert(fresh)
        suite.expect(store.count() == 4 && LuskoClipRetention.days(defaults: defaults) == 0, "four rows, three of them 100 days old, and retention is off")
        pump(0.6)
        suite.expect(store.count() == 4, "with retention off nothing is removed, however long we wait")
        let changed = Date()
        defaults.set(30, forKey: DefaultsKey.clipboardHistoryRetentionDays)
        var gone: Date?
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            pump(0.1)
            engine.queue.sync { }
            if store.count() == 1 { gone = Date(); break }
        }
        let waited = gone.map { $0.timeIntervalSince(changed) } ?? -1
        suite.expect(gone != nil && waited < 5, "the three old rows are removed within five seconds of the setting changing, took \(waited) s")
        suite.expect(((try? store.text("SELECT body FROM items")) ?? nil) == "fresh", "and the fresh one stays")
    }
}

private extension LuskoClipBrowserModel {
    func selectAllForTest() { perform(.selectAll) }
}
