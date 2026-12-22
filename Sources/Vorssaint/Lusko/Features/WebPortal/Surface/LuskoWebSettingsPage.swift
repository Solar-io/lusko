// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Settings › Web Portal: the one page where sites are configured (WEB-PORTAL-REDESIGN §6, as amended by §0).
// APP-ONLY (Surface/). Lusko's rule: one settings page plus the menu bar, nothing that opens another page, window or
// fold-out. Editing a row opens it in place, on this page.
//
// Two cards. Sites first, because that is why anyone comes here: one row per site (logo, name, address, Open, Edit),
// the open row's eight settings, and "Add a site" as the last band. Then Advanced. Everything about a site is on its
// row; nothing about sites is set page-wide (solar.io, 2026-12-20).

import AppKit
import SwiftUI

struct LuskoWebSettingsPage: View {
    @State private var sessions = LuskoWebPortalService.shared.orderedSessions
    @State private var openIDs = LuskoWebPanels.openRecordIDs
    @State private var editingID: String?
    @State private var removal: LuskoWebPortalService.Removal?

    @State private var address = ""
    @State private var typedName = ""
    @State private var addState: AddState = .idle
    @FocusState private var addressFocused: Bool

    @State private var inspector = UserDefaults.standard.bool(forKey: LuskoWebPortalKeys.inspectorEnabled)
    @State private var sweepSummary: String?

    private var service: LuskoWebPortalService { .shared }

    enum AddState: Equatable {
        case idle
        case checking(String)
        case added(String)
        case notWeb
        case unreachable(String)
    }

    var body: some View {
        Form {
            sitesSection
            advancedSection
        }
        .onReceive(NotificationCenter.default.publisher(for: LuskoWebPortalService.sessionsDidChange)) { _ in
            sessions = service.orderedSessions
            if let editingID, service.session(for: editingID) == nil { self.editingID = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: LuskoWebPanels.didChange)) { _ in
            openIDs = LuskoWebPanels.openRecordIDs
        }
        .onReceive(NotificationCenter.default.publisher(for: LuskoWebPortalService.editRequested)) { _ in
            takeEditRequest()
        }
        .onAppear {
            sessions = service.orderedSessions
            openIDs = LuskoWebPanels.openRecordIDs
            takeEditRequest()
            if sessions.isEmpty { addressFocused = true }
        }
        // The Undo strip lasts until you leave the page (§6.5).
        .onDisappear { removal = nil }
    }

    private func takeEditRequest() {
        if let id = service.takeEditRequest(), service.session(for: id) != nil { editingID = id }
    }

    // MARK: Sites

    private var sitesSection: some View {
        Section {
            ForEach(listItems) { item in
                switch item.kind {
                case .site(let session):
                    LuskoWebSiteRow(session: session,
                                    isEditing: editingID == session.record.id,
                                    isOpen: openIDs.contains(session.record.id),
                                    toggleEdit: { toggleEdit(session.record.id) },
                                    remove: { remove(session.record.id) })
                case .undo(let removal):
                    undoStrip(removal)
                }
            }
            if sessions.isEmpty && removal == nil {
                Text(LuskoWebStrings.noSites)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.muted)
                    .frame(minHeight: 28, alignment: .leading)
            }
            addBand
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(LuskoWebStrings.sitesSection)
                if !sessions.isEmpty {
                    Text("\(sessions.count)")
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(LuskoTheme.muted)
                }
                Spacer(minLength: 8)
                if let status = statusLine {
                    Text(status)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    /// "YouTube is open."
    private var statusLine: String? {
        let open = sessions.filter { openIDs.contains($0.record.id) }.map(\.record.displayName)
        return LuskoWebStrings.status(openNames: open)
    }

    private struct ListItem: Identifiable {
        enum Kind {
            case site(LuskoWebSession)
            case undo(LuskoWebPortalService.Removal)
        }
        let id: String
        let kind: Kind
    }

    /// The sites, with the Undo strip where the removed one was.
    private var listItems: [ListItem] {
        var items = sessions.map { ListItem(id: $0.record.id, kind: .site($0)) }
        if let removal {
            items.insert(ListItem(id: "undo." + removal.record.id, kind: .undo(removal)),
                         at: min(removal.index, items.count))
        }
        return items
    }

    private func toggleEdit(_ id: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            editingID = editingID == id ? nil : id
        }
    }

    private func remove(_ id: String) {
        guard let removed = service.removeSite(id) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            editingID = nil
            removal = removed
        }
    }

