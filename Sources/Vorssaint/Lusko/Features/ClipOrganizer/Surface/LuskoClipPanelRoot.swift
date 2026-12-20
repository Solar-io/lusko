// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.1, gaps file §4). The panel: a large empty search band over everything you recently copied, sorted by
// what it is, on a frost that lets the desktop through. APP-ONLY. `LuskoClipPanelLayout` says which of the three arrangements a width gets, the model does everything,
// and this draws the answer.
//
//   * THIS VIEW OBSERVES THE SHELL AND NEVER A LIST'S ROWS. Each column's rows belong to `LuskoClipColumnList`, which watches its one pager, so a keystroke in the search
//     field redraws the band and no card.
//   * NOTHING OPAQUE SITS ON THE FROST. No ground, no raised cards, no column fills but History's darker step. Only what crosses moving rows is solid: the hint pill,
//     the batch bar, the forms and questions.
//   * A COLUMN FADES IN AND OUT AND THE OTHERS GLIDE TO THEIR NEW WIDTHS (§4.6, G66). The glide resizes every list, so it is for an event, not a load: a drag of the panel's edge
//     moves them itself and Reduce Motion keeps only the fade.

import AppKit
import SwiftUI

/// What the panel hosts: nothing until it first opens over an open store.
struct LuskoClipWindowRoot: View {
    var model: LuskoClipBrowserModel?
    var review: LuskoClipReviewQueue?
    var state: LuskoClipWindowState
    var actions: LuskoClipWindowActions

    var body: some View {
        if let model, let review {
            LuskoClipPanelRoot(model: model, review: review, state: state, actions: actions)
        } else {
            LuskoClipEmptyLine(text: LuskoClipStrings.storeOpening)
        }
    }
}

/// What the open place is called, for drops and empty lines.
enum LuskoClipPlaceName {
    static func of(_ model: LuskoClipBrowserModel) -> String {
        switch model.source {
        case .history: return LuskoClipStrings.sidebarHistory
        case .review: return LuskoClipStrings.readyToReview
        case .collection(let id): return model.collections.first { $0.id == id }?.name ?? LuskoClipStrings.collectionsHeading
        }
    }
}

