// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R3 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.3, §3.4). One list of the panel: its pinned rows, its held pages, its cursors, its
// selection and its own generation. `LuskoClipBrowserModel` (the shell) owns the scope, the query and the focus, and asks the store for every list in ONE
// job per event; this class applies what that job read to its own list and fetches its own next and previous pages. TEST-LINKED, main thread only.
//
//   * ROWS ARE BOUNDED. At most `maxHeldPages` pages are held; scrolling on drops the oldest and scrolling back fetches it again from a cursor kept for it.
//     The list view is an `NSTableView` (docs/lusko/WPR-CLIPBOARD-PANEL.md §0.1), so a dropped page is removed from the table and nothing stands in for it.
//   * A STALE ANSWER IS DROPPED PER LIST. An event bumps the generation of the lists it names and no other, so a refresh that names two lists leaves a
//     page in flight for a third one alone.
//   * ROWS NEVER CARRY THE FULL TEXT: a row has a preview and an excerpt, and `body` is fetched on demand for the one item that needs it.

import Combine
import Foundation

/// One fetched page. `next` is where the page after it starts; nil when this one was short, so there is none.
struct LuskoClipPage {
    var entries: [LuskoClipBrowserEntry]
    var next: LuskoClipPageCursor?
}

enum LuskoClipPageCursor: Equatable {
    case recency(LuskoClipCursor)
    case order(LuskoClipMemberCursor)
}

/// What a list is reading right now: which source and which query.
struct LuskoClipListScope: Equatable, Sendable {
    var source: LuskoClipSource
    var query: String
}

/// What one store job read for one list.
struct LuskoClipColumnRead {
    var pins: [LuskoClipBrowserEntry] = []
    var pages: [LuskoClipPage] = []
    var missing: Set<String> = []
    var firstPaths: [String: String] = [:]
    var marks: [String: [String]] = [:]
}

final class LuskoClipColumnPager: ObservableObject {
    static let maxHeldPages = 3
    /// A page: sixty rows, three held (§3.4).
    static let pageSize = 60

    let column: LuskoClipBrowserColumn

    // MARK: Published state

    /// Every row the list holds: its pins, then the held pages.
    @Published private(set) var entries: [LuskoClipBrowserEntry] = []
    /// The rows on screen, in order (`LuskoClipPins.shown`): what the keys walk and what a selection can be. A closed band's pins are held and not shown.
    @Published private(set) var shown: [LuskoClipBrowserEntry] = []
    @Published private(set) var pinCount = 0
    /// This column's PINS band is open.
    @Published private(set) var pinsOpen = false
    /// The highlighted row and the explicit multi-selection. A batch stays inside this one list, and inside the rows on screen: a pin that is held and not shown is not in it.
    @Published var current: String?
    @Published var batch: Set<String> = []
    @Published private(set) var missing: Set<String> = []
    @Published private(set) var firstPaths: [String: String] = [:]
    @Published private(set) var collectionMarks: [String: [String]] = [:]
    @Published var proposalMarks: [String: LuskoClipProposalMark] = [:]

    // MARK: Wiring

    private let store: LuskoClipStore
    private let queue: DispatchQueue
    private let scope: () -> LuskoClipListScope
    /// Asked for when the list returns to its top with news held back: the shell reads this list again.
    var wantsRefresh: ((LuskoClipColumnPager) -> Void)?

    private var pinned: [LuskoClipBrowserEntry] = []
    private(set) var pages: [LuskoClipPage] = []
    private(set) var firstHeld = 0
    private var startCursors: [LuskoClipPageCursor?] = [nil]
    private var loading = false
    /// Bumped by every event that names this list. An answer made for an older one changes nothing.
    private(set) var generation = 0
    /// D8: the list shows its first thing (the pins band, or the first row). News that arrives while it does not is held until it does.
    private(set) var listAtTop = true
    private(set) var refreshHeld = false

    init(column: LuskoClipBrowserColumn, store: LuskoClipStore, queue: DispatchQueue, scope: @escaping () -> LuskoClipListScope) {
        self.column = column
        self.store = store
        self.queue = queue
        self.scope = scope
    }

    var rows: [LuskoClipRow] { entries.map(\.row) }
    var heldPageCount: Int { pages.count }
    var isEmpty: Bool { entries.isEmpty }

    /// A newer event names this list: whatever is still on its way for an older one is dropped.
    func supersede() { generation += 1 }

    // MARK: Applying what a job read

    /// A first answer: this list takes the rows as its own and starts again from the top. Returns whether the highlighted row changed.
    @discardableResult
    func install(_ read: LuskoClipColumnRead, selectFirst: Bool) -> Bool {
        let before = current
        take(read)
        firstHeld = 0
        if selectFirst { current = shown.first?.row.id } else if current.map({ id in shown.contains { $0.row.id == id } }) != true { current = shown.first?.row.id }
        batch = batch.intersection(Set(shown.map(\.row.id)))
        return before != current
    }

