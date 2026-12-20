// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R5 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.1, gaps file §4.2, G09, G10). The search band: the hero of the panel, a large flat field with nothing
// around it but a hairline, a scope chip when a collection is open, and the pin and the ⋯ at the right. APP-ONLY. Everything it does is the model's.
//
// The field is only as wide as what it holds. The rest of the band is `LuskoClipDragRegion`, so the panel moves by its band without the field taking the press.
// The pin shows when it is on or the band is hovered, as on the page; in Compact the ⋯ follows it, so at rest Compact is only a field.
//
// ⋯ is the system's own menu, the row's menu's twin: `LuskoClipPanelMenu` says what is in it (R12), and it pops from AppKit so each line can carry its chord beside it. A chord here only
// names the key, which is the panel's own: `LuskoClipKeys` takes it before any menu sees it.

import AppKit
import SwiftUI

struct LuskoClipSearchBand: View {
    @ObservedObject var model: LuskoClipBrowserModel
    @ObservedObject var state: LuskoClipWindowState
    let actions: LuskoClipWindowActions
    let compact: Bool
    /// Hide and Show History are Column View's.
    let columnView: Bool
    var searchFocused: FocusState<Bool>.Binding
    @AppStorage(LuskoClipPanelController.keepOpenKey) private var keepOpen = false
    @AppStorage(LuskoClipAppearance.textScaleKey) private var textScale = 1.0
    @State private var hovered = false
    @State private var moreAnchor = LuskoClipMenuAnchor()

