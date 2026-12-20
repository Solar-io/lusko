// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (docs/lusko/WPR-CLIPBOARD-PANEL.md §0.1, §3.5). One list of the panel: one `NSTableView` over one `LuskoClipColumnPager`. APP-ONLY. This is the
// only file that knows how a card is drawn; the model, the pager and the metrics do not.
//
//   * R0 PROVED THE TABLE: eight `LazyVStack` lists took about 95 ms to update against 24 for one. `heightOfRow` comes from `LuskoClipCardMetrics`, and paging inserts and
//     removes table rows, so nothing stands in for a dropped page. A first visible row that survives an update keeps its place on screen.
//   * CARDS ARE APPKIT CELLS THAT DRAW THEMSELVES, by measurement (`Spike/clip-columns/RESULTS.md`, second table): replacing every row of eight lists takes 25 to 29 ms
//     with a cell's own `draw(_:)`, p95 32, against 37 ms and p95 41 to 71 with a SwiftUI card hosted in the cell. A hover or a selection changes one layer property and
//     draws nothing.
//   * THE LIST WATCHES ITS ONE PAGER. What a pager publishes in one turn lands here as one sync, and the SwiftUI around it is never asked to redraw a row. A sync only
//     redraws a card whose face changed.
//   * A TABLE ROW IS NOT AN ENTRY. `LuskoClipPins.rows` cuts what the list shows into cards, rows of tiles, strip rows and the PINS band, and a key per table row is what
//     the diff compares. A selection or a hover is by row id, so a tile in a grid behaves as a card in a list does.
//   * THE TABLE TAKES NO FIRST RESPONDER, so the search field keeps the keys, and it registers for no dragged types, so a drop goes straight to the SwiftUI targets.
//   * A FEW ROWS ARRIVE AND LEAVE WITH THE TABLE'S OWN ANIMATION OF THE VIEWS IT HAS (R15, `LuskoClipMotion`). No card draws again for it, and a load has none at all.
//
// How a card is drawn is `LuskoClipCards.swift`; a row of tiles is `LuskoClipGridTile.swift`; the band is `LuskoClipPinsBand.swift`.

import AppKit
import Combine
import SwiftUI

struct LuskoClipColumnList: NSViewRepresentable {
    let pager: LuskoClipColumnPager
    let model: LuskoClipBrowserModel
    let state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    /// Only the focused list shows its selection.
    let isFocused: Bool
    /// The first row is the selection when the panel opens, and shows as one only once the person has moved it (`selectionIsVisible`).
    let showsSelection: Bool
    var mode: LuskoClipCardMode = .list
    var showsScroller = false

    func makeCoordinator() -> LuskoClipColumnController {
        LuskoClipColumnController(pager: pager, model: model, state: state, actions: actions, mode: mode, showsScroller: showsScroller)
    }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.scroll }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.update(isFocused: isFocused, showsSelection: showsSelection)
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: LuskoClipColumnController) { coordinator.stop() }
}

// MARK: - The table

final class LuskoClipTableView: NSTableView {
    weak var controller: LuskoClipColumnController?
    private var tracking: NSTrackingArea?

    /// The search field keeps the keys, whatever is clicked.
    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // Active always: the panel never activates Lusko.
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) { controller?.pointerMoved() }
    override func mouseEntered(with event: NSEvent) { controller?.pointerMoved() }
    override func mouseExited(with event: NSEvent) { controller?.pointerLeft() }
}

// MARK: - The scroll edge

/// A list's scroll view. Its rows fade out over the last stretch above the panel's bottom (G19), so a list runs on under the frost and does not stop at a line. A mask and not a colour
/// over the rows, because the ground is whatever is behind the panel; the mask stays still while the rows scroll under it, so it asks no card to draw.
final class LuskoClipListScroll: NSScrollView {
    private let edge = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        edge.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        layer?.mask = edge
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        guard let layer, bounds.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.frame = layer.bounds
        // A layer's unit square starts at its bottom unless the layer is flipped.
        let stretch = min(LuskoClipTheme.listFade / bounds.height, 1)
        let flipped = layer.contentsAreFlipped()
        edge.startPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        edge.endPoint = CGPoint(x: 0.5, y: flipped ? 1 - stretch : stretch)
        CATransaction.commit()
    }
}

// MARK: - One list

