// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// synced notes, on Filer's settings page (docs/lusko/WPN-FILER-REBUILD.md Slice 5A). APP-ONLY. `filer.sync` used to live in config.json alone; every number and sentence in it is here now.
// Filer signs in to the sync server itself (docs/lusko/FILER-WRAP-UP-PLAN.md section 7.1): GitHub, once, from the button below and nowhere else. The session is in the Keychain, never on this page.
// Check Connection asks the sync server for its folders and makes nothing.

import SwiftUI

struct FilerSyncSection: View {
    @ObservedObject var service: FilerService
    @State private var account: FilerSyncAccount?
    @State private var signInNote: String?
    @State private var signingIn = false
    @State private var checking = false
    @State private var checked: String?
    @State private var more = false
    @State private var prompt = ""
    @State private var words = ""

    private var settings: FilerSyncSettings { service.config.sync ?? FilerSyncSettings() }

    private func update(_ change: @escaping (inout FilerSyncSettings) -> Void) {
        service.mutateConfig { config in
            var next = config.sync ?? FilerSyncSettings()
            change(&next)
            config.sync = next
        }
    }

    var body: some View {
        Section(LuskoToolWords.text("Note sync")) {
            Toggle(LuskoToolWords.text("Send notes to a sync server"), isOn: Binding(get: { settings.enabled }, set: { on in update { $0.enabled = on }; checked = nil }))
                .accessibilityIdentifier("filer.settings.sync.enabled")
                .id(FilerNavigation.syncAnchor)
            if !settings.enabled {
                Text(LuskoToolWords.text("Off. Filer makes no notes and contacts no server. Turn it on and add your sync server's addresses to let Filer write notes to it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if settings.enabled { enabledSection }
    }

    private var enabledSection: some View {
        Section(LuskoToolWords.text("Sync server")) {
            FilerSettingTextRow(label: "Sync address", value: settings.syncURL, placeholder: "https://sync.example.com", identifier: "filer.settings.sync.url") { value in
                update { $0.syncURL = value }
                checked = nil
            }
            FilerSettingTextRow(label: "Sign-in address", value: settings.signInURL, placeholder: "https://signin.example.com", identifier: "filer.settings.sync.signInURL") { value in
                update { $0.signInURL = value }
            }
            FilerSettingTextRow(label: "Sign-in key", value: settings.signInKey, placeholder: "public client key", identifier: "filer.settings.sync.signInKey") { value in
                update { $0.signInKey = value }
            }
            FilerSettingTextRow(label: "Sign-in redirect", value: settings.signInRedirect, placeholder: "myscheme://auth-callback", identifier: "filer.settings.sync.signInRedirect") { value in
                update { $0.signInRedirect = value }
            }
            HStack(spacing: 10) {
                if let account {
                    Text(String(format: LuskoToolWords.text("Signed in as %@"), account.name)).accessibilityIdentifier("filer.settings.sync.account")
                    Button(LuskoToolWords.text("Sign Out")) { signOut() }
                        .accessibilityIdentifier("filer.settings.sync.signOut")
                } else {
                    Text(LuskoToolWords.text("Not signed in")).foregroundStyle(.secondary).accessibilityIdentifier("filer.settings.sync.account")
                    Button(signingIn ? LuskoToolWords.text("Signing in\u{2026}") : LuskoToolWords.text("Sign in with GitHub")) { signIn() }
                        .disabled(signingIn)
                        .accessibilityIdentifier("filer.settings.sync.signIn")
                }
            }
            FilerSettingTextRow(label: "Default folder", value: settings.defaultFolder, placeholder: "Left to the server", identifier: "filer.settings.sync.folder") { value in
                update { $0.defaultFolder = value }
            }
            HStack(spacing: 8) {
                Button(checking ? LuskoToolWords.text("Checking\u{2026}") : LuskoToolWords.text("Check Connection")) { check() }
                    .disabled(checking || account == nil)
                    .accessibilityIdentifier("filer.settings.sync.check")
                if let checked {
                    Text(checked).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("filer.settings.sync.checked")
                }
            }
            if let signInNote { Text(signInNote).font(.caption).foregroundStyle(FilerTheme.warn) }
            Text(LuskoToolWords.text("Filer has its own sign-in to the sync server, separate from your phone and Mac, and only writes notes it makes itself. A note waits for your approval unless a template says otherwise, and Undo archives it."))
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoToolWords.text("Write prompt"))
                FilerNoteEditor(text: $prompt, label: LuskoToolWords.text("Write prompt"), identifier: "filer.settings.sync.prompt", height: 96)
                HStack(spacing: 10) {
                    Button(LuskoToolWords.text("Save Prompt")) { update { $0.writePrompt = prompt } }
                        .disabled(prompt == settings.writePrompt)
                        .accessibilityIdentifier("filer.settings.sync.savePrompt")
                    Button(LuskoToolWords.text("Use the Original")) { prompt = FilerSyncSettings.defaultWritePrompt; update { $0.writePrompt = FilerSyncSettings.defaultWritePrompt } }
                        .disabled(settings.writePrompt == FilerSyncSettings.defaultWritePrompt)
                        .accessibilityIdentifier("filer.settings.sync.resetPrompt")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(LuskoToolWords.text("Words that keep a file out of a note"))
                FilerNoteEditor(text: $words, label: LuskoToolWords.text("Words that keep a file out of a note"), identifier: "filer.settings.sync.words", height: 64)
                HStack(spacing: 10) {
                    Button(LuskoToolWords.text("Save Words")) { update { $0.heldBackWords = FilerSyncSettings.words(from: words) } }
                        .disabled(FilerSyncSettings.words(from: words) == (settings.heldBackWords ?? FilerNoteHeldBack.defaultWords))
                        .accessibilityIdentifier("filer.settings.sync.saveWords")
                    Text(LuskoToolWords.text("One a line. Empty holds nothing back. Anything that looks like a password or key is always kept out.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            DisclosureGroup(LuskoToolWords.text("More"), isExpanded: $more) {
                ForEach(FilerSyncSettings.numbers) { number in
                    FilerSettingNumberRow(label: number.label, help: number.help, value: number.get(settings), identifier: "filer.settings.sync.\(number.id)") { typed in
                        update { number.apply(typed, to: &$0) }
                    }
                }
            }
            .accessibilityIdentifier("filer.settings.sync.more")
        }
        .onAppear {
            account = FilerService.syncAccount(config: service.config)
            prompt = settings.writePrompt
            words = (settings.heldBackWords ?? FilerNoteHeldBack.defaultWords).joined(separator: "\n")
        }
    }

    private func signIn() {
        signingIn = true
        signInNote = nil
        let config = service.config
        Task {
            do {
                account = try await FilerService.syncSignIn(config: config)
                checked = nil
            } catch {
                FilerService.record("Signing in to the sync server failed: \((error as? FilerSyncFailure)?.words ?? error.localizedDescription)")
                signInNote = ((error as? FilerSyncFailure)?.words ?? FilerSyncFailure.refused("the sign-in did not finish").words)
            }
            signingIn = false
        }
    }

    private func signOut() {
        let config = service.config
        Task {
            await FilerService.syncSignOut(config: config)
            account = nil
            checked = nil
        }
    }

    private func check() {
        checking = true
        checked = nil
        let connector = FilerService.syncConnector(config: service.config)
        Task {
            do {
                let folders = try await connector.listFolders()
                checked = String(format: LuskoToolWords.text("The sync server answered, with %@."), LuskoToolWords.counted(folders.count, one: "folder", many: "folders"))
            } catch {
                checked = (error as? FilerSyncFailure)?.words ?? FilerSyncFailure.unreachable().words
            }
            checking = false
        }
    }
}

/// A plain text box for a Form: the native one, framed, so it does not look unfinished on the grouped page.
struct FilerNoteEditor: View {
    @Binding var text: String
    let label: String
    let identifier: String
    let height: CGFloat

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12.5))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FilerTheme.ctl))
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}

/// A setting that is words, in a Form row. It saves when it is left or Return is pressed, not on every key.
struct FilerSettingTextRow: View {
    let label: String
    let value: String
    var placeholder = ""
    let identifier: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    private func save() {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if words != value { commit(words) }
    }

    // The title is the row's label (LabeledContent): a Lusko card form draws a bare TextField's title only as a placeholder.
    var body: some View {
        LabeledContent(LuskoToolWords.text(label)) {
            TextField(LuskoToolWords.text(label), text: $draft, prompt: Text(LuskoToolWords.text(placeholder)))
                .labelsHidden()
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { _, now in if !now { save() } }
                .onAppear { draft = value }
                .onChange(of: value) { _, saved in if !focused { draft = saved } }
                .accessibilityLabel(LuskoToolWords.text(label))
                .accessibilityIdentifier(identifier)
        }
    }
}

/// A setting that is a number, typed, in a Form row. It says its reason on hover and takes effect when it is left.
struct FilerSettingNumberRow: View {
    let label: String
    let help: String
    let value: Int
    let identifier: String
    let commit: (Int) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(LuskoToolWords.text(label)) {
            TextField(LuskoToolWords.text(label), text: $draft)
                .labelsHidden()
                .monospacedDigit()
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { _, now in if !now { save() } }
                .onAppear(perform: load)
                .onChange(of: value) { _, _ in if !focused { load() } }
                .accessibilityLabel(LuskoToolWords.text(label))
                .accessibilityIdentifier(identifier)
        }
        .help(LuskoToolWords.text(help))
    }

    private func load() { draft = value.formatted() }

    private func save() {
        if let typed = Int(draft.filter(\.isNumber)), typed != value { commit(typed) }
        load()
    }
}
