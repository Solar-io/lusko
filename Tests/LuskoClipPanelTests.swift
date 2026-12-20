// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R3 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.3 to §3.5, §6.2 RM14 to RM21 and RM23): the shell and its pagers, the layout, the card
// heights and the column keys. Called from `LuskoClipBrowserTests.run`, so `./build.sh --test-suite=lusko-clip-browser` runs it, and it shares that
// file's rig: a real store on a real queue, with a host that records what it is asked to do. Every expectation is a hand-worked number. The mutation
// record is `Tests/LuskoClipBrowserMutations.sh`; each case is named for the mutation it kills.

import AppKit
import Carbon.HIToolbox
import Foundation

enum LuskoClipPanelTests {
    typealias Browser = LuskoClipBrowserTests

    /// Starts every case and returns how many it started, so the browser suite can count them.
    static func run(_ suite: TestSuite) -> Int {
        var ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipBrowser.presenceDrivesTheColumns") { presenceDrivesTheColumns(suite) }
        named("ClipBrowser.captureReadsTwoLists") { captureReadsTwoLists(suite) }
        named("ClipBrowser.scrolledColumnHolds") { scrolledColumnHolds(suite) }
        named("ClipBrowser.pagingSurvivesARefreshElsewhere") { pagingSurvivesARefreshElsewhere(suite) }
        named("ClipBrowser.searchFreezesColumns") { searchFreezesColumns(suite) }
        named("ClipBrowser.pagerPagesBackFromDroppedPages") { pagerPagesBackFromDroppedPages(suite) }
        named("ClipBrowser.columnClearLeavesOtherColumns") { columnClearLeavesOtherColumns(suite) }
        named("ClipBrowser.columnClearGoesThroughUpstream") { columnClearGoesThroughUpstream(suite) }
        named("ClipBrowser.tabWalksColumnsThenCollections") { tabWalksColumnsThenCollections(suite) }
        named("ClipCards.heightIgnoresWidth") { heightIgnoresWidth(suite) }
        named("ClipPanel.layoutAtEveryThreshold") { layoutAtEveryThreshold(suite) }
        named("ClipPanel.columnKeys") { columnKeys(suite) }
        named("ClipEngine.commitNamesTheColumn") { commitNamesTheColumn(suite) }
        named("ClipPanel.keysFollowTheLayout") { keysFollowTheLayout(suite) }
        named("ClipPanel.historyToggle") { historyToggle(suite) }
        named("ClipPanel.pointerArrivesInItsColumn") { pointerArrivesInItsColumn(suite) }
        named("ClipPanel.escLeavesTheScopeFirst") { escLeavesTheScopeFirst(suite) }
        named("ClipPanel.collectionsListHoldsNoPlaces") { collectionsListHoldsNoPlaces(suite) }
        named("ClipCards.faceForEachType") { faceForEachType(suite) }
        named("ClipCards.captionSlotOrder") { captionSlotOrder(suite) }
        named("ClipPins.bandHidesItsPins") { bandHidesItsPins(suite) }
        named("ClipPins.historyKeepsPinsByTime") { historyKeepsPinsByTime(suite) }
        named("ClipPins.rowsAreCut") { rowsAreCut(suite) }
        named("ClipPins.firstPinZone") { firstPinZone(suite) }
        named("ClipPanel.viewModes") { viewModes(suite) }
        named("ClipPanel.pinLabelInPlace") { pinLabelInPlace(suite) }
        named("ClipCards.gridMetrics") { gridMetrics(suite) }
        named("ClipCards.moreLinksAndFileKinds") { moreLinksAndFileKinds(suite) }
        named("ClipPointer.everyGesture") { pointerEveryGesture(suite) }
        named("ClipPanel.clicksReachTheHost") { clicksReachTheHost(suite) }
        named("ClipPanel.chordsAndGridEdges") { chordsAndGridEdges(suite) }
        named("ClipPanel.escOrderInThePanel") { escOrderInThePanel(suite) }
        named("ClipPanel.dragToPinAndReorder") { dragToPinAndReorder(suite) }
        named("ClipMotion.rowsMoveOnlyWhenSeen") { motionRules(suite) }
        return ran
    }

    /// The number of cases `run` starts; the browser suite adds it to its own.
    static let cases = 33

    // MARK: Fixtures

    /// Three columns of three rows, History being all nine. Times: text 0 to 2, code 10 to 12, link 20 to 22, so link is newest.
    private static func openPanel(_ rig: Browser.Rig, text: Int = 3, code: Int = 3, link: Int = 3) {
        rig.seed(text, column: "text", prefix: "t")
        rig.seed(code, column: "code", prefix: "c", from: 10)
        rig.seed(link, column: "link", prefix: "l", from: 20)
        rig.open()
    }

    private static func previews(_ rig: Browser.Rig, _ column: LuskoClipBrowserColumn) -> [String] {
        rig.model.pager(for: column).rows.map(\.preview)
    }

    // MARK: RM14: a capture reads the two lists it can have changed

    private static func presenceDrivesTheColumns(_ suite: TestSuite) {
        Browser.withRig { rig in
            suite.expect(rig.model.visibleColumns.isEmpty, "before anything is read there are no columns")
            openPanel(rig)
            suite.expect(rig.model.visibleColumns == [.history, .text, .code, .link], "History, then the columns that have rows, in order, got \(rig.model.visibleColumns)")
            suite.expect(previews(rig, .history).count == 9 && previews(rig, .text) == ["t 2", "t 1", "t 0"] && previews(rig, .link) == ["l 22", "l 21", "l 20"],
                         "every present list holds its own rows, newest first, got text \(previews(rig, .text)) and link \(previews(rig, .link))")
            suite.expect(rig.model.pager(for: .media).rows.isEmpty && !rig.model.visibleColumns.contains(.media), "a column with no rows is not drawn")
            // Pins are their own band above the unpinned pages of their column.
            let pinned = (try? rig.store.upsert(Browser.item("pinned code", at: 1, column: "code", pinned: true)).id) ?? ""
            rig.model.reload(); rig.model.settle()
            suite.expect(previews(rig, .code).first == "pinned code" && rig.model.pager(for: .code).pinCount == 1 && previews(rig, .code).count == 4,
                         "a pin is the first thing in its column, got \(previews(rig, .code))")
            suite.expect(previews(rig, .history).first == "pinned code" && !pinned.isEmpty, "and in History")
        }
    }