    private var scale: CGFloat { CGFloat(LuskoClipAppearance.textScale(raw: textScale)) }
    private var fontSize: CGFloat { (compact ? 15 : 26) * scale }
    private var glyphSize: CGFloat { (compact ? 13 : 21) * scale }

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: glyphSize, weight: .regular))
                .foregroundStyle(LuskoClipTheme.secondary)
                .accessibilityHidden(true)
            if let name = scopeName { chip(name) }
            if model.source != .review { field }
            Spacer(minLength: 8)
            if !model.queryText.isEmpty, model.source != .review { clearButton }
            if keepOpen || (hovered && !compact) { pinButton }
            if !compact || hovered { moreButton }
        }
        .padding(.leading, compact ? 12 : 18)
        .padding(.trailing, compact ? 12 : 16)
        .frame(height: compact ? LuskoClipTheme.compactBandHeight : LuskoClipTheme.bandHeight)
        .background { LuskoClipDragRegion() }
        .overlay(alignment: .bottom) {
            Rectangle().fill(LuskoClipTheme.panelRule).frame(height: 1).padding(.horizontal, compact ? 8 : 16)
        }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: LuskoClipMotion.hover), value: hovered)
    }

    private var scopeName: String? {
        model.source == .history ? nil : LuskoClipPlaceName.of(model)
    }

    // MARK: The field

    /// A hidden copy of the text sets the width, so the field grows with what is typed and leaves the rest of the band to the drag region.
    private var field: some View {
        Text(model.queryText.isEmpty ? LuskoClipStrings.searchPlaceholder : model.queryText + "  ")
            .font(.system(size: fontSize, weight: .medium))
            .tracking(compact ? 0 : -0.4)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .frame(minWidth: compact ? 80 : 120, alignment: .leading)
            .overlay(alignment: .leading) {
                ZStack(alignment: .leading) {
                    if model.queryText.isEmpty {
                        Text(LuskoClipStrings.searchPlaceholder)
                            .font(.system(size: fontSize, weight: .medium))
                            .tracking(compact ? 0 : -0.4)
                            .foregroundStyle(LuskoClipTheme.secondary)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: Binding(get: { model.queryText }, set: { model.setQuery($0) }))
                        .textFieldStyle(.plain)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(LuskoClipTheme.ink)
                        .tint(Color.accentColor)
                        .focused(searchFocused)
                        .accessibilityLabel(LuskoClipStrings.searchPlaceholder)
                }
            }
    }

    private var clearButton: some View {
        Button { model.setQuery("") } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: compact ? 12 : 16))
                .foregroundStyle(LuskoClipTheme.secondary)
        }
        .buttonStyle(.plain)
        .help(LuskoClipStrings.clearSearch)
        .accessibilityLabel(LuskoClipStrings.clearSearch)
    }

    // MARK: The chip

    private func chip(_ name: String) -> some View {
        HStack(spacing: 5) {
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(LuskoClipTheme.ink)
                .lineLimit(1)
            Button { model.select(source: .history) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(LuskoClipTheme.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(LuskoClipStrings.clearScope(name))
            .accessibilityLabel(LuskoClipStrings.clearScope(name))
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .frame(height: compact ? 22 : 26)
        .background(LuskoClipTheme.panelWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize()
    }

    // MARK: The right side

    private var pinButton: some View {
        Button { keepOpen.toggle() } label: {
            Image(systemName: keepOpen ? "pin.fill" : "pin")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(keepOpen ? LuskoClipTheme.ink : LuskoClipTheme.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(keepOpen ? LuskoClipStrings.letPanelClose : LuskoClipStrings.keepPanelOpen)
        .accessibilityLabel(keepOpen ? LuskoClipStrings.letPanelClose : LuskoClipStrings.keepPanelOpen)
    }

    private var moreButton: some View {
        Button(action: showMore) {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: compact ? 14 : 20, weight: .regular))
                .foregroundStyle(LuskoClipTheme.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(LuskoClipMenuAnchorView(anchor: moreAnchor))
        .help(LuskoClipStrings.moreActions)
        .accessibilityLabel(LuskoClipStrings.moreActions)
    }

    // MARK: ⋯

    private var moreFacts: LuskoClipPanelMenu.Facts {
        var collectionOpen = false
        if case .collection = model.source { collectionOpen = true }
        return LuskoClipPanelMenu.Facts(collectionOpen: collectionOpen, aiOffered: state.aiOffered, aiRunning: state.aiRunning, keepOpen: keepOpen,
                                        historyShowing: columnView && model.visibleColumns.contains(.history) ? model.onScreenColumns.contains(.history) : nil,
                                        clearable: model.clearableColumn == .history ? nil : model.clearableColumn)
    }

    /// Hangs from the button, with its right edge on the button's, because the button sits at the panel's right.
    private func showMore() {
        guard let anchor = moreAnchor.view else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The page's menu is the system's own, dark over the frost.
        menu.appearance = NSAppearance(named: .darkAqua)
        for entry in LuskoClipPanelMenu.entries(moreFacts) { add(entry, to: menu) }
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.maxX - menu.size.width, y: -6), in: anchor)
    }

    private func add(_ entry: LuskoClipPanelMenu.Entry, to menu: NSMenu) {
        let model = self.model
        let actions = self.actions
        let delete = "\u{8}"
        switch entry {
        case .separator:
            menu.addItem(.separator())
        case .organizeRecent(let running):
            menu.addAction(LuskoClipStrings.menuOrganizeRecent, symbol: "lightbulb") { actions.suggest(rows: nil) }
            menu.items.last?.isEnabled = !running
        case .addItems:
            menu.addAction(LuskoClipStrings.menuAddItems, symbol: "plus", key: "o", mods: .command) { model.perform(.addItems) }
        case .newSnippet:
            menu.addAction(LuskoClipStrings.menuNewSnippet, symbol: "text.badge.plus", key: "n", mods: .command) { model.perform(.newSnippet) }
        case .newCollection:
            menu.addAction(LuskoClipStrings.menuNewCollection, symbol: "folder.badge.plus") { model.beginNewCollection() }
        case .keepOpen(let on):
            menu.addAction(LuskoClipStrings.menuKeepPanelOpen, symbol: "pin", key: "p", mods: [.command, .option], checked: on) {
                UserDefaults.standard.set(!on, forKey: LuskoClipPanelController.keepOpenKey)
            }
        case .toggleHistory(let showing):
            menu.addAction(showing ? LuskoClipStrings.hideHistory : LuskoClipStrings.showHistory, symbol: "sidebar.left", key: "h", mods: [.command, .option]) { model.perform(.toggleHistoryColumn) }
        case .clearColumn(let column):
            menu.addAction(LuskoClipStrings.menuClearColumn(column.title), symbol: "trash", key: delete, mods: [.option, .shift]) { model.perform(.clearColumn) }
        case .clearHistory:
            menu.addAction(LuskoClipStrings.menuClearHistory, symbol: "trash", key: delete, mods: [.option, .command]) { model.perform(.clear) }
        case .shortcuts:
            menu.addItem(shortcutsItem(in: menu))
        case .settings:
            menu.addAction(LuskoClipStrings.menuSettings, symbol: "gearshape") { actions.openOrganizerSettings() }
        case .close:
            menu.addAction(LuskoClipStrings.menuClosePanel, symbol: "xmark", key: "\u{1b}") { actions.closeWindow() }
        }
    }

    /// The strip's old hints, and the way to the whole list. They do nothing when clicked: pasting a row nobody can see highlighted would be a surprise, and every one of them is in the
    /// row's own menu.
    private func shortcutsItem(in menu: NSMenu) -> NSMenuItem {
        let list = NSMenu()
        list.autoenablesItems = false
        list.appearance = menu.appearance
        let hints = NSMenuItem()
        let view = NSHostingView(rootView: LuskoClipKeyHints(lines: LuskoClipShortcuts.hints))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        hints.view = view
        list.addItem(hints)
        list.addItem(.separator())
        let actions = self.actions
        list.addAction(LuskoClipStrings.menuAllShortcuts) {
            LuskoClipSettingsNavigation.shared.requested = .shortcuts
            actions.openOrganizerSettings()
        }
        let item = NSMenuItem(title: LuskoClipStrings.menuKeyboardShortcuts, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        item.submenu = list
        return item
    }
}

/// The hints, as one view in the menu and not one item a line. AppKit dims a disabled item whatever colour its title asks for, and an enabled one would read as an action.
private struct LuskoClipKeyHints: View {
    let lines: [LuskoClipShortcuts.Line]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 7) {
            ForEach(lines, id: \.title) { line in
                GridRow {
                    Text(line.title)
                    Text(LuskoClipShortcuts.shown(line))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .environment(\.colorScheme, .dark)
    }
}

/// The plain view the ⋯ pops from: a SwiftUI button has no view of its own to hand to AppKit.
final class LuskoClipMenuAnchor {
    weak var view: NSView?
}

private struct LuskoClipMenuAnchorView: NSViewRepresentable {
    let anchor: LuskoClipMenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}
