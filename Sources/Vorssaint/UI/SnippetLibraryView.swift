// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The snippet library panel: a search field, every snippet grouped by
/// folder on the left, the selected one's full text on the right, and the
/// two things you do with it, paste and copy, in the footer. Selection is
/// driven by the service so the key monitor (arrows, Enter, ⌘C, ⌘digits) and
/// the mouse agree on one source of truth. Drawn on Lusko's warm palette.
struct SnippetLibraryView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var library = SnippetLibraryService.shared
    @FocusState private var searchFocused: Bool
    @State private var hoveredID: UUID?

    private var text: SnippetFeatureStrings {
        FeatureStrings.snippets(l10n.language)
    }

    private static let radius = LuskoTheme.cardRadius

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            rule
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            rule
            footer
        }
        .frame(minWidth: TextSnippetSupport.libraryMinimumSize.width,
               maxWidth: .infinity,
               minHeight: TextSnippetSupport.libraryMinimumSize.height,
               maxHeight: .infinity)
        .background(LuskoTheme.window)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(LuskoTheme.line, lineWidth: 1)
        )
        .luskoChrome()
        .onChange(of: library.presentationID) { _, _ in
            searchFocused = true
        }
        .onAppear {
            searchFocused = true
        }
    }

    private var rule: some View {
        Rectangle()
            .fill(LuskoTheme.hairline)
            .frame(height: 1)
    }

    // MARK: - Search

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(LuskoTheme.muted)
                .accessibilityHidden(true)
            TextField(text.librarySearchPlaceholder, text: $library.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .foregroundStyle(LuskoTheme.ink)
                .focused($searchFocused)
            if !library.query.isEmpty {
                Button {
                    library.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(LuskoTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(text.dateTimeTimezoneClear))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !library.hasLibraryContent {
            emptyState
        } else if library.rows.isEmpty {
            centeredLine(text.libraryNoResults)
        } else {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    list
                        .frame(width: Self.listWidth(for: geometry.size.width))
                        .background(LuskoTheme.sunk)
                    Rectangle()
                        .fill(LuskoTheme.hairline)
                        .frame(width: 1)
                    preview
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// The list keeps enough room for a title and its trigger; the preview
    /// takes the rest, which is where a wider panel pays off.
    private static func listWidth(for total: CGFloat) -> CGFloat {
        min(max(total * 0.38, 220), 340).rounded()
    }

    private func centeredLine(_ line: String) -> some View {
        Text(line)
            .font(.system(size: 14))
            .foregroundStyle(LuskoTheme.ink2)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Text(text.libraryEmpty)
                .font(.system(size: 14))
                .foregroundStyle(LuskoTheme.ink2)
            HStack(spacing: 10) {
                Button {
                    library.addFromClipboard()
                } label: {
                    Label(text.libraryAddClipboard, systemImage: "doc.on.clipboard")
                }
                Button {
                    library.createSnippet()
                } label: {
                    Label(text.addButton, systemImage: "plus")
                }
            }
            .controlSize(.large)
            if let status = library.status {
                statusLine(status)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(library.sections.enumerated()), id: \.element.folder) { index, section in
                        if !section.folder.isEmpty {
                            folderHeader(section.folder, topPadding: index == 0 ? 6 : 14)
                        }
                        ForEach(section.snippets) { snippet in
                            row(snippet)
                                .id(snippet.id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .onChange(of: library.selectedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private func folderHeader(_ name: String, topPadding: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "folder")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(LuskoTheme.muted)
        .padding(.horizontal, 10)
        .padding(.top, topPadding)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ snippet: TextSnippet) -> some View {
        let selected = library.selectedID == snippet.id
        let hovered = hoveredID == snippet.id
        let excerpt = TextSnippetSupport.rowExcerpt(for: snippet)
        let title = TextSnippetSupport.displayTitle(for: snippet)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LuskoTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if snippet.hasTrigger {
                    TriggerTag(trigger: snippet.trigger, emphasized: selected)
                }
            }
            if !excerpt.isEmpty {
                Text(excerpt)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
                .fill(selected ? LuskoTheme.accentSoft : (hovered ? LuskoTheme.well : Color.clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous))
        // One click picks the snippet so its text shows on the right; a
        // double click pastes it, as Enter does.
        .gesture(TapGesture(count: 2).onEnded { library.insert(snippet) })
        .simultaneousGesture(TapGesture().onEnded { library.select(snippet.id) })
        .onHover { inside in
            if inside {
                hoveredID = snippet.id
            } else if hoveredID == snippet.id {
                hoveredID = nil
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { library.insert(snippet) }
    }

    // MARK: - Preview

    @ViewBuilder
    private var preview: some View {
        if let snippet = library.selectedSnippet {
            SnippetPreview(snippet: snippet, text: text) {
                library.edit(snippet)
            }
            .id(snippet.id)
        } else {
            Color.clear
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                library.addFromClipboard()
            } label: {
                Label(text.libraryAddClipboard, systemImage: "doc.on.clipboard")
            }
            .buttonStyle(FooterLinkStyle())
            Button {
                library.openSettings()
            } label: {
                Label(text.manageButton, systemImage: "slider.horizontal.3")
            }
            .buttonStyle(FooterLinkStyle())
            Spacer(minLength: 8)
            if let status = library.status, library.hasLibraryContent {
                statusLine(status)
                    .transition(.opacity)
            }
            if library.selectedSnippet != nil {
                Button {
                    library.copySelection()
                } label: {
                    HStack(spacing: 6) {
                        Text(text.libraryCopy)
                        KeyHint(label: "⌘C")
                    }
                }
                .buttonStyle(.bordered)
                Button {
                    library.insertSelection()
                } label: {
                    HStack(spacing: 6) {
                        Text(pasteLabel)
                            .lineLimit(1)
                        KeyHint(label: "↩", onAccent: true)
                    }
                }
                .buttonStyle(.luskoProminent)
                .disabled(library.pasteTargetIsSelf)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 14)
        .frame(height: 52)
        .animation(.easeOut(duration: 0.12), value: library.status)
    }

    private var pasteLabel: String {
        guard let name = library.pasteTargetName, !name.isEmpty else { return text.libraryPaste }
        return String(format: text.libraryPasteIntoFormat, name)
    }

    private func statusLine(_ status: SnippetLibraryService.Status) -> some View {
        let (line, symbol, tone): (String, String, Color) = {
            switch status {
            case .copied: return (text.libraryCopied, "checkmark", LuskoTheme.ok)
            case .addedFromClipboard: return (text.libraryAddedFromClipboard, "checkmark", LuskoTheme.ok)
            case .alreadySaved: return (text.libraryAlreadySaved, "info.circle", LuskoTheme.muted)
            case .clipboardHasNoText: return (text.libraryClipboardNoText, "info.circle", LuskoTheme.muted)
            }
        }()
        return HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tone)
                .accessibilityHidden(true)
            Text(line)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.ink2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The right-hand side: what the snippet is called, where it lives, and its
/// whole text, readable at a glance. Commands and other code read in
/// monospace; prose keeps the interface's own face.
private struct SnippetPreview: View {
    let snippet: TextSnippet
    let text: SnippetFeatureStrings
    let edit: () -> Void

    private var looksLikeCode: Bool {
        LuskoClipCodeScore.isCode(snippet.replacement)
    }

    private var hasTitle: Bool {
        snippet.hasTrigger || !snippet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    // An untitled snippet is its text: the card below says it
                    // in full, so the header doesn't repeat a clipped copy.
                    if hasTitle {
                        Text(TextSnippetSupport.displayTitle(for: snippet))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(LuskoTheme.ink)
                            .lineLimit(2)
                    }
                    HStack(spacing: 10) {
                        if !snippet.folder.isEmpty {
                            Label(snippet.folder, systemImage: "folder")
                                .font(.system(size: 12))
                                .foregroundStyle(LuskoTheme.muted)
                                .lineLimit(1)
                        }
                        if snippet.hasTrigger {
                            TriggerTag(trigger: snippet.trigger, emphasized: false)
                        } else {
                            Text(text.menuOnlyLabel)
                                .font(.system(size: 12))
                                .foregroundStyle(LuskoTheme.muted)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 8)
                Button(action: edit) {
                    Label(text.libraryEdit, systemImage: "pencil")
                }
                .buttonStyle(FooterLinkStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView {
                Text(verbatim: snippet.replacement)
                    .font(looksLikeCode
                          ? .system(size: 12.5, design: .monospaced)
                          : .system(size: 14))
                    .lineSpacing(looksLikeCode ? 3 : 4)
                    .foregroundStyle(LuskoTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            }
            .background(LuskoTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: LuskoTheme.groupRadius, style: .continuous)
                    .strokeBorder(LuskoTheme.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 16)

            if TextSnippetSupport.containsVariables(snippet.replacement) {
                Text(text.libraryVariablesNote)
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }
        }
        .padding(.bottom, 14)
    }
}

/// A trigger, set like the code it is: monospace in a soft well.
private struct TriggerTag: View {
    let trigger: String
    let emphasized: Bool

    var body: some View {
        Text(verbatim: trigger)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(LuskoTheme.ink2)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(emphasized ? LuskoTheme.surface : LuskoTheme.well)
            )
    }
}

/// The keyboard equivalent shown inside a button, quieter than its label.
private struct KeyHint: View {
    let label: String
    var onAccent = false

    var body: some View {
        Text(verbatim: label)
            .font(.system(size: 11, weight: .medium))
            .opacity(onAccent ? 0.8 : 0.65)
            .accessibilityHidden(true)
    }
}

/// Quiet text buttons for the panel's secondary actions: muted until hovered.
private struct FooterLinkStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5))
            .foregroundStyle(hovered || configuration.isPressed ? LuskoTheme.ink : LuskoTheme.ink2)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovered || configuration.isPressed ? LuskoTheme.well : Color.clear)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}