    /// An answer to a change in the store (D8). A list that is scrolled away holds it, so nothing under the person's eyes moves. Returns nil when held,
    /// otherwise whether the highlighted row changed.
    @discardableResult
    func installRefresh(_ read: LuskoClipColumnRead) -> Bool? {
        guard listAtTop, firstHeld == 0 else { refreshHeld = true; return nil }
        let before = current
        take(read)
        batch = batch.intersection(Set(shown.map(\.row.id)))
        // The selection stays on its row. Only a row that is gone hands it to the first one.
        if current.map({ id in shown.contains { $0.row.id == id } }) != true { current = shown.first?.row.id }
        return before != current
    }

    private func take(_ read: LuskoClipColumnRead) {
        pinned = read.pins
        pages = read.pages
        startCursors = Self.starts(of: read.pages)
        missing = read.missing
        firstPaths = read.firstPaths
        collectionMarks = read.marks
        publishRows()
    }

    private func publishRows() {
        let held = pages.flatMap(\.entries)
        entries = pinned + held
        pinCount = pinned.count
        shown = LuskoClipPins.shown(column: column, pins: pinned, pages: held, open: pinsOpen, hasMoreBelow: pages.last?.next != nil, droppedAbove: firstHeld > 0)
    }

    /// The band was opened or closed. A selection on a pin that just left the screen goes to the first row.
    func setPinsOpen(_ open: Bool) {
        guard open != pinsOpen else { return }
        pinsOpen = open
        publishRows()
        batch = batch.intersection(Set(shown.map(\.row.id)))
        if current.map({ id in shown.contains { $0.row.id == id } }) != true { current = shown.first?.row.id }
    }

    /// Where each held page starts: the top, then each page's `next`.
    static func starts(of pages: [LuskoClipPage]) -> [LuskoClipPageCursor?] {
        var out: [LuskoClipPageCursor?] = [nil]
        for page in pages { if let next = page.next { out.append(next) } }
        return out
    }

    /// The list lets go of everything it holds.
    func reset() {
        pinned = []
        pages = []
        firstHeld = 0
        startCursors = [nil]
        loading = false
        entries = []
        shown = []
        pinCount = 0
        current = nil
        batch = []
        missing = []
        firstPaths = [:]
        collectionMarks = [:]
        proposalMarks = [:]
        refreshHeld = false
    }

    // MARK: Where the list is (D8)

    /// The view reports whether the list is showing its first thing. Coming back to the top applies what arrived while it was away.
    func setListAtTop(_ atTop: Bool, shown: Bool) {
        guard atTop != listAtTop else { return }
        listAtTop = atTop
        if atTop, refreshHeld, shown { refreshHeld = false; wantsRefresh?(self) }
    }

    func resetPosition() {
        listAtTop = true
        refreshHeld = false
    }

    func clearHold() { refreshHeld = false }

    // MARK: Paging (§9.3)

    /// The list is near its end: fetch the next page and let the oldest one go when more than three are held.
    func loadNext() {
        let list = scope()
        guard !loading, list.query.isEmpty, let cursor = pages.last?.next else { return }
        let index = firstHeld + pages.count
        fetch(index: index, cursor: cursor, list: list) { page in
            // The last page was exactly full and nothing follows it: there is no next page after all.
            if page.entries.isEmpty { self.pages[self.pages.count - 1].next = nil; return }
            self.pages.append(page)
            if let next = page.next { self.setStart(index + 1, next) }
            if self.pages.count > Self.maxHeldPages { self.pages.removeFirst(); self.firstHeld += 1 }
        }
    }

    /// The list is near its start after pages were dropped: fetch the one before.
    func loadPrevious() {
        let list = scope()
        guard !loading, list.query.isEmpty, firstHeld > 0 else { return }
        let index = firstHeld - 1
        fetch(index: index, cursor: startCursors[index], list: list) { page in
            self.pages.insert(page, at: 0)
            self.firstHeld = index
            if self.pages.count > Self.maxHeldPages { self.pages.removeLast() }
        }
    }

    private func setStart(_ index: Int, _ cursor: LuskoClipPageCursor) {
        while startCursors.count <= index { startCursors.append(nil) }
        startCursors[index] = cursor
    }

