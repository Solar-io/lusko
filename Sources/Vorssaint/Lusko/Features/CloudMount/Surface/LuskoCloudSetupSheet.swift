// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5. The Add account / Sign in again sheet, driven by the H4 setup
// session (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §16, §18). APP-ONLY.
//
// The sheet model holds what the owner typed. The SESSION is behind
// `LuskoCloudSetupDriving`, implemented in `LuskoCloudMountSurface.swift`, so the
// fixture renderer can draw every step with no rcd. Wording and button choice come
// from the pure `LuskoCloudSetupScreens`.
//
// SECRETS. Secret field values and the client secret live in this model only for
// as long as the sheet is open. They are handed to the session once, cleared when a
// session ends in failure (Try Again asks for them again), and cleared when the sheet
// closes, whatever happened.

import SwiftUI

/// What the sheet needs from the live app. All callbacks arrive on the main queue.
@MainActor
protocol LuskoCloudSetupDriving: AnyObject {
    /// Accounts already in config.json, for the 32-account cap and id collisions.
    var existingAccountCount: Int { get }
    /// Runs the H4 session off the main thread. `phase` reports each step;
    /// `finished` reports the committed account (nil unless the phase is `.done`).
    func run(_ input: LuskoCloudSetupInput, reconnecting accountID: String?,
             phase: @escaping (LuskoCloudSetupPhase) -> Void,
             finished: @escaping (LuskoCloudAccount?) -> Void)
    func cancel()
    func mount(accountID: String)
    /// An open panel for the SFTP key file. Nil if the owner cancelled.
    func chooseKeyFile() -> String?
    /// The MEGA account that is already signed in (through Capture+), so the mount is one click.
    func megaSignedInEmail() -> String?
    /// `~/Cloud/<name>` for a finished account.
    func location(for account: LuskoCloudAccount) -> String
}

@MainActor
final class LuskoCloudSetupSheetModel: ObservableObject, Identifiable {
    let id = UUID()
    let mode: LuskoCloudSetupMode
    private let reconnectID: String?
    private weak var driver: LuskoCloudSetupDriving?

    @Published var step: LuskoCloudSetupStep
    @Published var kind: LuskoCloudProviderKind?
    @Published var label = ""
    @Published var fields: [String: String] = [:]
    @Published var advancedOpen = false
    @Published var clientID = ""
    @Published var clientSecret = ""
    @Published var issues: [LuskoCloudFormIssue] = []
    @Published private(set) var finished: LuskoCloudAccount?
    @Published var shouldClose = false

    init(driver: LuskoCloudSetupDriving?) {
        self.driver = driver
        mode = .add
        reconnectID = nil
        step = .chooseProvider
    }

    /// "Sign in again" on a kept account: straight to its details.
    init(driver: LuskoCloudSetupDriving?, reconnect account: LuskoCloudAccount) {
        self.driver = driver
        mode = .reconnect(label: account.label)
        reconnectID = account.id
        kind = account.type
        label = account.label
        step = .details
        if account.type == .mega, let email = account.megaAccount { fields["email"] = email }
    }

    /// A model for a fixture: any step, any typed values, no driver.
    init(fixture: LuskoCloudMountFixtures.Sheet) {
        driver = nil
        mode = fixture.mode
        reconnectID = nil
        step = fixture.step
        kind = fixture.kind
        label = fixture.label
        fields = fixture.fields
        advancedOpen = fixture.advancedOpen
        issues = fixture.issues
        if fixture.advancedOpen { clientID = "1234567890-mixer.apps.googleusercontent.com" }
        if case .session(.done) = fixture.step, let kind = fixture.kind {
            finished = LuskoCloudMountFixtures.account("dropbox", fixture.label, kind)
        }
    }

    var screen: LuskoCloudSetupScreen {
        LuskoCloudSetupScreens.screen(step: step, kind: kind, mode: mode,
                                      label: finished?.label ?? label,
                                      location: finished.map { driver?.location(for: $0) ?? "~/Cloud/" + $0.mountName }
                                          ?? "~/Cloud/" + label)
    }

    var formFields: [LuskoCloudFormField] {
        guard let kind else { return [] }
        switch LuskoCloudProviders.provider(for: kind).auth {
        case .form(let table): return table
        case .megaSDK:         return LuskoCloudProviders.megaFields
        case .oauth:           return []
        }
    }

    /// The MEGA code field appears only when MEGA asked for a code.
    func showsField(_ field: LuskoCloudFormField) -> Bool {
        guard kind == .mega, field.key == "code" else { return true }
        if case .session(.failed(let failure)) = step { return failure == .megaCodeRequired || failure == .megaWrongCode }
        return false
    }

