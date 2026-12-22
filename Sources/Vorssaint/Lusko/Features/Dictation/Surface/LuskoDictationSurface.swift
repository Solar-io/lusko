// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The `LuskoSettingsSurface` conformance for Dictation: the claim in the descriptor made good. APP-ONLY (the test
// glob does not descend into `Surface/`; `--config-validate` checks the claim in the real app).

import AVFoundation
import SwiftUI

extension LuskoDictationFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoDictationSettingsPage())
    }
}

struct LuskoDictationSettingsPage: View {
    @ObservedObject private var service = LuskoDictationService.shared
    @ObservedObject private var permissions = Permissions.shared
    @AppStorage(LuskoDictationDefaults.hotkeyEnabledKey) private var hotkeyEnabled = true
    @AppStorage(LuskoDictationDefaults.hotkeyShortcutKey) private var shortcutRaw = LuskoDictationDefaults.defaultHotkey.storageValue
    @AppStorage(LuskoDictationDefaults.outputKey) private var output = LuskoDictationOutputMode.both.rawValue
    @AppStorage(LuskoDictationDefaults.cleanupKey) private var cleanup = false
    @AppStorage(LuskoDictationDefaults.maxMinutesKey) private var maxMinutes = LuskoDictationDefaults.defaultMaxMinutes
    @AppStorage(LuskoDictationDefaults.inputDeviceKey) private var inputDevice = ""
    @AppStorage(LuskoDictationDefaults.inputDeviceNameKey) private var inputDeviceName = ""
    @AppStorage(LuskoDictationDefaults.wordsKey) private var wordsJSON = "[]"
    @StateObject private var inputs = LuskoDictationInputList()
    @State private var rows: [WordRow] = []
    @State private var conflict: String?

    /// One editable line of the custom words list; the id only keeps the fields steady while typing.
    private struct WordRow: Identifiable, Equatable {
        let id = UUID()
        var word = ""
        var heard = ""
    }