    private func fetch(index: Int, cursor: LuskoClipPageCursor?, list: LuskoClipListScope, then place: @escaping (LuskoClipPage) -> Void) {
        loading = true
        let mine = generation
        let column = self.column
        queue.async { [store] in
            let page = try? Self.fetchPage(store: store, list: list, column: column, cursor: cursor)
            let files = page.map { Self.fileFacts(store: store, in: $0.entries) } ?? ([], [:])
            let marks = page.map { store.collectionNames(forRows: $0.entries.map(\.row.id)) } ?? [:]
            DispatchQueue.main.async {
                self.loading = false
                guard mine == self.generation, let page else { return }
                place(page)
                self.missing.formUnion(files.gone)
                self.publishRows()
                // Marks are kept for the rows held and no others, so they stay as bounded as the rows.
                let held = Set(self.entries.map(\.row.id))
                self.collectionMarks = self.collectionMarks.merging(marks) { _, fresh in fresh }.filter { held.contains($0.key) }
                self.firstPaths = self.firstPaths.merging(files.first) { _, fresh in fresh }.filter { held.contains($0.key) }
            }
        }
    }
}

// MARK: - Reading (store queue)

extension LuskoClipColumnPager {
    static func scope(_ source: LuskoClipSource) -> LuskoClipScope {
        switch source {
        case .history: return .history
        // No rows of its own; the counts it would show are History's.
        case .review: return .history
        case .collection(let id): return .collection(id)
        }
    }

    /// One page of a list with no query. History and a column page by recency, without their pins, and a collection by the person's order.
    static func fetchPage(store: LuskoClipStore, list: LuskoClipListScope, column: LuskoClipBrowserColumn, cursor: LuskoClipPageCursor?) throws -> LuskoClipPage {
        let size = pageSize
        if list.source == .review { return LuskoClipPage(entries: [], next: nil) }
        if case .collection(let id) = list.source {
            var after: LuskoClipMemberCursor?
            if case .order(let c)? = cursor { after = c }
            let members = try store.collectionPage(id, column: column.storeColumn, after: after, limit: size)
            let entries = members.map { LuskoClipBrowserEntry(row: $0.row, membershipID: $0.membershipID, title: $0.title) }
            let next: LuskoClipPageCursor? = members.count == size ? members.last.map { .order(LuskoClipMemberCursor(sortKey: $0.sortKey, membershipID: $0.membershipID)) } : nil
            return LuskoClipPage(entries: entries, next: next)
        }
        var after: LuskoClipCursor?
        if case .recency(let c)? = cursor { after = c }
        let rows = try store.listPage(column: column.storeColumn, scope: .history, after: after, limit: size)
        let next: LuskoClipPageCursor? = rows.count == size ? rows.last.map { .recency(LuskoClipCursor(row: $0)) } : nil
        return LuskoClipPage(entries: rows.map { LuskoClipBrowserEntry(row: $0, membershipID: nil, title: nil) }, next: next)
    }

    /// The first page, or, for a refresh, the same number of pages the list holds, fetched in a chain from the top so no row is lost or repeated between them.
    /// With a query the rows come from the one grouped search (`searched`), already ranked, as a single page.
    static func read(store: LuskoClipStore, list: LuskoClipListScope, column: LuskoClipBrowserColumn, pageCount: Int, searched: [LuskoClipRow]?,
                     members: [String: LuskoClipMembership]) -> LuskoClipColumnRead {
        var out = LuskoClipColumnRead()
        if let searched {
            out.pages = [LuskoClipPage(entries: searched.map { LuskoClipBrowserEntry(row: $0, membershipID: members[$0.id]?.id, title: members[$0.id]?.title) }, next: nil)]
        } else {
            if list.source == .history {
                out.pins = ((try? store.pins(column: column.storeColumn, scope: .history)) ?? []).map { LuskoClipBrowserEntry(row: $0, membershipID: nil, title: nil) }
            }
            out.pages = [(try? fetchPage(store: store, list: list, column: column, cursor: nil)) ?? LuskoClipPage(entries: [], next: nil)]
            while out.pages.count < pageCount, let next = out.pages.last?.next, let page = try? fetchPage(store: store, list: list, column: column, cursor: next) {
                out.pages.append(page)
            }
        }
        let all = out.pins + out.pages.flatMap(\.entries)
        let files = fileFacts(store: store, in: all)
        out.missing = files.gone
        out.firstPaths = files.first
        out.marks = store.collectionNames(forRows: all.map(\.row.id))
        return out
    }

    /// What the file rows of a page need from outside the row: those whose files are gone (§3.6: the row stays and is marked), and where each one's first file
    /// is, for its icon or thumbnail.
    static func fileFacts(store: LuskoClipStore, in entries: [LuskoClipBrowserEntry]) -> (gone: Set<String>, first: [String: String]) {
        let ids = entries.filter { $0.row.kind == .files }.map(\.row.id)
        guard !ids.isEmpty else { return ([], [:]) }
        var gone = Set<String>()
        var first: [String: String] = [:]
        for (id, paths) in store.filePaths(forRows: ids) {
            var info = stat()
            if paths.contains(where: { lstat($0, &info) != 0 }) { gone.insert(id) }
            first[id] = paths.first
        }
        return (gone, first)
    }
}