    var isOAuth: Bool {
        guard let kind, case .oauth = LuskoCloudProviders.provider(for: kind).auth else { return false }
        return true
    }

    func choose(_ kind: LuskoCloudProviderKind) {
        self.kind = kind
        if label.isEmpty || LuskoCloudProviders.all.contains(where: { $0.title == label }) {
            label = LuskoCloudProviders.provider(for: kind).title
        }
        fields = [:]
        issues = []
        if case .form(let table) = LuskoCloudProviders.provider(for: kind).auth,
           let first = table.first, !LuskoCloudSetupCopy.field(first.key, kind: kind).choices.isEmpty {
            fields[first.key] = LuskoCloudSetupCopy.field(first.key, kind: kind).choices.first
        }
        if kind == .webdav { fields["vendor"] = "other" }
        if kind == .mega, let email = driver?.megaSignedInEmail() { fields["email"] = email }
        step = .details
    }

    private var input: LuskoCloudSetupInput? {
        guard let kind else { return nil }
        var input = LuskoCloudSetupInput(kind: kind, label: label)
        if isOAuth {
            let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            if advancedOpen, !id.isEmpty {
                input.userClient = LuskoCloudClientCredentials(
                    clientID: id, clientSecret: clientSecret.isEmpty ? nil : clientSecret)
            }
        } else {
            input.fields = fields.filter { !$0.value.isEmpty }
        }
        return input
    }

    func submit() {
        guard let input else { return }
        let found = LuskoCloudSetupForm.validate(input, existingCount: reconnectID == nil
                                                    ? (driver?.existingAccountCount ?? 0) : 0)
        issues = found
        guard found.isEmpty, let driver else { return }
        step = .session(.checkingPort)
        driver.run(input, reconnecting: reconnectID, phase: { [weak self] phase in
            guard let self else { return }
            self.step = .session(phase)
            // A code step keeps the typed password: the code is the only thing still missing.
            if case .failed(let failure) = phase, !failure.keepsSecrets { self.clearSecrets() }
        }, finished: { [weak self] account in
            self?.finished = account
        })
    }

    func perform(_ button: LuskoCloudSetupButton) {
        switch button {
        case .back:
            step = .chooseProvider
            issues = []
        case .cancel:
            driver?.cancel()
            close()
        case .continueInBrowser, .connect:
            submit()
        case .tryAgain:
            step = .details
        case .mountNow:
            if let finished { driver?.mount(accountID: finished.id) }
            close()
        case .done:
            close()
        }
    }

    func chooseKeyFile() {
        if let path = driver?.chooseKeyFile() { fields["key_file"] = path }
    }

    func clearSecrets() {
        for field in formFields where field.isSecret { fields[field.key] = "" }
        clientSecret = ""
    }

    func close() {
        clearSecrets()
        shouldClose = true
    }
}

struct LuskoCloudSetupSheet: View {
    @ObservedObject var model: LuskoCloudSetupSheetModel
    var onClose: () -> Void = {}

