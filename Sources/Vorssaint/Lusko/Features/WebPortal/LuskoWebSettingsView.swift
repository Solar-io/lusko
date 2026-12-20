// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The Web Portal settings page.
//
// Ported from `WebModuleSettings` + `WebAppsEditor` in the pre-fork
// repository, merged into one page because there is now one FEATURE with N
// instances rather than N modules each with their own settings scene.
//
// Everything is read out of the live config store at render time. Editing a
// field writes `config.json` through `LuskoConfigStore`, which is the same file
// a person edits in `vim` and a script edits with `jq` — there is no second
// source of truth, and that is the requirement (ARCH §1.3) upstream's
// `UserDefaults`-only model would have broken.

import SwiftUI
import AppKit

struct LuskoWebPortalSettings: View {
    /// `.app` is the Web Portal window (the web apps and the selected one's editor), `.settings` the Settings
    /// page (storage and the inspector), `.whole` both.
    var part: LuskoAppPart = .whole
    @State private var selection: String?
    @State private var revision = 0
    /// The list shown. Refreshed from `sessionsDidChange` (as the frame view does), because the service is
    /// not observable and a counter nothing reads does not redraw the empty state after +.
    @State private var sessions = LuskoWebPortalService.shared.orderedSessions
    @State private var sweepSummary: String?

    private var service: LuskoWebPortalService { .shared }

    var body: some View {
        Form {
            if part.showsApp {
                appsSection
                if let session = selectedSession {
                    LuskoWebAppEditor(session: session, revision: $revision)
                }
            }
            if part.showsSettings {
                storageSection
                inspectorSection
            }
        }
        // Its form style comes from the surface that hosts it (`.formStyle(.mixer)`): this file is built
        // into the test binary, which has no Lusko/Bridge.
        .onReceive(NotificationCenter.default.publisher(
            for: LuskoConfigService.didChangeExternally)) { _ in
            revision += 1
            sessions = service.orderedSessions
        }
        .onReceive(NotificationCenter.default.publisher(
            for: LuskoWebPortalService.sessionsDidChange)) { _ in
            sessions = service.orderedSessions
        }
    }

    private var selectedSession: LuskoWebSession? {
        guard let selection else { return sessions.first }
        return sessions.first { $0.record.id == selection } ?? sessions.first
    }

