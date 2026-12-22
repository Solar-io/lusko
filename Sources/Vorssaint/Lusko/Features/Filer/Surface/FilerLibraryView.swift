// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Library (docs/lusko/filer-design/Library.dc.html; docs/lusko/WPN-FILER-REBUILD.md §8 and decision 11). APP-ONLY. It draws `FilerLibraryModel`. Every file in every watched folder: a search
// that takes a description first, with Closest and Also related, and the file on the right with what is in it, why it came up and where it is. The search runs on this Mac; only "Why it came
// up" may ask the provider, after the results are on screen. Only the newest 200 matches are drawn, and the footer counts them all. Nothing here moves a file.

import AppKit
import SwiftUI

struct FilerLibraryPage: View {
    @ObservedObject var library: FilerLibraryModel
    @ObservedObject var service: FilerService
    /// The overlay inspector, below the column width. It starts closed, as the Inbox's does.
    @State private var inspectorOpen = false
    @State private var editing: FilerSmartFolderDraft?

    /// Reload when the search text changes or the engine reports a change.
    private struct Key: Equatable { var query: String; var revision: Int; var smart: FilerSmartFolder? }

    var body: some View {
        GeometryReader { proxy in
            let overlay = FilerWindowRules.inspectorIsOverlay(windowWidth: proxy.size.width + FilerWindowRules.sidebarWidth + 2 * FilerWindowRules.sidebarInset)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        header(overlay: overlay)
                        FilerSmartFolderBand(library: library, service: service, editing: $editing)
                        Rectangle().fill(FilerTheme.hair).frame(height: 1)
                        FilerLibraryList(library: library)
                    }
                    .frame(maxWidth: .infinity)
                    if !overlay {
                        FilerLibraryInspector(library: library)
                            .frame(width: 280)
                            .background(FilerTheme.pane)
                            .overlay(alignment: .leading) { Rectangle().fill(FilerTheme.hair).frame(width: 1) }
                    }
                }
                FilerLibraryFooter(library: library, service: service)
            }
            .overlay(alignment: .topTrailing) {
                if overlay, inspectorOpen {
                    FilerLibraryInspector(library: library)
                        .frame(width: 280)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FilerTheme.pane))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
                        .padding(.top, 66)
                        .padding(.trailing, 10)
                        .padding(.bottom, 36)
                }
            }
        }
        .sheet(item: $editing) { draft in FilerSmartFolderEditor(draft: draft, library: library, service: service, editing: $editing) }
        .task(id: Key(query: library.query, revision: service.revision, smart: library.smartFolder)) {
            // Typing is debounced; an engine update reloads at once.
            if library.searching { try? await Task.sleep(for: .milliseconds(120)) }
            if Task.isCancelled { return }
            await library.reload()
        }
    }

    private func header(overlay: Bool) -> some View {
        HStack(spacing: 14) {
            Text(FilerPage.library.title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityIdentifier(FilerIdentifiers.title)
            FilerLibrarySearchField(query: $library.query)
            FilerSmartFolderMenu(library: library, service: service, editing: $editing)
            if overlay {
                Button { inspectorOpen.toggle() } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .foregroundStyle(inspectorOpen ? FilerTheme.acct : FilerTheme.t1)
                        .frame(width: 30, height: 28)
                        .background(Capsule().fill(inspectorOpen ? FilerTheme.sel : FilerTheme.ctl))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(FilerStrings.showHideDetails)
                .accessibilityLabel(FilerStrings.showHideDetails)
                .accessibilityValue(inspectorOpen ? LuskoToolWords.sense("Open", "state") : LuskoToolWords.text("Closed"))
                .accessibilityIdentifier(FilerIdentifiers.libraryInspectorToggle)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 60)
    }
}

/// The board's `.search`: as wide as the page lets it be, and it says what kind of search this is.
struct FilerLibrarySearchField: View {
    @Binding var query: String
    @ObservedObject private var navigation = FilerNavigation.shared
    @FocusState private var focused: Bool

    private static var prompt: String { LuskoToolWords.text("Describe what you\u{2019}re looking for") }

    private func takeFocus() {
        guard navigation.wantsSearch else { return }
        navigation.wantsSearch = false
        focused = true
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(FilerTheme.t2).accessibilityHidden(true)
            TextField("", text: $query, prompt: Text(Self.prompt).foregroundStyle(FilerTheme.t3))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onAppear(perform: takeFocus)
                .onChange(of: navigation.wantsSearch) { _, _ in takeFocus() }
                .onExitCommand { query = "" }
                .accessibilityLabel(Self.prompt)
                .accessibilityIdentifier(FilerIdentifiers.librarySearch)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(FilerTheme.t2)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(FilerTheme.ctl2))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LuskoToolWords.text("Clear search"))
                .accessibilityIdentifier("filer.library.clear")
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(FilerTheme.card))
        .overlay(Capsule().strokeBorder(focused ? FilerTheme.acc : FilerTheme.line, lineWidth: 1))
        .background(Capsule().strokeBorder(focused ? FilerTheme.sel : .clear, lineWidth: 3).padding(-3))
        // Command-F, from anywhere on the page.
        .background(Button("") { focused = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true))
    }
}

