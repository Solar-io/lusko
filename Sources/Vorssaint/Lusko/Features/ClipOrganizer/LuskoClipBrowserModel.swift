// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q4 and Q6 (docs/lusko/WPQ-CLIPBOARD.md §9.3, §10). Everything the window does, with no AppKit in it: which column and collection is
// shown, the search, the pages, the selection, and every action of §10.3 and §10.4. The window only draws this and sends it commands, and the host
// (the live service) does the three things a model cannot, pasting, writing through upstream and showing a file picker.
// TEST-LINKED, main thread only: its published state is read by views, and the store work it asks for runs on the store queue.
//
//   * ROWS ARE BOUNDED. A page is 60 rows fetched by keyset (`LuskoClipStore.listPage`, `collectionPage`), never an offset, and at most three pages are
//     held per list; scrolling on drops the oldest page and scrolling back fetches it again from a cursor kept for it. Rows carry a preview and an excerpt and
//     never `body`: the full text of the item a card is about is fetched on demand (§9.3).
//   * A STALE ANSWER IS DROPPED. Every load carries a generation, and an answer for an older one (an earlier keystroke) changes nothing.
//   * UPSTREAM STAYS THE OWNER OF ITS OWN LIST. Pinning or deleting a row upstream still holds goes through upstream's own methods (the host), and the
//     mirror brings the result back, so the JSON never keeps what the window deleted (§6.4). Only a row upstream no longer holds is changed here.
//   * NOTHING IN HERE READS A PASTEBOARD. A drop arrives as a `LuskoClipDragBoard`, the drag's own board, and goes to `LuskoClipAdd`.

import Combine
import Foundation

enum LuskoClipBrowserColumn: Int, CaseIterable, Sendable {
    case history, text, code, link, file, media, color

    /// The classifier's column name, or nil for History (every column).
    var storeColumn: String? {
        switch self {
        case .history: return nil
        case .text: return LuskoClipColumn.text.rawValue
        case .code: return LuskoClipColumn.code.rawValue
        case .link: return LuskoClipColumn.link.rawValue
        case .file: return LuskoClipColumn.file.rawValue
        case .media: return LuskoClipColumn.media.rawValue
        case .color: return LuskoClipColumn.color.rawValue
        }
    }

    var title: String { LuskoClipStrings.columnTitle(self) }
}

/// What the lists show: History, one collection, or the "Ready to review" page, which has no rows of its own (§8.5).
enum LuskoClipSource: Equatable, Sendable {
    case history
    case review
    case collection(String)
}

enum LuskoClipFocus: Equatable, Sendable {
    case list, sidebar
}

/// A row, with what only a collection knows about it.
struct LuskoClipBrowserEntry: Equatable, Sendable {
    var row: LuskoClipRow
    var membershipID: String?
    /// A snippet's name.
    var title: String?
}

/// What the window can be asked to do. The keyboard maps onto these (`LuskoClipKeys`) and the buttons call them directly.
enum LuskoClipCommand: Equatable, Sendable {
    case move(Int)
    case nextColumn, previousColumn
    case jumpColumn(Int)
    case focusCollections
    /// Return, and ⌥Return with `plain`. Pastes; in the collection list it opens; in the filing picker it files.
    case activate(plain: Bool)
    case pasteNth(Int)
    case copyOnly
    case fileSelection
    case toggleSelected
    case selectAll
    case preview
    case pin
    /// The panel's chords (R7): label the highlighted pin, hide or show History, switch the focused column between list and grid.
    case labelPin, toggleHistoryColumn, toggleGrid
    /// The highlighted row's menu and the panel's pin (R12). Both are the panel controller's: a menu belongs to a view, and the pin is a setting of the window.
    case itemMenu, keepPanelOpen
    case delete
    /// Clear (§6.3): ask first, with the true count.
    case clear
    /// Clear the focused list only (§3.4, R12).
    case clearColumn
    case newSnippet
    case addItems
    case edit
    case escape
}

/// What the model cannot do itself.
protocol LuskoClipBrowserHost: AnyObject {
    /// Paste these rows, in order, into the app the window was opened over. `plain` is ⌥Return.
    func paste(rows ids: [String], plain: Bool)
    /// R10: paste this one row as `text`, which is its colour written in another format (G46). A host with no such path pastes the row as it is.
    func paste(text: String, row id: String)
    func copyOnly(rows ids: [String])
    /// Upstream still holds this entry: toggle its pin / remove it through upstream's own methods. False when upstream no longer holds it.
    func togglePinUpstream(_ upstreamID: String) -> Bool
    func removeUpstream(_ upstreamID: String) -> Bool
    func close()
    /// The panel is pinned (`mixer.clip.keepOpen`) and showing: a click copies instead of pasting, so key focus stays here.
    var keepsPanelOpen: Bool { get }
    /// What upstream's own Clear counts: each unpinned entry upstream holds and when it was last copied (`recentEntriesSnapshot`).
    func clearSnapshot() -> [UUID: Date]
    /// Upstream's `clearRecent` with that snapshot: THE clear path, whose line 4 tells the store (§6.3).
    func clearHistory(_ snapshot: [UUID: Date])
    /// Add Items: a multi-select file picker, as a sheet.
    func chooseFiles(_ completion: @escaping ([URL]) -> Void)
}

extension LuskoClipBrowserHost {
    func paste(text: String, row id: String) { paste(rows: [id], plain: false) }
    var keepsPanelOpen: Bool { false }
}

/// The filing picker (⌘S): type to filter, Return to file, type a new name to create.
struct LuskoClipPicker: Equatable {
    var filter = ""
    var highlight = 0
    var choices: [Choice] = []

    enum Choice: Equatable {
        case collection(id: String, name: String)
        case create(name: String)
    }
}

/// An inline form: a new or renamed collection, a new snippet, an edited snippet.
struct LuskoClipEditor: Equatable {
    enum Kind: Equatable {
        case newCollection
        case renameCollection(id: String)
        /// The hint a collection gives the AI (§8.3).
        case collectionHint(id: String)
        case newSnippet(collectionID: String)
        case editMember(membershipID: String, itemID: String, textEditable: Bool)
    }
    var kind: Kind
    var title = ""
    var text = ""
    var showsText: Bool {
        switch kind {
        case .newCollection, .renameCollection, .collectionHint: return false
        case .newSnippet: return true
        case .editMember(_, _, let textEditable): return textEditable
        }
    }
}

/// Deleting a collection names how many items exist only there (§6.1).
struct LuskoClipConfirmation: Equatable {
    var collectionID: String
    var name: String
    var onlyHere: Int
}

/// Clear asks first, naming what will really go (§6.3): the store may hold thousands more than upstream's capped list.
struct LuskoClipClearConfirmation: Equatable {
    var deleted: Int
    var keptInCollections: Int
    var pinned: Int
    var snapshot: [UUID: Date]
    /// Set when upstream's list had nothing to count (S1): the store is cleared directly, through this instant, instead of through upstream.
    var directCutoff: Date?
    /// Set when one column is cleared (R3): these rows, and the upstream entry each one still has. Upstream's `clearRecent` is never used for it.
    var column: LuskoClipBrowserColumn?
    var rowIDs: [String] = []
    var upstreamIDs: [String: String] = [:]
}

final class LuskoClipBrowserModel: ObservableObject {
    static let maxHeldPages = LuskoClipColumnPager.maxHeldPages

    // MARK: Published state

