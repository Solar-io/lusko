// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Settings page and the menu bar section. APP-ONLY. One page: a large Save button, then one card per setup.

import SwiftUI

extension LuskoDeskSetupsFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoDeskSetupsSettingsPage())
    }
}

extension LuskoDeskSetupsFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoDeskSetupsPanelSection())
    }
}

struct LuskoDeskSetupsSettingsPage: View {
    @ObservedObject private var service = LuskoDeskSetupsService.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(LuskoDeskSetupsDefaults.openClosedAppsKey) private var openClosedApps =
        LuskoDeskSetupsDefaults.openClosedAppsDefault

    private var strings: LuskoDeskSetupsStrings { LuskoDeskSetupsStrings(language: l10n.language) }
    private var isFull: Bool { service.setups.count >= LuskoDeskSetupsDefaults.maximumSetups }

    var body: some View {
        Form {
            Section {
                Text(strings.intro).fixedSize(horizontal: false, vertical: true)
                if !permissions.accessibility {
                    Label(strings.needsAccessibility, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(strings.grantAccessibility) {
                        Permissions.shared.requestAccessibility()
                        Permissions.shared.openAccessibilitySettings()
                    }
                }
                Button { service.saveCurrent() } label: {
                    Label(strings.save, systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.luskoProminent)
                .controlSize(.large)
                .disabled(isFull)
                .accessibilityIdentifier("deskSetups.save")
                if isFull {
                    Text(strings.full).font(.caption).foregroundStyle(.secondary)
                }
                Toggle(isOn: $openClosedApps) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.openClosedApps)
                        Text(strings.openClosedAppsDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(service.setups) { setup in
                Section {
                    LuskoDeskSetupCard(setup: setup, strings: strings)
                }
            }
        }
        .formStyle(.mixer)
        .onAppear { service.sync() }
    }
}

private struct LuskoDeskSetupCard: View {
    let setup: LuskoDeskSetup
    let strings: LuskoDeskSetupsStrings

    @ObservedObject private var service = LuskoDeskSetupsService.shared
    @State private var name = ""
    @State private var conflict: String?
    @FocusState private var editingName: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(strings.namePlaceholder, text: $name)
                .labelsHidden()
                .font(.system(size: 15, weight: .semibold))
                .focused($editingName)
                .onSubmit { commitName() }
            Text(strings.summary(monitors: setup.monitors.count, windows: setup.windows.count))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Text(strings.shortcut)
                Spacer()
                ShortcutRecorderButton(
                    shortcut: setup.globalShortcut ?? LuskoDeskSetupsDefaults.firstShortcut,
                    isEnabled: true,
                    waitingTitle: L10n.shared.s.shortcutPressKeys,
                    emptyTitle: setup.globalShortcut == nil ? strings.noShortcut : nil,
                    clearAction: { conflict = nil; service.setShortcut(nil, for: setup.id) },
                    invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                    captureAction: record)
                    .frame(width: 180)
            }
            if let conflict {
                Text(conflict).font(.caption).foregroundStyle(.orange)
            } else if LuskoDeskSetupsHotkeyDriver.shared.refused.contains(setup.id) {
                Text(strings.shortcutRefused).font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 10) {
                Button { service.restore(setup.id) } label: { big(strings.bringBack) }
                    .buttonStyle(.luskoProminent)
                Button { service.saveCurrent(replacing: setup.id) } label: { big(strings.update) }
                    .help(strings.updateHelp)
                Button(role: .destructive) { service.delete(setup.id) } label: { big(strings.delete) }
            }
            .controlSize(.large)
            if let note = service.notes[setup.id] {
                Text(note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { name = setup.name }
        .onChange(of: setup.name) { _, now in name = now }
        .onChange(of: editingName) { _, editing in
            if !editing { commitName() }
        }
        .onDisappear { commitName() }
    }

    private func big(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity, minHeight: 26)
    }

    private func commitName() {
        // Not before `onAppear` has filled the field, and an emptied field goes back to the saved name.
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = setup.name
        } else {
            service.rename(setup.id, to: name)
        }
    }

    private func record(_ shortcut: GlobalShortcut) {
        if let owner = service.conflict(for: shortcut, excluding: setup.id) {
            conflict = strings.usedBy(owner)
            service.sync()
            return
        }
        conflict = nil
        service.setShortcut(shortcut, for: setup.id)
    }
}

/// The menu panel section: one large row per setup, plus Save.
struct LuskoDeskSetupsPanelSection: View {
    @ObservedObject private var service = LuskoDeskSetupsService.shared
    @ObservedObject private var l10n = L10n.shared

    private var strings: LuskoDeskSetupsStrings { LuskoDeskSetupsStrings(language: l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(service.setups) { setup in
                row(setup.name, symbol: LuskoDeskSetupsFeature.descriptor.symbolName,
                    detail: setup.globalShortcut?.displayString) {
                    service.restore(setup.id)
                }
                .help(strings.bringBack(setup.name))
            }
            if service.setups.count < LuskoDeskSetupsDefaults.maximumSetups {
                row(strings.save, symbol: "plus.rectangle.on.rectangle", detail: nil) { service.saveCurrent() }
            }
        }
        .onAppear { service.sync() }
    }

    private func row(_ title: String, symbol: String, detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer()
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
        }
        .controlSize(.large)
    }
}