// MARK: - the list

private struct FilerLibraryList: View {
    @ObservedObject var library: FilerLibraryModel

    var body: some View {
        if library.loaded, library.rows.isEmpty, library.searching {
            VStack(spacing: 4) {
                Spacer()
                Text(LuskoToolWords.text("Nothing close")).font(.system(size: 15, weight: .semibold))
                Text(LuskoToolWords.text("Try saying what\u{2019}s in the file instead of what it\u{2019}s called.")).font(.system(size: 12)).foregroundStyle(FilerTheme.t2)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(FilerIdentifiers.libraryNone)
        } else {
            let selected = library.selected?.id
            ScrollView {
                // One flat list: nested in sections, a row kept a stale `selected` when a search changed the sections around it.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(library.items) { item in
                        switch item {
                        case .head(let title, let count):
                            HStack {
                                Text(title).accessibilityAddTraits(.isHeader)
                                Spacer(minLength: 0)
                                Text(FilerBenchLook.plural(count, "file")).fontWeight(.regular).foregroundStyle(FilerTheme.t3)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FilerTheme.t2)
                            .padding(.horizontal, 14)
                            .padding(.top, 6)
                            .frame(height: 32)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier(title == "Also related" ? FilerIdentifiers.libraryRelated : "filer.library.section.\(title)")
                        case .row(let row):
                            FilerLibraryRow(row: row, selected: row.id == selected) { library.select(row.id) }
                        }
                    }
                }
                .padding(.bottom, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(FilerIdentifiers.libraryList)
            }
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .up { library.move(-1) }
                if direction == .down { library.move(1) }
            }
        }
    }
}

