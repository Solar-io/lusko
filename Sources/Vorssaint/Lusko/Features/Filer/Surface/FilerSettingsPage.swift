// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer's settings (docs/lusko/WPN-FILER-REBUILD.md §8: `FilerSettingsPage`), and the provider setup section that
// First Run (Slice 10) reuses as a step. APP-ONLY. It hosts the EXISTING providers section (the same one Organizer's page uses, bound to
// Filer's own `filer.ai` block) rather than a copy of it: the master switch, providers, keys in the Keychain, consent to a destination,
// the picture opt-in ("Send pictures too": asked once, off for a cloud provider by default, no question for one on this Mac), Test,
// Fetch models and Find Claude Code. Under it, how fast Filer reads.
//
// The page is Filer's page in Lusko's window, one click from the sidebar. It used to be a page of the Filer window behind its gear, which
// in turn was behind "Open Filer" here. The window's gear and its "Open Filer Settings" buttons now bring this page up
// (`FilerFeature.openSettings(at:)`), scrolled to the part they name. Set Up Again and Start Over run First Run, which is the window's.

import SwiftUI

/// The provider setup, as one reusable block: First Run shows exactly this, with its own heading.
struct FilerProviderSetup: View {
    var body: some View {
        LuskoAIProvidersSection(storage: .filer)
    }
}

struct FilerSettingsPage: View {
    @ObservedObject var service: FilerService
    @AppStorage(LuskoOrganizerDefaults.notifyKey) private var notify = true
    @State private var confirmingStartOver = false

    private func updateLibrary(_ change: @escaping (inout FilerLibrarySettings) -> Void) {
        service.mutateConfig { config in
            var next = config.library ?? FilerLibrarySettings()
            change(&next)
            config.library = next
        }
    }

    /// Decision 11's off switch, and how much a search may send.
    private var librarySection: some View {
        Section("Library") {
            Toggle("Ask the provider why a result came up", isOn: Binding(get: { service.librarySettings.why }, set: { value in updateLibrary { $0.why = value } }))
                .accessibilityLabel("Ask the provider why a result came up")
                .accessibilityIdentifier(FilerIdentifiers.settingsWhy)
            Text("After results appear, your search and the descriptions of the top results go to your provider. File contents, names and paths do not. Off, a search stays on this Mac and Library shows which words matched.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if service.librarySettings.why {
                ForEach(FilerLibrarySettings.numbers) { number in
                    FilerSettingNumberRow(label: number.label, help: number.help, value: number.get(service.librarySettings), identifier: "filer.settings.library.\(number.id)") { typed in
                        updateLibrary { number.apply(typed, to: &$0) }
                    }
                }
            }
        }
    }

    /// Back through First Run, keeping everything, or from nothing.
    private var setUpSection: some View {
        Section("Setting up") {
            HStack(spacing: 8) {
                Button("Set Up Again") {
                    service.showFirstRun()
                    FilerFeature.openWindow()
                }
                    .accessibilityIdentifier(FilerIdentifiers.settingsSetUpAgain)
                Button("Start Over\u{2026}") { confirmingStartOver = true }
                    .accessibilityIdentifier(FilerIdentifiers.settingsStartOver)
            }
            Text("Set Up Again goes through provider, folder and output, and changes nothing else. Start Over removes every rule, watched folder and open proposal first. Your files stay where they are.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog("Start over?", isPresented: $confirmingStartOver) {
            Button("Start Over", role: .destructive) {
                service.startOver()
                FilerFeature.openWindow()
            }
        } message: {
            Text(service.startOverLoss ?? "Filer has no rules, watched folders or open proposals to remove. You go back to the first step.")
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                FilerProviderSetup()
                Section("Notifications") {
                    Toggle("Tell me when files are filed or wait for me", isOn: $notify)
                        .accessibilityLabel("Tell me when files are filed or wait for me")
                        .accessibilityIdentifier("filer.settings.notify")
                    Text("Counts only. A notification says how many files, never which ones or from where.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Reading") {
                    Stepper(value: Binding(get: { service.config.read.filesPerHour }, set: { service.setRead(filesPerHour: $0) }), in: 10...100_000, step: 100) {
                        Text("Read up to \(service.config.read.filesPerHour.formatted()) files an hour")
                    }
                    .accessibilityLabel("Files read an hour")
                    .accessibilityValue(service.config.read.filesPerHour.formatted())
                    .accessibilityIdentifier(FilerIdentifiers.settingsFilesPerHour)
                    Text("A provider on this Mac reads faster. Files you drop on Filer are always read first.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Pause reading Library while this Mac is on battery", isOn: Binding(get: { service.config.read.pauseOnBattery }, set: { service.setRead(pauseOnBattery: $0) }))
                        .accessibilityLabel("Pause reading Library while this Mac is on battery")
                        .accessibilityIdentifier(FilerIdentifiers.settingsBattery)
                    Text(service.providerSummary.line).font(.caption).foregroundStyle(.secondary)
                    Stepper(value: Binding(get: { service.config.read.folderTimeout }, set: { service.setRead(folderTimeout: $0) }), in: FilerReadSettings.folderTimeoutRange, step: 15) {
                        Text("Give up on a silent folder after \(Int(service.config.read.folderTimeout).formatted()) seconds")
                    }
                    .accessibilityLabel("Seconds to wait for a silent folder")
                    .accessibilityValue(Int(service.config.read.folderTimeout).formatted())
                    .accessibilityIdentifier(FilerIdentifiers.settingsFolderTimeout)
                    Text("A folder can stop answering while macOS waits on a permission question. A folder that keeps finding files is never cut off.").font(.caption).foregroundStyle(.secondary)
                }
                librarySection
                FilerSyncSection(service: service)
                setUpSection
            }
            .formStyle(.mixer)
            // A request can arrive while the page is already showing (the window's Templates page asks for the sync server), so this
            // watches the anchor rather than reading it once on appear. On the next turn: the form's rows must exist to scroll to.
            .onReceive(FilerNavigation.shared.$settingsAnchor.receive(on: RunLoop.main)) { anchor in
                guard let anchor else { return }
                FilerNavigation.shared.settingsAnchor = nil
                DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: 0.14)) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FilerIdentifiers.settingsPage)
    }
}

/// The single status line, also used under the settings page so `filer.status` is present everywhere.
struct FilerStatusLine: View {
    @ObservedObject var service: FilerService
    /// Said instead of the service's line while a page has something truer to say.
    var override: String?

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(FilerTheme.hair)
            HStack {
                Spacer(minLength: 0)
                Text(override ?? service.statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(FilerTheme.t3)
                    .accessibilityIdentifier(FilerIdentifiers.status)
            }
            .padding(.horizontal, 14)
            .frame(height: 26)
        }
    }
}
