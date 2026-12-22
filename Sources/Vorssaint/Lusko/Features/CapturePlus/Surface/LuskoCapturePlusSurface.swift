// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G. The `LuskoSettingsSurface` conformance: the claim in the descriptor made
// good. The test glob does not descend into `Surface/` and this needs
// `Lusko/Bridge`, which the test binary does not link, so the claim is checked
// where it can be: `--config-validate` in the real app.

import SwiftUI

extension LuskoCapturePlusFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoCapturePlusSettingsPage())
    }
}

struct LuskoCapturePlusSettingsPage: View {
    @ObservedObject private var service = LuskoCapturePlusService.shared
    @ObservedObject private var mega = LuskoMegaService.shared
    @State private var megaSheet: LuskoMegaSetupModel.Mode?

    var body: some View {
        let config = service.config
        Form {
            Section {
                if config.destinations.isEmpty {
                    Text(LuskoCapturePlusStrings.noDestinations).foregroundStyle(.secondary)
                }
                ForEach(config.destinations, id: \.id) { destination in
                    row(destination, isDefault: config.effectiveDefault?.id == destination.id)
                }
                Button(LuskoCapturePlusStrings.addFolder) {
                    chooseFolder { service.addFolder($0) }
                }
                Button(LuskoCapturePlusStrings.megaAdd) { megaSheet = .add }
                    .disabled(!mega.sdkLinked)
                if !mega.sdkLinked {
                    Text(LuskoCapturePlusStrings.megaNotInBuild).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(LuskoCapturePlusStrings.destinationsHeader)
            }

            Section {
                Toggle(isOn: Binding(get: { config.hideUpstreamShare },
                                     set: { service.setHideUpstreamShare($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoCapturePlusStrings.hideShareToggle)
                        Text(LuskoCapturePlusStrings.hideShareDetail)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            LuskoOutputSettingsSection(service: service)

            LuskoScrollSettingsSection(service: service)

            LuskoAutomationSettingsSection(service: service)

            LuskoRulerSettingsSection(service: service)
        }
        .formStyle(.mixer)
        .onAppear { mega.refreshSessions() }
        .sheet(item: Binding(get: { megaSheet.map(IdentifiedMode.init) }, set: { megaSheet = $0?.mode })) { item in
            LuskoMegaSetupSheet(mode: item.mode)
        }
    }

    private struct IdentifiedMode: Identifiable {
        let mode: LuskoMegaSetupModel.Mode
        var id: String { "\(mode)" }
    }

    @ViewBuilder
    private func row(_ destination: LuskoDestination, isDefault: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: destination.kind == .mega ? "icloud" : "folder")
                Text(destination.label).fontWeight(.medium)
                if isDefault {
                    Text(LuskoCapturePlusStrings.isDefault)
                        .font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                Spacer()
                if !isDefault {
                    Button(LuskoCapturePlusStrings.makeDefault) { service.setDefault(id: destination.id) }
                }
                Button(LuskoCapturePlusStrings.remove, role: .destructive) { service.remove(id: destination.id) }
            }
            switch destination {
            case .mega(let megaDestination):
                megaRows(megaDestination)
            case .local(let local):
                switch service.resolution(of: local) {
                case .folder(let url, _):
                    Text(url.path).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                case .missing:
                    HStack {
                        Label(LuskoCapturePlusStrings.folderMissingDetail,
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button(LuskoCapturePlusStrings.chooseAgain) {
                            chooseFolder { service.replaceFolder(id: local.id, with: $0) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func megaRows(_ destination: LuskoMegaDestination) -> some View {
        let signedIn = mega.accountsWithSession.contains(destination.account)
        Text(destination.folderPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        if !mega.sdkLinked {
            Label(LuskoCapturePlusStrings.megaNotInBuild, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
        } else if signedIn {
            HStack {
                Text(LuskoCapturePlusStrings.megaSignedInAs(LuskoRedaction.maskedEmail(destination.account)))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(LuskoCapturePlusStrings.megaChooseFolderAgain) {
                    megaSheet = .repick(destinationID: destination.id, account: destination.account)
                }
                Button(LuskoCapturePlusStrings.megaSignOut) {
                    Task { await mega.signOut(account: destination.account) }
                }
            }
        } else {
            HStack {
                Label(LuskoCapturePlusStrings.megaSignedOutBadge, systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
                Spacer()
                Button(LuskoCapturePlusStrings.megaSignIn) { megaSheet = .signInOnly(account: destination.account) }
            }
        }
        Toggle(isOn: Binding(get: { destination.exportLink },
                             set: { service.setMegaExport(id: destination.id, enabled: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LuskoCapturePlusStrings.megaExportSwitch)
                Text(LuskoCapturePlusStrings.megaExportDetail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chooseFolder(_ completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = LuskoCapturePlusStrings.pickerMessage
        panel.prompt = LuskoCapturePlusStrings.pickerPrompt
        panel.beginOnKeyWindow { response in
            guard response == .OK, let url = panel.url else { return }
            completion(url)
        }
    }
}

/// G3: the screen-ruler hotkey and the ruler's defaults.
struct LuskoRulerSettingsSection: View {
    @ObservedObject var service: LuskoCapturePlusService
    @AppStorage(LuskoRulerDefaults.hotkeyEnabledKey) private var hotkeyEnabled = false
    @AppStorage(LuskoRulerDefaults.hotkeyShortcutKey) private var shortcutRaw = LuskoRulerDefaults.defaultHotkey.storageValue
    @AppStorage(LuskoRulerDefaults.sensitivityKey) private var sensitivity = LuskoRulerSensitivity.default
    @AppStorage(LuskoRulerDefaults.unitsKey) private var units = LuskoRulerUnits.logical.rawValue
    @State private var conflict: String?

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { hotkeyEnabled },
                                 set: { hotkeyEnabled = $0; service.sync() })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoRulerStrings.hotkeyToggle)
                    Text(LuskoRulerStrings.hotkeyDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            if hotkeyEnabled {
                HStack {
                    Spacer()
                    ShortcutRecorderButton(
                        shortcut: GlobalShortcut(storageValue: shortcutRaw) ?? LuskoRulerDefaults.defaultHotkey,
                        isEnabled: true,
                        waitingTitle: L10n.shared.s.shortcutPressKeys,
                        invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                        captureAction: save)
                        .frame(width: 140)
                    Button(L10n.shared.s.shortcutReset) {
                        shortcutRaw = LuskoRulerDefaults.defaultHotkey.storageValue
                        conflict = nil
                        service.sync()
                    }
                }
                if let conflict {
                    Text(conflict).font(.caption).foregroundStyle(.orange)
                } else if LuskoRulerHotkeyDriver.shared.registrationFailed {
                    Text(LuskoRulerStrings.hotkeyRegistrationFailed).font(.caption).foregroundStyle(.orange)
                }
            }
            Picker(LuskoRulerStrings.defaultUnits, selection: $units) {
                Text(LuskoRulerStrings.logicalUnits).tag(LuskoRulerUnits.logical.rawValue)
                Text(LuskoRulerStrings.physicalUnits).tag(LuskoRulerUnits.physical.rawValue)
            }
            HStack {
                Text(LuskoRulerStrings.defaultSensitivity)
                Slider(value: Binding(get: { Double(sensitivity) },
                                      set: { sensitivity = LuskoRulerSensitivity.clamped(Int($0.rounded())) }),
                       in: 0...100)
                Text("\(sensitivity)").monospacedDigit().frame(width: 30, alignment: .trailing)
            }
        } header: {
            Text(LuskoRulerStrings.settingsHeader)
        }
    }

    private func save(_ shortcut: GlobalShortcut) {
        // Roles Lusko and upstream already know; this hotkey is not one of them.
        if let other = GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) {
            conflict = String(format: L10n.shared.s.shortcutConflictFormat, other.title(L10n.shared.s))
            return
        }
        conflict = nil
        shortcutRaw = shortcut.storageValue
        service.sync()
    }
}

/// G4: the two scripting switches, the window hotkey and the Raycast install.
struct LuskoAutomationSettingsSection: View {
    @ObservedObject var service: LuskoCapturePlusService
    @ObservedObject private var raycast = LuskoRaycastInstaller.shared
    @AppStorage(LuskoCaptureDefaults.windowHotkeyEnabledKey) private var hotkeyEnabled = false
    @AppStorage(LuskoCaptureDefaults.windowHotkeyShortcutKey) private var shortcutRaw = LuskoCaptureDefaults.defaultWindowHotkey.storageValue
    @State private var conflict: String?

    var body: some View {
        let automation = service.config.automation
        Section {
            Toggle(isOn: Binding(get: { automation.enabled }, set: { service.setAutomationEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCapturePlusStrings.scriptingToggle)
                    Text(LuskoCapturePlusStrings.scriptingDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            if automation.enabled {
                Toggle(isOn: Binding(get: { automation.allowSend }, set: { service.setAutomationAllowSend($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoCapturePlusStrings.scriptingSendToggle)
                        Text(LuskoCapturePlusStrings.scriptingSendDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text(LuskoCapturePlusStrings.scriptingNoUrlScheme).font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: Binding(get: { hotkeyEnabled }, set: { hotkeyEnabled = $0; service.sync() })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCapturePlusStrings.windowHotkeyToggle)
                    Text(LuskoCapturePlusStrings.windowHotkeyDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            if hotkeyEnabled {
                HStack {
                    Spacer()
                    ShortcutRecorderButton(
                        shortcut: GlobalShortcut(storageValue: shortcutRaw) ?? LuskoCaptureDefaults.defaultWindowHotkey,
                        isEnabled: true,
                        waitingTitle: L10n.shared.s.shortcutPressKeys,
                        invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                        captureAction: save)
                        .frame(width: 140)
                    Button(L10n.shared.s.shortcutReset) {
                        shortcutRaw = LuskoCaptureDefaults.defaultWindowHotkey.storageValue
                        conflict = nil
                        service.sync()
                    }
                }
                if let conflict {
                    Text(conflict).font(.caption).foregroundStyle(.orange)
                } else if LuskoCaptureHotkeyDriver.shared.registrationFailed {
                    Text(LuskoCapturePlusStrings.windowHotkeyRegistrationFailed).font(.caption).foregroundStyle(.orange)
                }
            }
            Text(LuskoFloatStrings.raycastStatus(raycast.status)).font(.callout).foregroundStyle(.secondary)
            HStack {
                Button(raycast.status.isInstalled ? LuskoFloatStrings.raycastReinstall : LuskoFloatStrings.raycastInstall) {
                    raycast.install()
                }
                .disabled(!raycast.status.canStartInstall)
                if raycast.status.isInstalled {
                    Button(LuskoFloatStrings.raycastRemove) { raycast.remove() }
                }
            }
            Text(LuskoCapturePlusStrings.raycastDetail).font(.caption).foregroundStyle(.secondary)
        } header: {
            Text(LuskoCapturePlusStrings.scriptingHeader)
        }
    }

    private func save(_ shortcut: GlobalShortcut) {
        if let other = GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) {
            conflict = String(format: L10n.shared.s.shortcutConflictFormat, other.title(L10n.shared.s))
            return
        }
        conflict = nil
        shortcutRaw = shortcut.storageValue
        service.sync()
    }
}

/// G5: the output format, the JPEG quality, the OCR paragraph option and Open image.
struct LuskoOutputSettingsSection: View {
    @ObservedObject var service: LuskoCapturePlusService

    var body: some View {
        let output = service.config.output
        Section {
            Picker(LuskoCapturePlusStrings.formatLabel, selection: Binding(
                get: { output.format }, set: { service.setOutputFormat($0) })) {
                Text(LuskoCapturePlusStrings.formatPNG).tag(LuskoOutputFormat.png)
                Text(LuskoCapturePlusStrings.formatJPEG).tag(LuskoOutputFormat.jpeg)
            }
            .pickerStyle(.segmented)
            if output.format == .jpeg {
                HStack {
                    Text(LuskoCapturePlusStrings.qualityLabel)
                    Slider(value: Binding(get: { output.jpegQuality }, set: { service.setJPEGQuality($0) }),
                           in: LuskoOutputFormat.minimumQuality...LuskoOutputFormat.maximumQuality)
                    Text("\(Int((output.jpegQuality * 100).rounded()))%")
                        .monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Text(LuskoCapturePlusStrings.formatDetail).font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: Binding(get: { output.ocrJoinLines }, set: { service.setOCRJoinLines($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCapturePlusStrings.ocrJoinToggle)
                    Text(LuskoCapturePlusStrings.ocrJoinDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(LuskoCapturePlusStrings.shadowLabel, selection: Binding(
                get: { service.config.windowShadow }, set: { service.setWindowShadow($0) })) {
                Text(LuskoCapturePlusStrings.shadowSystem).tag(LuskoWindowShadow.system)
                Text(LuskoCapturePlusStrings.shadowWith).tag(LuskoWindowShadow.with)
                Text(LuskoCapturePlusStrings.shadowWithout).tag(LuskoWindowShadow.without)
            }
            Text(LuskoCapturePlusStrings.shadowDetail).font(.caption).foregroundStyle(.secondary)
            Button(LuskoCapturePlusStrings.openImage) { LuskoOpenFileController.chooseAndOpen() }
        } header: {
            Text(LuskoCapturePlusStrings.outputHeader)
        }
    }
}

/// G7: scroll for me, which way, and how tall the picture may get.
struct LuskoScrollSettingsSection: View {
    @ObservedObject var service: LuskoCapturePlusService

    var body: some View {
        let scrolling = service.config.scrolling
        Section {
            Toggle(isOn: Binding(get: { scrolling.automatic }, set: { service.setAutoScroll($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LuskoCapturePlusStrings.scrollAutoToggle)
                    Text(LuskoCapturePlusStrings.scrollAutoDetail).font(.caption).foregroundStyle(.secondary)
                }
            }
            if scrolling.automatic {
                Picker(LuskoCapturePlusStrings.scrollDirectionLabel, selection: Binding(
                    get: { scrolling.reverse }, set: { service.setScrollReverse($0) })) {
                    Text(LuskoCapturePlusStrings.scrollDown).tag(false)
                    Text(LuskoCapturePlusStrings.scrollUp).tag(true)
                }
                Stepper(value: Binding(get: { scrolling.heightCap }, set: { service.setScrollHeightCap($0) }),
                        in: LuskoScrollLimits.minimumHeightCap...LuskoScrollLimits.maximumHeightCap,
                        step: 2_000) {
                    HStack {
                        Text(LuskoCapturePlusStrings.scrollCapLabel)
                        Spacer()
                        Text(LuskoCapturePlusStrings.scrollCapValue(scrolling.heightCap))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Text(LuskoCapturePlusStrings.scrollCapDetail).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text(LuskoCapturePlusStrings.scrollHeader)
        }
    }
}