    private func undoStrip(_ removal: LuskoWebPortalService.Removal) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LuskoTheme.muted)
                .frame(width: 30)
                .accessibilityHidden(true)
            Text(LuskoWebStrings.removed(removal.record.displayName))
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                service.restore(removal)
                withAnimation(.easeOut(duration: 0.15)) { self.removal = nil }
            } label: {
                Text(LuskoWebStrings.undoButton)
            }
            .buttonStyle(LuskoWebPageButtonStyle(kind: .plain, height: 28))
            .keyboardShortcut("z", modifiers: .command)
            .accessibilityIdentifier("web.settings.undo")
        }
        .frame(minHeight: 40)
    }

    // MARK: Add a site (§6.3)

    private var addBand: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LuskoWebStrings.addTitle)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(LuskoTheme.ink)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    addressField.frame(minWidth: 200)
                    nameField.frame(width: 150)
                    addButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    addressField
                    nameField
                    addButton
                }
            }
            addStatus
            Text(LuskoWebStrings.addHelp)
                .font(.system(size: 11.5))
                .foregroundStyle(LuskoTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private var addressField: some View {
        TextField(LuskoWebStrings.addAddressPlaceholder, text: $address)
            .focused($addressFocused)
            .onSubmit { add() }
            .accessibilityLabel(LuskoWebStrings.addressLabel)
            .accessibilityIdentifier("web.settings.add.address")
    }

    private var nameField: some View {
        TextField(LuskoWebStrings.addNamePlaceholder, text: $typedName)
            .onSubmit { add() }
            .accessibilityLabel(LuskoWebStrings.nameLabel)
            .accessibilityIdentifier("web.settings.add.name")
    }

    private var isChecking: Bool {
        if case .checking = addState { return true }
        return false
    }

    private var addButton: some View {
        Button { add() } label: {
            Text(LuskoWebStrings.addButton)
        }
        .buttonStyle(LuskoWebPageButtonStyle(kind: .accent, height: 32))
        .disabled(isChecking || address.trimmingCharacters(in: .whitespaces).isEmpty)
        .accessibilityIdentifier("web.settings.add")
    }

    @ViewBuilder
    private var addStatus: some View {
        switch addState {
        case .idle:
            EmptyView()
        case .checking(let host):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(LuskoWebStrings.checking(host))
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.muted)
            }
        case .added(let name):
            Text(LuskoWebStrings.added(name))
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.ok)
        case .notWeb:
            Text(LuskoWebStrings.addressInvalid)
                .font(.system(size: 12))
                .foregroundStyle(LuskoTheme.bad)
        case .unreachable(let host):
            HStack(spacing: 10) {
                Text(LuskoWebStrings.unreachable(host))
                    .font(.system(size: 12))
                    .foregroundStyle(LuskoTheme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { add(anyway: true) } label: {
                    Text(LuskoWebStrings.addAnyway)
                }
                .buttonStyle(LuskoWebPageButtonStyle(kind: .plain, height: 28))
                .accessibilityIdentifier("web.settings.add.anyway")
            }
        }
    }

    private func add(anyway: Bool = false) {
        guard !isChecking else { return }
        let typedAddress = address
        guard let url = LuskoWebURLInput.normalized(typedAddress), let host = url.host(), !host.isEmpty else {
            addState = typedAddress.trimmingCharacters(in: .whitespaces).isEmpty ? .idle : .notWeb
            return
        }
        addState = anyway ? .idle : .checking(LuskoWebAddress.short(url) ?? host)
        Task { @MainActor in
            let outcome = await service.addSite(address: typedAddress, name: typedName, anyway: anyway,
                                                check: LuskoWebSiteCheck.run)
            switch outcome {
            case .added(_, let name):
                address = ""
                typedName = ""
                removal = nil
                addState = .added(name)
                addressFocused = true
            case .notWeb:
                addState = .notWeb
            case .unreachable(let host):
                addState = .unreachable(host)
            }
        }
    }

    // MARK: Advanced (§6.6)

    private var advancedSection: some View {
        Section(LuskoWebStrings.advancedSection) {
            VStack(alignment: .leading, spacing: 3) {
                Toggle(LuskoWebStrings.inspectorToggle, isOn: Binding(
                    get: { inspector },
                    set: {
                        inspector = $0
                        UserDefaults.standard.set($0, forKey: LuskoWebPortalKeys.inspectorEnabled)
                    }))
                    .font(.system(size: 13))
                note(LuskoWebStrings.inspectorNote)
            }
            advancedRow(LuskoWebStrings.sweepLabel, note: sweepSummary ?? LuskoWebStrings.sweepNote) {
                Button {
                    Task { @MainActor in
                        let result = await LuskoWebDataStores.sweep(records: service.recordsKeptBySweep)
                        sweepSummary = LuskoWebDataStores.summary(of: result)
                    }
                } label: {
                    Text(LuskoWebStrings.sweepButton)
                }
                .buttonStyle(LuskoWebPageButtonStyle(kind: .plain, height: 28))
            }
            advancedRow(LuskoWebStrings.configFileLabel, note: LuskoWebStrings.configFileNote) {
                Button { LuskoWebSettingsPage.showConfigFile() } label: {
                    Text(LuskoWebStrings.showConfigFile)
                }
                .buttonStyle(LuskoWebPageButtonStyle(kind: .plain, height: 28))
            }
        }
    }

    private func advancedRow<Control: View>(_ title: String, note text: String,
                                            @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(LuskoTheme.ink)
                note(text)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(LuskoTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func showConfigFile() {
        NSWorkspace.shared.activateFileViewerSelecting([LuskoConfigStore.shared.fileURL])
    }
}

// MARK: - One site

private struct LuskoWebSiteRow: View {
    let session: LuskoWebSession
    let isEditing: Bool
    let isOpen: Bool
    let toggleEdit: () -> Void
    let remove: () -> Void

    private var record: LuskoWebAppRecord { session.record }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isEditing {
                LuskoWebSiteEditor(session: session, remove: remove)
                    .id(record.id)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .background(
            Rectangle()
                .fill(isEditing ? LuskoTheme.accentSoft.opacity(0.45) : Color.clear)
                .padding(.horizontal, -10)
                .padding(.vertical, -8))
        .contextMenu {
            Button(LuskoWebStrings.openButton) { LuskoWebPanels.show(record.id) }
            Button(LuskoWebStrings.editButton, action: toggleEdit)
            Divider()
            Button(LuskoWebStrings.removeButton, role: .destructive, action: remove)
        }
        .task(id: session.controller?.isWarm == true) { session.refreshResourceUsage() }
    }

    private var problem: LuskoConfigProblem? {
        session.problems.first { $0.severity == .error }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            // Clicking anywhere but the buttons toggles Edit (§6.2).
            HStack(spacing: 12) {
                LuskoWebSiteLogo(session: session, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(record.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(LuskoTheme.ink)
                            .lineLimit(1)
                        if problem != nil { LuskoWebOutlineTag(text: LuskoWebStrings.cantLoadTag) }
                    }
                    subtitle
                    if let problem {
                        Text(problem.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(LuskoTheme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggleEdit)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(isEditing ? LuskoToolWords.text("Closes its settings") : LuskoToolWords.text("Shows its settings"))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(placementLabel)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .lineLimit(1)
                        .fixedSize()
                    buttons
                }
                buttons
            }
        }
        .frame(minHeight: 40)
    }

    private var subtitle: some View {
        HStack(spacing: 0) {
            Text(LuskoWebAddress.short(session.environment?.url) ?? "")
                .foregroundStyle(LuskoTheme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            if let controller = session.controller, controller.isWarm,
               let loaded = LuskoWebStrings.loaded(state: controller.state, megabytes: megabytes) {
                Text("  ·  ").foregroundStyle(LuskoTheme.muted)
                Text(loaded)
                    .foregroundStyle(LuskoTheme.ok)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.system(size: 11.5))
    }

    private var megabytes: Int? {
        let usage = session.resourceUsage
        guard usage.attribution == .measured, usage.residentBytes > 0 else { return nil }
        return Int((Double(usage.residentBytes) / 1_048_576).rounded())
    }

    private var placementLabel: String {
        switch record.menuBar {
        case .own: return LuskoWebStrings.placementOwn
        case .menu: return LuskoWebStrings.placementMenu
        case .off: return LuskoWebStrings.placementOff
        }
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button { LuskoWebPanels.show(record.id) } label: {
                Text(LuskoWebStrings.openButton)
            }
            .buttonStyle(LuskoWebPageButtonStyle(kind: isOpen ? .accent : .plain, height: 28))
            .accessibilityIdentifier("web.settings.open.\(record.id)")

            Button(action: toggleEdit) {
                Text(isEditing ? LuskoWebStrings.doneButton : LuskoWebStrings.editButton)
            }
            .buttonStyle(LuskoWebPageButtonStyle(kind: isEditing ? .accent : .plain, height: 28))
            .keyboardShortcut(isEditing ? .cancelAction : nil)
            .accessibilityIdentifier("web.settings.edit.\(record.id)")
        }
        .fixedSize()
    }
}

// MARK: - Edit in place (§6.4)

private struct LuskoWebSiteEditor: View {
    let session: LuskoWebSession
    let remove: () -> Void

    @State private var addressDraft: String
    @State private var addressError: String?
    @FocusState private var addressFocused: Bool

    init(session: LuskoWebSession, remove: @escaping () -> Void) {
        self.session = session
        self.remove = remove
        _addressDraft = State(initialValue: session.record.environments.first?.url.absoluteString ?? "")
    }

    private var record: LuskoWebAppRecord { session.record }
    private var service: LuskoWebPortalService { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field(LuskoWebStrings.nameLabel) {
                TextField(LuskoWebStrings.nameLabel, text: binding(\.displayName))
                    .labelsHidden()
                    .accessibilityIdentifier("web.settings.name")
            }
            field(LuskoWebStrings.addressLabel) { addressControl }
            field(LuskoWebStrings.iconLabel) { iconControl }
            field(LuskoWebStrings.menuBarLabel,
                  note: record.menuBar == .off ? LuskoWebStrings.menuBarOffNote : nil) {
                choice([LuskoWebMenuBarPlacement.own, .menu, .off], selection: binding(\.menuBar)) {
                    switch $0 {
                    case .own: return LuskoWebStrings.menuBarOwn
                    case .menu: return LuskoWebStrings.menuBarMenu
                    case .off: return LuskoWebStrings.menuBarOff
                    }
                }
            }
            // The panel's size and Keep on top (solar.io, 2026-12-21). The panel's own bar offers both too.
            field(LuskoWebStrings.sizeLabel, note: LuskoWebStrings.sizeNote(record.panelSize)) {
                choice(LuskoWebPanelSize.allCases, selection: binding(\.panelSize)) { LuskoWebStrings.sizeName($0) }
            }
            field(LuskoWebStrings.pinLabel, note: LuskoWebStrings.keepOnTopNote) {
                Toggle(LuskoWebStrings.keepOnTop, isOn: binding(\.keepOnTop))
                    .toggleStyle(LuskoSwitchStyle())
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink)
                    .fixedSize()
                    .accessibilityIdentifier("web.settings.keepOnTop")
            }
            field(LuskoWebStrings.closeLabel, note: LuskoWebStrings.keepWarmNote) {
                choice([LuskoKeepWarmPolicy.always, .grace, .never], selection: binding(\.keepWarm)) {
                    switch $0 {
                    case .always: return LuskoWebStrings.keepLoaded
                    case .grace: return LuskoWebStrings.unloadLater
                    case .never: return LuskoWebStrings.unloadNow
                    }
                }
            }
            field(LuskoWebStrings.linksLabel, note: LuskoWebStrings.linksNote) {
                choice(linkOptions, selection: binding(\.externalLinkPolicy)) {
                    switch $0 {
                    case .openInDefaultBrowser: return LuskoWebStrings.linksBrowser
                    case .allowInPanel: return LuskoWebStrings.linksPanel
                    case .ask: return LuskoWebStrings.linksAsk
                    }
                }
            }

            let configOnly = LuskoWebSiteMetadata.configOnlyOptions(record)
            if !configOnly.isEmpty {
                HStack(alignment: .center, spacing: 10) {
                    Text(LuskoWebStrings.configNote(configOnly))
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { LuskoWebSettingsPage.showConfigFile() } label: {
                        Text(LuskoWebStrings.showConfigFile)
                    }
                    .buttonStyle(LuskoWebPageButtonStyle(kind: .plain, height: 28))
                }
            }

            HStack(spacing: 12) {
                Button(action: remove) {
                    Label(LuskoWebStrings.removeButton, systemImage: "trash")
                }
                .buttonStyle(LuskoWebPageButtonStyle(kind: .danger, height: 32))
                .accessibilityIdentifier("web.settings.remove.\(record.id)")
                Spacer(minLength: 8)
                Text(LuskoWebStrings.savesNote)
                    .font(.system(size: 11.5))
                    .foregroundStyle(LuskoTheme.muted)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.top, 2)
        }
        .padding(.bottom, 4)
    }

    // MARK: Fields

    private func field<Control: View>(_ title: String, note: String? = nil,
                                      @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink2)
                .frame(width: 88, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                control()
                if let note {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Lusko's segmented choice when it fits, a menu when the page is too narrow for it.
    private func choice<Value: Hashable>(_ options: [Value], selection: Binding<Value>,
                                         title: @escaping (Value) -> String) -> some View {
        ViewThatFits(in: .horizontal) {
            LuskoSegmented(options: options, selection: selection, title: title)
            Picker("", selection: selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    private var linkOptions: [LuskoExternalLinkPolicy] {
        // "Ask each time" stays valid from the config file and shows only for a site that uses it.
        record.externalLinkPolicy == .ask ? [.openInDefaultBrowser, .allowInPanel, .ask]
            : [.openInDefaultBrowser, .allowInPanel]
    }

    @ViewBuilder
    private var addressControl: some View {
        if record.environments.count > 1 {
            // Two or more addresses (Work, Home) are set in the config file; the row's note says so.
            Text(LuskoWebAddress.short(record.environment(selected: nil)?.url) ?? "")
                .font(.system(size: 12.5))
                .foregroundStyle(LuskoTheme.ink)
                .textSelection(.enabled)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                TextField(LuskoWebStrings.addressLabel, text: $addressDraft)
                    .labelsHidden()
                    .focused($addressFocused)
                    .onSubmit(commitAddress)
                    .onChange(of: addressFocused) { _, focused in if !focused { commitAddress() } }
                    .accessibilityIdentifier("web.settings.address")
                if let addressError {
                    Text(addressError)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.bad)
                }
            }
        }
    }

    @ViewBuilder
    private var iconControl: some View {
        let icon = LuskoWebSiteIcon.choice(for: session)
        if case .symbol(let name) = icon {
            HStack(spacing: 8) {
                LuskoWebSiteLogo(session: session, size: 22)
                Text("\(LuskoWebStrings.iconSymbol): \(name)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(LuskoTheme.ink)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    LuskoWebSiteLogo(session: session, size: 22)
                    choice([LuskoWebIconStyle.logo, .letter], selection: binding(\.iconStyle)) {
                        $0 == .logo ? LuskoWebStrings.iconLogo : LuskoWebStrings.iconLetter
                    }
                }
                if record.iconStyle == .logo, LuskoWebSiteIcon.logo(for: session) == nil {
                    Text(LuskoWebStrings.iconNoLogoNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(LuskoTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Saving

    private func binding<Value>(_ keyPath: WritableKeyPath<LuskoWebAppRecord, Value>) -> Binding<Value> {
        Binding(get: { record[keyPath: keyPath] },
                set: { newValue in
                    var next = record
                    next[keyPath: keyPath] = newValue
                    service.save(next)
                })
    }

    /// Saved on Return or when the field loses focus, never per keystroke. An address that isn't a web address is
    /// named under the field and not saved. The allowed sites follow the address only while they are still the
    /// default; a list someone edited in the config file is theirs.
    private func commitAddress() {
        guard let environment = record.environments.first else { return }
        let trimmed = addressDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != environment.url.absoluteString else { addressError = nil; return }
        guard let url = LuskoWebURLInput.normalized(trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else {
            addressError = LuskoWebStrings.addressInvalid
            return
        }
        addressError = nil
        var next = record
        var updated = environment
        if LuskoWebURLInput.isDefaultAllowedHosts(environment.allowedHosts, for: environment.url) {
            updated.allowedHosts = LuskoWebURLInput.defaultAllowedHosts(for: url)
        }
        updated.url = url
        next.environments[0] = updated
        service.save(next)
        addressDraft = url.absoluteString
    }
}

// MARK: - Pieces

/// A site's logo, or its letters on an accent tile, or the config file's symbol.
struct LuskoWebSiteLogo: View {
    let session: LuskoWebSession
    let size: CGFloat

    var body: some View {
        let radius = size * 0.24
        Group {
            switch LuskoWebSiteIcon.choice(for: session) {
            case .logo:
                if let logo = LuskoWebSiteIcon.logo(for: session) {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                }
            case .letter(let letters):
                Text(letters.uppercased())
                    .font(.system(size: size * (letters.count > 1 ? 0.38 : 0.48), weight: .bold))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LuskoTheme.accentSoft)
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(LuskoTheme.accentInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LuskoTheme.accentSoft)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A status tag: short uppercase text in a thin border, status colour on the text and the border only.
private struct LuskoWebOutlineTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(LuskoTheme.warn)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(LuskoTheme.warn, lineWidth: 1))
            .fixedSize()
    }
}

/// The page's buttons: fully labelled, the whole face clickable, at least `height` tall (28 pt for Open, Edit and
/// Done; 32 pt for Add site and Remove site, §6.2-6.4).
struct LuskoWebPageButtonStyle: ButtonStyle {
    enum Kind { case plain, accent, danger }

    let kind: Kind
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind, height: height)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: LuskoTheme.rowRadius, style: .continuous)
            configuration.label
                .font(.system(size: height >= 32 ? 13 : 12.5, weight: kind == .plain ? .medium : .semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, height >= 32 ? 14 : 12)
                .frame(minHeight: height)
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(border, lineWidth: 1))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { hovering = $0 }
                .luskoFocusRing(shape)
        }

        private var foreground: Color {
            switch kind {
            case .plain: return LuskoTheme.ink
            case .accent: return LuskoTheme.onAccent
            case .danger: return LuskoTheme.bad
            }
        }

        private var fill: Color {
            let pressed = configuration.isPressed
            switch kind {
            case .plain: return pressed ? LuskoTheme.sunk : (hovering ? LuskoTheme.well : LuskoTheme.surface)
            case .accent: return pressed ? LuskoTheme.accent.opacity(0.85) : LuskoTheme.accent
            case .danger: return pressed ? LuskoTheme.bad.opacity(0.12) : (hovering ? LuskoTheme.bad.opacity(0.06) : .clear)
            }
        }

        private var border: Color {
            switch kind {
            case .plain: return LuskoTheme.line
            case .accent: return .clear
            case .danger: return LuskoTheme.bad
            }
        }
    }
}