@MainActor
final class LuskoClipColumnController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let scroll = LuskoClipListScroll()
    private let table = LuskoClipTableView()
    private let pager: LuskoClipColumnPager
    private let model: LuskoClipBrowserModel
    private let state: LuskoClipWindowState
    private let actions: LuskoClipWindowActions
    private let mode: LuskoClipCardMode

    private var entries: [LuskoClipBrowserEntry] = []
    private var rows: [LuskoClipListRow] = []
    private var keys: [String] = []
    private var heights: [CGFloat] = []
    private var slots = 1
    private var stripSlots = 1
    /// The Settings text size (R13). Every height and tile count below is worked out at this size.
    private var scale = LuskoClipAppearance.textScale()
    private var tokens: [String] = []
    private var cleaning = true
    private var linkRules: URLCleaning.Rules
    private var isFocused = false
    private var showsSelection = false
    private var shownCurrent: String?
    private var shownBatch: Set<String> = []
    private var hoveredID: String?
    private var syncQueued = false
    private var watches: [AnyCancellable] = []
    private var rowLink: LuskoClipRowLink?

    init(pager: LuskoClipColumnPager, model: LuskoClipBrowserModel, state: LuskoClipWindowState, actions: LuskoClipWindowActions, mode: LuskoClipCardMode, showsScroller: Bool) {
        self.pager = pager
        self.model = model
        self.state = state
        self.actions = actions
        self.mode = mode
        linkRules = LuskoClipLinkPaste.currentRules()
        super.init()
        cleaning = LuskoClipDefaults.cleanLinks()
        configureTable(showsScroller: showsScroller)
        watches.append(pager.objectWillChange.sink { [weak self] _ in self?.queueSync() })
        watches.append(model.$viewModes.dropFirst().sink { [weak self] _ in self?.queueSync() })
        watches.append(model.$labelEditing.dropFirst().sink { [weak self] _ in self?.queueSync() })
        watches.append(state.$openings.dropFirst().sink { [weak self] _ in self?.scrollToTop() })
        watches.append(state.$commandHeld.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.redrawVisible() } } })
        // A pinned panel stays open beside Settings, so the text size has to reach it there.
        watches.append(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, LuskoClipAppearance.textScale() != self.scale { self.queueSync() }
            }
        })
        state.pinProbes[pager.column.rawValue] = { [weak self] in self?.pinSpotUnderPointer() ?? .none }
        let link = LuskoClipRowLink(frame: { [weak self] id in self?.screenFrame(of: id) }, openMenu: { [weak self] id in self?.openMenu(for: id) ?? false },
                                readPointer: { [weak self] in self?.pointerMoved() })
        rowLink = link
        state.rowLinks[pager.column.rawValue] = link
        sync()
    }

    func stop() {
        state.pinProbes[pager.column.rawValue] = nil
        // A list that replaced this one has already put its own here.
        if state.rowLinks[pager.column.rawValue] === rowLink { state.rowLinks[pager.column.rawValue] = nil }
        watches = []
        NotificationCenter.default.removeObserver(self)
    }

    private func configureTable(showsScroller: Bool) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("card"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.controller = self
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.intercellSpacing = NSSize(width: 0, height: mode == .compact ? 0 : 8)
        table.selectionHighlightStyle = .none
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.allowsEmptySelection = true
        table.rowSizeStyle = .custom
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.verticalMotionCanBeginDrag = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(pager.column.title)

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = showsScroller
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 24, right: 0)
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }

    func update(isFocused: Bool, showsSelection: Bool) {
        guard isFocused != self.isFocused || showsSelection != self.showsSelection else { return }
        self.isFocused = isFocused
        self.showsSelection = showsSelection
        tellKeysTheGrid()
        syncSelection()
    }

    private var isGrid: Bool { mode == .list && model.viewMode(pager.column) == .grid }

    /// ↑ and ↓ move by a line of tiles in the focused grid.
    private func tellKeysTheGrid() {
        guard isFocused else { return }
        state.gridColumns = isGrid ? slots : 0
        state.gridStrip = isGrid ? stripSlots : 0
    }

    // MARK: Following the pager

    private func queueSync() {
        guard !syncQueued else { return }
        syncQueued = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.sync() } }
    }

    /// Everything the pager published in one turn, in one pass.
    private func sync() {
        syncQueued = false
        tokens = ClipboardHistorySearch.searchTokens(for: model.query)
        cleaning = LuskoClipDefaults.cleanLinks()
        scale = LuskoClipAppearance.textScale()
        let width = Double(scroll.contentView.bounds.width > 1 ? scroll.contentView.bounds.width : 148)
        slots = LuskoClipCardMetrics.tilesPerRow(width: width, scale: scale)
        stripSlots = LuskoClipCardMetrics.stripPerRow(width: width, scale: scale)
        let fresh = pager.shown
        let hasBand = mode == .list && pager.column != .history && pager.pinCount > 0
        let list = LuskoClipPins.rows(shown: fresh, pinsShown: hasBand && pager.pinsOpen ? pager.pinCount : 0, hasBand: hasBand, grid: isGrid, tilesPerRow: slots, stripPerRow: stripSlots)
        let freshKeys = list.map { Self.key($0, in: fresh) }
        let freshHeights = list.map { height($0, in: fresh) }
        if freshKeys == keys {
            let changed = IndexSet(heights.indices.filter { heights[$0] != freshHeights[$0] })
            entries = fresh
            rows = list
            heights = freshHeights
            if !changed.isEmpty { table.noteHeightOfRows(withIndexesChanged: changed) }
        } else {
            replace(entries: fresh, rows: list, keys: freshKeys, heights: freshHeights)
        }
        redrawVisible()
        tellKeysTheGrid()
        syncSelection()
        pointerMoved()
    }

    private static func key(_ row: LuskoClipListRow, in entries: [LuskoClipBrowserEntry]) -> String {
        switch row {
        case .card(let index): return entries[index].row.id
        case .tiles(let indexes): return "tiles " + indexes.map { entries[$0].row.id }.joined(separator: " ")
        case .strip(let indexes): return "strip " + indexes.map { entries[$0].row.id }.joined(separator: " ")
        case .band(let open): return open ? "band open" : "band"
        }
    }

    private func height(_ row: LuskoClipListRow, in entries: [LuskoClipBrowserEntry]) -> CGFloat {
        switch row {
        case .card(let index):
            let entry = entries[index]
            if entry.row.id == model.labelEditing, LuskoClipCardFace.caption(of: entry, proposal: nil) == nil { return CGFloat(LuskoClipCardMetrics.height(entry.row, mode: mode, scale: scale, captioned: true)) }
            return CGFloat(LuskoClipCardMetrics.height(entry, mode: mode, scale: scale, proposal: pager.proposalMarks[entry.row.id]?.name))
        case .tiles: return CGFloat(LuskoClipCardMetrics.tileHeight(scale: scale))
        case .strip: return CGFloat(LuskoClipCardMetrics.stripHeight(scale: scale))
        case .band: return CGFloat(LuskoClipCardMetrics.band)
        }
    }

    /// New rows arrive as insertions and dropped pages leave as removals, so what is on screen is not touched. A list that is mostly new (a search, a scope) is loaded whole.
    private func replace(entries fresh: [LuskoClipBrowserEntry], rows list: [LuskoClipListRow], keys new: [String], heights freshHeights: [CGFloat]) {
        let old = keys
        let kept = Set(new)
        let keep = keptRow(among: kept)
        let survivors = old.reduce(0) { $0 + (kept.contains($1) ? 1 : 0) }
        let heightOf = Dictionary(zip(old, heights), uniquingKeysWith: { first, _ in first })
        entries = fresh
        rows = list
        keys = new
        heights = freshHeights
        if old.isEmpty || new.isEmpty || survivors * 2 < old.count {
            table.reloadData()
        } else {
            var removed = IndexSet()
            var inserted = IndexSet()
            for change in new.difference(from: old) {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
            let onScreen = model.isShown && scroll.window?.isVisible == true
            let arrival = LuskoClipMotion.arrival(rows: inserted.count, atTop: table.visibleRect.minY <= 0.5, onScreen: onScreen, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let departure = LuskoClipMotion.departure(rows: removed.count, onScreen: onScreen)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = arrival == .none ? LuskoClipMotion.rowLeaves : LuskoClipMotion.rowArrives
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: removed, withAnimation: Self.tableMotion(departure)) }
                if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: Self.tableMotion(arrival)) }
                table.endUpdates()
            }
            let resized = IndexSet(new.indices.filter { i in heightOf[new[i]].map { $0 != freshHeights[i] } ?? false })
            if !resized.isEmpty { table.noteHeightOfRows(withIndexesChanged: resized) }
        }
        if let keep { restore(keep) }
    }

    private static func tableMotion(_ effect: LuskoClipMotion.RowEffect) -> NSTableView.AnimationOptions {
        switch effect {
        case .none: return []
        case .fade: return .effectFade
        case .slide: return .slideDown
        }
    }

    /// The first row on screen that stays, and where on screen it is. A list at its top stays at its top, so a new row shows.
    private func keptRow(among kept: Set<String>) -> (key: String, offset: CGFloat)? {
        let visible = table.visibleRect
        guard visible.minY > 0.5, !keys.isEmpty else { return nil }
        let range = table.rows(in: visible)
        for row in range.location..<min(NSMaxRange(range), keys.count) where kept.contains(keys[row]) {
            return (keys[row], table.rect(ofRow: row).minY - visible.minY)
        }
        return nil
    }

    private func restore(_ keep: (key: String, offset: CGFloat)) {
        guard let row = keys.firstIndex(of: keep.key) else { return }
        let clip = scroll.contentView
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: max(0, table.rect(ofRow: row).minY - keep.offset)))
        scroll.reflectScrolledClipView(clip)
    }

    private func redrawVisible() {
        let range = table.rows(in: table.visibleRect)
        guard range.length > 0 else { return }
        for row in range.location..<min(NSMaxRange(range), rows.count) {
            if let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) { configure(view, row: row) }
        }
    }

    private func configure(_ view: NSView, row: Int) {
        switch rows[row] {
        case .card(let index):
            if let cell = view as? LuskoClipCardCell { configure(cell, entry: index, mode: mode) }
        case .tiles(let indexes):
            if let line = view as? LuskoClipTileRow { configure(line, indexes, slots: slots, strip: false) }
        case .strip(let indexes):
            if let line = view as? LuskoClipTileRow { configure(line, indexes, slots: stripSlots, strip: true) }
        case .band(let open):
            if let band = view as? LuskoClipPinsBandView {
                band.isOpen = open
                band.toggle = { [weak self] in
                    guard let self else { return }
                    self.model.togglePins(self.pager.column)
                }
            }
        }
    }

    private func configure(_ line: LuskoClipTileRow, _ indexes: [Int], slots: Int, strip: Bool) {
        line.arrange(count: indexes.count, slots: slots, strip: strip, scale: CGFloat(scale))
        for (cell, index) in zip(line.cells, indexes) { configure(cell, entry: index, mode: strip ? .strip : .grid) }
    }

    private func configure(_ cell: LuskoClipCardCell, entry index: Int, mode: LuskoClipCardMode) {
        let entry = entries[index]
        let id = entry.row.id
        let address = entry.row.column == LuskoClipColumn.link.rawValue ? LuskoClipLinkPaste.shown(row: entry.row, enabled: cleaning, rules: linkRules) : nil
        let face = LuskoClipCardFace.make(entry, firstPath: pager.firstPaths[id], isMissing: pager.missing.contains(id), proposal: pager.proposalMarks[id]?.name, address: address)
        cell.owner = self
        cell.apply(scale: CGFloat(scale))
        cell.show(id: id, face: face, tokens: tokens, mode: mode, number: state.commandHeld && isFocused && index < 9 ? index + 1 : nil,
                  editingLabel: id == model.labelEditing ? (entry.row.pinLabel ?? "") : nil)
        cell.setFill(selected: id == shownCurrent, batched: shownBatch.contains(id), hovered: id == hoveredID)
    }

    private func syncSelection() {
        let current = isFocused && showsSelection ? pager.current : nil
        let batch = pager.batch
        guard current != shownCurrent || batch != shownBatch else { return }
        let moved = current != shownCurrent
        shownCurrent = current
        shownBatch = batch
        redrawVisible()
        if moved, let current, let row = tableRow(of: current) { table.scrollRowToVisible(row) }
    }

    private func tableRow(of id: String) -> Int? {
        guard let index = entries.firstIndex(where: { $0.row.id == id }) else { return nil }
        return rows.firstIndex { row in
            switch row {
            case .card(let at): return at == index
            case .tiles(let at), .strip(let at): return at.contains(index)
            case .band: return false
            }
        }
    }

    // MARK: Pointer

    /// Where the pointer is, read from the window: it moves under a scrolling list without a mouse event. ⌥ is read here too, once the row is known, because a panel that is not key may
    /// never hear the key go down.
    func pointerMoved() {
        guard let window = table.window else { return }
        hover(rowUnderPointer(in: window))
        model.optionChanged(held: LuskoClipHover.optionAlone(NSEvent.modifierFlags))
    }

    private func rowUnderPointer(in window: NSWindow) -> String? {
        let point = table.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard table.visibleRect.contains(point), table.row(at: point) >= 0, let view = table.view(atColumn: 0, row: table.row(at: point), makeIfNecessary: false) else { return nil }
        if let cell = view as? LuskoClipCardCell { return cell.shownID }
        if let line = view as? LuskoClipTileRow { return line.cells.first { !$0.isHidden && $0.frame.contains(line.convert(point, from: table)) }?.shownID }
        return nil
    }

    func pointerLeft() { hover(nil) }

    /// What a drop at the pointer would land on, for dragging a row to pin it, to move a pin (R7) or to move a row of an open collection. The pointer is read from the screen: a drag
    /// session sends no mouse events.
    func pinSpotUnderPointer() -> LuskoClipPinSpot {
        guard let window = table.window else { return .none }
        let point = table.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let at = table.row(at: point)
        // No pins yet means no band: the top of the list takes the first pin.
        if luskoClipFirstPinZone(listMode: mode == .list, column: pager.column, pinCount: pager.pinCount, inCollection: entries.contains { $0.membershipID != nil },
                                 pointerBelowTop: Double(point.y - table.visibleRect.minY), zoneHeight: LuskoClipCardMetrics.band * 2) { return .band }
        guard at >= 0, at < rows.count else { return .none }
        var hit: Int?
        switch rows[at] {
        case .band: return .band
        case .card(let index): hit = index
        case .tiles(let indices), .strip(let indices):
            guard let line = table.view(atColumn: 0, row: at, makeIfNecessary: false) as? LuskoClipTileRow else { return .none }
            let local = line.convert(point, from: table)
            if let id = line.cells.first(where: { !$0.isHidden && $0.frame.contains(local) })?.shownID, let found = indices.first(where: { entries[$0].row.id == id }) { hit = found }
        }
        guard let hit, hit < entries.count else { return .none }
        if entries[hit].membershipID != nil { return .member(entries[hit].row.id) }
        return entries[hit].row.pinnedAt != nil ? .pin(entries[hit].row.id) : .none
    }

    private func hover(_ id: String?) {
        // The model forgets the row when the panel closes, while this list still remembers it: a pointer that rests over the same row has to be reported again.
        guard id != hoveredID || (id != nil && model.hover.over?.id != id) else { return }
        hoveredID = id
        model.pointerOver(id, in: pager.column)
        redrawVisible()
    }

    /// A row's card or tile in the table's coordinates, or nil when it is not in this list.
    private func rowRect(of id: String) -> NSRect? {
        guard let row = tableRow(of: id) else { return nil }
        if let line = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? LuskoClipTileRow, let cell = line.cells.first(where: { $0.shownID == id }) {
            return cell.convert(cell.bounds, to: table)
        }
        return table.rect(ofRow: row)
    }

    /// Where a row is on screen, for the preview card. Scrolled out of the list, it has no place to sit beside.
    private func screenFrame(of id: String) -> NSRect? {
        guard let window = table.window, let rect = rowRect(of: id) else { return nil }
        let shown = rect.intersection(table.visibleRect)
        guard !shown.isEmpty else { return nil }
        return window.convertToScreen(table.convert(shown, to: nil))
    }

    func pointer(_ action: LuskoClipPointerAction, on id: String) {
        model.pointer(action, on: id, in: pager.column)
    }

    func beginDrag(_ id: String) -> LuskoClipDragStart? {
        model.arrive(in: pager.column)
        return actions.beginDrag(forRow: id)
    }

    func batchCount() -> Int { pager.batch.count }

    func imagePath(_ name: String) -> String? { actions.thumbnailURL(forImage: name)?.path }

    func delete(_ id: String) {
        model.prepareAction(on: id, in: pager.column)
        model.perform(.delete)
    }

    func unpin(_ id: String) {
        model.prepareAction(on: id, in: pager.column)
        model.perform(.pin)
    }

    func commitLabel(_ text: String) { model.commitPinLabel(text) }

    // MARK: The list's own end

    @objc private func scrolled() {
        let visible = table.visibleRect
        pager.setListAtTop(visible.minY <= 1, shown: model.isShown)
        let range = table.rows(in: visible)
        if range.length > 0 {
            let margin = isGrid ? 20 / max(slots, 1) : 20
            if NSMaxRange(range) >= rows.count - margin { pager.loadNext() }
            if range.location <= margin { pager.loadPrevious() }
        }
        pointerMoved()
    }

    @objc private func resized() {
        let width = Double(scroll.contentView.bounds.width)
        if LuskoClipCardMetrics.tilesPerRow(width: width, scale: scale) != slots || LuskoClipCardMetrics.stripPerRow(width: width, scale: scale) != stripSlots { queueSync() }
    }

    private func scrollToTop() {
        let clip = scroll.contentView
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: 0))
        scroll.reflectScrolledClipView(clip)
    }

    // MARK: The item menu

    /// The same menu from ⋯, a right-click and ⌘K (G32). `LuskoClipItemMenu` says what is in it, and this is how each thing reads and what it does.
    func menu(for id: String) -> NSMenu? {
        guard let entry = entries.first(where: { $0.row.id == id }) else { return nil }
        let facts = LuskoClipItemMenu.Facts(row: entry.row, inCollection: entry.membershipID != nil, batchCount: pager.batch.contains(id) ? pager.batch.count : 1, aiOffered: state.aiOffered,
                                            aiNever: state.aiOffered && entry.row.kind == .text && model.aiNever(id), proposal: pager.proposalMarks[id], cleaning: cleaning,
                                            colorFormats: LuskoClipColorFormats.enabled())
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The page's menu is the system's own, dark over the frost.
        menu.appearance = NSAppearance(named: .darkAqua)
        for item in LuskoClipItemMenu.entries(facts) { add(item, to: menu, row: id) }
        return menu
    }

    private func add(_ entry: LuskoClipItemMenu.Entry, to menu: NSMenu, row id: String) {
        let model = self.model
        let actions = self.actions
        let column = pager.column
        let act: (LuskoClipCommand) -> () -> Void = { command in
            { model.prepareAction(on: id, in: column); model.perform(command) }
        }
        switch entry {
        case .separator:
            menu.addItem(.separator())
        case .paste:
            menu.addAction(LuskoClipStrings.paste, symbol: "doc.on.clipboard", key: "\r", act(.activate(plain: false)))
        case .pasteBatch(let count):
            menu.addAction(LuskoClipStrings.pasteSelection(count), symbol: "doc.on.clipboard", key: "\r", act(.activate(plain: false)))
        case .pastePlain:
            menu.addAction(LuskoClipStrings.menuPastePlain, symbol: "textformat", key: "\r", mods: .option, act(.activate(plain: true)))
        case .pasteOriginal:
            menu.addAction(LuskoClipStrings.menuPasteOriginal, symbol: "link", key: "\r", mods: .option, act(.activate(plain: true)))
        case .copy:
            menu.addAction(LuskoClipStrings.copy, symbol: "doc.on.doc", key: "\r", mods: .shift, act(.copyOnly))
        case .preview:
            menu.addAction(LuskoClipStrings.preview, symbol: "eye", key: " ") { model.openCard(on: id, in: column) }
        case .acceptProposal(let proposal, let name):
            menu.addAction(LuskoClipStrings.menuAcceptProposal(name), symbol: "checkmark") { actions.answerProposal(proposal, accept: true) }
        case .dismissProposal(let proposal):
            menu.addAction(LuskoClipStrings.menuDismissProposal, symbol: "xmark") { actions.answerProposal(proposal, accept: false) }
        case .pin:
            menu.addAction(LuskoClipStrings.pin, symbol: "pin", key: "p", mods: .option, act(.pin))
        case .unpin:
            menu.addAction(LuskoClipStrings.unpin, symbol: "pin.slash", key: "p", mods: .option, act(.pin))
        case .addLabel, .editLabel:
            menu.addAction(entry == .addLabel ? LuskoClipStrings.addLabel : LuskoClipStrings.editLabel, symbol: "tag", key: "l", mods: [.command, .option]) {
                model.prepareAction(on: id, in: column)
                model.beginPinLabel(id)
            }
        case .addToCollection:
            menu.addAction(LuskoClipStrings.menuAddToCollection, symbol: "folder.badge.plus", key: "s", mods: .command, act(.fileSelection))
        case .moveToColumn:
            let move = NSMenu()
            move.autoenablesItems = false
            move.appearance = menu.appearance
            move.addAction(LuskoClipStrings.columnAutomatic) { model.prepareAction(on: id, in: column); model.move(toColumn: .history) }
            for target in LuskoClipBrowserColumn.allCases where target != .history {
                move.addAction(target.title) { model.prepareAction(on: id, in: column); model.move(toColumn: target) }
            }
            let item = NSMenuItem(title: LuskoClipStrings.menuMoveToColumn, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: nil)
            item.submenu = move
            menu.addItem(item)
        case .pasteColor(let index, let family, let text):
            menu.addAction(LuskoClipStrings.menuPasteColor(family.label, text), symbol: index == 0 ? "paintpalette" : nil, key: LuskoClipColorFormats.shortcut(at: index) ?? "", mods: .command) {
                model.prepareAction(on: id, in: column)
                model.paste(text: text, row: id)
            }
        case .customizeFormats:
            menu.addAction(LuskoClipStrings.menuCustomizeFormats, symbol: "slider.horizontal.3") { NotificationCenter.default.post(name: LuskoClipColorFormats.customizeRequested, object: nil) }
        case .treatAsText:
            menu.addAction(LuskoClipStrings.treatAsText, symbol: "text.alignleft") { model.prepareAction(on: id, in: column); model.move(toColumn: .text) }
        case .edit:
            menu.addAction(LuskoClipStrings.editItem, symbol: "pencil", key: "e", mods: .command, act(.edit))
        case .suggest:
            menu.addAction(LuskoClipStrings.menuSuggest, symbol: "lightbulb") { model.prepareAction(on: id, in: column); actions.suggest(rows: model.selectionIDs) }
        case .neverSendToAI(let on):
            menu.addAction(LuskoClipStrings.menuNeverSendToAI, symbol: "hand.raised", checked: on) { model.setAINever(id, !on) }
        case .delete:
            menu.addAction(LuskoClipStrings.delete, symbol: "trash", key: "\u{8}", mods: .option, act(.delete))
        case .removeFromCollection:
            menu.addAction(LuskoClipStrings.menuRemoveFromCollection, symbol: "trash", key: "\u{8}", mods: .option, act(.delete))
        }
    }

    /// ⌘K, on the highlighted row. It opens where ⋯ would, so it reads as the same menu.
    private func openMenu(for id: String) -> Bool {
        guard let row = tableRow(of: id), let menu = menu(for: id) else { return false }
        table.scrollRowToVisible(row)
        guard let rect = rowRect(of: id) else { return false }
        return menu.popUp(positioning: nil, at: NSPoint(x: rect.maxX - 38, y: rect.minY + 22), in: table)
    }

    // MARK: NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { row < heights.count ? heights[row] : 50 }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view: NSView
        switch rows[row] {
        case .card:
            view = tableView.makeView(withIdentifier: LuskoClipCardCell.identifier, owner: nil) ?? LuskoClipCardCell()
            view.identifier = LuskoClipCardCell.identifier
        case .tiles, .strip:
            view = tableView.makeView(withIdentifier: LuskoClipTileRow.identifier, owner: nil) ?? LuskoClipTileRow()
            view.identifier = LuskoClipTileRow.identifier
        case .band:
            view = tableView.makeView(withIdentifier: LuskoClipPinsBandView.identifier, owner: nil) ?? LuskoClipPinsBandView()
            view.identifier = LuskoClipPinsBandView.identifier
        }
        configure(view, row: row)
        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
}

/// A menu item that runs a closure. The item keeps it alive, because a menu item's target is weak.
final class LuskoClipMenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

extension NSMenu {
    /// `key` only names the chord beside the title: the chord itself is the panel's, and a menu that is up simply answers it too.
    func addAction(_ title: String, symbol: String? = nil, key: String = "", mods: NSEvent.ModifierFlags = [], checked: Bool = false, _ run: @escaping () -> Void) {
        let action = LuskoClipMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(LuskoClipMenuAction.fire), keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = action
        item.representedObject = action
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.state = checked ? .on : .off
        addItem(item)
    }
}