struct LuskoClipPanelRoot: View {
    @ObservedObject var model: LuskoClipBrowserModel
    @ObservedObject var review: LuskoClipReviewQueue
    @ObservedObject var state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    @FocusState private var searchFocused: Bool
    @AppStorage(LuskoClipAppearance.viewLockKey) private var viewLock = LuskoClipViewLock.automatic.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let layout = LuskoClipPanelLayout.make(width: Double(geometry.size.width), present: model.visibleColumns, lock: LuskoClipAppearance.viewLock(raw: viewLock), historyShown: model.historyShown)
            panel(layout, width: geometry.size.width)
                .onAppear { model.layoutChanged(layout) }
                .onChange(of: layout) { old, new in
                    model.layoutChanged(new)
                    if Self.name(of: old) != Self.name(of: new) { model.announce(Self.name(of: new)) }
                }
                .onChange(of: geometry.size.width) { _, _ in model.panelResized() }
        }
        // Nothing here has a ground, and a drop target only answers where something is drawn. The shape makes the whole panel one, over the AppKit lists as well.
        .contentShape(Rectangle())
        .onDrop(of: [.item], isTargeted: $state.dropTargeted) { providers in actions.dropOnWindow(providers) }
        .onAppear { searchFocused = true }
        .onChange(of: model.picker == nil && model.editor == nil && model.labelEditing == nil) { _, free in if free { searchFocused = true } }
        // A label is typed in an AppKit field, and SwiftUI would hand the keys straight back to the search if it still thought that was focused.
        .onChange(of: model.labelEditing) { _, editing in if editing != nil { searchFocused = false } }
        .onChange(of: state.openings) { _, _ in
            searchFocused = true
        }
        .onChange(of: model.source) { _, source in
            // The review page has no search field, so the cursor goes back to it on the way out.
            if source == .review { review.reload() } else { searchFocused = true }
        }
        .onChange(of: review.total) { _, total in
            // The last item answered: there is nothing left on this page to look at.
            if total == 0, model.source == .review { model.select(source: .history) }
        }
    }

    private static func isColumnView(_ layout: LuskoClipPanelLayout) -> Bool {
        if case .columns = layout { return true }
        return false
    }

    private static func name(of layout: LuskoClipPanelLayout) -> String {
        switch layout {
        case .columns: return LuskoClipStrings.viewColumns
        case .tabs: return LuskoClipStrings.viewTabs
        case .compact: return LuskoClipStrings.viewCompact
        }
    }

    private func panel(_ layout: LuskoClipPanelLayout, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            LuskoClipSearchBand(model: model, state: state, actions: actions, compact: layout == .compact, columnView: Self.isColumnView(layout), searchFocused: $searchFocused)
            LuskoClipBanners(state: state, actions: actions)
            content(layout, width: width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .trailing) { calledCollections(layout) }
        .overlay(alignment: .bottom) {
            LuskoClipPanelFloat(pager: model.focused, model: model, state: state)
                .padding(.bottom, 12)
                .padding(.horizontal, 16)
        }
        .overlay {
            if state.dropTargeted, !state.draggingInside { LuskoClipDropHighlight(radius: 22).transition(.opacity) }
        }
        .animation(.easeOut(duration: LuskoClipMotion.hover), value: state.dropTargeted)
        .overlay { LuskoClipWindowLayers(model: model) }
    }

    @ViewBuilder
    private func content(_ layout: LuskoClipPanelLayout, width: CGFloat) -> some View {
        if model.source == .review {
            LuskoClipReviewPage(queue: review)
        } else {
            switch layout {
            case .columns(let visible, let historyFolded): columns(visible, historyFolded: historyFolded)
            case .tabs: tabs(width: width)
            case .compact: compactList(width: width)
            }
        }
    }

    // MARK: Column View

    private func columns(_ visible: [LuskoClipBrowserColumn], historyFolded: Bool) -> some View {
        HStack(spacing: 0) {
            if visible.isEmpty {
                emptyLine.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.rawValue) { index, column in
                    LuskoClipColumnView(column: column, model: model, state: state, actions: actions, isFirst: index == 0, historyFolded: historyFolded,
                                        isFocused: model.focus == .list && model.focusedColumn == column, showsSelection: model.selectionIsVisible, scoped: model.source != .history,
                                        searching: model.isSearching, viewMode: model.viewMode(column))
                        .transition(Self.columnFade)
                    columnRule
                        .transition(Self.columnFade)
                }
            }
            LuskoClipCollectionsColumn(model: model, state: state, actions: actions)
                .frame(width: CGFloat(LuskoClipPanelLayout.collectionsWidth))
        }
        .animation(columnsGlide ? .easeOut(duration: LuskoClipMotion.column) : nil, value: visible)
        .overlay(alignment: .top) { noResults }
    }

    private static let columnFade = AnyTransition.opacity.animation(.easeOut(duration: LuskoClipMotion.column))
    /// A held mouse button means the panel's edge is being dragged, and the lists are already following it.
    private var columnsGlide: Bool { !reduceMotion && NSEvent.pressedMouseButtons == 0 }

    private var columnRule: some View {
        Rectangle().fill(LuskoClipTheme.panelRule).frame(width: 1)
    }

    // MARK: Tab View

    private func tabs(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            LuskoClipTabBar(model: model)
            if model.focus == .sidebar {
                LuskoClipCollectionsColumn(model: model, state: state, actions: actions, showsHeader: false, panelWidth: width)
            } else if model.onScreenColumns.isEmpty {
                emptyLine.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(model.focusedColumn, mode: .list)
                    .overlay(alignment: .top) { noResults }
            }
        }
    }

    // MARK: Compact View

    @ViewBuilder
    private func compactList(width: CGFloat) -> some View {
        if model.focus == .sidebar {
            LuskoClipCollectionsColumn(model: model, state: state, actions: actions, showsHeader: false, panelWidth: width)
        } else if model.visibleColumns.isEmpty {
            emptyLine.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            list(.history, mode: .compact)
                .overlay(alignment: .top) { noResults }
        }
    }

    private func list(_ column: LuskoClipBrowserColumn, mode: LuskoClipCardMode) -> some View {
        LuskoClipColumnList(pager: model.pager(for: column), model: model, state: state, actions: actions, isFocused: model.focus == .list, showsSelection: model.selectionIsVisible,
                            mode: mode, showsScroller: true)
            .id(column.rawValue)
            .padding(.horizontal, mode == .compact ? 4 : LuskoClipTheme.columnSide)
            .padding(.top, mode == .compact ? 4 : 0)
    }

    // MARK: States

    private var emptyLine: some View {
        Group {
            if model.hasLoaded {
                LuskoClipEmptyLine(text: model.source == .history ? LuskoClipStrings.emptyPanel : LuskoClipStrings.emptyCollection(LuskoClipPlaceName.of(model)))
            }
        }
    }

    /// Columns stay in place, empty and silent. One plain line, only when every one of them is.
    @ViewBuilder
    private var noResults: some View {
        if model.hasLoaded, model.isSearching, model.shownColumns.isEmpty {
            Text(LuskoClipStrings.nothingMatches)
                .font(.system(size: 13))
                .foregroundStyle(LuskoClipTheme.secondary)
                .padding(.top, 72)
                .allowsHitTesting(false)
        }
    }

    /// In Tab and Compact View the Collections column is not on screen, so a drag brings it up: a collection is always within reach of a drop (§3.10).
    @ViewBuilder
    private func calledCollections(_ layout: LuskoClipPanelLayout) -> some View {
        if state.dropTargeted, model.focus != .sidebar {
            switch layout {
            case .columns: EmptyView()
            default:
                LuskoClipCollectionsColumn(model: model, state: state, actions: actions)
                    .frame(width: CGFloat(LuskoClipPanelLayout.collectionsWidth))
                    .background(LuskoClipTheme.panelSolid)
                    .padding(.top, layout == .compact ? LuskoClipTheme.compactBandHeight : LuskoClipTheme.bandHeight)
            }
        }
    }
}

