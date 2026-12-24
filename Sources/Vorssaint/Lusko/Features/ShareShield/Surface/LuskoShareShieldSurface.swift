// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Share shield's settings page and menu panel section. APP-ONLY.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension LuskoShareShieldFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoShareShieldSettingsPage())
    }
}

extension LuskoShareShieldFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoShareShieldPanelSection())
    }
}

/// The switch, as large as the place it sits in, with the state said beside it.
private struct LuskoShareShieldSwitch: View {
    @ObservedObject private var service = LuskoShareShieldService.shared
    private let words = LuskoShareShieldStrings.current

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { service.toggle() } label: {
                Label(service.isOn ? words.turnOff : words.turnOn,
                      systemImage: service.isOn ? "shield.lefthalf.filled" : "shield")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(service.isOn ? Color.orange : Color.accentColor)
            .accessibilityIdentifier("shareShield.toggle")
            Text(service.isOn ? words.isOn : words.isOff)
                .font(.caption).foregroundStyle(service.isOn ? Color.orange : Color.secondary)
            if let problem = service.problem {
                Label(words.text(for: problem), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct LuskoShareShieldPanelSection: View {
    private let words = LuskoShareShieldStrings.current

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            LuskoShareShieldSwitch()
            Button { _ = LuskoNavRoute.openPage(forItemID: LuskoShareShieldFeature.id) } label: {
                Image(systemName: "gearshape").frame(width: 28, height: 28)
            }
            .controlSize(.large)
            .help(words.settings)
            .accessibilityLabel(words.settings)
        }
    }
}

struct LuskoShareShieldSettingsPage: View {
    @ObservedObject private var service = LuskoShareShieldService.shared
    @AppStorage(LuskoShareShieldDefaults.coverDesktopKey) private var coversDesktop = true
    @AppStorage(LuskoShareShieldDefaults.onShortcutKey) private var onShortcut = ""
    @AppStorage(LuskoShareShieldDefaults.offShortcutKey) private var offShortcut = ""
    @AppStorage(LuskoShareShieldDefaults.hotkeyEnabledKey) private var hotkeyOn = true
    @AppStorage(LuskoShareShieldDefaults.hotkeyShortcutKey)
    private var hotkey = LuskoShareShieldDefaults.defaultHotkey.storageValue
    @State private var picked = LuskoShareShieldSettings.read().apps
    @State private var choices: [AppChoice] = []
    @State private var shortcuts: [LuskoAppleShortcuts.Shortcut] = []
    @State private var index = LuskoAppleShortcuts.Index()
    @State private var hotkeyProblem: String?

    private let words = LuskoShareShieldStrings.current

    private struct AppChoice: Identifiable {
        let id: String
        let name: String
        let icon: NSImage?
        let isRunning: Bool
    }

    var body: some View {
        Form {
            Section {
                Text(words.summary).font(.caption).foregroundStyle(.secondary)
                LuskoShareShieldSwitch()
            } header: {
                Text(words.title)
            }
            Section {
                Toggle(isOn: $coversDesktop) { labelled(words.desktopToggle, words.desktopDetail) }
                    .accessibilityIdentifier("shareShield.settings.desktop")
            } header: {
                Text(words.desktopHeader)
            }
            Section {
                Text(words.appsDetail).font(.caption).foregroundStyle(.secondary)
                if choices.isEmpty { Text(words.appsEmpty).foregroundStyle(.secondary) }
                ForEach(choices) { app in
                    Toggle(isOn: hides(app.id)) {
                        HStack(spacing: 8) {
                            if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                            Text(app.name)
                            if !app.isRunning { Text(words.notRunning).font(.caption).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                Button(words.addApp, action: addApp)
                    .accessibilityIdentifier("shareShield.settings.addApp")
            } header: {
                Text(words.appsHeader)
            }
            Section {
                shortcutPicker(words.onShortcut, $onShortcut, id: "shareShield.settings.onShortcut")
                shortcutPicker(words.offShortcut, $offShortcut, id: "shareShield.settings.offShortcut")
                Text(words.howTo).font(.caption).foregroundStyle(.secondary)
                Button(words.openShortcuts) { open("shortcuts://") }
                Text(words.systemSetting).font(.caption).foregroundStyle(.secondary)
                Button(words.openNotifications) {
                    open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
                }
            } header: {
                Text(words.notificationsHeader)
            }
            Section {
                Toggle(isOn: $hotkeyOn) { labelled(words.shortcutToggle, words.shortcutDetail) }
                if hotkeyOn {
                    HStack(spacing: 8) {
                        if let problem = hotkeyProblem ?? (service.shortcutTaken ? words.shortcutTaken : nil) {
                            Text(problem).font(.caption).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        ShortcutRecorderButton(
                            shortcut: GlobalShortcut(storageValue: hotkey) ?? LuskoShareShieldDefaults.defaultHotkey,
                            isEnabled: hotkeyOn,
                            waitingTitle: L10n.shared.s.shortcutPressKeys,
                            allowsModifierKey: false,
                            invalidAction: { hotkeyProblem = L10n.shared.s.shortcutInvalid },
                            captureAction: save)
                            .frame(width: 140)
                        Button(words.shortcutReset) { save(LuskoShareShieldDefaults.defaultHotkey) }
                            .disabled(hotkey == LuskoShareShieldDefaults.defaultHotkey.storageValue)
                    }
                }
            } header: {
                Text(words.shortcutHeader)
            }
        }
        .formStyle(.mixer)
        .onAppear(perform: reload)
        // Coming back from Shortcuts, or from starting an app.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .onChange(of: hotkeyOn) { service.sync() }
        .onChange(of: hotkey) { service.sync() }
    }

    private func labelled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func shortcutPicker(_ title: String, _ selection: Binding<String>, id: String) -> some View {
        Picker(title, selection: selection) {
            Text(words.none).tag("")
            ForEach(shortcuts, id: \.id) { Text($0.name).tag($0.id) }
            if !selection.wrappedValue.isEmpty, !shortcuts.contains(where: { $0.id == selection.wrappedValue }) {
                Text(words.missingShortcut).tag(selection.wrappedValue)
            }
        }
        .accessibilityIdentifier(id)
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    private func reload() {
        reloadApps()
        index.reload { _ in
            shortcuts = index.shortcuts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// The apps in the Dock now, plus the ones already picked.
    private func reloadApps() {
        var found: [String: AppChoice] = [:]
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            guard let id = running.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
            found[id] = AppChoice(id: id, name: running.localizedName ?? id, icon: running.icon, isRunning: true)
        }
        for id in picked where found[id] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            found[id] = AppChoice(id: id,
                                  name: url.map { FileManager.default.displayName(atPath: $0.path) } ?? id,
                                  icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) },
                                  isRunning: !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty)
        }
        choices = found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func hides(_ id: String) -> Binding<Bool> {
        Binding(get: { picked.contains(id) }, set: { on in
            picked.removeAll { $0 == id }
            if on { picked.append(id) }
            UserDefaults.standard.set(picked, forKey: LuskoShareShieldDefaults.appsKey)
        })
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.beginOnKeyWindow { response in
            guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else { return }
            hides(id).wrappedValue = true
            reloadApps()
        }
    }

    private func save(_ shortcut: GlobalShortcut) {
        let holder = LuskoShortcutOwners.holder(of: shortcut)
        guard GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) == nil,
              holder == nil || holder == LuskoShareShieldDefaults.shortcutOwnerTitle else {
            hotkeyProblem = words.shortcutConflict
            return
        }
        hotkeyProblem = nil
        hotkey = shortcut.storageValue
    }
}