    @Published private(set) var focusedColumn: LuskoClipBrowserColumn = .history
    @Published private(set) var source: LuskoClipSource = .history
    @Published private(set) var query = ""
    /// What the search field shows: the text as typed, spaces included. `query` is the same text trimmed, which is what is looked for.
    @Published private(set) var queryText = ""
    /// A first answer has arrived since the rows were last let go. Until then an empty list means "not yet", not "nothing here".
    @Published private(set) var hasLoaded = false
    @Published private(set) var collections: [LuskoClipCollection] = []
    /// Proposals waiting and automatic filings not yet kept (§8.5). Zero hides "Ready to review".
    @Published private(set) var reviewCount = 0
    /// The columns the last answer found rows in, found by `EXISTS` probes and not a `GROUP BY` (§3.4), History first.
    @Published private(set) var shownColumns: [LuskoClipBrowserColumn] = []
    @Published private(set) var focus: LuskoClipFocus = .list
    @Published private(set) var sidebarHighlight = 0
    @Published private(set) var preview: LuskoClipItem?
    /// QR (§3.5): how the previewed item's formatting shows, nil when it has none. Parsed on the store queue, never on the main thread.
    @Published private(set) var richPreview: LuskoClipRichPreview?
    /// R8: the row the preview card is about. Not `current`, so a hover never moves the selection (§3.8).
    @Published var previewTarget: LuskoClipPreviewTarget?
    /// R8: where the pointer and ⌥ are. Costs nothing until ⌥ is down.
    var hover = LuskoClipHover()
    /// How many times an item was read for a preview, for tests: a plain hover must read none.
    private(set) var previewFetches = 0
    /// The line the hint pill shows. The model owns how long it stays, so a refusal is on screen for as long as it takes to read and never depends on a view being alive to time it.
    @Published private(set) var status: String? { didSet { scheduleStatusExpiry() } }
    private var statusGeneration = 0
    /// How the expiry is timed; tests replace it to see the delay and run the block themselves.
    var statusTimer: (TimeInterval, @escaping () -> Void) -> Void = { delay, block in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block) }

    /// Two seconds for a short line, and ten characters a second for a longer one (a 90-character refusal stays 9 seconds).
    static func statusLifetime(of text: String) -> TimeInterval { max(2, Double(text.count) / 10) }

    private func scheduleStatusExpiry() {
        statusGeneration += 1
        guard let text = status else { return }
        let generation = statusGeneration
        statusTimer(Self.statusLifetime(of: text)) { [weak self] in
            guard let self, self.statusGeneration == generation, self.addProgress == nil else { return }
            self.status = nil
        }
    }
    /// Set while a batch of added items is being stored.
    @Published private(set) var addProgress: LuskoClipAddJob.Progress?
    @Published private(set) var picker: LuskoClipPicker?
    @Published var editor: LuskoClipEditor?
    @Published private(set) var confirmation: LuskoClipConfirmation?
    @Published private(set) var clearConfirmation: LuskoClipClearConfirmation?
    /// True once an arrow key has made a row's selection visible; Space is the preview key only from then on (`ClipboardHistoryPreview`).
    @Published private(set) var selectionIsVisible = false
    /// What the relative times are worked out against. It moves when the window opens, when rows load, and on the controller's tick while the window is
    /// visible, so a row never says "Now" of a copy made minutes ago. One value for every row, not a timer per row.
    @Published private(set) var ageClock = Date()
    /// The window just opened: the first row of the list that loads next is the selection, wherever the last opening left it (§10.3).
    private var selectFirstOnLoad = false
    /// D8: the window is open, so a change in the store is worth a refresh. Closed, a change costs nothing here.
    private(set) var isShown = false
    private var refreshCooling = false
    private var refreshQueued = false
    private var queuedChange: LuskoClipCommitted?
    /// How long a refresh blocks the next one: a burst of copies is one refresh at its start and one at its end.
    var refreshWindow: TimeInterval = 0.1
    /// How many events went to the store as a refresh, for tests and the budget.
    private(set) var refreshLoads = 0
    /// How many times each list was read by a store job, for tests and the budget: a copy that names two lists reads two.
    private(set) var listReads: [LuskoClipBrowserColumn: Int] = [:]
    /// Called on the main thread after an answer has been applied to the lists: what each held. The panel writes `last-results.json` from it.
    var onApplied: ((LuskoClipResultsRecord) -> Void)?
    private var appliedSeq = 0

    // MARK: The lists

    /// One list per column, made when first asked for. Views observe these for rows, not the shell.
    private var columnPagers: [LuskoClipBrowserColumn: LuskoClipColumnPager] = [:]
    /// The columns as they were when the search began. They keep their places during a search, even empty (G41, G43), and let go once the answer to
    /// clearing the query has landed.
    private var frozenColumns: [LuskoClipBrowserColumn]?

    var focused: LuskoClipColumnPager { pager(for: focusedColumn) }

    /// The list for one column, made when first asked for.
    func pager(for column: LuskoClipBrowserColumn) -> LuskoClipColumnPager {
        if let known = columnPagers[column] { return known }
        let made = makePager(column)
        columnPagers[column] = made
        return made
    }

    private func makePager(_ column: LuskoClipBrowserColumn) -> LuskoClipColumnPager {
        let made = LuskoClipColumnPager(column: column, store: store, queue: queue, scope: { [weak self] in self?.listScope ?? Self.emptyScope })
        made.setPinsOpen(column.storeColumn.map(openPins.contains) ?? false)
        made.wantsRefresh = { [weak self] pager in self?.refresh(targets: [pager.column], shared: false) }
        return made
    }

    private static let emptyScope = LuskoClipListScope(source: .history, query: "")

    /// The columns the panel shows, in order, History first. Frozen while a search is on screen.
    var visibleColumns: [LuskoClipBrowserColumn] { frozenColumns ?? shownColumns }

    /// The panel's own History toggle (`LuskoClipPanelLayout.make`): true keeps History where it would fold, false hides it, nil follows the width.
    @Published private(set) var historyShown: Bool?
    /// List or grid, per column, where the person changed it (G20). Everything else follows `LuskoClipViewMode.standard`.
    @Published private(set) var viewModes: [LuskoClipBrowserColumn: LuskoClipViewMode] = [:]
    /// The pinned row whose label is being typed in place (G37).
    @Published private(set) var labelEditing: String?
    /// The columns whose PINS band is open, by store name, kept across openings (G36).
    private var openPins: Set<String> = []
    /// What the layout put on screen. nil while every present column is there (tabs, or before the panel has laid out).
    private var layoutColumns: [LuskoClipBrowserColumn]?
    /// The columns the keys walk: a folded History is not a stop, and Compact is the one mixed list.
    var onScreenColumns: [LuskoClipBrowserColumn] { layoutColumns ?? visibleColumns }
    /// Where the highlighted tile sits in its row of the focused grid, from the tiles and strip pieces a row holds right now (R7).
    func gridEdge(tilesPerRow: Int, stripPerRow: Int) -> LuskoClipGridEdge {
        guard tilesPerRow > 0 else { return [] }
        let hasBand = focusedColumn != .history && focused.pinCount > 0
        return LuskoClipPins.edge(of: current, shown: focused.shown, hasBand: hasBand, pinsShown: hasBand && focused.pinsOpen ? focused.pinCount : 0, tilesPerRow: tilesPerRow, stripPerRow: stripPerRow)
    }

    /// How many stops Tab walks, Collections being the last (`LuskoClipKeys.Context.columnCount`).
    var keyStops: Int { onScreenColumns.count + 1 }

    private var listScope: LuskoClipListScope { LuskoClipListScope(source: source, query: query) }

    // What the keys and the actions work on: the focused list. The rows on screen, so the keys never walk a pin behind a closed band.
    var entries: [LuskoClipBrowserEntry] { focused.shown }
    var rows: [LuskoClipRow] { focused.shown.map(\.row) }
    /// The highlighted row and the explicit multi-selection (the arrow keys; ⌘Return, ⌘A, shift-click) of the focused list.
    private(set) var current: String? {
        get { focused.current }
        set { focused.current = newValue }
    }
    private(set) var batch: Set<String> {
        get { focused.batch }
        set { focused.batch = newValue }
    }

    var isSearching: Bool { !query.isEmpty }
    /// The rows a paste or a delete acts on, in list order: the batch when there is one, otherwise the highlighted row.
    var selectionIDs: [String] {
        if !batch.isEmpty {
            let order = rows.map(\.id)
            let held = ClipboardHistoryBatch.orderedSelectedIndexes(allIDs: order, selectedIDs: batch).map { order[$0] }
            return held + batch.subtracting(order).sorted()
        }
        return current.map { [$0] } ?? []
    }
    /// What the pages hold, for tests and for the budget: never more than `maxHeldPages` pages.
    var heldPageCount: Int { focused.heldPageCount }

    /// The Collections column, top to bottom: "Ready to review" when anything is waiting, then the collections. History is the place you are in until a chip says otherwise,
    /// and every column has its own pins.
    var sidebar: [LuskoClipSource] {
        (reviewCount > 0 ? [.review] : []) + collections.map { .collection($0.id) }
    }

    // MARK: Wiring

    let store: LuskoClipStore
    let queue: DispatchQueue
    private let defaults: UserDefaults
    weak var host: LuskoClipBrowserHost?
    /// The wait between a keystroke and its query (§9.3: 80 ms).
    var searchDebounce: TimeInterval = 0.08

    /// Bumped by every event, so only the latest one's answer sets what the lists share: the collections, the review count, which columns exist.
    private var sharedGeneration = 0
    private var pendingSearch: DispatchWorkItem?
    private var previewGeneration = 0
    private var addJob: LuskoClipAddJob?

    /// The instant a Clear counts from when upstream's list is empty. A test sets it.
    var now: () -> Date = { Date() }

    init(store: LuskoClipStore, queue: DispatchQueue, defaults: UserDefaults = .standard, host: LuskoClipBrowserHost? = nil) {
        self.store = store
        self.queue = queue
        self.defaults = defaults
        self.host = host
        historyShown = defaults.bool(forKey: Self.historyHiddenKey) ? false : nil
        openPins = Set(defaults.stringArray(forKey: Self.pinsOpenKey) ?? [])
        let stored = defaults.dictionary(forKey: Self.viewModesKey) as? [String: String] ?? [:]
        for column in LuskoClipBrowserColumn.allCases where LuskoClipViewMode.switchable(column) {
            if let name = column.storeColumn, let mode = stored[name].flatMap(LuskoClipViewMode.init(rawValue:)) { viewModes[column] = mode }
        }
    }

    private func supersedeAll() {
        sharedGeneration += 1
        for pager in columnPagers.values { pager.supersede() }
    }

    // MARK: What the panel's layout decided

    static let historyHiddenKey = "mixer.clip.historyHidden"
    static let viewModesKey = "mixer.clip.viewModes"
    static let pinsOpenKey = "mixer.clip.pinsOpen"

    func viewMode(_ column: LuskoClipBrowserColumn) -> LuskoClipViewMode { viewModes[column] ?? LuskoClipViewMode.standard(column) }

    /// List to grid and back. Only Files, Media and Colors switch.
    func toggleViewMode(_ column: LuskoClipBrowserColumn) {
        guard LuskoClipViewMode.switchable(column) else { return }
        viewModes[column] = viewMode(column) == .grid ? .list : .grid
        var stored: [String: String] = [:]
        for (known, mode) in viewModes { if let name = known.storeColumn { stored[name] = mode.rawValue } }
        defaults.set(stored, forKey: Self.viewModesKey)
    }

    /// Opens or closes a column's PINS band.
    func togglePins(_ column: LuskoClipBrowserColumn) {
        guard let name = column.storeColumn else { return }
        let list = pager(for: column)
        list.setPinsOpen(!list.pinsOpen)
        if list.pinsOpen { openPins.insert(name) } else { openPins.remove(name) }
        defaults.set(openPins.sorted(), forKey: Self.pinsOpenKey)
    }

    // MARK: Pin labels (G37)

    /// Starts typing a pinned row's label above it.
    func beginPinLabel(_ id: String) {
        guard entries.contains(where: { $0.row.id == id && $0.row.pinnedAt != nil }) else { return }
        labelEditing = id
    }

    /// What was typed. An empty label takes it away.
    func commitPinLabel(_ text: String) {
        guard let id = labelEditing else { return }
        labelEditing = nil
        queue.async { [store] in
            try? store.setPinLabel(id, to: text)
            DispatchQueue.main.async { self.reload() }
        }
    }

    func cancelPinLabel() { labelEditing = nil }

    /// The panel laid out again. The keys follow what is on screen, and the focus never stays on a list that is not.
    func layoutChanged(_ layout: LuskoClipPanelLayout) {
        switch layout {
        case .columns(let visible, _): layoutColumns = visible
        case .tabs: layoutColumns = nil
        case .compact: layoutColumns = [.history]
        }
        let stops = onScreenColumns
        if !stops.isEmpty, !stops.contains(focusedColumn) { select(column: stops[0]) }
    }

    /// The glyph in the first column's header. A person who hides History keeps it hidden across openings; one who brings a folded History back has it until
    /// the next resize (`panelResized`).
    func toggleHistory(showing: Bool) {
        historyShown = !showing
        defaults.set(showing, forKey: Self.historyHiddenKey)
    }

    func panelResized() {
        if historyShown == true { historyShown = nil }
    }

    // MARK: Opening and loading

    /// The window opened: History, every column, no query, nothing selected beyond the first row.
    func opened() {
        pendingSearch?.cancel()
        query = ""
        queryText = ""
        frozenColumns = nil
        focusedColumn = .history
        source = .history
        for pager in allPagers { pager.batch = []; pager.resetPosition() }
        picker = nil
        editor = nil
        confirmation = nil
        clearConfirmation = nil
        focus = .list
        selectionIsVisible = false
        status = nil
        ageClock = now()
        selectFirstOnLoad = true
        current = entries.first?.row.id
        isShown = true
        reload()
    }

    private var allPagers: [LuskoClipColumnPager] { Array(columnPagers.values) }

    /// Moves the clock the relative times read. Called by the window's timer while it is visible.
    func tick(_ date: Date? = nil) {
        ageClock = date ?? now()
    }

    /// "Now", "4m", "2h": a row's age against the model's clock.
    func age(of row: LuskoClipRow) -> String {
        LuskoClipRowFormat.age(row.lastCopiedAt, now: ageClock)
    }

    /// Reads every list again from the top, in one store job.
    func reload() {
        dispatch(job(targets: nil, counts: [:], shared: true), refresh: false)
    }

    // MARK: One store job per event

    /// What one event asks of the store. Every list it names is read in the same job, on the one queue and the one connection.
    private struct Job {
        var list: LuskoClipListScope
        var scope: LuskoClipScope
        /// nil: every list on show. Otherwise these, and any column that has just appeared.
        var targets: Set<LuskoClipBrowserColumn>?
        var visibleNow: [LuskoClipBrowserColumn]
        /// A search runs over these lists, so a column with no hit keeps its place (G41).
        var searched: [LuskoClipBrowserColumn]
        var pageCounts: [LuskoClipBrowserColumn: Int]
        var shared: Bool
    }

    private struct Shared {
        var collections: [LuskoClipCollection]
        var review: Int
        var proposals: [String: LuskoClipProposalMark]
    }

    private struct Answer {
        var shared: Shared?
        /// The columns that have rows, when the job could tell (no search).
        var shown: [LuskoClipBrowserColumn]?
        var reads: [LuskoClipBrowserColumn: LuskoClipColumnRead] = [:]
        /// A search missed its deadline: the last answer stays on screen, which is better than an empty list that reads as "no matches".
        var failed = false
    }

    private func job(targets: Set<LuskoClipBrowserColumn>?, counts pageCounts: [LuskoClipBrowserColumn: Int], shared: Bool) -> Job {
        Job(list: listScope, scope: LuskoClipColumnPager.scope(source), targets: targets, visibleNow: visibleColumns,
            searched: frozenColumns ?? (visibleColumns.isEmpty ? LuskoClipBrowserColumn.allCases : visibleColumns), pageCounts: pageCounts, shared: shared)
    }

    /// Stamps the lists the job names, asks the store once, and applies the answer in one main-thread turn.
    private func dispatch(_ job: Job, refresh: Bool) {
        sharedGeneration += 1
        let sharedMine = sharedGeneration
        var stamps: [LuskoClipBrowserColumn: Int] = [:]
        for pager in stampedPagers(for: job) {
            pager.supersede()
            stamps[pager.column] = pager.generation
        }
        queue.async { [store] in
            let answer = Self.run(store: store, job: job)
            DispatchQueue.main.async { self.apply(answer, job: job, stamps: stamps, shared: sharedMine, refresh: refresh) }
        }
    }

    private func stampedPagers(for job: Job) -> [LuskoClipColumnPager] {
        guard let targets = job.targets else { return Array(columnPagers.values) }
        return columnPagers.values.filter { targets.contains($0.column) }
    }

    /// Store queue. Presence, then the lists, then the shared parts: nothing here touches a published value.
    private static func run(store: LuskoClipStore, job: Job) -> Answer {
        var answer = Answer()
        if job.shared { answer.shared = readShared(store: store) }
        var lists: [LuskoClipBrowserColumn]
        var found: [LuskoClipBrowserColumn: [LuskoClipRow]]?
        // "Ready to review" has no rows of its own, so a query finds nothing in it either.
        if job.list.query.isEmpty || job.list.source == .review {
            let present = (try? store.presence(scope: job.scope)) ?? []
            let shown = ordered(present)
            answer.shown = shown
            let new = shown.filter { !job.visibleNow.contains($0) }
            lists = job.targets.map { targets in shown.filter { targets.contains($0) || new.contains($0) } } ?? shown
        } else {
            lists = job.searched
            let types = lists.compactMap(\.storeColumn)
            guard let grouped = try? store.searchGrouped(job.list.query, columns: types, scope: job.scope, perColumn: LuskoClipColumnPager.pageSize) else {
                answer.failed = true
                return answer
            }
            var byColumn: [LuskoClipBrowserColumn: [LuskoClipRow]] = [:]
            for column in lists { byColumn[column] = column.storeColumn.map { grouped.columns[$0] ?? [] } ?? grouped.history }
            found = byColumn
            answer.shown = lists.filter { !(byColumn[$0] ?? []).isEmpty }
        }
        var members: [String: LuskoClipMembership] = [:]
        if found != nil, case .collection(let id) = job.list.source, let all = try? store.memberships(in: id) { for member in all { members[member.itemID] = member } }
        for column in lists {
            answer.reads[column] = LuskoClipColumnPager.read(store: store, list: job.list, column: column, pageCount: max(1, job.pageCounts[column] ?? 1), searched: found?[column], members: members)
        }
        return answer
    }

    /// History first, when anything exists at all, then the type columns in their order.
    private static func ordered(_ present: Set<String>) -> [LuskoClipBrowserColumn] {
        let types = LuskoClipBrowserColumn.allCases.filter { column in column.storeColumn.map { present.contains($0) } ?? false }
        return types.isEmpty ? [] : [.history] + types
    }

    /// The parts every list shares. The panel shows no counts, so nothing here pays for a `GROUP BY` (§3.4).
    private static func readShared(store: LuskoClipStore) -> Shared {
        let collections = (try? store.collections()) ?? []
        return Shared(collections: collections, review: store.proposalCount(status: .pending) + store.proposalCount(status: .filed), proposals: proposalMarks(store: store, collections: collections))
    }

    /// Where each waiting proposal would put its item, by item, and which proposal that is. Only pending ones: an item already filed says so through its collection mark.
    private static func proposalMarks(store: LuskoClipStore, collections: [LuskoClipCollection]) -> [String: LuskoClipProposalMark] {
        guard let pending = try? store.proposals(status: .pending), !pending.isEmpty else { return [:] }
        let names = Dictionary(collections.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var out: [String: LuskoClipProposalMark] = [:]
        for proposal in pending {
            if let name = proposal.collectionID.flatMap({ names[$0] }) ?? proposal.newName { out[proposal.itemID] = LuskoClipProposalMark(id: proposal.id, name: name) }
        }
        return out
    }

    /// Main thread. Each list takes its rows only if nothing newer has named it; the shared parts only if this is still the latest event.
    private func apply(_ answer: Answer, job: Job, stamps: [LuskoClipBrowserColumn: Int], shared sharedMine: Int, refresh: Bool) {
        for column in answer.reads.keys { listReads[column, default: 0] += 1 }
        guard !answer.failed else { return }
        if refresh, !isShown { return }
        let latest = sharedMine == sharedGeneration
        if latest {
            if let shared = answer.shared {
                collections = shared.collections
                reviewCount = shared.review
            }
            if let shown = answer.shown {
                shownColumns = shown
                if query.isEmpty { frozenColumns = nil }
            }
            if sidebarHighlight >= sidebar.count { sidebarHighlight = 0 }
        }
        var focusedChanged = false
        for (column, read) in answer.reads {
            let target = pager(for: column)
            // A list some newer event has named since is that event's to fill.
            if let stamp = stamps[column], stamp != target.generation { continue }
            if let proposals = answer.shared?.proposals { target.proposalMarks = proposals }
            if refresh {
                if target.installRefresh(read) == true, target === focused { focusedChanged = true }
            } else {
                target.install(read, selectFirst: selectFirstOnLoad)
            }
        }
        if latest, let shown = answer.shown {
            // A column that has no rows any more lets go of what it held.
            for pager in columnPagers.values where !visibleColumns.contains(pager.column) && !shown.contains(pager.column) { pager.reset() }
            if !onScreenColumns.contains(focusedColumn) { focusedColumn = onScreenColumns.first ?? .history }
        }
        if !refresh {
            hasLoaded = true
            if selectFirstOnLoad {
                selectFirstOnLoad = false
                current = entries.first?.row.id
            }
            ageClock = now()
            if sidebarHighlight >= sidebar.count { sidebarHighlight = 0 }
            loadPreview()
        } else {
            if latest { ageClock = now() }
            if focusedChanged { loadPreview() }
        }
        if let onApplied {
            appliedSeq += 1
            let columns = LuskoClipBrowserColumn.allCases.compactMap { column -> LuskoClipResultsRecord.Column? in
                guard let held = columnPagers[column] else { return nil }
                return .init(name: String(describing: column), held: held.entries.count, shown: held.shown.count)
            }
            onApplied(LuskoClipResultsRecord(at: Date(), seq: appliedSeq, refresh: refresh, queryLength: query.count, columns: columns))
        }
    }

    // MARK: A change in the store while the window is open (D8)

    /// The store changed (a copy was committed, upstream's list moved): bring the open window up to date. Main thread. `what` names the lists the commit can
    /// have changed (§3.4): a copy names History and its own column, so two lists are read and the other six are not. A burst is one refresh at its start and
    /// one at its end (`refreshWindow`), and a closed window does nothing. It keeps the filter, the search, the selection and the batch.
    func storeChanged(_ what: LuskoClipCommitted = .all) {
        guard isShown, hasLoaded else { return }
        if refreshCooling {
            refreshQueued = true
            queuedChange = queuedChange.map { $0.merged(with: what) } ?? what
            return
        }
        refreshCooling = true
        refresh(targets: Self.targets(of: what), shared: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + refreshWindow) { [weak self] in
            guard let self else { return }
            self.refreshCooling = false
            if self.refreshQueued, self.isShown {
                let queued = self.queuedChange ?? .all
                self.refreshQueued = false
                self.queuedChange = nil
                self.storeChanged(queued)
            }
        }
    }

    /// History and the named columns; nil for every list.
    private static func targets(of what: LuskoClipCommitted) -> Set<LuskoClipBrowserColumn>? {
        switch what {
        case .all: return nil
        case .columns(let names):
            return Set([.history] + LuskoClipBrowserColumn.allCases.filter { column in column.storeColumn.map { names.contains($0) } ?? false })
        }
    }

    private func refresh(targets: Set<LuskoClipBrowserColumn>?, shared: Bool) {
        refreshLoads += 1
        var counts: [LuskoClipBrowserColumn: Int] = [:]
        for pager in allPagers { counts[pager.column] = max(1, pager.heldPageCount) }
        dispatch(job(targets: targets, counts: counts, shared: shared), refresh: true)
    }

    // MARK: Paging (§9.3)

    /// The focused list is near its end: fetch the next page and let the oldest one go when more than three are held.
    func loadNext() { focused.loadNext() }

    /// The focused list is near its start after pages were dropped: fetch the one before.
    func loadPrevious() { focused.loadPrevious() }

    /// A line for the status strip from outside the model: how an AI run ended.
    func announce(_ text: String?) { status = text }

    /// The row a context menu or a hover button was used on becomes what it acts on, unless it is already part of the selection.
    func prepareAction(on id: String, in column: LuskoClipBrowserColumn? = nil) {
        if let column, column != focusedColumn { focusedColumn = column }
        focus = .list
        guard !batch.contains(id) else { return }
        batch = []
        current = id
        loadPreview()
    }

    /// The window closed: a keystroke still waiting for its debounce has nothing to do.
    func cancelPendingWork() {
        pendingSearch?.cancel()
        pendingSearch = nil
        closePreviewCard()
        hover = LuskoClipHover()
        // Hidden: a change in the store is not worth a read until the window opens again.
        isShown = false
        refreshQueued = false
        queuedChange = nil
        for pager in allPagers { pager.clearHold() }
    }

    /// The window has been closed for a while (§9.3: 30 seconds): the rows, the preview and the cursors are let go, so a closed window holds only the
    /// counts. The next `opened()` loads them again.
    func releaseRows() {
        supersedeAll()
        for pager in allPagers { pager.reset() }
        hasLoaded = false
        preview = nil
        richPreview = nil
        shownColumns = []
        frozenColumns = nil
    }

    // MARK: Search, columns, sources

    /// The search field changed. The query runs after the debounce; an answer for an older keystroke is dropped by the generation.
    func setQuery(_ text: String) {
        queryText = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != query else { return }
        // The columns keep their places for as long as the search is on screen.
        if query.isEmpty, !shownColumns.isEmpty { frozenColumns = shownColumns }
        query = trimmed
        selectionIsVisible = false
        pendingSearch?.cancel()
        // The answer to the previous keystroke is stale from this moment, whether or not it has arrived.
        supersedeAll()
        if searchDebounce <= 0 { reload(); return }
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        pendingSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + searchDebounce, execute: work)
    }

    /// Focuses a column. Only the focus moves: every list is already loaded.
    func select(column: LuskoClipBrowserColumn) {
        guard column != focusedColumn else { focus = .list; return }
        focusedColumn = column
        focus = .list
        loadPreview()
    }

    func select(source: LuskoClipSource) {
        guard source != self.source else { focus = .list; return }
        self.source = source
        if let index = sidebar.firstIndex(of: source) { sidebarHighlight = index }
        for pager in allPagers { pager.batch = [] }
        focus = .list
        reload()
    }

    // MARK: Commands (§10.3)

    func perform(_ command: LuskoClipCommand) {
        switch command {
        case .move(let delta):
            if picker != nil { movePicker(delta) } else if focus == .sidebar { moveSidebar(delta) } else { move(delta) }
        case .nextColumn: cycleColumns(1)
        case .previousColumn: cycleColumns(-1)
        case .jumpColumn(let n): jumpColumn(n)
        case .focusCollections:
            focus = .sidebar
            if let index = sidebar.firstIndex(of: source) { sidebarHighlight = index }
        case .activate(let plain): activate(plain: plain)
        case .pasteNth(let n): pasteNth(n)
        case .copyOnly: copyOnly()
        case .fileSelection: beginFiling()
        case .toggleSelected: toggleSelected()
        case .selectAll: selectAll()
        case .preview: togglePreview()
        case .pin: pinSelection()
        case .labelPin:
            if focus == .list, let current { beginPinLabel(current) }
        case .toggleHistoryColumn:
            toggleHistory(showing: onScreenColumns.contains(.history))
        case .toggleGrid:
            if focus == .list { toggleViewMode(focusedColumn) }
        case .delete: deleteSelection()
        case .clear: requestClear()
        case .clearColumn:
            if let clearableColumn { requestClear(column: clearableColumn) }
        case .itemMenu, .keepPanelOpen: break
        case .newSnippet: beginNewSnippet()
        case .addItems: addItems()
        case .edit: beginEdit()
        case .escape: _ = escape()
        }
    }

    /// Esc backs out one layer at a time: a form, the picker, a confirmation, the sidebar focus, the batch, then the window (`ClipboardHistoryEscape`).
    @discardableResult
    func escape() -> Bool {
        if previewTarget != nil { closePreviewCard(); return true }
        if labelEditing != nil { labelEditing = nil; return true }
        if editor != nil { editor = nil; return true }
        if picker != nil { picker = nil; return true }
        if confirmation != nil { confirmation = nil; return true }
        if clearConfirmation != nil { clearConfirmation = nil; return true }
        // The batch goes before the focus on Collections (R7), so Esc undoes what was done last.
        if !batch.isEmpty { batch = []; return true }
        if focus == .sidebar { focus = .list; return true }
        // A scope is one more layer: the chip goes before the panel does.
        if source != .history { select(source: .history); return true }
        host?.close()
        return false
    }

    /// Tab and Shift-Tab walk the columns on screen and then Collections, which is the last stop.
    private func cycleColumns(_ delta: Int) {
        let visible = onScreenColumns
        let stops = visible.count + 1
        let at = focus == .sidebar ? visible.count : (visible.firstIndex(of: focusedColumn) ?? 0)
        let target = (at + stops + delta) % stops
        if target == visible.count {
            focus = .sidebar
            if let index = sidebar.firstIndex(of: source) { sidebarHighlight = index }
        } else {
            focus = .list
            focusedColumn = visible[target]
            hover.pointerIsLatest = false
            // Tab shows where it landed: the quiet first-row highlight is for opening the panel, not for a key that moves focus.
            selectionIsVisible = true
            loadPreview()
        }
    }

    /// ⌥1 to ⌥8, by position, Collections being the stop after the last column.
    private func jumpColumn(_ n: Int) {
        let visible = onScreenColumns
        if n >= 1, n <= visible.count {
            focus = .list
            focusedColumn = visible[n - 1]
            hover.pointerIsLatest = false
            selectionIsVisible = true
            loadPreview()
        } else if n == visible.count + 1 {
            focus = .sidebar
            if let index = sidebar.firstIndex(of: source) { sidebarHighlight = index }
        }
    }

    // MARK: Selection

    func move(_ delta: Int) {
        guard !entries.isEmpty else { return }
        selectionIsVisible = true
        hover.pointerIsLatest = false
        let index = entries.firstIndex { $0.row.id == current } ?? (delta > 0 ? -1 : entries.count)
        let target = min(max(index + delta, 0), entries.count - 1)
        current = entries[target].row.id
        if target >= entries.count - 20 { loadNext() }
        if target <= 20 { loadPrevious() }
        loadPreview()
    }

    /// A shift-click with something selected: the range from the row last touched, Finder style.
    private func extendBatch(to id: String) {
        if let anchor = current, let from = entries.firstIndex(where: { $0.row.id == anchor }), let to = entries.firstIndex(where: { $0.row.id == id }) {
            batch = Set(ClipboardHistoryBatch.rangeSelectionIDs(allIDs: rows.map(\.id), anchor: from, target: to))
        } else {
            batch = []
        }
        current = id
        selectionIsVisible = true
        focus = .list
        loadPreview()
    }

    func toggleSelected() {
        guard let current else { return }
        if batch.isEmpty { batch = [current] } else if batch.contains(current) { batch.remove(current) } else { batch.insert(current) }
    }

    func selectAll() {
        batch = Set(rows.map(\.id))
    }

    /// Space. An open card closes, always. Otherwise the card is about the row of the latest input: the pointer's row if the pointer moved onto it after the last key moved the
    /// selection (Finder's way), else the selection. With neither a visible selection nor a row under the pointer, Space does nothing.
    func togglePreview() {
        if previewTarget?.trigger == .keyboard { closePreviewCard(); return }
        adoptPointerRow()
        guard ClipboardHistoryPreview.handlesSpace(selectionIsVisible: selectionIsVisible, hasModifiers: false) else { return }
        toggleKeyboardCard()
    }

    /// The row under the pointer becomes the selection when the pointer was the latest input, or when nothing was selected yet.
    private func adoptPointerRow() {
        guard let over = hover.over, hover.pointerIsLatest || !selectionIsVisible else { return }
        if over.column != focusedColumn { focusedColumn = over.column }
        focus = .list
        if !batch.contains(over.id) { batch = [] }
        current = over.id
        selectionIsVisible = true
        hover.pointerIsLatest = false
    }

    /// The card shows its target. Without one nothing is read: no body and no RTF until a person asks (§3.8).
    func loadPreview() {
        followSelection()
        previewGeneration += 1
        let mine = previewGeneration
        guard let id = previewTarget?.id else { preview = nil; richPreview = nil; return }
        previewFetches += 1
        queue.async { [store] in
            let item = store.item(id: id)
            let payload = item?.row.hasRich == true ? store.rich(forItem: id).map { LuskoClipRichPayload(rtf: $0.rtf, html: $0.html) } : nil
            // A long RTF follows in a second step, so the card is on screen first (§2.3).
            if let size = payload?.rtf?.count, size > Self.richStepBytes {
                DispatchQueue.main.async { if mine == self.previewGeneration { self.preview = item; self.richPreview = nil } }
            }
            let rich = LuskoClipRichPreview.make(payload)
            DispatchQueue.main.async {
                guard mine == self.previewGeneration else { return }
                self.preview = item
                self.richPreview = rich
                // The row went while the card was asking for it.
                if item == nil { self.closePreviewCard() }
            }
        }
    }

    static let richStepBytes = 256 * 1_024

    // MARK: The collection list

    private func moveSidebar(_ delta: Int) {
        let count = sidebar.count
        guard count > 0 else { return }
        sidebarHighlight = min(max(sidebarHighlight + delta, 0), count - 1)
    }

    // MARK: Pasting

    private func activate(plain: Bool) {
        if picker != nil { confirmPicker(); return }
        // Return never answers a question about deleting, and never pastes from behind one.
        if confirmation != nil || clearConfirmation != nil { return }
        if focus == .sidebar {
            if sidebarHighlight < sidebar.count { select(source: sidebar[sidebarHighlight]) }
            return
        }
        paste(plain: plain)
    }

    func paste(plain: Bool = false) {
        let ids = selectionIDs
        guard !ids.isEmpty else { return }
        host?.paste(rows: ids, plain: plain)
    }

    /// ⌘1 to ⌘9: the Nth visible row.
    func pasteNth(_ n: Int) {
        guard n >= 1, n <= entries.count else { return }
        host?.paste(rows: [entries[n - 1].row.id], plain: false)
    }

    /// The item menu's colour rows: the row, written as `text`.
    func paste(text: String, row id: String) {
        host?.paste(text: text, row: id)
    }

    /// A click on a row. Pinned, it only copies: a paste hands key focus to the target app, and Space and Esc would then go there.
    func paste(row id: String) {
        current = id
        selectionIsVisible = true
        batch = []
        if host?.keepsPanelOpen == true { copyOnly() } else { paste() }
    }

    /// Shift-click in the panel with nothing selected: that row alone, in the version the setting did not choose.
    func pasteOther(row id: String) {
        current = id
        selectionIsVisible = true
        batch = []
        paste(plain: true)
    }

    func copyOnly() {
        let ids = selectionIDs
        guard !ids.isEmpty else { return }
        host?.copyOnly(rows: ids)
    }

    // MARK: Filing into a collection (⌘S)

    func beginFiling() {
        guard !selectionIDs.isEmpty else { return }
        var picker = LuskoClipPicker()
        picker.choices = choices(for: "")
        self.picker = picker
    }

    func setPickerFilter(_ text: String) {
        guard var picker else { return }
        picker.filter = text
        picker.choices = choices(for: text)
        picker.highlight = 0
        self.picker = picker
    }

    func movePicker(_ delta: Int) {
        guard var picker, !picker.choices.isEmpty else { return }
        picker.highlight = min(max(picker.highlight + delta, 0), picker.choices.count - 1)
        self.picker = picker
    }

    private func choices(for filter: String) -> [LuskoClipPicker.Choice] {
        let typed = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = collections.filter { typed.isEmpty || $0.name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        var out = matching.map { LuskoClipPicker.Choice.collection(id: $0.id, name: $0.name) }
        if !typed.isEmpty, !collections.contains(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) { out.append(.create(name: typed)) }
        return out
    }

    func confirmPicker() {
        guard let picker, picker.highlight < picker.choices.count else { return }
        let ids = selectionIDs
        self.picker = nil
        switch picker.choices[picker.highlight] {
        case .collection(let id, let name): file(ids, into: id, named: name)
        case .create(let name): file(ids, into: nil, named: name)
        }
    }

    /// Files rows in a collection, creating it first when `collection` is nil. Anything the person files is confirmed, so it is permanent (§6.1).
    func file(_ ids: [String], into collection: String?, named name: String) {
        guard !ids.isEmpty else { return }
        queue.async { [store] in
            let target = collection ?? ((try? store.createCollection(name: name)) ?? "")
            var filed = 0
            for id in ids where !target.isEmpty {
                if (try? store.addToCollection(itemID: id, collectionID: target, addedBy: "user", confirmed: true)) != nil { filed += 1 }
            }
            DispatchQueue.main.async {
                self.status = LuskoClipStrings.filed(filed, in: name)
                self.reload()
            }
        }
    }

    /// A drag of rows from the list onto a collection row (§10.4).
    func drop(rows ids: [String], onCollection id: String) {
        let name = collections.first { $0.id == id }?.name ?? ""
        file(ids, into: id, named: name)
    }

    // MARK: Collections: new, rename, delete, reorder

    func beginNewCollection() { editor = LuskoClipEditor(kind: .newCollection) }

    func beginRenameCollection(_ id: String) {
        guard let collection = collections.first(where: { $0.id == id }) else { return }
        editor = LuskoClipEditor(kind: .renameCollection(id: id), title: collection.name)
    }

    func beginCollectionHint(_ id: String) {
        guard let collection = collections.first(where: { $0.id == id }) else { return }
        editor = LuskoClipEditor(kind: .collectionHint(id: id), title: collection.aiHint ?? "")
    }

    /// Keeps a collection and what is in it out of every AI request (§8.3 rule 4), or lets it back in.
    func setCollectionAIExcluded(_ id: String, _ excluded: Bool) {
        queue.async { [store] in
            try? store.setCollectionAIExcluded(id, excluded)
            DispatchQueue.main.async { self.reload() }
        }
    }

    func requestDeleteCollection(_ id: String) {
        guard let collection = collections.first(where: { $0.id == id }) else { return }
        queue.async { [store] in
            let onlyHere = store.itemsOnlyIn(collection: id)
            DispatchQueue.main.async { self.confirmation = LuskoClipConfirmation(collectionID: id, name: collection.name, onlyHere: onlyHere) }
        }
    }

    func confirmDeleteCollection() {
        guard let confirmation else { return }
        self.confirmation = nil
        queue.async { [store] in
            _ = try? store.deleteCollection(confirmation.collectionID)
            DispatchQueue.main.async {
                if self.source == .collection(confirmation.collectionID) { self.source = .history; self.focus = .list }
                self.reload()
            }
        }
    }

    /// Drags a collection row before another (the end when nil).
    func moveCollection(_ id: String, before target: String?) {
        queue.async { [store] in
            try? store.moveCollection(id, before: target)
            DispatchQueue.main.async { self.reload() }
        }
    }

    /// A drag inside a collection (§10.4): the row moves before another (the end when nil).
    func reorder(_ id: String, before target: String?) {
        guard case .collection = source else { return }
        let membership = entries.first { $0.row.id == id }?.membershipID
        let targetMembership = target.flatMap { id in entries.first { $0.row.id == id }?.membershipID }
        guard let membership else { return }
        queue.async { [store] in
            try? store.moveMembership(membership, before: targetMembership)
            DispatchQueue.main.async { self.reload() }
        }
    }

    // MARK: Snippets and titles (⌘N, ⌘E)

    func beginNewSnippet() {
        guard case .collection(let id) = source else { status = LuskoClipStrings.openACollectionFirst; return }
        editor = LuskoClipEditor(kind: .newSnippet(collectionID: id))
    }

    func beginEdit() {
        guard case .collection = source, let current, let entry = entries.first(where: { $0.row.id == current }), let membership = entry.membershipID else { return }
        queue.async { [store] in
            let item = store.item(id: current)
            DispatchQueue.main.async {
                guard let item else { return }
                let isText = item.row.kind == .text
                self.editor = LuskoClipEditor(kind: .editMember(membershipID: membership, itemID: current, textEditable: isText), title: entry.title ?? "", text: isText ? (item.body ?? "") : "")
            }
        }
    }

    func commitEditor() {
        guard let editor else { return }
        self.editor = nil
        let title = editor.title.trimmingCharacters(in: .whitespacesAndNewlines)
        queue.async { [store] in
            switch editor.kind {
            case .newCollection:
                if !title.isEmpty { _ = try? store.createCollection(name: title) }
            case .renameCollection(let id):
                if !title.isEmpty { try? store.renameCollection(id, to: title) }
            case .collectionHint(let id):
                try? store.setCollectionAIHint(id, title.isEmpty ? nil : title)
            case .newSnippet(let collection):
                if !editor.text.isEmpty {
                    let column = LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: .text, text: editor.text)).column.rawValue
                    _ = try? store.createSnippet(title: title, text: editor.text, collectionID: collection, column: column, classifierVersion: LuskoClipClassifier.version)
                }
            case .editMember(let membership, let item, let textEditable):
                if textEditable, !editor.text.isEmpty, editor.text != (store.item(id: item)?.body ?? "") {
                    let column = LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: .text, text: editor.text)).column.rawValue
                    try? store.editSnippet(membershipID: membership, text: editor.text, column: column, classifierVersion: LuskoClipClassifier.version)
                }
                try? store.setMembershipTitle(membership, to: title.isEmpty ? nil : title)
            }
            DispatchQueue.main.async { self.reload() }
        }
    }

    // MARK: Moving between columns (§7.1) and keeping an item from the AI (§8.3 rule 4)

    /// The person says what these rows are. It sticks across reclassification; History clears it, back to what the classifier said.
    func move(toColumn target: LuskoClipBrowserColumn) {
        let ids = selectionIDs
        guard !ids.isEmpty else { return }
        queue.async { [store] in
            for id in ids { try? store.setUserColumn(id, target.storeColumn) }
            DispatchQueue.main.async { self.reload() }
        }
    }

    func setAINever(_ id: String, _ never: Bool) {
        queue.async { [store] in
            try? store.setAINever(id, never)
            DispatchQueue.main.async { self.loadPreview() }
        }
    }

    // MARK: Pin and delete (⌥P, ⌥⌫), through upstream while it still holds the entry (§6.4)

    func pinSelection() {
        let ids = selectionIDs
        guard !ids.isEmpty else { return }
        let rowsByID = Dictionary(entries.map { ($0.row.id, $0.row) }, uniquingKeysWith: { first, _ in first })
        // All pinned already: unpin them. Otherwise pin the ones that are not.
        let unpin = ids.allSatisfy { rowsByID[$0]?.pinnedAt != nil }
        let targets = ids.filter { (rowsByID[$0]?.pinnedAt != nil) == unpin }
        applyPins(targets, unpin: unpin) { self.settleThenReload() }
    }

    /// Pins or unpins these rows, through upstream where it still holds the entry. `done` runs on the main thread once the store has them.
    private func applyPins(_ targets: [String], unpin: Bool, then done: @escaping () -> Void) {
        queue.async { [store] in
            let items = targets.compactMap { store.item(id: $0) }
            DispatchQueue.main.async {
                var local: [String] = []
                for item in items {
                    if item.row.inUpstream, let upstream = item.upstreamID, self.host?.togglePinUpstream(upstream) == true { continue }
                    local.append(item.row.id)
                }
                self.queue.async {
                    for id in local { try? store.setPinned(id, at: unpin ? nil : Date()) }
                    DispatchQueue.main.async(execute: done)
                }
            }
        }
    }

    /// Rows of this column were dropped on its pins (R7, G38, G40). Rows that are not pinned are pinned, and a drop on a pin puts the rows just before it; a drop on the
    /// band pins what is not pinned and sends a pin to the end. Never unpins. Pin order is one global key, so `movePin` places each row among its own column's pins.
    func pinDrop(_ ids: [String], in column: LuskoClipBrowserColumn, before target: String?) {
        let held = pager(for: column).entries
        let pinnedNow = Set(held.filter { $0.row.pinnedAt != nil }.map(\.row.id))
        let moving = ids.filter { $0 != target }
        guard !moving.isEmpty else { return }
        let fresh = moving.filter { !pinnedNow.contains($0) }
        let place = { self.placePins(moving, before: target, attempt: 0) }
        if fresh.isEmpty { place() } else if target == nil { applyPins(fresh, unpin: false) { self.settleThenReload() } } else { applyPins(fresh, unpin: false, then: place) }
    }

    /// Upstream's pin reaches the store through the mirror's next turn, so a row pinned a moment ago may not be pinned in the store yet: wait for it, up to a second.
    private func placePins(_ ids: [String], before target: String?, attempt: Int) {
        queue.async { [store] in
            if attempt < 10, ids.contains(where: { store.item(id: $0)?.row.pinnedAt == nil }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.placePins(ids, before: target, attempt: attempt + 1) }
                return
            }
            for id in ids { try? store.movePin(id, before: target) }
            DispatchQueue.main.async { self.reload() }
        }
    }

    func deleteSelection() {
        let ids = selectionIDs
        guard !ids.isEmpty else { return }
        batch = []
        if case .collection(let collection) = source {
            queue.async { [store] in
                for id in ids { _ = try? store.removeFromCollection(itemID: id, collectionID: collection) }
                DispatchQueue.main.async { self.reload() }
            }
            return
        }
        queue.async { [store] in
            let items = ids.compactMap { store.item(id: $0) }
            DispatchQueue.main.async {
                var local: [String] = []
                for item in items {
                    if item.row.inUpstream, let upstream = item.upstreamID, self.host?.removeUpstream(upstream) == true { continue }
                    local.append(item.row.id)
                }
                self.queue.async {
                    _ = try? store.deleteFromHistory(local)
                    DispatchQueue.main.async { self.settleThenReload() }
                }
            }
        }
    }

    /// Upstream's change reaches the store through the mirror's next turn, so the reload is queued behind it.
    private func settleThenReload() {
        DispatchQueue.main.async { self.reload() }
    }

    // MARK: Clear (§6.3)

    /// Counts what a Clear would really do and asks. The cutoff is upstream's own (the newest copy its confirmation counts), and the count is the STORE's:
    /// every unprotected row at or before it, including those past upstream's cap. When upstream's list is empty it counts nothing, but the store may
    /// still hold older rows, and S1 says Clear deletes every unprotected one: the cutoff is then `now`, and the store is cleared directly (see `confirmClear`).
    func requestClear(column: LuskoClipBrowserColumn? = nil) {
        if let column, let name = column.storeColumn { requestColumnClear(column, named: name); return }
        guard let snapshot = host?.clearSnapshot() else { status = LuskoClipStrings.nothingToClear; return }
        let direct = snapshot.isEmpty
        let cutoff = snapshot.values.max() ?? now()
        queue.async { [store] in
            let preview = try? store.clearPreview(throughCopiedAt: cutoff)
            DispatchQueue.main.async {
                guard let preview else { return }
                if direct, preview.deleted == 0, preview.keptInCollections == 0 { self.status = LuskoClipStrings.nothingToClear; return }
                self.clearConfirmation = LuskoClipClearConfirmation(deleted: preview.deleted, keptInCollections: preview.keptInCollections, pinned: preview.pinned,
                                                                    snapshot: snapshot, directCutoff: direct ? cutoff : nil)
            }
        }
    }

    /// Clears through upstream's `clearRecent`, so there is one clear path; the store follows through line 4, and the strip says what went. With nothing
    /// in upstream's list line 4 has no cutoff to pass on, so the store's own clear runs directly, through the instant the count was taken.
    func confirmClear() {
        guard let confirmation = clearConfirmation else { return }
        clearConfirmation = nil
        if confirmation.column != nil {
            clearColumn(confirmation)
            status = LuskoClipStrings.cleared(deleted: confirmation.deleted, keptInCollections: confirmation.keptInCollections, pinned: confirmation.pinned)
            return
        }
        if let cutoff = confirmation.directCutoff {
            queue.async { [store] in _ = try? store.clear(throughCopiedAt: cutoff) }
        } else {
            host?.clearHistory(confirmation.snapshot)
        }
        status = LuskoClipStrings.cleared(deleted: confirmation.deleted, keptInCollections: confirmation.keptInCollections, pinned: confirmation.pinned)
        settleThenReload()
    }

    /// Counts what clearing ONE column would do: its own unpinned rows, up to now. Upstream's `clearRecent` is not an option, because line 4 turns any
    /// snapshot into a store-wide cutoff and would delete the other columns' rows too (§3.4).
    private func requestColumnClear(_ column: LuskoClipBrowserColumn, named name: String) {
        let cutoff = now()
        queue.async { [store] in
            let plan = try? store.columnClearPlan(column: name, throughCopiedAt: cutoff)
            DispatchQueue.main.async {
                guard let plan else { return }
                if plan.ids.isEmpty { self.status = LuskoClipStrings.nothingToClear; return }
                self.clearConfirmation = LuskoClipClearConfirmation(deleted: plan.deleted, keptInCollections: plan.keptInCollections, pinned: plan.pinned, snapshot: [:],
                                                                    directCutoff: nil, column: column, rowIDs: plan.ids, upstreamIDs: plan.upstreamIDs)
            }
        }
    }

    /// Rows upstream still holds go through its own `remove`, in slices of 100 on the main thread so a long list does not freeze the panel, and the
    /// mirror's diff brings each one into the store. Rows upstream no longer holds are removed here.
    private func clearColumn(_ confirmation: LuskoClipClearConfirmation) {
        let ids = confirmation.rowIDs
        var local: [String] = []
        func slice(from start: Int) {
            let end = min(start + 100, ids.count)
            for id in ids[start..<end] {
                if let upstream = confirmation.upstreamIDs[id], host?.removeUpstream(upstream) == true { continue }
                local.append(id)
            }
            if end < ids.count {
                DispatchQueue.main.async { slice(from: end) }
                return
            }
            queue.async { [store] in
                _ = try? store.deleteFromHistory(local)
                DispatchQueue.main.async { self.settleThenReload() }
            }
        }
        slice(from: 0)
    }

    // MARK: Adding items (§3.6)

    /// ⌘O: choose files, into the selected collection, otherwise into History.
    func addItems() {
        host?.chooseFiles { [weak self] urls in self?.add(LuskoClipAdd.inputs(fileURLs: urls), to: self?.currentDestination ?? .history) }
    }

    var currentDestination: LuskoClipAddDestination {
        if case .collection(let id) = source { return .collection(id) }
        return .history
    }

    /// A drop on the window.
    func drop(board: LuskoClipDragBoard) {
        add(LuskoClipAdd.inputs(from: board), to: .history)
    }

    /// A drop on a collection row.
    func drop(board: LuskoClipDragBoard, onCollection id: String) {
        add(LuskoClipAdd.inputs(from: board), to: .collection(id))
    }

    func add(_ inputs: Result<[LuskoClipAddInput], LuskoClipAddRefusal>, to destination: LuskoClipAddDestination) {
        switch inputs {
        case .failure(let refusal):
            status = LuskoClipAddResult(refusal: refusal).summary
        case .success(let list):
            status = LuskoClipStrings.addProgress(done: 0, total: list.count)
            addProgress = LuskoClipAddJob.Progress(done: 0, total: list.count)
            let job = LuskoClipAddJob(inputs: list, destination: destination, store: store, filters: LuskoClipImport.Filters.current(defaults), queue: queue,
                                      progress: { progress in
                                          DispatchQueue.main.async {
                                              self.status = LuskoClipStrings.addProgress(done: progress.done, total: progress.total)
                                              self.addProgress = progress
                                          }
                                      },
                                      finished: { result in
                                          DispatchQueue.main.async {
                                              self.status = result.summary
                                              self.addProgress = nil
                                              self.addJob = nil
                                              self.reload()
                                          }
                                      })
            addJob = job
            job.start()
        }
    }

    // MARK: Dragging out (§10.4)

    /// The whole of what dragging these rows out carries (R1, G34): every file of every row, every text, an image as a copy to be made.
    func dragPlan(rows ids: [String]) -> LuskoClipDragPlan {
        LuskoClipDragPlan.make(rows: ids.compactMap { store.item(id: $0) }, cleaning: LuskoClipDefaults.cleanLinks(), rules: LuskoClipLinkPaste.currentRules(), imageURL: { [store] in store.imageURL($0) })
    }

    /// What a click on a row does, from the table in `LuskoClipPointer`.
    func pointer(_ action: LuskoClipPointerAction, on id: String) {
        switch action {
        case .paste: paste(row: id)
        case .toggleBatch: toggleBatch(id)
        case .extendRange: extendBatch(to: id)
        case .pasteOther: pasteOther(row: id)
        }
    }

    /// ⌘-click: starts a selection with the row clicked, never with the quiet highlight the panel opens on, and then adds or takes away one row.
    private func toggleBatch(_ id: String) {
        if batch.contains(id) { batch.remove(id) } else { batch.insert(id) }
        current = id
        selectionIsVisible = true
        focus = .list
        loadPreview()
    }

    /// The same for a row of one of the lists. A batch stays inside one list, so arriving in another leaves the last one's batch behind, and the row
    /// that list last had highlighted is no anchor for anything: the person is looking at the row they clicked.
    func pointer(_ action: LuskoClipPointerAction, on id: String, in column: LuskoClipBrowserColumn) {
        arrive(in: column)
        pointer(action, on: id)
    }

    /// A row of this list is about to be dragged, so the batch and the selection a drag reads are this list's.
    func arrive(in column: LuskoClipBrowserColumn) {
        guard column != focusedColumn else { focus = .list; return }
        focused.batch = []
        select(column: column)
        focused.current = nil
    }

    // MARK: For tests and for quit

    /// Waits until every store job asked for so far has run and its answer has been applied.
    func settle() {
        for _ in 0..<7 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            queue.sync { }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
}

extension LuskoClipAddResult {
    init(refusal: LuskoClipAddRefusal) {
        self.init()
        self.refusal = refusal
    }
}
