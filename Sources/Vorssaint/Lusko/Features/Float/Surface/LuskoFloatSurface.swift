// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances: the
// claims in the descriptor made good. Same split as CameraMic/Surface: the
// test glob does not descend into `Surface/`, and these conformances need
// `Lusko/Bridge`, which the test binary does not link. So the claims are
// checked where they can be: `--config-validate` in the real app (mutation
// M12 deletes a conformance and watches it exit 1 naming "float").

import SwiftUI

extension LuskoFloatFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoFloatSettingsPage())
    }
}

extension LuskoFloatFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoFloatPanelSection())
    }
}

// MARK: - Settings page

struct LuskoFloatSettingsPage: View {
    @ObservedObject private var service = LuskoFloatService.shared
    @ObservedObject private var raycast = LuskoRaycastInstaller.shared
    @State private var screenRecording = LuskoFloatProbe.screenRecordingGranted
    @State private var hotkeysEnabled = UserDefaults.standard.bool(forKey: LuskoFloatKeys.hotkeysEnabled)
    /// Installed password managers, and any the person already allowed (so it can be switched off again).
    @State private var passwordManagers: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { service.isEnabled }, set: { service.setEnabled($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoFloatStrings.enableToggle)
                        Text(LuskoFloatStrings.enableDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !LuskoFloatProbe.isSupported {
                    Label(LuskoFloatStrings.requiresMacOS14, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if !screenRecording {
                    HStack {
                        Label(LuskoFloatStrings.stateTitle(.permissionRequired), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(LuskoFloatStrings.openScreenRecordingSettings) {
                            LuskoFloatProbe.openScreenRecordingSettings()
                        }
                    }
                }
            }

            Section {
                if service.records.isEmpty {
                    Text(LuskoFloatStrings.noFloats).foregroundStyle(.secondary)
                }
                ForEach(service.records) { record in
                    LuskoFloatRow(record: record)
                }
                HStack {
                    Button(LuskoFloatStrings.pickWindow) { LuskoFloatPickerWindow.show() }
                        .disabled(!service.isActive)
                    Button(LuskoFloatStrings.closeAll) { service.closeAll() }
                        .disabled(service.records.isEmpty)
                }
            } footer: {
                Text(LuskoFloatStrings.keepsVisibleNote)
            }

            Section {
                Picker(LuskoFloatStrings.autoUnpinDefault,
                       selection: Binding(get: { service.defaultUnpinMinutes ?? 0 },
                                          set: { service.setDefaultUnpinMinutes($0) })) {
                    Text(LuskoFloatStrings.autoUnpinOff).tag(0)
                    ForEach(LuskoFloatAutoUnpin.presetMinutes, id: \.self) {
                        Text(LuskoFloatStrings.autoUnpinMinutes($0)).tag($0)
                    }
                    // A value set by hand in Settings backup or the config
                    // stays selectable rather than showing a blank picker.
                    if let current = service.defaultUnpinMinutes,
                       !LuskoFloatAutoUnpin.presetMinutes.contains(current) {
                        Text(LuskoFloatStrings.autoUnpinMinutes(current)).tag(current)
                    }
                }
            }

            Section {
                Toggle(isOn: Binding(get: { hotkeysEnabled },
                                     set: { hotkeysEnabled = $0
                                            UserDefaults.standard.set($0, forKey: LuskoFloatKeys.hotkeysEnabled)
                                            service.sync() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoFloatStrings.hotkeysToggle)
                        Text(LuskoFloatStrings.hotkeysDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(LuskoFloatHotkeyAction.allCases, id: \.self) { action in
                    ShortcutPreferenceRow(role: LuskoFloatHotkeys.role(for: action),
                                          isEnabled: hotkeysEnabled) {
                        FeatureRuntime.shared.sync([.float])
                    }
                }
                if hotkeysEnabled, LuskoFloatHotkeyDriver.shared.registrationFailed {
                    Text(L10n.shared.s.shortcutUnavailable).font(.caption).foregroundStyle(.orange)
                }
            }

            Section {
                Toggle(LuskoFloatStrings.mirroringToggle,
                       isOn: Binding(get: { service.allowMirroring }, set: { service.setAllowMirroring($0) }))
                ForEach(passwordManagers, id: \.self) { bundleID in
                    Toggle(LuskoFloatController.appName(forBundleID: bundleID),
                           isOn: Binding(get: { service.allowedSensitiveApps.contains(bundleID) },
                                         set: { service.setSensitiveApp(bundleID, allowed: $0) }))
                }
            } header: {
                Text(LuskoFloatStrings.sensitiveAppsHeader)
            } footer: {
                Text(LuskoFloatStrings.sensitiveAppsDetail)
            }

            Section {
                Text(LuskoFloatStrings.raycastStatus(raycast.status))
                    .font(.callout)
                    .foregroundStyle(statusColor(raycast.status))
                    .textSelection(.enabled)
                HStack {
                    Button(raycast.status.isOutdated ? LuskoFloatStrings.raycastUpdate
                           : raycast.status.isInstalled ? LuskoFloatStrings.raycastReinstall
                                                        : LuskoFloatStrings.raycastInstall) {
                        raycast.install()
                    }
                    .disabled(!raycast.status.canStartInstall)
                    if raycast.status.isInstalled {
                        Button(LuskoFloatStrings.raycastRemove) { raycast.remove() }
                    }
                }
                if raycast.status.isInstalled {
                    Text(LuskoFloatStrings.raycastRemoveDetail).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(LuskoFloatStrings.raycastHeader)
            } footer: {
                Text(LuskoFloatStrings.raycastNote)
            }
        }
        .formStyle(.mixer)
        .onAppear {
            passwordManagers = Set(LuskoNeverLearnSaved.installedPasswordManagers()).union(service.allowedSensitiveApps).sorted()
            screenRecording = LuskoFloatProbe.screenRecordingGranted
            raycast.refresh()
        }
    }

    private func statusColor(_ status: LuskoRaycastStatus) -> Color {
        switch status {
        case .failed: return .red
        case .raycastNotFound, .nodeNotFound, .outdated: return .orange
        default: return .secondary
        }
    }
}

private struct LuskoFloatRow: View {
    let record: LuskoFloatRecord
    @ObservedObject private var service = LuskoFloatService.shared

    var body: some View {
        let controller = service.controller(for: record.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let icon = LuskoFloatController.icon(forBundleID: record.bundleID) {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(record.windowTitle.isEmpty ? record.bundleID : record.windowTitle).lineLimit(1)
                    Text(statusText(controller)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(LuskoFloatStrings.repick) { service.repick(record.id) }
                Button(LuskoFloatStrings.closeFloat) { service.remove(record.id) }
            }
            HStack {
                Picker("", selection: Binding(get: { record.mode },
                                              set: { controller?.setMode($0) })) {
                    Text(LuskoFloatStrings.modeLive).tag(LuskoFloatMode.live)
                    Text(LuskoFloatStrings.modeFrozen).tag(LuskoFloatMode.frozen)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                Picker(LuskoFloatStrings.rateHeader, selection: Binding(get: { record.rate },
                                                                       set: { controller?.setRate($0) })) {
                    ForEach(LuskoFloatRate.allCases, id: \.self) { Text(LuskoFloatStrings.rateName($0)).tag($0) }
                }
                .frame(width: 220)
                .disabled(record.mode == .frozen)
                Picker("Scale", selection: Binding(get: { record.scaleMode },
                                                   set: { controller?.setScale($0) })) {
                    ForEach(LuskoFloatScaleMode.allCases, id: \.self) { Text(LuskoFloatStrings.scaleName($0)).tag($0) }
                }
                .frame(width: 200)
            }
            HStack {
                Text(LuskoFloatStrings.opacity)
                Slider(value: Binding(get: { record.opacity }, set: { controller?.setOpacity($0) }),
                       in: 0.1...1.0)
                    .frame(width: 140)
                Toggle(LuskoFloatStrings.clickThrough,
                       isOn: Binding(get: { record.clickThrough }, set: { controller?.setClickThrough($0) }))
                Picker(LuskoFloatStrings.level, selection: Binding(get: { record.level },
                                                                  set: { controller?.setLevel($0) })) {
                    Text(LuskoFloatStrings.levelFloating).tag(LuskoFloatLevel.floating)
                    Text(LuskoFloatStrings.levelStatusBar).tag(LuskoFloatLevel.statusBar)
                }
                .frame(width: 200)
            }
            .controlSize(.small)
            HStack {
                Picker(LuskoFloatStrings.autoUnpin,
                       selection: Binding(get: { record.unpinMinutes ?? 0 },
                                          set: { service.setAutoUnpin(record.id, minutes: $0 == 0 ? nil : $0) })) {
                    Text(LuskoFloatStrings.autoUnpinOff).tag(0)
                    ForEach(LuskoFloatAutoUnpin.presetMinutes, id: \.self) {
                        Text(LuskoFloatStrings.autoUnpinMinutes($0)).tag($0)
                    }
                    if let current = record.unpinMinutes, !LuskoFloatAutoUnpin.presetMinutes.contains(current) {
                        Text(LuskoFloatStrings.autoUnpinMinutes(current)).tag(current)
                    }
                }
                .frame(width: 220)
                Button(LuskoFloatStrings.autoUnpinCustom) { controller?.promptCustomAutoUnpin() }
                if let left = LuskoFloatAutoUnpin.minutesRemaining(record, clock: service.clock) {
                    Text(LuskoFloatStrings.autoUnpinLeft(left)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func statusText(_ controller: LuskoFloatController?) -> String {
        guard let controller else { return "Not running" }
        let state = controller.state
        if state == .live { return LuskoFloatStrings.modeLive }
        let title = LuskoFloatStrings.stateTitle(state)
        return title.isEmpty ? state.rawValue : title
    }
}

// MARK: - Panel section

struct LuskoFloatPanelSection: View {
    @ObservedObject private var service = LuskoFloatService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(LuskoFloatStrings.enableToggle,
                   isOn: Binding(get: { service.isEnabled }, set: { service.setEnabled($0) }))
                .toggleStyle(.switch)
            if service.isEnabled {
                if !LuskoFloatProbe.isSupported {
                    Text(LuskoFloatStrings.requiresMacOS14).font(.caption).foregroundStyle(.orange)
                } else if !LuskoFloatProbe.screenRecordingGranted {
                    HStack {
                        Text(LuskoFloatStrings.stateTitle(.permissionRequired))
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button(LuskoFloatStrings.openScreenRecordingSettings) {
                            LuskoFloatProbe.openScreenRecordingSettings()
                        }
                        .controlSize(.small)
                    }
                }
                ForEach(service.records) { record in
                    HStack(spacing: 6) {
                        if let icon = LuskoFloatController.icon(forBundleID: record.bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                        }
                        Text(record.windowTitle.isEmpty ? record.bundleID : record.windowTitle)
                            .font(.caption).lineLimit(1)
                        Spacer()
                        Text(record.mode == .frozen ? LuskoFloatStrings.modeFrozen : LuskoFloatStrings.modeLive)
                            .font(.caption2).foregroundStyle(.secondary)
                        Button { service.remove(record.id) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                    }
                }
                HStack {
                    Button(LuskoFloatStrings.pickWindow) { LuskoFloatPickerWindow.show() }
                        .controlSize(.small)
                    if !service.records.isEmpty {
                        Button(LuskoFloatStrings.closeAll) { service.closeAll() }.controlSize(.small)
                    }
                }
            }
        }
    }
}