    private var appsSection: some View {
        Section(LuskoWebStrings.appsSection) {
            if sessions.isEmpty {
                Text(LuskoWebStrings.noApps)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sessions, id: \.record.id) { session in
                    LuskoWebAppRow(session: session,
                                   isSelected: (selectedSession?.record.id == session.record.id),
                                   onSelect: { selection = session.record.id })
                }
            }

            HStack(spacing: 8) {
                Button {
                    // Select the new row at once: the editor appears and a second press is visibly a second app.
                    selection = service.addRecord()
                    sessions = service.orderedSessions
                    revision += 1
                } label: {
                    Image(systemName: "plus")
                }
                .help(LuskoWebStrings.addButton)

                Button {
                    if let id = selectedSession?.record.id {
                        service.removeRecord(id)
                        selection = nil
                        revision += 1
                    }
                } label: { Image(systemName: "minus") }
                .disabled(selectedSession == nil)
                .help(LuskoWebStrings.removeButton)

                Spacer()
            }
            .buttonStyle(.borderless)
        }
    }

    private var storageSection: some View {
        Section(LuskoWebStrings.storageSection) {
            Button(LuskoWebStrings.sweepButton) {
                Task {
                    let result = await LuskoWebDataStores.sweep(records: service.records)
                    sweepSummary = LuskoWebDataStores.summary(of: result)
                }
            }
            if let sweepSummary {
                Text(sweepSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var inspectorSection: some View {
        Section {
            Toggle(LuskoWebStrings.inspectorToggle, isOn: Binding(
                get: { UserDefaults.standard.bool(forKey: LuskoWebPortalKeys.inspectorEnabled) },
                set: {
                    UserDefaults.standard.set($0, forKey: LuskoWebPortalKeys.inspectorEnabled)
                    revision += 1
                }))
            Text(LuskoWebStrings.inspectorNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - One row

private struct LuskoWebAppRow: View {
    let session: LuskoWebSession
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .onTapGesture(perform: onSelect)

            VStack(alignment: .leading, spacing: 2) {
                Label(session.record.displayName, systemImage: session.record.symbolName)
                Text(session.record.environments
                        .map { "\($0.id) → \($0.url.absoluteString)" }
                        .joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // ARCH §7.5 — the cost of keep-warm, visible to the person
                // choosing it.
                Text(session.resourceUsage.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(session.problems) { problem in
                    Label(problem.detail, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            Button(LuskoWebStrings.openButton) {
                LuskoWebWindows.open(session)
            }
            .help(LuskoWebStrings.openHelp)
            .disabled(!session.problems.isEmpty)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .task { session.refreshResourceUsage() }
    }
}

// MARK: - The per-app editor

private struct LuskoWebAppEditor: View {
    let session: LuskoWebSession
    @Binding var revision: Int

    private var record: LuskoWebAppRecord { session.record }

    var body: some View {
        Section(LuskoWebStrings.appearanceSection) {
            // Each title is its row's label: a Lusko card form draws a bare TextField's title only as a placeholder.
            LabeledContent("Name") { TextField("Name", text: binding(\.displayName)).labelsHidden() }
            LabeledContent("SF Symbol") { TextField("SF Symbol", text: binding(\.symbolName)).labelsHidden() }
            LabeledContent("Zoom") {
                HStack {
                    Slider(value: binding(\.zoom), in: 0.5...3.0, step: 0.1)
                    Text(String(format: "%.0f%%", locale: MetricFormat.locale,
                                record.zoom * 100))
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }
            }
            Toggle("Show in the menu bar", isOn: binding(\.showInMenuBar))
        }

        Section(LuskoWebStrings.environmentsSection) {
            ForEach(record.environments) { environment in
                LuskoWebEnvironmentRow(environment: environment) { updated in
                    var next = record
                    guard let index = next.environments
                        .firstIndex(where: { $0.id == updated.id }) else { return }
                    next.environments[index] = updated
                    commit(next)
                }
            }
            if record.environments.count > 1 {
                Picker("Default", selection: binding(\.defaultEnvironmentID)) {
                    ForEach(record.environments) { Text($0.name).tag($0.id) }
                }
            }
        }

        Section(LuskoWebStrings.behaviourSection) {
            Picker(LuskoWebStrings.keepWarmLabel, selection: binding(\.keepWarm)) {
                Text(LuskoWebStrings.keepWarmAlways).tag(LuskoKeepWarmPolicy.always)
                Text(LuskoWebStrings.keepWarmGrace).tag(LuskoKeepWarmPolicy.grace)
                Text(LuskoWebStrings.keepWarmNever).tag(LuskoKeepWarmPolicy.never)
            }
            Text(LuskoWebStrings.keepWarmNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker(LuskoWebStrings.browsingLabel, selection: browsesAnywhereBinding) {
                Text(LuskoWebStrings.browsingLimited).tag(false)
                Text(LuskoWebStrings.browsingAnywhere).tag(true)
            }
            Text(LuskoWebStrings.browsingNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if record.externalLinkPolicy != .allowInPanel {
                Picker(LuskoWebStrings.externalLinksLabel, selection: binding(\.externalLinkPolicy)) {
                    Text(LuskoWebStrings.externalOpenInBrowser)
                        .tag(LuskoExternalLinkPolicy.openInDefaultBrowser)
                    Text(LuskoWebStrings.externalAsk).tag(LuskoExternalLinkPolicy.ask)
                }
            }

            Picker(LuskoWebStrings.userAgentLabel, selection: userAgentBinding) {
                Text("WebKit (default)").tag(0)
                Text("Safari").tag(1)
                Text("Chrome").tag(2)
            }
            Text(LuskoWebStrings.userAgentNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<LuskoWebAppRecord, Value>
    ) -> Binding<Value> {
        Binding(get: { record[keyPath: keyPath] },
                set: { newValue in
                    var next = record
                    next[keyPath: keyPath] = newValue
                    commit(next)
                })
    }

    /// "Any website" is the existing `allowInPanel` policy: with it the allowed
    /// hosts stop mattering, because every navigation is allowed in the panel.
    private var browsesAnywhereBinding: Binding<Bool> {
        Binding(get: { record.externalLinkPolicy == .allowInPanel },
                set: { anywhere in
                    var next = record
                    next.externalLinkPolicy = anywhere ? .allowInPanel : .openInDefaultBrowser
                    commit(next)
                })
    }

    private var userAgentBinding: Binding<Int> {
        Binding(get: {
                    switch record.userAgent {
                    case .default: return 0
                    case .safari:  return 1
                    case .chrome:  return 2
                    case .custom:  return 0
                    }
                },
                set: { index in
                    var next = record
                    next.userAgent = [.default, .safari, .chrome][index]
                    commit(next)
                })
    }

    private func commit(_ updated: LuskoWebAppRecord) {
        LuskoWebPortalService.shared.save(updated)
        revision += 1
    }
}

private struct LuskoWebEnvironmentRow: View {
    let environment: LuskoWebEnvironment
    let onChange: (LuskoWebEnvironment) -> Void

    var body: some View {
        DisclosureGroup(environment.name) {
            LabeledContent("Name") {
                TextField("Name", text: Binding(
                    get: { environment.name },
                    set: { var next = environment; next.name = $0; onChange(next) }))
                .labelsHidden()
            }

            LabeledContent("URL") {
                TextField("URL", text: Binding(
                    get: { environment.url.absoluteString },
                    set: {
                        // "youtube.com" is saved as https://youtube.com. The allowed
                        // hosts follow only while they are still the default for
                        // the previous address; a list the user edited is theirs.
                        guard let url = LuskoWebURLInput.normalized($0) else { return }
                        var next = environment
                        if next.allowedHosts == LuskoWebURLInput.defaultAllowedHosts(for: environment.url) {
                            next.allowedHosts = LuskoWebURLInput.defaultAllowedHosts(for: url)
                        }
                        next.url = url; onChange(next)
                    }))
                .labelsHidden()
            }

            LabeledContent("Allowed hosts (comma separated)") {
                TextField("Allowed hosts (comma separated)", text: Binding(
                    get: { environment.allowedHosts.joined(separator: ", ") },
                    set: {
                        var next = environment
                        next.allowedHosts = LuskoWebLinkPolicy.parseHostField($0)
                        onChange(next)
                    }))
                .labelsHidden()
            }

            Toggle(LuskoWebStrings.insecureTLSToggle, isOn: Binding(
                get: { environment.allowsInsecureTLS },
                set: { var next = environment; next.allowsInsecureTLS = $0; onChange(next) }))
            Text(LuskoWebStrings.insecureTLSNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // The identifier is SHOWN, never edited: regenerating it signs the
            // user out of this environment with nothing to see.
            LabeledContent(LuskoWebStrings.storageIdentifierLabel) {
                Text(environment.dataStoreIdentifier?.uuidString ?? "not assigned yet")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }
            Text(LuskoWebStrings.storageIdentifierNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