    private var microphoneStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { hotkeyEnabled },
                                     set: { hotkeyEnabled = $0; service.sync() })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoDictationStrings.hotkeyToggle)
                        Text(LuskoDictationStrings.hotkeyDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if hotkeyEnabled {
                    HStack {
                        Spacer()
                        ShortcutRecorderButton(
                            shortcut: GlobalShortcut(modifierStorageValue: shortcutRaw) ?? LuskoDictationDefaults.defaultHotkey,
                            isEnabled: true,
                            waitingTitle: L10n.shared.s.shortcutPressKeys,
                            allowsModifierKey: true,
                            invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                            captureAction: save)
                            .frame(width: 140)
                        Button(L10n.shared.s.shortcutReset) {
                            shortcutRaw = LuskoDictationDefaults.defaultHotkey.storageValue
                            conflict = nil
                            service.sync()
                        }
                    }
                    if let conflict {
                        Text(conflict).font(.caption).foregroundStyle(.orange)
                    } else if LuskoDictationHotkeyDriver.shared.registrationFailed {
                        Text(LuskoDictationStrings.hotkeyRegistrationFailed).font(.caption).foregroundStyle(.orange)
                    }
                }
                HStack {
                    if service.isRecording {
                        Button(LuskoDictationStrings.stopDictating) { service.stop() }
                    } else {
                        Button(LuskoDictationStrings.dictateNow) { service.startToggled() }
                            .disabled(service.state != .idle)
                    }
                }
                Text(LuskoDictationStrings.dictateNowDetail).font(.caption).foregroundStyle(.secondary)
                if let message = service.lastMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(LuskoDictationStrings.shortcutHeader)
            }

            Section {
                Picker(LuskoDictationStrings.outputPicker, selection: $output) {
                    Text(LuskoDictationStrings.outputBoth).tag(LuskoDictationOutputMode.both.rawValue)
                    Text(LuskoDictationStrings.outputPaste).tag(LuskoDictationOutputMode.paste.rawValue)
                    Text(LuskoDictationStrings.outputCopy).tag(LuskoDictationOutputMode.copy.rawValue)
                }
                Text(LuskoDictationStrings.outputDetail).font(.caption).foregroundStyle(.secondary)
                Picker(LuskoDictationStrings.limitPicker, selection: $maxMinutes) {
                    ForEach(LuskoDictationDefaults.maxMinutesChoices, id: \.self) { Text(LuskoDictationStrings.limitChoice($0)).tag($0) }
                }
                Text(LuskoDictationStrings.limitDetail).font(.caption).foregroundStyle(.secondary)
                if output != LuskoDictationOutputMode.copy.rawValue {
                    if permissions.accessibility {
                        Text(LuskoDictationStrings.accessibilityGranted).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(LuskoDictationStrings.accessibilityMissing).font(.caption).foregroundStyle(.orange)
                        Button(LuskoDictationStrings.allowAccessibility) { permissions.requestAccessibility() }
                    }
                }
            } header: {
                Text(LuskoDictationStrings.outputHeader)
            }

            Section {
                Toggle(isOn: $cleanup) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LuskoDictationStrings.cleanupToggle)
                        Text(LuskoDictationStrings.cleanupDetail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                LuskoAIModelLineView(tool: .dictation, identifier: "dictation.model")
            } header: {
                Text(LuskoDictationStrings.cleanupHeader)
            }

            Section {
                Picker(LuskoDictationStrings.microphonePicker, selection: Binding(get: { inputDevice }, set: chooseInput)) {
                    ForEach(LuskoDictationInputChoice.pickerRows(saved: inputDevice, savedName: inputDeviceName, available: inputs.devices), id: \.uid) { row in
                        Text(row.title).tag(row.uid)
                    }
                }
                Text(LuskoDictationStrings.microphoneDetail).font(.caption).foregroundStyle(.secondary)
                switch microphoneStatus {
                case .authorized:
                    Text(LuskoDictationStrings.microphoneOK).font(.caption).foregroundStyle(.secondary)
                case .notDetermined:
                    Text(LuskoDictationStrings.microphoneNotYet).font(.caption).foregroundStyle(.secondary)
                default:
                    Text(LuskoDictationStrings.microphoneOff).font(.caption).foregroundStyle(.orange)
                    Button(LuskoDictationStrings.openMicrophoneSettings) { permissions.openMicrophoneSettings() }
                }
                Text(LuskoDictationStrings.privacyNote).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(LuskoDictationStrings.permissionsHeader)
            }

            Section {
                ForEach($rows) { $row in
                    HStack {
                        TextField(LuskoDictationStrings.wordsWordPlaceholder, text: $row.word)
                        TextField(LuskoDictationStrings.wordsHeardPlaceholder, text: $row.heard)
                        Button(LuskoDictationStrings.wordsRemove) { rows.removeAll { $0.id == row.id } }
                    }
                }
                Button(LuskoDictationStrings.wordsAdd) { rows.append(WordRow()) }
                Text(LuskoDictationStrings.wordsDetail).font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(LuskoDictationStrings.wordsHeader)
            }
        }
        .formStyle(.mixer)
        .onAppear {
            inputs.start()
            rows = LuskoDictationVocabulary.decode(wordsJSON).map { WordRow(word: $0.word, heard: $0.heard) }
        }
        .onDisappear { inputs.stop() }
        .onChange(of: rows) { _, now in
            wordsJSON = LuskoDictationVocabulary.encode(now.map { LuskoDictationWord(word: $0.word, heard: $0.heard) })
        }
    }

    private func chooseInput(_ uid: String) {
        inputDevice = uid
        if let name = inputs.devices.first(where: { $0.uid == uid })?.name { inputDeviceName = name }
        else if uid.isEmpty { inputDeviceName = "" }
    }

    private func save(_ shortcut: GlobalShortcut) {
        if let other = GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) {
            conflict = String(format: L10n.shared.s.shortcutConflictFormat, other.title(L10n.shared.s))
            return
        }
        conflict = nil
        shortcutRaw = shortcut.modifierAwareStorageValue
        service.sync()
    }
}
