// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.10, gaps file §3.1, §3.2, S9). The Collections column: last on the right, always there in Column View,
// so a drag from any list reaches it without crossing the list it came from. A click scopes the whole panel to a collection and a chip in the band takes it back; a row
// takes drops from any column and from other apps. "Ready to review" is its top row, only while something waits. APP-ONLY. It observes the shell
// and no pager: what it shows is the model's `collections`, and it never reads rows.

import SwiftUI

struct LuskoClipCollectionsColumn: View {
    @ObservedObject var model: LuskoClipBrowserModel
    @ObservedObject var state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    /// Tab View and the keyboard in Compact show the rows alone, under a title of their own.
    var showsHeader = true
    /// The review page needs this much room.
    var panelWidth: CGFloat = .infinity
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader { header }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if model.reviewCount > 0 {
                        LuskoClipCollectionLabel(title: LuskoClipStrings.readyToReview, symbol: "tray", count: nil, tag: model.reviewCount, selected: model.source == .review,
                                                 highlighted: isHighlighted(.review), targeted: false, excluded: false)
                            .onTapGesture { openReview() }
                    }
                    if model.collections.isEmpty {
                        Text(LuskoClipStrings.noCollections)
                            .font(.system(size: 12))
                            .foregroundStyle(LuskoClipTheme.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                    }
                    ForEach(model.collections, id: \.id) { collection in
                        LuskoClipCollectionRowView(collection: collection, model: model, state: state, actions: actions, highlighted: isHighlighted(.collection(collection.id)))
                    }
                }
                .padding(.horizontal, LuskoClipTheme.columnSide)
                .padding(.bottom, 24)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func isHighlighted(_ source: LuskoClipSource) -> Bool {
        model.focus == .sidebar && model.sidebar.indices.contains(model.sidebarHighlight) && model.sidebar[model.sidebarHighlight] == source
    }

    private func openReview() {
        if panelWidth < LuskoClipPanelLayout.compactBelow { actions.widenPanel(to: CGFloat(LuskoClipPanelLayout.compactBelow)) }
        model.select(source: model.source == .review ? .history : .review)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(LuskoClipStrings.collectionsHeading)
                .font(.system(size: 13 * LuskoClipAppearance.textScale(raw: textScale), weight: .bold))
                .foregroundStyle(LuskoClipTheme.tertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Menu {
                Button(LuskoClipStrings.newCollection) { model.beginNewCollection() }
                if case .collection = model.source {
                    Button(LuskoClipStrings.newSnippet) { model.beginNewSnippet() }
                }
                Button(LuskoClipStrings.addItems) { model.addItems() }
            } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 24, height: 24)
            .foregroundStyle(LuskoClipTheme.secondary)
            .help(LuskoClipStrings.addMenu)
            .accessibilityLabel(LuskoClipStrings.addMenu)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.top, 4)
        .frame(height: LuskoClipTheme.columnHeaderHeight)
        .background { LuskoClipDragRegion() }
    }
}

/// One row of the column.
private struct LuskoClipCollectionLabel: View {
    let title: String
    let symbol: String
    let count: Int?
    let tag: Int?
    let selected: Bool
    let highlighted: Bool
    let targeted: Bool
    let excluded: Bool
    @State private var hovered = false
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0

    private var scale: CGFloat { CGFloat(LuskoClipAppearance.textScale(raw: textScale)) }

    private var fill: Color {
        if targeted { return Color.accentColor.opacity(0.32) }
        if selected { return LuskoClipTheme.panelSelection }
        if highlighted { return LuskoClipTheme.panelWell }
        return hovered ? LuskoClipTheme.panelHover : .clear
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(targeted ? Color.accentColor : LuskoClipTheme.secondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundStyle(LuskoClipTheme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            if excluded {
                Image(systemName: "eye.slash")
                    .font(.system(size: 10))
                    .foregroundStyle(LuskoClipTheme.secondary)
                    .help(LuskoClipStrings.keepOutOfAI)
            }
            if let tag {
                LuskoClipTag(text: tag.formatted(), tone: .accent)
            } else if let count, count > 0 {
                Text(count.formatted())
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(LuskoClipTheme.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32 * scale)
        .background(fill, in: RoundedRectangle(cornerRadius: LuskoClipTheme.panelRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: LuskoClipTheme.panelRadius, style: .continuous)
                .strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: LuskoClipMotion.hover), value: hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A collection: scopes the panel, takes drops, drags to reorder, and carries its own menu.
private struct LuskoClipCollectionRowView: View {
    let collection: LuskoClipCollection
    @ObservedObject var model: LuskoClipBrowserModel
    @ObservedObject var state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    let highlighted: Bool

    private var isOpen: Bool { model.source == .collection(collection.id) }

    private var targeted: Binding<Bool> {
        Binding(get: { state.collectionTarget == collection.id },
                set: { over in
                    if over { state.collectionTarget = collection.id } else if state.collectionTarget == collection.id { state.collectionTarget = nil }
                })
    }

    var body: some View {
        // A tap, not a Button: a Button can keep the drag that reorders collections from starting.
        LuskoClipCollectionLabel(title: collection.name, symbol: "folder", count: collection.itemCount, tag: nil, selected: isOpen, highlighted: highlighted,
                                 targeted: targeted.wrappedValue, excluded: collection.aiExcluded)
            .onTapGesture { model.select(source: isOpen ? .history : .collection(collection.id)) }
            .onDrag {
                actions.beginDragging(collection: collection.id)
                return NSItemProvider(object: collection.id as NSString)
            }
            .onDrop(of: [.item], isTargeted: targeted) { providers in actions.dropOnCollection(collection.id, providers: providers) }
            .contextMenu {
                Button(LuskoClipStrings.renameCollection) { model.beginRenameCollection(collection.id) }
                if state.aiOffered {
                    Button(LuskoClipStrings.collectionHint) { model.beginCollectionHint(collection.id) }
                    Toggle(LuskoClipStrings.keepOutOfAI, isOn: Binding(get: { collection.aiExcluded }, set: { model.setCollectionAIExcluded(collection.id, $0) }))
                }
                Divider()
                Button(LuskoClipStrings.deleteCollection, role: .destructive) { model.requestDeleteCollection(collection.id) }
            }
    }
}