    private static func captureReadsTwoLists(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let reads = rig.model.listReads
            let loads = rig.model.refreshLoads
            rig.seed(1, column: "text", prefix: "new", from: 100)
            rig.model.storeChanged(.columns(["text"]))
            rig.model.settle()
            func read(_ column: LuskoClipBrowserColumn) -> Int { (rig.model.listReads[column] ?? 0) - (reads[column] ?? 0) }
            suite.expect(rig.model.refreshLoads - loads == 1, "one event is one store job, got \(rig.model.refreshLoads - loads)")
            suite.expect(read(.history) == 1 && read(.text) == 1, "History and the capture's own column were read once each, got \(read(.history)) and \(read(.text))")
            suite.expect(read(.code) == 0 && read(.link) == 0, "the other lists were not read, got code \(read(.code)) and link \(read(.link))")
            suite.expect(previews(rig, .text).first == "new 100" && previews(rig, .history).first == "new 100", "and the new row is first in both")
            suite.expect(previews(rig, .code) == ["c 12", "c 11", "c 10"], "an untouched list is as it was")
            // A commit that names nothing it can place reads every list.
            let all = rig.model.listReads
            rig.model.storeChanged(.all)
            rig.model.settle()
            let readAgain = [LuskoClipBrowserColumn.history, .text, .code, .link].filter { (rig.model.listReads[$0] ?? 0) - (all[$0] ?? 0) == 1 }
            suite.expect(readAgain.count == 4, "`all` reads the four lists that exist, got \(readAgain)")
        }
    }

    // MARK: RM15, RM16: a list holds still for its reader, and one list's page is not another's business

    private static func scrolledColumnHolds(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let text = rig.model.pager(for: .text)
            text.setListAtTop(false, shown: true)
            rig.seed(1, column: "text", prefix: "late", from: 100)
            rig.model.storeChanged(.columns(["text"]))
            rig.model.settle()
            suite.expect(previews(rig, .history).first == "late 100", "the list at its top takes the new row, got \(previews(rig, .history).first ?? "nil")")
            suite.expect(previews(rig, .text) == ["t 2", "t 1", "t 0"], "the scrolled list does not move under the reader, got \(previews(rig, .text))")
            text.setListAtTop(true, shown: true)
            rig.model.settle()
            suite.expect(previews(rig, .text).first == "late 100" && previews(rig, .text).count == 4, "back at the top it takes what it held, got \(previews(rig, .text))")
        }
    }

    private static func pagingSurvivesARefreshElsewhere(_ suite: TestSuite) {
        Browser.withRig { rig in
            rig.seed(3, column: "text", prefix: "t")
            rig.seed(200, column: "link", prefix: "l", from: 100)
            rig.open()
            let link = rig.model.pager(for: .link)
            suite.expect(link.rows.count == 60 && link.heldPageCount == 1, "control: one page of sixty, got \(link.rows.count)")
            let gate = DispatchSemaphore(value: 0)
            rig.queue.async { gate.wait() }
            link.loadNext()
            rig.seed(1, column: "text", prefix: "late", from: 500)
            rig.model.storeChanged(.columns(["text"]))
            gate.signal()
            rig.model.settle()
            suite.expect(link.heldPageCount == 2 && link.rows.count == 120, "a page asked for before a refresh of two other lists still arrives, got \(link.heldPageCount) page(s), \(link.rows.count) rows")
            suite.expect(previews(rig, .text).first == "late 500", "and the refresh landed too")
        }
    }

    // MARK: RM17: the columns keep their places while a search is on screen

    private static func searchFreezesColumns(_ suite: TestSuite) {
        Browser.withRig { rig in
            rig.seed(3, column: "text", prefix: "alpha")
            let codeIDs = rig.seed(3, column: "code", prefix: "beta", from: 10)
            rig.seed(3, column: "link", prefix: "gamma", from: 20)
            rig.open()
            let all: [LuskoClipBrowserColumn] = [.history, .text, .code, .link]
            suite.expect(rig.model.visibleColumns == all, "control: four columns, got \(rig.model.visibleColumns)")
            rig.model.setQuery("alpha")
            rig.model.settle()
            suite.expect(rig.model.visibleColumns == all, "a search that only text matches leaves the columns where they were, got \(rig.model.visibleColumns)")
            suite.expect(previews(rig, .text).count == 3 && previews(rig, .history).count == 3 && previews(rig, .code).isEmpty && previews(rig, .link).isEmpty,
                         "and each list holds its own hits: history \(previews(rig, .history).count), text \(previews(rig, .text).count), code \(previews(rig, .code).count)")
            // The code rows go while the search is on screen; the columns stay until the answer to clearing it lands.
            _ = try? rig.store.deleteFromHistory(codeIDs)
            rig.model.setQuery("")
            rig.model.settle()
            suite.expect(rig.model.visibleColumns == [.history, .text, .link], "clearing the query lets the column set follow the rows again, got \(rig.model.visibleColumns)")
            suite.expect(previews(rig, .history).count == 6 && previews(rig, .link).count == 3, "and every list lists everything again")
        }
    }

    // MARK: RM19, rewritten: a dropped page leaves the table and comes back

    /// The list is an `NSTableView` (§0.1), so there is no spacer to sum and the plan's `droppedHeights` is not built. What must hold instead is that the pager
    /// keeps three pages, counts the ones it let go, and fetches them again from their cursors.
    private static func pagerPagesBackFromDroppedPages(_ suite: TestSuite) {
        Browser.withRig { rig in
            rig.seed(200, column: "link", prefix: "l")
            rig.open()
            let link = rig.model.pager(for: .link)
            suite.expect(link.rows.count == 60 && link.rows.first?.preview == "l 199" && link.firstHeld == 0, "control: the first page is the newest sixty")
            for _ in 0..<3 { link.loadNext(); rig.model.settle() }
            suite.expect(link.heldPageCount == 3, "three pages are held, never four, got \(link.heldPageCount)")
            suite.expect(link.rows.count == 140 && link.rows.first?.preview == "l 139" && link.rows.last?.preview == "l 0", "the first page was let go and the last, a short one, is held, got \(link.rows.count) rows from \(link.rows.first?.preview ?? "nil")")
            suite.expect(link.firstHeld == 1, "and one page is counted as let go, got \(link.firstHeld)")
            link.loadPrevious(); rig.model.settle()
            suite.expect(link.heldPageCount == 3 && link.rows.count == 180 && link.rows.first?.preview == "l 199" && link.firstHeld == 0,
                         "paging back fetches it again from its cursor and lets the last go, got \(link.rows.count) rows from \(link.rows.first?.preview ?? "nil")")
            let ids = link.rows.map(\.id)
            suite.expect(Set(ids).count == ids.count, "with no row repeated")
        }
    }

    // MARK: RM20, RM21: clearing one column

    private static func clearRig(_ rig: Browser.Rig, codeRows: Int = 3) {
        try? rig.store.transaction {
            for index in 0..<codeRows { _ = try? rig.store.upsert(Browser.item("code \(index)", at: Double(index), column: "code", upstream: "u-c\(index)")) }
            for index in 0..<2 { _ = try? rig.store.upsert(Browser.item("text \(index)", at: Double(500 + index), column: "text", upstream: "u-t\(index)")) }
            _ = try? rig.store.upsert(Browser.item("kept code pin", at: 900, column: "code", upstream: "u-pin", pinned: true))
        }
        rig.open()
    }

    private static func columnClearLeavesOtherColumns(_ suite: TestSuite) {
        Browser.withRig { rig in
            rig.host.upstreamKnows = false
            clearRig(rig, codeRows: 250)
            rig.model.select(column: .code)
            rig.model.perform(.clearColumn)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation?.column == .code && rig.model.clearConfirmation?.deleted == 250 && rig.model.clearConfirmation?.pinned == 1,
                         "the question counts the column's own rows and its pin, got \(String(describing: rig.model.clearConfirmation))")
            rig.model.confirmClear()
            rig.model.settle(); rig.model.settle()
            rig.model.reload(); rig.model.settle()
            suite.expect(rig.host.cleared.isEmpty, "upstream's clearRecent is never called for a column, got \(rig.host.cleared.count) call(s)")
            suite.expect(previews(rig, .code) == ["kept code pin"], "250 rows, more than two slices, are gone and the pin stays, got \(previews(rig, .code).count) row(s)")
            suite.expect(previews(rig, .text) == ["text 1", "text 0"], "the other column is untouched, got \(previews(rig, .text))")
            suite.expect(previews(rig, .history).count == 3, "History lost only that column's rows, got \(previews(rig, .history).count)")
        }
    }

    private static func columnClearGoesThroughUpstream(_ suite: TestSuite) {
        Browser.withRig { rig in
            rig.host.upstreamKnows = true
            clearRig(rig)
            rig.model.select(column: .code)
            rig.model.perform(.clearColumn)
            rig.model.settle()
            rig.model.confirmClear()
            rig.model.settle(); rig.model.settle()
            suite.expect(rig.host.removed.sorted() == ["u-c0", "u-c1", "u-c2"], "each row upstream still holds is removed through upstream, and only that column's, got \(rig.host.removed.sorted())")
            suite.expect(rig.host.cleared.isEmpty, "and not through clearRecent")
            rig.host.removed = []
            rig.host.upstreamKnows = false
            rig.model.perform(.clearColumn)
            rig.model.settle()
            rig.model.confirmClear()
            rig.model.settle(); rig.model.settle()
            rig.model.reload(); rig.model.settle()
            suite.expect(previews(rig, .code) == ["kept code pin"], "a row upstream no longer holds goes from the store directly, got \(previews(rig, .code))")
        }
    }

    // MARK: Moving between columns

    private static func tabWalksColumnsThenCollections(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            suite.expect(rig.model.focusedColumn == .history && rig.model.focus == .list, "control: History has the focus")
            rig.model.perform(.nextColumn)
            suite.expect(rig.model.focusedColumn == .text, "Tab goes to the next column, got \(rig.model.focusedColumn)")
            rig.model.perform(.nextColumn); rig.model.perform(.nextColumn)
            suite.expect(rig.model.focusedColumn == .link, "to the last one, got \(rig.model.focusedColumn)")
            rig.model.perform(.nextColumn)
            suite.expect(rig.model.focus == .sidebar, "and then Collections")
            rig.model.perform(.nextColumn)
            suite.expect(rig.model.focus == .list && rig.model.focusedColumn == .history, "and round to the first")
            rig.model.perform(.previousColumn)
            suite.expect(rig.model.focus == .sidebar, "Shift-Tab from the first goes to Collections, got \(rig.model.focus)")
            rig.model.perform(.jumpColumn(3))
            suite.expect(rig.model.focusedColumn == .code && rig.model.focus == .list, "Option-3 is the third column on screen, got \(rig.model.focusedColumn)")
            rig.model.perform(.jumpColumn(5))
            suite.expect(rig.model.focus == .sidebar, "the position after the last is Collections")
            // Selection is per list: moving in one leaves another's highlight alone.
            rig.model.perform(.jumpColumn(2))
            rig.model.perform(.move(1))
            let text = rig.model.pager(for: .text)
            suite.expect(text.current == text.rows[1].id, "the arrow moves the focused list's highlight, got \(text.current ?? "nil")")
            suite.expect(rig.model.pager(for: .history).current == rig.model.pager(for: .history).rows.first?.id && rig.model.pager(for: .link).current == rig.model.pager(for: .link).rows.first?.id,
                         "and no other list's")
        }
    }

    // MARK: RM18: card heights

    private static func row(_ column: String, kind: LuskoClipKind = .text, excerpt: String? = nil, pinLabel: String? = nil) -> LuskoClipRow {
        LuskoClipRow(id: "r", kind: kind, column: column, preview: "x", lastCopiedAt: Browser.base, inHistory: true, inUpstream: false, hasRich: false, copyCount: 1,
                     excerpt: excerpt, pinLabel: pinLabel)
    }

    private static func heightIgnoresWidth(_ suite: TestSuite) {
        let text = row("text"), link = row("link"), color = row("color"), file = row("file", kind: .files), image = row("media", kind: .image)
        let code1 = row("code", excerpt: "let a = 1"), code5 = row("code", excerpt: "a\nb\nc\n...\nz"), code9 = row("code", excerpt: "1\n2\n3\n4\n5\n6\n7\n8\n9")
        suite.expect(LuskoClipCardMetrics.height(text) == 50 && LuskoClipCardMetrics.height(link) == 50 && LuskoClipCardMetrics.height(color) == 50, "text, link and colour cards are 50")
        suite.expect(LuskoClipCardMetrics.height(file) == 48 && LuskoClipCardMetrics.height(image) == 48, "file and image cards are 48")
        suite.expect(LuskoClipCardMetrics.height(code1) == 48, "a one-line code card is the 48 minimum, got \(LuskoClipCardMetrics.height(code1))")
        suite.expect(LuskoClipCardMetrics.height(code5) == 101, "five lines is 16 of padding and 5 lines of 17, got \(LuskoClipCardMetrics.height(code5))")
        suite.expect(LuskoClipCardMetrics.height(code9) == 118, "code stops at six lines, got \(LuskoClipCardMetrics.height(code9))")
        suite.expect(LuskoClipCardMetrics.height(row("text", pinLabel: "Work")) == 68 && LuskoClipCardMetrics.height(text, captioned: true) == 68, "a caption adds 18")
        suite.expect(LuskoClipCardMetrics.height(text, mode: .compact) == 32 && LuskoClipCardMetrics.height(text, mode: .grid) == 88, "compact is 32 and a tile 88")
        suite.expect(LuskoClipCardMetrics.height(text, scale: 1.5) == 75 && LuskoClipCardMetrics.height(code5, scale: 2) == 202, "the font size scales it")
        for sample in [text, link, code1, code5, file, image] {
            suite.expect(LuskoClipCardMetrics.height(sample, width: 160) == LuskoClipCardMetrics.height(sample, width: 900) && LuskoClipCardMetrics.height(sample, width: 160) == LuskoClipCardMetrics.height(sample),
                         "the same \(sample.column) row has one height at any width, got \(LuskoClipCardMetrics.height(sample, width: 160)) and \(LuskoClipCardMetrics.height(sample, width: 900))")
        }
        suite.expect(LuskoClipCardMetrics.total([text, file, code5]) == 199, "a run sums its rows")
    }

    // MARK: RM23: the layout

    private static func layoutAtEveryThreshold(_ suite: TestSuite) {
        let some: [LuskoClipBrowserColumn] = [.history, .text, .code]
        let all: [LuskoClipBrowserColumn] = LuskoClipBrowserColumn.allCases
        let types = Array(all.dropFirst())
        func make(_ width: Double, _ present: [LuskoClipBrowserColumn], _ lock: LuskoClipViewLock = .automatic, _ history: Bool? = nil) -> LuskoClipPanelLayout {
            LuskoClipPanelLayout.make(width: width, present: present, lock: lock, historyShown: history)
        }
        suite.expect(make(319, some) == .compact && make(0, some) == .compact, "under 320 is compact")
        suite.expect(make(320, some) == .tabs && make(759, some) == .tabs, "320 to 759 is tabs")
        suite.expect(make(760, some) == .columns(visible: some, historyFolded: false), "760 with three columns is columns: 592 over three is 197")
        suite.expect(make(960, all) == .tabs, "the old stored size, 960, with every column is tabs: 792 over seven is 113, and over six 132")
        suite.expect(make(1320, all) == .columns(visible: all, historyFolded: false), "the new default holds History and six more: 1152 over seven is 164")
        suite.expect(make(1218, all) == .columns(visible: all, historyFolded: false), "1218 gives seven columns 150 each")
        suite.expect(make(1217, all) == .columns(visible: types, historyFolded: true), "1217 gives them 149.9, so History folds")
        suite.expect(make(1068, all) == .columns(visible: types, historyFolded: true), "1068 gives the six that remain 150 each")
        suite.expect(make(1067, all) == .tabs, "1067 gives them 149.8, so tabs")
        suite.expect(make(1100, all, .automatic, true) == .columns(visible: all, historyFolded: false), "the header glyph restores History over the fold while the rest still fit")
        suite.expect(make(1000, all, .automatic, true) == .tabs, "but not when the rest do not fit")
        suite.expect(make(2000, all, .automatic, false) == .columns(visible: types, historyFolded: true), "and it hides History where there is room")
        suite.expect(make(800, []) == .columns(visible: [], historyFolded: false), "with nothing at all there is the empty state, not tabs")
        suite.expect(make(2000, all, .tabs) == .tabs && make(2000, all, .compact) == .compact && make(400, all, .columns) == .columns(visible: all, historyFolded: false), "a lock wins over the width")
    }

    // MARK: Column keys

    private static func columnKeys(_ suite: TestSuite) {
        func press(_ code: Int, _ mods: NSEvent.ModifierFlags = [], _ key: String? = nil) -> LuskoClipKeyPress { LuskoClipKeyPress(keyCode: UInt16(code), modifiers: mods, key: key) }
        let panel = LuskoClipKeys.Context(columnCount: 4)
        let alone = LuskoClipKeys.Context()
        suite.expect(LuskoClipKeys.command(press(kVK_LeftArrow), panel) == .previousColumn && LuskoClipKeys.command(press(kVK_RightArrow), panel) == .nextColumn, "← and → cross columns in the panel while the search is empty")
        suite.expect(LuskoClipKeys.command(press(kVK_LeftArrow), alone) == nil && LuskoClipKeys.command(press(kVK_RightArrow), alone) == nil, "with nowhere to cross to they stay with the search field")
        var typing = panel
        typing.queryIsEmpty = false
        suite.expect(LuskoClipKeys.command(press(kVK_RightArrow), typing) == nil, "with text in the search they stay with its caret")
        var grid = panel
        grid.gridColumns = 4
        suite.expect(LuskoClipKeys.command(press(kVK_RightArrow), grid) == .move(1), "and in a grid they walk its tiles")
        suite.expect(LuskoClipKeys.command(press(kVK_Tab), panel) == .nextColumn && LuskoClipKeys.command(press(kVK_Tab, .shift), panel) == .previousColumn, "Tab and Shift-Tab cycle")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_8, .option, "8"), LuskoClipKeys.Context(columnCount: 8)) == .jumpColumn(8), "Option-8 goes to the eighth stop when there are eight")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_8, .option, "8"), alone) == .jumpColumn(99) && LuskoClipKeys.command(press(kVK_ANSI_8, .option, "8"), panel) == .jumpColumn(99), "and otherwise it is still the window's, a no-op that never reaches the search field")
    }

    // MARK: R15: what moves, how long for, and what Reduce Motion leaves

    private static func motionRules(_ suite: TestSuite) {
        typealias Motion = LuskoClipMotion
        suite.expect(Motion.hover == 0.12 && Motion.rowLeaves == 0.12 && Motion.rowArrives == 0.16 && Motion.column == 0.18 && Motion.panelOpens == 0.1, "the durations of gaps file §4.6")
        func arrival(_ rows: Int, atTop: Bool = true, onScreen: Bool = true, reduceMotion: Bool = false) -> Motion.RowEffect {
            Motion.arrival(rows: rows, atTop: atTop, onScreen: onScreen, reduceMotion: reduceMotion)
        }
        suite.expect(arrival(1) == .slide, "a new row slides in")
        suite.expect(arrival(1, reduceMotion: true) == .fade, "and under Reduce Motion it fades, so nothing slides and nothing snaps")
        suite.expect(arrival(4) == .slide && arrival(4, reduceMotion: true) == .fade, "four rows at once still move")
        suite.expect(arrival(5) == .none && arrival(60) == .none, "a load does not: motion never costs the update path")
        suite.expect(arrival(1, atTop: false) == .none, "a row arriving in a scrolled list moves nothing under the reader")
        suite.expect(arrival(1, onScreen: false) == .none, "and a closed panel animates nothing")
        suite.expect(arrival(0) == .none, "with no row there is nothing to move")
        suite.expect(Motion.departure(rows: 1, onScreen: true) == .fade && Motion.departure(rows: 4, onScreen: true) == .fade, "a row leaving fades, wherever the list is scrolled")
        suite.expect(Motion.departure(rows: 60, onScreen: true) == .none, "a dropped page goes quietly")
        suite.expect(Motion.departure(rows: 1, onScreen: false) == .none && Motion.departure(rows: 0, onScreen: true) == .none, "and nothing fades off screen")
    }

    // MARK: The engine says which lists a commit touches

    private static func commitNamesTheColumn(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("lusko-clip-committed-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = Browser.engineRig(root)
        defer { engine.stop() }
        var told: [LuskoClipCommitted] = []
        engine.observeCommitted { told.append($0) }
        let entry = ClipboardHistoryEntry(text: "committed text", copiedAt: Browser.base)
        engine.mirror?.submit([.capture(entry)])
        engine.settle(); Browser.pump(0.1)
        suite.expect(told == [.columns(["text"])], "a copy names its own column, got \(told)")
        engine.mirror?.submit([.touched(id: entry.id, at: Browser.base.addingTimeInterval(5))])
        engine.settle(); Browser.pump(0.1)
        suite.expect(told.last == .columns(["text"]) && told.count == 2, "so does a re-copy of it, got \(told)")
        engine.mirror?.submit([.removed([entry.id])])
        engine.settle(); Browser.pump(0.1)
        suite.expect(told.last == .all, "a removal names every list, got \(String(describing: told.last))")
        var legacy = 0
        engine.observeCommitted(nil)
        engine.observeCommits { legacy += 1 }
        engine.mirror?.submit([.capture(ClipboardHistoryEntry(text: "second text", copiedAt: Browser.base.addingTimeInterval(9)))])
        engine.settle(); Browser.pump(0.1)
        suite.expect(legacy == 1, "the observer with no argument is still told, got \(legacy)")
    }

    // MARK: R5: what the layout decides, the keys follow

    /// A folded History is no stop, Compact is one list, and the focus never stays on a list that left the screen.
    private static func keysFollowTheLayout(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            suite.expect(rig.model.keyStops == 5, "History, three columns and Collections are five stops before any layout, got \(rig.model.keyStops)")
            rig.model.layoutChanged(.columns(visible: [.text, .code, .link], historyFolded: true))
            suite.expect(rig.model.focusedColumn == .text, "History folded away, so the focus goes to the first column, got \(rig.model.focusedColumn)")
            suite.expect(rig.model.keyStops == 4, "a folded History is not a stop, got \(rig.model.keyStops)")
            rig.model.perform(.jumpColumn(3))
            suite.expect(rig.model.focusedColumn == .link, "Option-3 goes by position on screen, got \(rig.model.focusedColumn)")
            rig.model.layoutChanged(.compact)
            suite.expect(rig.model.focusedColumn == .history && rig.model.keyStops == 2, "Compact is the mixed list and Collections, got \(rig.model.focusedColumn), \(rig.model.keyStops)")
            rig.model.layoutChanged(.tabs)
            suite.expect(rig.model.keyStops == 5, "tabs walk every present column, got \(rig.model.keyStops)")
        }
    }

    /// Hiding sticks across openings; bringing a folded History back lasts until the next resize.
    private static func historyToggle(_ suite: TestSuite) {
        Browser.withRig { rig in
            let name = "com.vorssaint.tests.mixer-clip-history-\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "no defaults suite"); return }
            defer { defaults.removePersistentDomain(forName: name) }
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults)
            suite.expect(model.historyShown == nil, "History follows the width at first")
            model.toggleHistory(showing: true)
            suite.expect(model.historyShown == false && defaults.bool(forKey: LuskoClipBrowserModel.historyHiddenKey), "hidden, and remembered")
            model.panelResized()
            suite.expect(model.historyShown == false, "a resize does not bring back what the person hid")
            suite.expect(LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults).historyShown == false, "the next model starts hidden")
            model.toggleHistory(showing: false)
            suite.expect(model.historyShown == true && !defaults.bool(forKey: LuskoClipBrowserModel.historyHiddenKey), "shown again")
            model.panelResized()
            suite.expect(model.historyShown == nil, "the override lasts until the next resize")
        }
    }

    /// A click in another column focuses it and leaves the old batch behind; a Command-click there starts a batch of that row alone, not of the row the list had selected.
    private static func pointerArrivesInItsColumn(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let text = rig.model.pager(for: .text), code = rig.model.pager(for: .code)
            rig.model.select(column: .text)
            let firstText = text.rows[0].id, secondText = text.rows[1].id
            rig.model.pointer(.toggleBatch, on: firstText, in: .text)
            rig.model.pointer(.toggleBatch, on: secondText, in: .text)
            suite.expect(text.batch == [firstText, secondText], "two rows batched in Text, got \(text.batch.count)")
            let lastCode = code.rows[2].id
            rig.model.pointer(.toggleBatch, on: lastCode, in: .code)
            suite.expect(rig.model.focusedColumn == .code, "the click focused Code")
            suite.expect(text.batch.isEmpty, "a batch stays inside one list, so Text's went")
            suite.expect(code.batch == [lastCode], "the batch is the clicked row alone, not Code's first row as well, got \(code.batch.count)")
            let firstCode = code.rows[0].id
            rig.model.pointer(.toggleBatch, on: firstCode, in: .code)
            suite.expect(code.current == firstCode && code.batch == [lastCode, firstCode] && rig.model.selectionIsVisible, "a Command-click in the same column adds to its batch")
        }
    }

    private static func escLeavesTheScopeFirst(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let id = (try? rig.store.createCollection(name: "Invoices")) ?? ""
            rig.model.reload(); rig.model.settle()
            rig.model.select(source: .collection(id)); rig.model.settle()
            suite.expect(rig.model.escape(), "Esc in a scope is answered")
            rig.model.settle()
            suite.expect(rig.model.source == .history && rig.host.closed == 0, "it left the scope and kept the panel open, got \(rig.host.closed) closes")
            suite.expect(!rig.model.escape() && rig.host.closed == 1, "the next Esc closes the panel, got \(rig.host.closed) closes")
        }
    }

    /// History is where you are until a chip says otherwise, and Pinned is no place.
    private static func collectionsListHoldsNoPlaces(_ suite: TestSuite) {
        Browser.withRig { rig in
            let id = (try? rig.store.createCollection(name: "Invoices")) ?? ""
            openPanel(rig)
            suite.expect(rig.model.sidebar == [.collection(id)], "the list is the collections, got \(rig.model.sidebar)")
        }
    }

    // MARK: R5: cards

    private static func entry(_ row: LuskoClipRow, title: String? = nil) -> LuskoClipBrowserEntry { LuskoClipBrowserEntry(row: row, membershipID: nil, title: title) }

    private static func faceForEachType(_ suite: TestSuite) {
        var text = row("text", excerpt: "first line\nsecond line\n…\nlast line")
        text.preview = "first line"
        suite.expect(LuskoClipCardFace.make(entry(text), firstPath: nil, isMissing: false, proposal: nil, address: nil).content == .text("first line second line … last line"),
                     "a text card reads the excerpt, so its tail is there to cut to")
        let code = LuskoClipCardFace.make(entry(row("code", excerpt: "let a = 1\n\nlet b = 2")), firstPath: nil, isMissing: false, proposal: nil, address: nil)
        suite.expect(code.content == .code(["let a = 1", "", "let b = 2"]), "a code card keeps its lines, blank ones too, got \(code.content)")
        var link = row("link")
        link.preview = "https://www.example.org/pricing?a=1"
        let shown = LuskoClipCardFace.make(entry(link), firstPath: nil, isMissing: false, proposal: nil, address: "https://www.example.org/pricing?a=1")
        suite.expect(shown.content == .link(title: "example.org", detail: "pricing?a=1", more: 0), "a link card shows the address it was given, got \(shown.content)")
        suite.expect(shown.leading == .monogram("E", hue: LuskoClipCardFace.hue("example.org")), "and the host's letter, got \(shown.leading)")
        suite.expect(LuskoClipCardFace.hue("example.org") == LuskoClipCardFace.hue("example.org") && LuskoClipCardFace.hue("example.org") != LuskoClipCardFace.hue("github.com"), "a host keeps its colour and differs from another")
        var bare = row("link")
        bare.preview = "https://example.org/"
        suite.expect(LuskoClipCardFace.make(entry(bare), firstPath: nil, isMissing: false, proposal: nil, address: "https://example.org/").content == .link(title: "example.org", detail: "", more: 0), "a bare host has no second line")
        var color = row("color")
        color.preview = "#3B82F6"
        suite.expect(LuskoClipCardFace.make(entry(color), firstPath: nil, isMissing: false, proposal: nil, address: nil).leading == .swatch("#3B82F6"), "a colour leads with its swatch")
        var files = row("file", kind: .files)
        files.preview = "a.pdf, b.pdf, c.pdf"
        let many = LuskoClipCardFace.make(entry(files), firstPath: "/x/a.pdf", isMissing: false, proposal: nil, address: nil)
        suite.expect(many.content == .name("3 Items") && many.leading == .finder, "several files are one row, got \(many.content)")
        files.preview = "a.pdf"
        let one = LuskoClipCardFace.make(entry(files), firstPath: "/x/a.pdf", isMissing: true, proposal: nil, address: nil)
        suite.expect(one.content == .name("a.pdf") && one.leading == .file("/x/a.pdf", .file) && one.missing, "one file shows its name, and says when it is gone")
        var image = row("media", kind: .image)
        image.imageName = "abc.png"
        image.imageWidth = 1280
        image.imageHeight = 720
        let picture = LuskoClipCardFace.make(entry(image), firstPath: nil, isMissing: false, proposal: nil, address: nil)
        suite.expect(picture.leading == .image("abc.png") && picture.content == .name("1280 × 720"), "an image has its picture and its size, got \(picture.content)")
    }

    /// One slot, and the card's height agrees with what goes in it.
    private static func captionSlotOrder(_ suite: TestSuite) {
        let plain = row("text")
        suite.expect(LuskoClipCardFace.make(entry(plain), firstPath: nil, isMissing: false, proposal: nil, address: nil).caption == nil, "a plain row has none")
        suite.expect(LuskoClipCardMetrics.height(entry(plain), proposal: nil) == 50, "and stays 50, got \(LuskoClipCardMetrics.height(entry(plain), proposal: nil))")
        let waiting = LuskoClipCardFace.make(entry(plain), firstPath: nil, isMissing: false, proposal: "Invoices", address: nil)
        suite.expect(waiting.caption == "→ INVOICES" && waiting.captionIsProposal, "a waiting proposal takes the slot, got \(String(describing: waiting.caption))")
        suite.expect(LuskoClipCardMetrics.height(entry(plain), proposal: "Invoices") == 68, "and the card grows by the caption, got \(LuskoClipCardMetrics.height(entry(plain), proposal: "Invoices"))")
        let snippet = LuskoClipCardFace.make(entry(plain, title: "Sign-off"), firstPath: nil, isMissing: false, proposal: "Invoices", address: nil)
        suite.expect(snippet.caption == "SIGN-OFF" && !snippet.captionIsProposal, "a snippet's name wins over a proposal")
        let label = LuskoClipCardFace.make(entry(row("text", pinLabel: "Work phone"), title: "Sign-off"), firstPath: nil, isMissing: false, proposal: "Invoices", address: nil)
        suite.expect(label.caption == "WORK PHONE", "a pin label wins over both, got \(String(describing: label.caption))")
    }

    // MARK: R6: pins, modes, labels

    private static func pin(_ rig: Browser.Rig, _ text: String, column: String, at time: Double) {
        _ = try? rig.store.upsert(Browser.item(text, at: time, column: column, pinned: true))
    }

    /// Closed, a band's pins are held and neither shown nor walked. Open, they lead the list, short ones first, and closing it moves a selection off them.
    private static func bandHidesItsPins(_ suite: TestSuite) {
        Browser.withRig { rig in
            let name = "com.vorssaint.tests.mixer-clip-pins-\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "no defaults suite"); return }
            defer { defaults.removePersistentDomain(forName: name) }
            rig.seed(3, column: "text", prefix: "t")
            pin(rig, "long pin", column: "text", at: 40)
            pin(rig, "€", column: "text", at: 41)
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults, host: rig.host)
            model.searchDebounce = 0
            model.opened(); model.settle()
            let text = model.pager(for: .text)
            model.select(column: .text)
            suite.expect(text.pinCount == 2 && text.rows.count == 5, "the pins are held, got \(text.pinCount) of \(text.rows.count)")
            suite.expect(text.shown.map(\.row.preview) == ["t 2", "t 1", "t 0"], "a closed band shows none of them, got \(text.shown.map(\.row.preview))")
            model.move(1)
            suite.expect(text.current == text.shown[1].row.id, "the keys walk what is shown")
            model.togglePins(.text)
            suite.expect(text.shown.map(\.row.preview) == ["€", "long pin", "t 2", "t 1", "t 0"], "open, the short pin leads, got \(text.shown.map(\.row.preview))")
            suite.expect(defaults.stringArray(forKey: LuskoClipBrowserModel.pinsOpenKey) == ["text"], "the open band is remembered")
            model.select(column: .text)
            text.current = text.shown[1].row.id
            model.togglePins(.text)
            suite.expect(text.current == text.shown.first?.row.id, "a selection on a pin leaves with it")
            suite.expect(defaults.stringArray(forKey: LuskoClipBrowserModel.pinsOpenKey) == [], "and closed is remembered too")
            model.togglePins(.text)
            let next = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults)
            suite.expect(next.pager(for: .text).pinsOpen, "the next model opens it as it was left")
        }
    }

    /// History has no band: a pin sits where its time puts it, and waits for the page that reaches it.
    private static func historyKeepsPinsByTime(_ suite: TestSuite) {
        func entry(_ id: String, at seconds: Double) -> LuskoClipBrowserEntry {
            var made = row("text")
            made.id = id
            made.lastCopiedAt = Browser.base.addingTimeInterval(seconds)
            return LuskoClipBrowserEntry(row: made, membershipID: nil, title: nil)
        }
        let pages = [entry("a", at: 30), entry("b", at: 20), entry("c", at: 10)]
        let pins = [entry("newest", at: 40), entry("between", at: 25), entry("oldest", at: 5)]
        func ids(more: Bool, dropped: Bool) -> [String] {
            LuskoClipPins.shown(column: .history, pins: pins, pages: pages, open: false, hasMoreBelow: more, droppedAbove: dropped).map(\.row.id)
        }
        suite.expect(ids(more: false, dropped: false) == ["newest", "a", "between", "b", "c", "oldest"], "by time, got \(ids(more: false, dropped: false))")
        suite.expect(ids(more: true, dropped: false) == ["newest", "a", "between", "b", "c"], "a pin past the last held row waits, got \(ids(more: true, dropped: false))")
        suite.expect(ids(more: false, dropped: true) == ["a", "between", "b", "c", "oldest"], "and one above a dropped page is not put back, got \(ids(more: false, dropped: true))")
        let closed = LuskoClipPins.shown(column: .text, pins: pins, pages: pages, open: false, hasMoreBelow: false, droppedAbove: false).map(\.row.id)
        suite.expect(closed == ["a", "b", "c"], "a type column does not merge, got \(closed)")
    }

    /// A column with no pins takes a dragged row at the top of its list as the first pin; nowhere else does.
    private static func firstPinZone(_ suite: TestSuite) {
        func zone(_ column: LuskoClipBrowserColumn = .text, list: Bool = true, pins: Int = 0, collection: Bool = false, y: Double = 10) -> Bool {
            luskoClipFirstPinZone(listMode: list, column: column, pinCount: pins, inCollection: collection, pointerBelowTop: y, zoneHeight: 48)
        }
        suite.expect(zone(), "top of an empty-pin Text list is a first-pin drop")
        suite.expect(zone(y: 47), "still inside the zone at 47")
        suite.expect(!zone(y: 48), "outside the zone at 48")
        suite.expect(!zone(y: -1), "above the list is not it")
        suite.expect(!zone(.history), "History has no band")
        suite.expect(!zone(.file, list: false), "a grid is not a list")
        suite.expect(!zone(pins: 1), "a column with pins has its own band")
        suite.expect(!zone(collection: true), "an open collection reorders instead")
    }

    private static func rowsAreCut(_ suite: TestSuite) {
        func pinned(_ preview: String, _ column: String = "text") -> LuskoClipBrowserEntry {
            var made = row(column)
            made.preview = preview
            made.pinnedAt = Browser.base
            return LuskoClipBrowserEntry(row: made, membershipID: nil, title: nil)
        }
        let shown = [pinned("€"), pinned("✅"), pinned("x"), pinned("long pin"), pinned("one"), pinned("two"), pinned("three"), pinned("four"), pinned("five")]
        suite.expect(LuskoClipPins.rows(shown: shown, pinsShown: 4, hasBand: true, grid: false, tilesPerRow: 2, stripPerRow: 2)
            == [.strip([0, 1]), .strip([2]), .card(3), .band(open: true), .card(4), .card(5), .card(6), .card(7), .card(8)], "open: the strip wraps, the pins, the band, the list")
        suite.expect(LuskoClipPins.rows(shown: Array(shown[4...]), pinsShown: 0, hasBand: true, grid: true, tilesPerRow: 2, stripPerRow: 8)
            == [.band(open: false), .tiles([0, 1]), .tiles([2, 3]), .tiles([4])], "closed: the band tops a grid of whole lines, and the last line may be short")
        suite.expect(LuskoClipPins.rows(shown: Array(shown[4...5]), pinsShown: 0, hasBand: false, grid: false, tilesPerRow: 3, stripPerRow: 8) == [.card(0), .card(1)], "no pins, no band")
        var labelled = pinned("€")
        labelled.row.pinLabel = "Euro"
        suite.expect(!LuskoClipPins.isShort(labelled.row), "a labelled pin is a card, or its label has nowhere to go")
        suite.expect(!LuskoClipPins.isShort(pinned("€", "code").row), "and the strip is Text's")
    }

    private static func viewModes(_ suite: TestSuite) {
        Browser.withRig { rig in
            let name = "com.vorssaint.tests.mixer-clip-modes-\(UUID().uuidString)"
            guard let defaults = UserDefaults(suiteName: name) else { suite.expect(false, "no defaults suite"); return }
            defer { defaults.removePersistentDomain(forName: name) }
            let model = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults)
            suite.expect(model.viewMode(.media) == .grid && model.viewMode(.file) == .list && model.viewMode(.color) == .list && model.viewMode(.text) == .list, "the page's mix out of the box")
            model.toggleViewMode(.text)
            suite.expect(model.viewMode(.text) == .list, "Text does not switch")
            model.toggleViewMode(.media)
            model.toggleViewMode(.color)
            suite.expect(model.viewMode(.media) == .list && model.viewMode(.color) == .grid && model.viewMode(.file) == .list, "each column switches alone")
            let next = LuskoClipBrowserModel(store: rig.store, queue: rig.queue, defaults: defaults)
            suite.expect(next.viewMode(.media) == .list && next.viewMode(.color) == .grid, "and stays as it was left")
        }
    }

    private static func pinLabelInPlace(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let plain = rig.model.rows.first?.id ?? ""
            rig.model.beginPinLabel(plain)
            suite.expect(rig.model.labelEditing == nil, "only a pinned row takes a label")
            pin(rig, "kept", column: "text", at: 90)
            rig.model.reload(); rig.model.settle()
            let id = rig.model.rows.first { $0.preview == "kept" }?.id ?? ""
            rig.model.beginPinLabel(id)
            suite.expect(rig.model.labelEditing == id, "a pinned row does")
            suite.expect(rig.model.escape() && rig.model.labelEditing == nil && rig.host.closed == 0, "Esc leaves the label and nothing else")
            rig.model.beginPinLabel(id)
            rig.model.commitPinLabel("  Work phone ")
            rig.model.settle()
            suite.expect(rig.model.labelEditing == nil && rig.model.rows.first { $0.id == id }?.pinLabel == "Work phone", "typed and stored, got \(String(describing: rig.model.rows.first { $0.id == id }?.pinLabel))")
            rig.model.beginPinLabel(id)
            rig.model.commitPinLabel("")
            rig.model.settle()
            suite.expect(rig.model.rows.first { $0.id == id }?.pinLabel == nil, "an empty label takes it away")
        }
    }

    private static func gridMetrics(_ suite: TestSuite) {
        suite.expect(LuskoClipCardMetrics.tilesPerRow(width: 148) == 2, "164 pt column, two across, got \(LuskoClipCardMetrics.tilesPerRow(width: 148))")
        suite.expect(LuskoClipCardMetrics.tilesPerRow(width: 208) == 3, "224 pt column, three across as on the page, got \(LuskoClipCardMetrics.tilesPerRow(width: 208))")
        suite.expect(LuskoClipCardMetrics.tilesPerRow(width: 60) == 1, "never none")
        suite.expect(LuskoClipCardMetrics.tilesPerRow(width: 1200) == 6, "and at most six, which still divides a page of sixty")
        suite.expect(LuskoClipCardMetrics.stripPerRow(width: 148) == 5, "the strip's own width, got \(LuskoClipCardMetrics.stripPerRow(width: 148))")
        let plain = row("media", kind: .image)
        suite.expect(LuskoClipCardMetrics.height(plain, mode: .grid) == 88, "a tile's height is one value")
        suite.expect(LuskoClipCardMetrics.height(plain, mode: .grid, captioned: true) == 88, "and a tile has no caption slot")
        suite.expect(LuskoClipCardMetrics.height(plain, mode: .strip) == 30, "a strip row is one value too")
    }

    private static func moreLinksAndFileKinds(_ suite: TestSuite) {
        var list = row("link", excerpt: "https://a.example/x\nhttps://b.example/y\nhttps://c.example/z")
        list.preview = "https://a.example/x"
        suite.expect(LuskoClipCardFace.moreLinks(list) == 2, "two more after the first, got \(LuskoClipCardFace.moreLinks(list))")
        let face = LuskoClipCardFace.make(entry(list), firstPath: nil, isMissing: false, proposal: nil, address: "https://a.example/x")
        suite.expect(face.content == .link(title: "a.example", detail: "x", more: 2), "the first link and how many follow, got \(face.content)")
        let long = row("link", excerpt: "https://a.example/1\nhttps://a.example/2\nhttps://a.example/3\n…\nhttps://a.example/8\nhttps://a.example/9")
        suite.expect(LuskoClipCardFace.moreLinks(long) == 4, "the gap marker is no link, got \(LuskoClipCardFace.moreLinks(long))")
        suite.expect(LuskoClipFileKind.of(path: "/x/a.mov") == .video && LuskoClipFileKind.of(path: "/x/a.mp4") == .video, "a movie has a play badge")
        suite.expect(LuskoClipFileKind.of(path: "/x/a.mp3") == .audio && LuskoClipFileKind.of(path: "/x/a.wav") == .audio, "a sound does not")
        suite.expect(LuskoClipFileKind.of(path: "/x/a.pdf") == .file && LuskoClipFileKind.of(path: "/x/plain") == .file, "the rest are files")
        let code = LuskoClipCardFace.make(entry(row("code", excerpt: "a\nb\nc\n…\ny\nz")), firstPath: nil, isMissing: false, proposal: nil, address: nil)
        suite.expect(code.content == .code(["a", "b", "c", "...", "y", "z"]), "a code card's gap is the page's three dots, got \(code.content)")
    }

    // MARK: R7: pointer, keys and pins

    /// RM24. S10's click table, every modifier at every selection size.
    private static func pointerEveryGesture(_ suite: TestSuite) {
        typealias M = LuskoClipPointerModifiers
        let columns: [(M, Int, LuskoClipPointerAction)] = [
            ([], 0, .paste), ([], 3, .paste),
            ([.shift], 0, .pasteOther), ([.shift], 3, .extendRange),
            ([.command], 0, .toggleBatch), ([.command], 3, .toggleBatch),
            ([.shift, .command], 0, .toggleBatch), ([.shift, .command], 3, .extendRange),
            ([.option], 0, .paste), ([.option], 3, .paste),
            ([.option, .shift], 0, .pasteOther), ([.option, .shift], 3, .extendRange),
        ]
        suite.expect(columns.count == 12, "the table lists twelve gestures")
        for (modifiers, batch, expected) in columns {
            let got = LuskoClipPointer.action(modifiers: modifiers, batchCount: batch)
            suite.expect(got == expected, "modifiers \(modifiers.rawValue), \(batch) batched: \(got), expected \(expected)")
        }
    }

    /// What the host is asked for when each action reaches the model.
    private static func clicksReachTheHost(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let text = rig.model.pager(for: .text)
            let ids = text.rows.map(\.id)
            rig.model.pointer(.paste, on: ids[1], in: .text)
            suite.expect(rig.host.pasted.count == 1 && rig.host.pasted[0].ids == [ids[1]] && !rig.host.pasted[0].plain, "a click pastes that row as it is")
            rig.model.pointer(.pasteOther, on: ids[2], in: .text)
            suite.expect(rig.host.pasted.count == 2 && rig.host.pasted[1].ids == [ids[2]] && rig.host.pasted[1].plain, "Shift-click pastes the other version")
            suite.expect(text.batch.isEmpty, "and selects nothing")
            // ⌘-click starts a selection with the row clicked, not with the quiet highlight the panel opens on (the first row).
            rig.model.pointer(.toggleBatch, on: ids[2], in: .text)
            suite.expect(text.batch == [ids[2]], "⌘-click starts a selection of the clicked row alone, got \(text.batch.count)")
            rig.model.pointer(.toggleBatch, on: ids[0], in: .text)
            suite.expect(text.batch == [ids[0], ids[2]], "a second ⌘-click adds one")
            rig.model.pointer(.toggleBatch, on: ids[2], in: .text)
            suite.expect(text.batch == [ids[0]], "and a third on a batched row takes it away")
            rig.model.pointer(.extendRange, on: ids[0], in: .text)
            suite.expect(text.batch == Set(ids), "Shift-click with a selection extends it from the row last touched (the third) to the first, got \(text.batch.count)")
            suite.expect(rig.host.pasted.count == 2, "none of those pasted")
        }
    }

    private static func chordsAndGridEdges(_ suite: TestSuite) {
        func press(_ code: Int, _ mods: NSEvent.ModifierFlags = [], _ key: String? = nil) -> LuskoClipKeyPress { LuskoClipKeyPress(keyCode: UInt16(code), modifiers: mods, key: key) }
        let both: NSEvent.ModifierFlags = [.command, .option]
        let panel = LuskoClipKeys.Context(columnCount: 4)
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_L, both, "l"), panel) == .labelPin, "⌘⌥L labels")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_H, both, "h"), panel) == .toggleHistoryColumn, "⌘⌥H hides or shows History")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_G, both, "g"), panel) == .toggleGrid, "⌘⌥G switches list and grid")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_L, .option, "l"), panel) == nil && LuskoClipKeys.command(press(kVK_ANSI_G, .option, "g"), panel) == nil
                     && LuskoClipKeys.command(press(kVK_ANSI_H, .option, "h"), panel) == nil, "⌥ with a letter still types it, as @ on a German layout")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_L, .command, "l"), panel) == .focusCollections, "⌘L is still Collections")
        var form = panel
        form.formOpen = true
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_G, both, "g"), form) == nil, "an open form owns its keys")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_G, [.command, .option, .shift], "g"), panel) == nil, "and ⇧ makes it another chord")
        // Who takes a chord: a composing input method always wins, and the multi-line editor keeps its keys.
        for command in [LuskoClipCommand.labelPin, .toggleHistoryColumn, .toggleGrid] {
            suite.expect(LuskoClipKeys.claims(command, composing: false, isFieldEditor: true, isEditable: true), "\(command) works from the search field")
            suite.expect(LuskoClipKeys.claims(command, composing: false, isFieldEditor: false, isEditable: false), "\(command) works with nothing typing")
            suite.expect(!LuskoClipKeys.claims(command, composing: true, isFieldEditor: true, isEditable: true), "\(command) is not taken while a candidate is being composed")
            suite.expect(!LuskoClipKeys.claims(command, composing: false, isFieldEditor: false, isEditable: true), "\(command) is not taken from a multi-line editor")
        }
        suite.expect(LuskoClipKeys.claims(.escape, composing: false, isFieldEditor: false, isEditable: true) && !LuskoClipKeys.claims(.escape, composing: true, isFieldEditor: true, isEditable: true),
                     "Esc leaves an editor, but drops a candidate first")
        // ← and → at a grid's edge.
        var grid = LuskoClipKeys.Context(gridColumns: 3, columnCount: 4)
        suite.expect(LuskoClipKeys.command(press(kVK_LeftArrow), grid) == .move(-1) && LuskoClipKeys.command(press(kVK_RightArrow), grid) == .move(1), "inside a row they walk tiles")
        grid.gridEdge = [.leading]
        suite.expect(LuskoClipKeys.command(press(kVK_LeftArrow), grid) == .previousColumn && LuskoClipKeys.command(press(kVK_RightArrow), grid) == .move(1), "← on the first tile crosses, → does not")
        grid.gridEdge = [.trailing]
        suite.expect(LuskoClipKeys.command(press(kVK_RightArrow), grid) == .nextColumn && LuskoClipKeys.command(press(kVK_LeftArrow), grid) == .move(-1), "→ on the last tile crosses, ← does not")
        suite.expect(LuskoClipKeys.command(press(kVK_DownArrow), grid) == .move(3) && LuskoClipKeys.command(press(kVK_UpArrow), grid) == .move(-3), "↑ and ↓ move by a row and never cross")
        grid.queryIsEmpty = false
        suite.expect(LuskoClipKeys.command(press(kVK_RightArrow), grid) == nil, "with text in the search the caret keeps them")
        grid.queryIsEmpty = true
        suite.expect(LuskoClipKeys.command(press(kVK_RightArrow, .shift), grid) == nil, "and ⇧ is not a crossing")
        // Where the tile is, cut as the list cuts it.
        func entry(_ id: String, _ preview: String = "long pin text", pinned: Bool = false) -> LuskoClipBrowserEntry {
            var made = row("text")
            made.id = id
            made.preview = preview
            made.pinnedAt = pinned ? Browser.base : nil
            return LuskoClipBrowserEntry(row: made, membershipID: nil, title: nil)
        }
        let seven = ["a", "b", "c", "d", "e", "f", "g"].map { entry($0) }
        func edge(_ id: String?, _ shown: [LuskoClipBrowserEntry], band: Bool = false, pins: Int = 0, strip: Int = 2) -> LuskoClipGridEdge {
            LuskoClipPins.edge(of: id, shown: shown, hasBand: band, pinsShown: pins, tilesPerRow: 3, stripPerRow: strip)
        }
        suite.expect(edge("a", seven) == [.leading] && edge("b", seven) == [] && edge("c", seven) == [.trailing] && edge("d", seven) == [.leading] && edge("f", seven) == [.trailing],
                     "rows of three: first, middle and last")
        suite.expect(edge("g", seven) == [.leading, .trailing], "a short last row ends where its tiles do, and a lone tile is both")
        suite.expect(edge(nil, seven) == [] && edge("zz", seven) == [], "no highlight, or one that is not shown, has no edge")
        let withPins = [entry("p1", pinned: true), entry("p2", pinned: true)] + ["x1", "x2", "x3", "x4"].map { entry($0) }
        suite.expect(edge("p1", withPins, band: true, pins: 2) == [.leading] && edge("p2", withPins, band: true, pins: 2) == [.trailing], "open pins are a row of their own")
        suite.expect(edge("x1", withPins, band: true, pins: 2) == [.leading] && edge("x3", withPins, band: true, pins: 2) == [.trailing] && edge("x4", withPins, band: true, pins: 2) == [.leading, .trailing],
                     "and the tiles after the band start a new row")
        let shorts = [entry("s1", "€", pinned: true), entry("s2", "✅", pinned: true), entry("s3", "x", pinned: true), entry("z1")]
        suite.expect(edge("s2", shorts, band: true, pins: 3) == [.trailing] && edge("s3", shorts, band: true, pins: 3) == [.leading, .trailing], "short pins are cut into strip rows of their own width")
    }

    /// Esc backs out the most recent thing first: a question, then the batch, then the focus on Collections, then the scope, then the panel.
    private static func escOrderInThePanel(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            let id = (try? rig.store.createCollection(name: "Invoices")) ?? ""
            rig.model.reload(); rig.model.settle()
            let first = rig.model.rows[0].id
            rig.model.select(source: .collection(id)); rig.model.settle()
            rig.model.pointer(.toggleBatch, on: first, in: .history)
            rig.model.perform(.focusCollections)
            suite.expect(!rig.model.batch.isEmpty && rig.model.focus == .sidebar && rig.model.source == .collection(id), "control: a batch, Collections focused, inside a scope")
            suite.expect(rig.model.escape() && rig.model.batch.isEmpty && rig.model.focus == .sidebar, "Esc 1 clears the batch and leaves the focus where it is")
            suite.expect(rig.model.escape() && rig.model.focus == .list && rig.model.source == .collection(id), "Esc 2 leaves Collections and keeps the scope")
            rig.model.settle()
            suite.expect(rig.model.escape() && rig.model.source == .history && rig.host.closed == 0, "Esc 3 leaves the scope")
            rig.model.settle()
            suite.expect(!rig.model.escape() && rig.host.closed == 1, "Esc 4 closes the panel")
        }
    }

    /// Drag to pin and pin reorder: rows dropped on a pin go before it, on the band pin what is not pinned, and nothing is ever unpinned.
    private static func dragToPinAndReorder(_ suite: TestSuite) {
        Browser.withRig { rig in
            openPanel(rig)
            pin(rig, "keptA", column: "text", at: 90)
            pin(rig, "keptB", column: "text", at: 91)
            pin(rig, "keptC", column: "text", at: 92)
            rig.model.reload(); rig.model.settle()
            let text = rig.model.pager(for: .text)
            func pins() -> [String] { text.entries.filter { $0.row.pinnedAt != nil }.map(\.row.id) }
            func settle() { Browser.pump(0.4); rig.model.settle() }
            let start = pins()
            suite.expect(start.count == 3, "control: three pins, got \(start.count)")
            guard start.count == 3 else { return }
            let loose = text.entries.first { $0.row.pinnedAt == nil }?.row.id ?? ""
            rig.model.pinDrop([loose], in: .text, before: start[1])
            settle()
            suite.expect(pins() == [start[0], loose, start[1], start[2]], "a loose row dropped on a pin is pinned just before it, got \(pins().count) pins")
            rig.model.pinDrop([start[2]], in: .text, before: start[0])
            settle()
            suite.expect(pins() == [start[2], start[0], loose, start[1]], "a pin dropped on another goes before it")
            rig.model.pinDrop([start[2]], in: .text, before: nil)
            settle()
            suite.expect(pins() == [start[0], loose, start[1], start[2]], "a pin dropped on the band goes last")
            let another = text.entries.first { $0.row.pinnedAt == nil }?.row.id ?? ""
            rig.model.pinDrop([another], in: .text, before: nil)
            settle()
            suite.expect(pins().count == 5 && pins().contains(another), "a loose row dropped on the band is pinned")
            rig.model.pinDrop([start[0]], in: .text, before: start[0])
            settle()
            suite.expect(pins().count == 5, "a pin dropped on itself changes nothing, and no drop unpins")
        }
    }
}
