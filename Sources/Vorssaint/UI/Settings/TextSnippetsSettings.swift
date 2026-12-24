// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// The text snippets page: the enable toggle, the snippet list and a simple
/// editor sheet. Edits persist to defaults and nudge the service, so a change
/// works on the very next keystroke.
struct TextSnippetsSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var library = SnippetLibraryService.shared
    @ObservedObject private var secureInput = SecureInputMonitor.shared
    @AppStorage(DefaultsKey.textSnippetsEnabled) private var enabled = false
    @AppStorage(DefaultsKey.snippetLibraryEnabled) private var libraryEnabled = false
    @AppStorage(DefaultsKey.snippetSoundEnabled) private var soundEnabled = false
    @AppStorage(DefaultsKey.snippetSoundName) private var soundName = Defaults.defaultSnippetSoundName
    @State private var snippets: [TextSnippet] = TextSnippetSupport.decode(
        UserDefaults.standard.data(forKey: DefaultsKey.textSnippets))
    @State private var session: EditorSession?
    @State private var clipboardHasNoText = false

    private var text: SnippetFeatureStrings {
        FeatureStrings.snippets(l10n.language)
    }

    var body: some View {
        Form {
            Section {
                Toggle(text.enable, isOn: $enabled)
                    .onChange(of: enabled) { _, _ in
                        TextSnippetService.shared.syncWithPreferences()
                    }
                Text(text.enableCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if enabled, !permissions.accessibility {
                    PermissionRow(kind: .accessibility)
                }
                if enabled {
                    Toggle(text.soundToggle, isOn: $soundEnabled)
                        .onChange(of: soundEnabled) { _, _ in
                            TextSnippetService.shared.syncExpansionSound()
                        }
                    Text(text.soundCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if soundEnabled {
                        Picker(text.soundPickerLabel, selection: $soundName) {
                            ForEach(AlertSoundStrings.sortedNames(TextSnippetSupport.alertSoundNames,
                                                                  language: l10n.language), id: \.self) { name in
                                Text(AlertSoundStrings.displayName(for: name, language: l10n.language)).tag(name)
                            }
                            // A name stored on another Mac, or dropped by a
                            // macOS update, needs a row of its own or the
                            // picker shows an empty selection. Asked through
                            // the same resolver the service arms the sound
                            // with, so the row cannot call a name usable that
                            // an expansion would substitute away from.
                            if TextSnippetSupport.resolvedSoundName(stored: soundName) != soundName {
                                Text(text.soundUnavailable).tag(soundName)
                            }
                        }
                        .onChange(of: soundName) { _, _ in
                            TextSnippetService.shared.syncExpansionSound()
                            TextSnippetService.shared.previewExpansionSound()
                        }
                    }
                }
            }

            Section {
                Toggle(text.libraryToggle, isOn: $libraryEnabled)
                    .onChange(of: libraryEnabled) { _, _ in
                        SnippetLibraryService.shared.syncWithPreferences()
                    }
                Text(text.libraryCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if libraryEnabled {
                    ShortcutPreferenceRow(role: .snippetLibrary,
                                          isEnabled: libraryEnabled) {
                        SnippetLibraryService.shared.syncWithPreferences()
                    }
                    if library.shortcutRegistrationFailed {
                        Text(l10n.s.shortcutUnavailable)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            } header: {
                Text(text.libraryTitle)
            }

            // The library beeps under secure input whether or not trigger
            // expansion is on, so either toggle earns the explanation. It
            // answers to both, so it sits under both rather than inside the
            // section for one of them.
            if enabled || libraryEnabled, secureInput.holder != .off {
                Section { SecureInputRow() }
            }

            Section {
                if snippets.isEmpty {
                    Text(text.emptyList)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(snippets) { snippet in
                    SnippetRow(snippet: snippet,
                               modeLabel: snippet.expansion == .immediate
                                   ? text.expansionImmediate
                                   : text.expansionDelimiter,
                               menuOnlyLabel: text.menuOnlyLabel,
                               toggle: { setEnabled($0, id: snippet.id) },
                               edit: { session = EditorSession(snippet: snippet, isNew: false) })
                }
                HStack(spacing: 16) {
                    Button {
                        session = EditorSession(snippet: TextSnippet(), isNew: true)
                    } label: {
                        Label(text.addButton, systemImage: "plus")
                    }
                    Button {
                        startFromClipboard()
                    } label: {
                        Label(text.libraryAddClipboard, systemImage: "doc.on.clipboard")
                    }
                }
                if clipboardHasNoText {
                    Text(text.libraryClipboardNoText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.variablesHint)
                    Text(text.variablesCaption)
                    Text(text.variablesFormatCaption)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.mixer)  // LUSKO: sections on Lusko cards, not the system grey box (Lusko/Bridge/LuskoTheme.swift)
        .observesSecureInput(isActive: enabled || libraryEnabled)
        .sheet(item: $session) { session in
            SnippetEditor(text: text,
                          snippet: session.snippet,
                          isNew: session.isNew,
                          others: snippets.filter { $0.id != session.snippet.id },
                          save: { upsert($0) },
                          delete: session.isNew ? nil : { remove(id: session.snippet.id) })
        }
        // The snippet menu can save a snippet while this page is open; pick
        // it up so the list shows it.
        .onReceive(NotificationCenter.default.publisher(for: TextSnippetSupport.didChangeNotification)) { _ in
            reload()
        }
        .onAppear {
            reload()
            openRequestedEditor()
        }
        .onChange(of: library.editorRequest) { _, _ in
            reload()
            openRequestedEditor()
        }
    }

    /// The menu's Edit and Add snippet buttons land here.
    private func openRequestedEditor() {
        guard let request = library.editorRequest else { return }
        library.editorRequest = nil
        switch request {
        case .edit(let id):
            if let snippet = snippets.first(where: { $0.id == id }) {
                session = EditorSession(snippet: snippet, isNew: false)
            }
        case .new:
            session = EditorSession(snippet: TextSnippet(), isNew: true)
        case .prefilled(let snippet):  // LUSKO: Lusko noticed's Make it
            session = EditorSession(snippet: snippet, isNew: true)
        }
    }

    /// Opens a new snippet holding the clipboard's text, to name before
    /// saving. Read off the main thread: a clipboard owner that renders on
    /// demand can stall.
    private func startFromClipboard() {
        GeneralPasteboardAccess.shared.async(timeout: 1.0, { _ in
            TextSnippetSupport.savableClipboardText(NSPasteboard.general.string(forType: .string),
                                                    types: NSPasteboard.general.types?.map(\.rawValue) ?? [])
        }, then: { text in
            guard let text = text ?? nil,
                  let made = TextSnippetSupport.addingText(text, to: snippets),
                  let snippet = made.snippets.first(where: { $0.id == made.id })
            else {
                clipboardHasNoText = true
                return
            }
            clipboardHasNoText = false
            // Text that is already a snippet opens that one rather than a twin.
            session = EditorSession(snippet: snippet, isNew: made.added)
        })
    }

    private func reload() {
        snippets = TextSnippetSupport.decode(UserDefaults.standard.data(forKey: DefaultsKey.textSnippets))
    }

    private func upsert(_ snippet: TextSnippet) {
        persist { list in
            if let index = list.firstIndex(where: { $0.id == snippet.id }) {
                list[index] = snippet
            } else {
                list.append(snippet)
            }
        }
    }

    private func remove(id: UUID) {
        persist { $0.removeAll { $0.id == id } }
    }

    private func setEnabled(_ on: Bool, id: UUID) {
        persist { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            list[index].enabled = on
        }
    }

    /// Every change starts from what is stored, not from this page's copy,
    /// so a snippet the menu saved meanwhile is never written over.
    private func persist(_ change: (inout [TextSnippet]) -> Void) {
        guard let stored = TextSnippetSupport.update(key: DefaultsKey.textSnippets, change) else {
            NSSound.beep()
            return
        }
        snippets = stored
        TextSnippetService.shared.syncWithPreferences()
        SnippetLibraryService.shared.syncWithPreferences()
    }
}

/// One open editor sheet: the snippet it edits and whether saving adds it.
private struct EditorSession: Identifiable {
    let snippet: TextSnippet
    let isNew: Bool
    var id: UUID { snippet.id }
}

private struct SnippetRow: View {
    let snippet: TextSnippet
    let modeLabel: String
    let menuOnlyLabel: String
    let toggle: (Bool) -> Void
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(TextSnippetSupport.displayTitle(for: snippet))
                            .fontWeight(.medium)
                            .lineLimit(1)
                        if snippet.hasTrigger {
                            Text(verbatim: snippet.trigger)
                                .font(.caption.monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                        }
                        if !snippet.folder.isEmpty {
                            Label(snippet.folder, systemImage: "folder")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    let excerpt = TextSnippetSupport.rowExcerpt(for: snippet)
                    if !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            // The switch turns typing on and off, so only a snippet with a
            // trigger has one; a menu-only snippet says so instead.
            if snippet.hasTrigger {
                Text(modeLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Toggle("", isOn: Binding(get: { snippet.enabled }, set: toggle))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            } else {
                Text(menuOnlyLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1)
    }
}

/// Holds the replacement field's text view so the date/time builder can
/// edit through it. Weak, since the view belongs to the editor sheet.
private final class EditorHandle {
    weak var view: NSTextView?
}

private struct SnippetEditor: View {
    let text: SnippetFeatureStrings
    @State var snippet: TextSnippet
    let isNew: Bool
    let others: [TextSnippet]
    let save: (TextSnippet) -> Void
    let delete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(DefaultsKey.scratchpadFontFamily) private var storedFontFamily = ScratchpadFont.systemFamily
    @AppStorage(DefaultsKey.scratchpadFontWeight) private var storedFontWeight = ScratchpadFont.defaultWeight.rawValue
    @State private var replacementSelection: Range<Int>?
    @State private var showingDateBuilder = false
    @State private var dateBuilderInitial: TextSnippetSupport.DetectedDateToken?
    /// @State so the handle outlives a view rebuild, and a class so the
    /// text view can be stored into it while it is being made without
    /// publishing a change from inside a view update.
    @State private var replacementEditor = EditorHandle()

    private var sanitizedTrigger: String {
        TextSnippetSupport.sanitizedTrigger(snippet.trigger)
    }

    /// The trigger is optional: empty is fine (a menu-only snippet), and only
    /// a trigger that is there gets checked.
    private var triggerProblem: TextSnippetSupport.TriggerProblem? {
        TextSnippetSupport.triggerProblem(snippet.trigger, ignoresCase: snippet.ignoresCase, others: others)
    }

    private var hasText: Bool {
        !snippet.replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var folderSuggestions: [String] {
        TextSnippetSupport.folderSuggestions(others)
    }

    private var selectedRange: Range<String.Index> {
        TextSnippetSupport.selectionRange(in: snippet.replacement,
                                          offsets: replacementSelection)
    }

    private var detectedTokenAtCursor: TextSnippetSupport.DetectedDateToken? {
        TextSnippetSupport.dateToken(in: snippet.replacement, at: selectedRange.lowerBound)
    }

    /// Splices the built token into the replacement text, replacing an
    /// existing token in edit mode or the current selection otherwise.
    /// Edits through the text view rather than the binding so the insert
    /// joins its undo stack and leaves the caret after the token; going
    /// through the binding replaces the whole string, which drops the
    /// caret at the end and discards everything the user could undo.
    private func insertDateToken(_ tokenText: String) {
        let text = snippet.replacement
        let range = TextSnippetSupport.selectionRange(
            in: text, offsets: dateBuilderInitial?.offsets ?? replacementSelection)
        guard let textView = replacementEditor.view else {
            snippet.replacement.replaceSubrange(range, with: tokenText)
            return
        }
        let target = NSRange(range, in: text)
        guard textView.shouldChangeText(in: target, replacementString: tokenText) else { return }
        textView.replaceCharacters(in: target, with: tokenText)
        textView.didChangeText()
        textView.setSelectedRange(
            NSRange(location: target.location + (tokenText as NSString).length, length: 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? text.newTitle : text.editTitle)
                .font(.headline)
            Form {
                Section {
                    TextField(text.nameLabel, text: $snippet.name, prompt: Text(text.namePlaceholder))
                    HStack(spacing: 6) {
                        TextField(text.folderLabel, text: $snippet.folder, prompt: Text(text.folderPlaceholder))
                        if !folderSuggestions.isEmpty {
                            Menu {
                                ForEach(folderSuggestions, id: \.self) { name in
                                    Button(name) { snippet.folder = name }
                                }
                            } label: {
                                Image(systemName: "folder")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }
                }
                Section {
                    textArea
                }
                Section {
                    // The label stays in the form's label column and font;
                    // only what is typed is monospaced, since it is a code.
                    LabeledContent(text.triggerLabel) {
                        TextField(text.triggerLabel, text: $snippet.trigger, prompt: Text(text.triggerPlaceholder))
                            .labelsHidden()
                            .font(.body.monospaced())
                    }
                    Text(text.triggerCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // How and when typing fires only matters once there is
                    // something to type.
                    if !sanitizedTrigger.isEmpty {
                        Picker(text.expansionLabel, selection: $snippet.expansion) {
                            Text(text.expansionDelimiter).tag(TextSnippet.Expansion.afterDelimiter)
                            Text(text.expansionImmediate).tag(TextSnippet.Expansion.immediate)
                        }
                        Toggle(text.ignoreCaseLabel, isOn: $snippet.ignoresCase)
                    }
                }
            }
            .formStyle(.columns)
            switch triggerProblem {
            case .tooShort?:
                problem(text.triggerTooShort)
            case .duplicate?:
                problem(text.duplicateTrigger)
            case nil:
                EmptyView()
            }
            HStack {
                if let delete {
                    Button(role: .destructive) {
                        delete()
                        dismiss()
                    } label: {
                        Text(text.deleteButton)
                    }
                }
                Spacer()
                Button(l10n.s.uninstallerCancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(text.saveButton) {
                    var saved = snippet
                    saved.trigger = sanitizedTrigger
                    saved.name = snippet.name.trimmingCharacters(in: .whitespaces)
                    saved.folder = TextSnippetSupport.sanitizedFolder(snippet.folder)
                    save(saved)
                    dismiss()
                }
                .buttonStyle(.luskoProminent)
                .disabled(triggerProblem != nil || !hasText)
            }
        }
        .padding(20)
        .frame(minWidth: 560, idealWidth: 660, maxWidth: 1000)
    }

    /// The text is the snippet, so it gets the room: a command, a paragraph
    /// or a whole template should be readable without scrolling sideways.
    private var textArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(text.replacementLabel)
                Spacer()
                Button {
                    dateBuilderInitial = detectedTokenAtCursor
                    showingDateBuilder = true
                } label: {
                    Label(detectedTokenAtCursor == nil ? text.dateTimeInsertButton : text.dateTimeEditButton,
                          systemImage: "calendar.badge.plus")
                }
                .popover(isPresented: $showingDateBuilder) {
                    DateVariableBuilder(
                        text: text,
                        cancelLabel: l10n.s.uninstallerCancel,
                        locale: .current,
                        initial: dateBuilderInitial,
                        confirm: { tokenText in
                            insertDateToken(tokenText)
                            showingDateBuilder = false
                        },
                        cancel: { showingDateBuilder = false }
                    )
                    .frame(width: 340)
                }
            }
            PlainTextEditor(text: $snippet.replacement,
                            typeface: ScratchpadFont(storedFamily: storedFontFamily, storedWeight: storedFontWeight),
                            selectedRange: $replacementSelection,
                            textContainerInset: NSSize(width: 4, height: 8),
                            onCreate: { replacementEditor.view = $0 })
                .frame(minHeight: 200, idealHeight: 240, maxHeight: .infinity)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12))
                )
            Text(text.variablesHint)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text.editorFormatCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func problem(_ line: String) -> some View {
        Text(line)
            .font(.caption)
            .foregroundStyle(.orange)
    }
}