private struct FilerLibraryRow: View {
    let row: FilerFileRow
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    private var place: String { FilerLibraryLook.leafPath(FilerInboxLayout.displayPath((row.path as NSString).deletingLastPathComponent, home: NSHomeDirectory())) }
    private var date: String { FilerLibraryLook.dated(row.origin == "filed" ? row.added : row.modified) }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                FilerFileTile(ext: row.ext.uppercased())
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 13, weight: .medium)).foregroundStyle(FilerTheme.t1).lineLimit(1).truncationMode(.middle)
                    Text(FilerLibraryLook.contents(row))
                        .font(.system(size: 12.5))
                        .filerLines(17, size: 12.5)
                        .foregroundStyle(FilerTheme.t2)
                        .lineLimit(2)
                        .accessibilityIdentifier("filer.library.read.\(row.id)")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "folder").font(.system(size: 10)).frame(width: 12).accessibilityHidden(true)
                        Text(place).lineLimit(1).truncationMode(.head)
                    }
                    .foregroundStyle(FilerTheme.t2)
                    Text(date).foregroundStyle(FilerTheme.t3).monospacedDigit().padding(.leading, 16)
                }
                .font(.system(size: 12))
                .frame(width: 164, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? FilerTheme.sel : (hovering ? FilerTheme.hov : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .accessibilityLabel(row.name)
        .accessibilityValue("\(FilerLibraryLook.contents(row)) \(place), \(date)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(FilerIdentifiers.libraryRow(row.id))
    }
}

private struct FilerLibraryFooter: View {
    @ObservedObject var library: FilerLibraryModel
    @ObservedObject var service: FilerService

    var body: some View {
        HStack(spacing: 16) {
            Text(library.footer)
                .font(.system(size: 12))
                .foregroundStyle(FilerTheme.t3)
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityIdentifier(FilerIdentifiers.libraryCount)
            Spacer(minLength: 0)
            Text(service.statusLine)
                .font(.system(size: 11))
                .foregroundStyle(FilerTheme.t3)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier(FilerIdentifiers.status)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
    }
}

// MARK: - the file

private struct FilerLibraryInspector: View {
    @ObservedObject var library: FilerLibraryModel

    var body: some View {
        Group {
            if let row = library.selected {
                // One view per file: an unsaved correction belongs to the file it was typed for.
                FilerLibraryInspectorContent(row: row, library: library).id(row.id)
            } else {
                Text(FilerStrings.noFileSelected)
                    .font(.system(size: 12))
                    .foregroundStyle(FilerTheme.t3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LuskoToolWords.text("Selected file"))
        .accessibilityIdentifier(FilerIdentifiers.libraryInspector)
    }
}

private struct FilerLibraryInspectorContent: View {
    let row: FilerFileRow
    @ObservedObject var library: FilerLibraryModel
    @State private var correcting = false
    @State private var correction = ""

    private var place: String { FilerInboxLayout.displayPath((row.path as NSString).deletingLastPathComponent, home: NSHomeDirectory()) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FilerFilePicture(path: row.path, ext: row.ext.uppercased(), height: 176)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.system(size: 13, weight: .semibold)).filerLines(18, size: 13).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(FilerLibraryLook.detail(row)).font(.system(size: 12)).filerLines(16, size: 12).foregroundStyle(FilerTheme.t3)
                    }
                    contents
                    let why = library.whyWords(row)
                    if !why.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            FilerInspectorLabel(LuskoToolWords.text("Why it came up"))
                            Text(why)
                                .font(.system(size: 12.5))
                                .filerLines(17, size: 12.5)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier(FilerIdentifiers.libraryWhy)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        FilerInspectorLabel(LuskoToolWords.text("Where it is"))
                        FilerChip(symbol: "folder", text: place, wide: true).help(place).accessibilityIdentifier(FilerIdentifiers.libraryWhere)
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
            }
            GeometryReader { proxy in
                let share = (proxy.size.width - 8) / 2.4
                HStack(spacing: 8) {
                    Button { library.showInFinder(row) } label: { Text(LuskoToolWords.text("Show in Finder")).frame(maxWidth: .infinity) }
                        .buttonStyle(FilerPillButtonStyle())
                        .frame(width: share * 1.4)
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                        .accessibilityIdentifier(FilerIdentifiers.libraryShow)
                    Button { library.open(row) } label: { Text(LuskoToolWords.text("Open")).frame(maxWidth: .infinity) }
                        .buttonStyle(FilerPillButtonStyle(prominent: true))
                        .frame(maxWidth: .infinity)
                        .disabled(!LuskoOpenPolicy.mayOpen(path: row.path))
                        .keyboardShortcut("o", modifiers: .command)
                        .help(LuskoOpenPolicy.mayOpen(path: row.path) ? "" : LuskoToolWords.text("This kind of file starts a program, so Filer does not open it. Show it in Finder instead."))
                        .accessibilityIdentifier(FilerIdentifiers.libraryOpen)
                }
            }
            .frame(height: 28)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .overlay(alignment: .top) { Rectangle().fill(FilerTheme.hair).frame(height: 1) }
        }
        .onDisappear { library.notice = nil }
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                FilerInspectorLabel(LuskoToolWords.text("What\u{2019}s in it"))
                Spacer(minLength: 0)
                if !correcting, FilerLibraryLook.canCorrect(row) {
                    Button(LuskoToolWords.text("Correct")) { correction = row.description; library.notice = nil; correcting = true }
                        .buttonStyle(FilerLinkButtonStyle())
                        .help(LuskoToolWords.text("Say what this file is in your own words. Search uses them from now on."))
                        .accessibilityIdentifier(FilerIdentifiers.libraryCorrect)
                }
            }
            if correcting { editor } else { text }
            if let notice = library.notice { FilerInlineNotice(text: notice, identifier: "filer.library.notice").padding(.top, 2) }
        }
    }

    private var text: some View {
        Text(FilerLibraryLook.contents(row))
            .font(.system(size: 12.5))
            .filerLines(17, size: 12.5)
            .foregroundStyle(row.description.isEmpty ? FilerTheme.t2 : FilerTheme.t1)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FilerTheme.line, lineWidth: 1))
            .accessibilityIdentifier(FilerIdentifiers.libraryContents)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $correction)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 4)
                .padding(.vertical, 5)
                .frame(minHeight: 96)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FilerTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FilerTheme.acc, lineWidth: 1))
                .accessibilityLabel(LuskoToolWords.text("What this file is"))
                .accessibilityIdentifier(FilerIdentifiers.libraryCorrectText)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(LuskoToolWords.text("Cancel")) { correcting = false; library.notice = nil }
                    .buttonStyle(FilerPillButtonStyle(small: true))
                    .accessibilityIdentifier("filer.library.correctCancel")
                Button(LuskoToolWords.text("Save")) { if library.correct(row, to: correction) { correcting = false } }
                    .buttonStyle(FilerPillButtonStyle(prominent: true, small: true))
                    .disabled(correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("filer.library.correctSave")
            }
        }
    }
}
