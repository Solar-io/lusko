// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §6.1, §6.3, §10.3). What opens over the window: the filing picker (⌘S), the forms, and the two questions that
// name what a delete will really do. They live inside the panel rather than as system alerts, because the window must not activate Lusko, and Esc backs out of
// each one through the model like every other layer. APP-ONLY.

import SwiftUI

/// The card and the dimmed window behind it. A click on the dimmed part is Esc.
struct LuskoClipOverlay<Content: View>: View {
    var width: CGFloat = 380
    /// A picker opens near the top, under the search; a question sits in the middle.
    var nearTop = false
    let dismiss: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: nearTop ? .top : .center) {
            Color.black.opacity(scheme == .dark ? 0.36 : 0.16)
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
            content()
                .padding(16)
                .frame(width: width, alignment: .leading)
                .background(LuskoClipTheme.raised, in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous).strokeBorder(LuskoClipTheme.rule(scheme), lineWidth: 1))
                .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.14), radius: 14, y: 6)
                .padding(.top, nearTop ? 56 : 0)
                .padding(16)
        }
    }
}

/// Delete a collection, or Clear: the title says what goes, the body what stays.
struct LuskoClipQuestion: View {
    let title: String
    let message: String
    let confirm: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoClipTheme.ink)
            Text(message).font(.system(size: 13)).foregroundStyle(LuskoClipTheme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button(LuskoClipStrings.cancel, action: onCancel)
                Button(confirm, role: .destructive, action: onConfirm).buttonStyle(.borderedProminent).tint(LuskoClipTheme.dangerFill)
            }
            .padding(.top, 6)
        }
    }
}

/// ⌘S: type to filter, Return to file, a new name to create.
struct LuskoClipFilingPicker: View {
    @ObservedObject var model: LuskoClipBrowserModel
    let picker: LuskoClipPicker
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoClipStrings.filingTitle(model.selectionIDs.count)).font(.system(size: 13, weight: .semibold)).foregroundStyle(LuskoClipTheme.ink)
            TextField(LuskoClipStrings.filingPlaceholder, text: Binding(get: { picker.filter }, set: { model.setPickerFilter($0) }))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(LuskoClipTheme.well(scheme), in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                .focused($focused)
            if picker.choices.isEmpty {
                Text(LuskoClipStrings.filingNone).font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(Array(picker.choices.enumerated()), id: \.offset) { index, choice in
                            row(choice, highlighted: index == picker.highlight)
                                .contentShape(Rectangle())
                                .onTapGesture { model.movePicker(index - picker.highlight); model.confirmPicker() }
                        }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { focused = true }
    }

    private func row(_ choice: LuskoClipPicker.Choice, highlighted: Bool) -> some View {
        HStack(spacing: 8) {
            switch choice {
            case .collection(_, let name):
                Image(systemName: "folder").foregroundStyle(LuskoClipTheme.secondary).frame(width: 18)
                Text(name).foregroundStyle(LuskoClipTheme.ink)
            case .create(let name):
                Image(systemName: "plus").foregroundStyle(Color.accentColor).frame(width: 18)
                Text(LuskoClipStrings.filingCreate(name)).foregroundStyle(LuskoClipTheme.ink)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(highlighted ? LuskoClipTheme.panelSelection : .clear, in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
    }
}

/// A new or renamed collection, a new or edited snippet, a collection's hint for the AI.
struct LuskoClipForm: View {
    @ObservedObject var model: LuskoClipBrowserModel
    let editor: LuskoClipEditor
    private enum Field { case title, text }
    @FocusState private var focused: Field?
    @Environment(\.colorScheme) private var scheme

    private var heading: String {
        switch editor.kind {
        case .newCollection: return LuskoClipStrings.newCollectionTitle
        case .renameCollection: return LuskoClipStrings.renameCollectionTitle
        case .collectionHint: return LuskoClipStrings.collectionHintTitle
        case .newSnippet: return LuskoClipStrings.newSnippetTitle
        case .editMember: return LuskoClipStrings.editSnippetTitle
        }
    }

    private var fieldLabel: String {
        if case .collectionHint = editor.kind { return LuskoClipStrings.collectionHintField }
        return LuskoClipStrings.titleField
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.system(size: 14, weight: .semibold)).foregroundStyle(LuskoClipTheme.ink)
            TextField(fieldLabel, text: Binding(get: { model.editor?.title ?? "" }, set: { model.editor?.title = $0 }))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(LuskoClipTheme.well(scheme), in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                .focused($focused, equals: .title)
                // Tab goes to the snippet's text, not out of the form to the window's buttons behind it.
                .onKeyPress(.tab) {
                    guard editor.showsText else { return .ignored }
                    focused = .text
                    return .handled
                }
                .onSubmit { if !editor.showsText { model.commitEditor() } }
            if editor.showsText {
                Text(LuskoClipStrings.snippetTextField).font(.system(size: 12)).foregroundStyle(LuskoClipTheme.secondary).padding(.bottom, -4)
                TextEditor(text: Binding(get: { model.editor?.text ?? "" }, set: { model.editor?.text = $0 }))
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 150)
                    .background(LuskoClipTheme.well(scheme), in: RoundedRectangle(cornerRadius: LuskoClipTheme.radius, style: .continuous))
                    .focused($focused, equals: .text)
                    .accessibilityLabel(LuskoClipStrings.snippetTextField)
                Text(LuskoClipStrings.snippetHint).font(.system(size: 11.5)).foregroundStyle(LuskoClipTheme.secondary)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(LuskoClipStrings.cancel) { model.escape() }
                Button(LuskoClipStrings.save) { model.commitEditor() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: editor.showsText ? .command : [])
            }
        }
        // The form is drawn in the same pass the window's own focus settles in, and the first request can land before the field is in the responder chain (the search kept the
        // keys and a typed name went nowhere). Ask again once it is.
        .onAppear { focused = .title }
        .task {
            for delay in [150_000_000, 450_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                if !Task.isCancelled, model.editor != nil, focused == nil { focused = .title }
            }
        }
    }
}