    var body: some View {
        let screen = model.screen
        VStack(alignment: .leading, spacing: 14) {
            header(screen)
            switch model.step {
            case .chooseProvider:
                providerGrid
            case .details, .session(.idle):
                form(editable: true)
            case .session(.failed(.invalidInput)), .session(.failed(.megaCodeRequired)), .session(.failed(.megaWrongCode)):
                form(editable: true)
            default:
                EmptyView()
            }
            if !model.issues.isEmpty, let kind = model.kind {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.issues.enumerated()), id: \.offset) { _, issue in
                        Label(LuskoCloudSetupCopy.issue(issue, kind: kind), systemImage: "exclamationmark.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(LuskoCloudPalette.color(.critical))
                    }
                }
            }
            if screen.showsNetworkNotice {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "network").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(LuskoCloudMountStrings.networkNotice)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            buttons(screen)
        }
        .padding(20)
        .frame(width: 500)
        .presentationBackground(LuskoTheme.surface)
        .onChange(of: model.shouldClose) { _, close in if close { onClose() } }
        .onDisappear { model.clearSecrets() }
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ screen: LuskoCloudSetupScreen) -> some View {
        let isSession: Bool = { if case .session = model.step { return true } else { return false } }()
        if isSession, model.step != .session(.idle) {
            HStack(alignment: .top, spacing: 14) {
                Group {
                    if screen.showsSpinner {
                        ProgressView().controlSize(.regular)
                    } else {
                        Image(systemName: screen.tone == .positive ? "checkmark.circle"
                              : screen.tone == .caution ? "person.badge.clock"
                              : screen.tone == .critical ? "exclamationmark.triangle" : "info.circle")
                            .font(.system(size: 26, weight: .regular))
                            .foregroundStyle(LuskoCloudPalette.color(screen.tone == .neutral ? .progress : screen.tone))
                    }
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Text(screen.title).font(.system(size: 15, weight: .semibold))
                    if let detail = screen.detail {
                        Text(detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 6)
        } else {
            HStack(alignment: .top, spacing: 12) {
                if let kind = model.kind, model.step != .chooseProvider {
                    LuskoCloudProviderTile(symbolName: LuskoCloudSurface.symbol(for: kind), size: 36)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(screen.title).font(.system(size: 15, weight: .semibold))
                    if let detail = screen.detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: Step 1

    private var providerGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(LuskoCloudProviders.all, id: \.kind) { provider in
                Button { model.choose(provider.kind) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        LuskoCloudProviderTile(symbolName: LuskoCloudSurface.symbol(for: provider.kind), size: 28)
                        Text(provider.title).font(.system(size: 12.5, weight: .semibold))
                        Text(LuskoCloudSetupCopy.providerLine(provider.kind))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .padding(10)
                    .contentShape(Rectangle())
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LuskoTheme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(LuskoTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(provider.title)
            }
        }
    }

    // MARK: Step 2

    private func form(editable: Bool) -> some View {
        Form {
            // Text fields sit in a LabeledContent so their title stays the row's label: a Lusko card form
            // (`.formStyle(.mixer)`) draws a bare TextField's title only as a placeholder.
            if case .add = model.mode {
                LabeledContent(LuskoCloudSetupSheetStrings.nameLabel) {
                    TextField(LuskoCloudSetupSheetStrings.nameLabel, text: $model.label,
                              prompt: Text(LuskoCloudSetupSheetStrings.namePlaceholder))
                        .labelsHidden()
                }
            }
            if let kind = model.kind {
                ForEach(model.formFields.filter { model.showsField($0) }, id: \.key) { field in
                    fieldRow(field, kind: kind)
                }
                if kind == .mega {
                    Text(LuskoCloudSetupSheetStrings.megaDeleteNotice)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.isOAuth {
                    DisclosureGroup(LuskoCloudSetupSheetStrings.advanced, isExpanded: $model.advancedOpen) {
                        LabeledContent(LuskoCloudSetupSheetStrings.clientID) {
                            TextField(LuskoCloudSetupSheetStrings.clientID, text: $model.clientID,
                                      prompt: Text("Required for this option"))
                                .labelsHidden()
                        }
                        LabeledContent(LuskoCloudSetupSheetStrings.clientSecret) {
                            SecureField(LuskoCloudSetupSheetStrings.clientSecret, text: $model.clientSecret,
                                        prompt: Text("Leave empty if your client has none"))
                                .labelsHidden()
                        }
                        Text(LuskoCloudSetupSheetStrings.advancedDetail)
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .formStyle(.mixer)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, -20)
        .disabled(!editable)
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { model.fields[key] ?? "" }, set: { model.fields[key] = $0 })
    }

    @ViewBuilder
    private func fieldRow(_ field: LuskoCloudFormField, kind: LuskoCloudProviderKind) -> some View {
        let copy = LuskoCloudSetupCopy.field(field.key, kind: kind)
        if !copy.choices.isEmpty {
            Picker(copy.label, selection: binding(field.key)) {
                ForEach(copy.choices, id: \.self) { Text($0).tag($0) }
            }
        } else if field.isSecret {
            LabeledContent(copy.label) {
                SecureField(copy.label, text: binding(field.key), prompt: Text(copy.placeholder)).labelsHidden()
            }
        } else if field.key == "key_file" {
            LabeledContent(copy.label) {
                HStack {
                    TextField(copy.label, text: binding(field.key), prompt: Text(copy.placeholder)).labelsHidden()
                    Button(LuskoCloudSetupSheetStrings.chooseKeyFile) { model.chooseKeyFile() }
                }
            }
        } else {
            LabeledContent(copy.label) {
                TextField(copy.label, text: binding(field.key), prompt: Text(copy.placeholder)).labelsHidden()
            }
        }
    }

    // MARK: Buttons

    private func buttons(_ screen: LuskoCloudSetupScreen) -> some View {
        HStack {
            if let leading = screen.leading {
                Button(leading.title) { model.perform(leading) }
            }
            Spacer()
            if let secondary = screen.secondary {
                Button(secondary.title) { model.perform(secondary) }
                    .keyboardShortcut(.cancelAction)
            }
            if let primary = screen.primary {
                Button(primary.title) { model.perform(primary) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.luskoProminent)
            }
        }
    }
}