// MARK: - A column

/// A header over one list. The model is not observed here: the root passes what changed, and the rows are the list's own.
private struct LuskoClipColumnView: View {
    let column: LuskoClipBrowserColumn
    let model: LuskoClipBrowserModel
    let state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    let isFirst: Bool
    let historyFolded: Bool
    let isFocused: Bool
    let showsSelection: Bool
    let scoped: Bool
    let searching: Bool
    let viewMode: LuskoClipViewMode
    @State private var hovered = false
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0

    /// The first column holds History's glyph: to hide it there, and to bring it back from the column that took its place.
    private var showsHistoryGlyph: Bool { column == .history || (isFirst && historyFolded) }
    private var title: String { column == .history && scoped ? LuskoClipStrings.columnAll : column.title }

    var body: some View {
        VStack(spacing: 0) {
            header
            LuskoClipColumnList(pager: model.pager(for: column), model: model, state: state, actions: actions, isFocused: isFocused, showsSelection: showsSelection)
                .padding(.horizontal, LuskoClipTheme.columnSide)
                // A row of this window dropped on a pin or on the band pins it or moves it (R7). Anything else goes where the window sends it, and the highlight the window
                // draws for a drag over it is kept, because this target is under that one.
                .onDrop(of: [.item], isTargeted: Binding(get: { state.dropTargeted }, set: { state.dropTargeted = $0 })) { providers in
                    if state.draggingInside, let spot = state.pinProbes[column.rawValue]?(), spot != .none, actions.dropOnPins(column: column, spot: spot) { return true }
                    return actions.dropOnWindow(providers)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(column == .history ? LuskoClipTheme.historyTint : Color.clear)
        .onHover { hovered = $0 }
    }

    private var header: some View {
        HStack(spacing: 7) {
            if showsHistoryGlyph {
                let hiding = column == .history
                Button { model.toggleHistory(showing: hiding) } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(LuskoClipTheme.tertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(hiding ? LuskoClipStrings.hideHistory : LuskoClipStrings.showHistory)
                .accessibilityLabel(hiding ? LuskoClipStrings.hideHistory : LuskoClipStrings.showHistory)
            }
            Text(title)
                .font(.system(size: 13 * LuskoClipAppearance.textScale(raw: textScale), weight: .bold))
                .foregroundStyle(LuskoClipTheme.tertiary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // A filtered list shows a part of what a Clear deletes, so it is offered only over the whole list (`clearableColumn`). History's is the store's own Clear.
            if hovered, !scoped, !searching {
                Button(LuskoClipStrings.clearColumn) { model.requestClear(column: column) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LuskoClipTheme.secondary)
                    .help(LuskoClipStrings.clearColumnHelp(title))
                    .accessibilityLabel(LuskoClipStrings.clearColumnHelp(title))
                    .transition(.opacity)
            }
            if LuskoClipViewMode.switchable(column) { LuskoClipViewToggle(mode: viewMode) { model.toggleViewMode(column) } }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.top, 4)
        .frame(height: LuskoClipTheme.columnHeaderHeight)
        .background { LuskoClipDragRegion() }
        .animation(.easeOut(duration: LuskoClipMotion.hover), value: hovered)
    }
}

/// List or grid: the glyph shows what a click gives, as on the page.
struct LuskoClipViewToggle: View {
    let mode: LuskoClipViewMode
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: mode == .grid ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(LuskoClipTheme.tertiary)
                .frame(width: 24, height: 24)
                .background(hovered ? LuskoClipTheme.panelWell : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
                .animation(.easeOut(duration: LuskoClipMotion.hover), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(mode == .grid ? LuskoClipStrings.showAsList : LuskoClipStrings.showAsGrid)
        .accessibilityLabel(mode == .grid ? LuskoClipStrings.showAsList : LuskoClipStrings.showAsGrid)
    }
}

// MARK: - What floats at the bottom

/// The batch bar while a batch exists, otherwise the hint. It observes the focused list, because the shell does not publish that list's batch.
struct LuskoClipPanelFloat: View {
    @ObservedObject var pager: LuskoClipColumnPager
    let model: LuskoClipBrowserModel
    let state: LuskoClipWindowState

    var body: some View {
        Group {
            if pager.batch.isEmpty {
                LuskoClipHint(model: model, state: state)
            } else {
                LuskoClipBatchBar(pager: pager, model: model).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: LuskoClipMotion.hover), value: pager.batch.isEmpty)
    }
}
