// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances: the claims in the Processes descriptor made
// good. APP-ONLY (the test glob does not descend into `Surface/` and these need `Lusko/Bridge`), so the claim
// is checked where it can be: `--config-validate` in the real app.

import SwiftUI

extension LuskoProcessesFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoProcessesSettingsPage())
    }
}

/// The menu panel section, and so the free menu bar tool: memory used, the five biggest groups and the way in.
extension LuskoProcessesFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoProcessesPanelSection())
    }
}

struct LuskoProcessesPanelSection: View {
    @ObservedObject private var service = LuskoProcessesService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let ledger = service.snapshot.ledger {
                Text(LuskoProcessesStrings.ofTotal(MetricFormat.bytes(ledger.usedBytes), MetricFormat.bytes(ledger.totalBytes)))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .accessibilityIdentifier("processes.panel.used")
                ProgressView(value: ledger.usedFraction).progressViewStyle(.linear)
                Text(LuskoProcessesStrings.panelTopApps).font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(service.snapshot.groups.prefix(5)) { group in
                    HStack(spacing: 8) {
                        LuskoProcessIcon(path: group.bundlePath ?? group.lead?.facts.path, kind: group.kind)
                        Text(group.name).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 0)
                        if group.processCount > 1 {
                            Text(String(group.processCount)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text(MetricFormat.bytes(group.footprintBytes)).font(.system(size: 12).monospacedDigit())
                    }
                }
            } else {
                Text(LuskoProcessesStrings.panelNoData).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Button {
                LuskoProcessesFeatureWindow.open()
            } label: {
                Label(LuskoProcessesStrings.openWindow, systemImage: "memorychip").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("processes.panel.open")
        }
        .onAppear { service.sampleForPanel() }
    }
}

struct LuskoProcessesSettingsPage: View {
    @AppStorage(LuskoProcessesDefaults.refreshSecondsKey) private var refresh = LuskoProcessesDefaults.defaultRefreshSeconds
    @AppStorage(LuskoProcessesDefaults.expandMacOSKey) private var expandMacOS = false

    var body: some View {
        Form {
            Section {
                Button(LuskoProcessesStrings.settingsOpen) { LuskoProcessesFeatureWindow.open() }
                    .accessibilityIdentifier("processes.settings.open")
            } header: {
                Text(LuskoProcessesStrings.title)
            } footer: {
                Text(LuskoProcessesStrings.summary)
            }
            Section {
                Picker(LuskoProcessesStrings.settingsRefresh, selection: $refresh) {
                    ForEach(LuskoProcessesDefaults.refreshChoices, id: \.self) { Text(LuskoProcessesStrings.seconds($0)).tag($0) }
                }
                Text(LuskoProcessesStrings.settingsRefreshDetail).font(.caption).foregroundStyle(.secondary)
                Toggle(isOn: $expandMacOS) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoProcessesStrings.settingsExpandMacOS)
                        Text(LuskoProcessesStrings.settingsExpandMacOSDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.mixer)
    }
}
