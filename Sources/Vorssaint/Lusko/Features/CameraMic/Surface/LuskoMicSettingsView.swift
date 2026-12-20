// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The microphone sections of the Camera & Mic page
// (docs/lusko/WPE-CAMERA-MIC.md §4.6–§4.8, §5.3).
//
// Pin picker (our own devices hidden, virtual ones labelled), who keeps the pin
// selected, the level pin (off until the user turns it on — the switch and the
// slider are the only ways in besides "Apply suggested level"), the meter and
// mic modes.

import SwiftUI

struct LuskoMicSettingsView: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @ObservedObject private var capture = LuskoMicCapture.shared
    @AppStorage(LuskoCameraMicKeys.captureEnabled) private var captureEnabled = false
    @State private var draftScalar: Double?

    private var mic: LuskoMicService { live.mic }
    private var pin: LuskoMicLevelPinConfig { mic.levelHold?.config ?? live.camera.config.levelPin }

    var body: some View {
        let _ = live.revision
        LuskoColumnSection(LuskoCameraMicStrings.Mic.section) {
            // Seeded off: nothing below writes the default input until this is on.
            Toggle(LuskoCameraMicStrings.Mic.pinOn, isOn: Binding(
                get: { mic.pinEnabled },
                set: { mic.setPinEnabled($0) }))
                .disabled(!mic.isRunning)
            Picker(LuskoCameraMicStrings.Mic.pinLabel, selection: Binding(
                get: { mic.pinnedUID ?? "" },
                set: { mic.setPinnedUID($0.isEmpty ? nil : $0) })) {
                Text(LuskoCameraMicStrings.Mic.pinNone).tag("")
                ForEach(mic.devices) { Text(LuskoMicPinPolicy.pickerLabel($0)).tag($0.uid) }
                if let uid = mic.pinnedUID, !mic.devices.contains(where: { $0.uid == uid }) {
                    Text("\(uid) (\(LuskoCameraMicStrings.Mic.unavailable))").tag(uid)
                }
            }
            .disabled(!mic.isRunning || !mic.pinEnabled)
            Text(!mic.pinEnabled ? LuskoCameraMicStrings.Mic.pinOffNote
                    : mic.otherEnforcerSuspected ? LuskoCameraMicStrings.Mic.otherEnforcer
                    : LuskoMicPinPolicy.ownershipNote(mic.enforcer))
                .font(.caption)
                .foregroundStyle(mic.otherEnforcerSuspected ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        LuskoColumnSection(LuskoCameraMicStrings.Mic.levelPin) {
            Text(LuskoCameraMicStrings.Mic.levelPinDetail).font(.caption).foregroundStyle(.secondary)
            Toggle(LuskoCameraMicStrings.Mic.levelPinOn, isOn: Binding(
                get: { pin.enabled },
                set: { on in
                    var next = pin
                    next.enabled = on
                    if on {
                        next.deviceUID = next.deviceUID ?? mic.pinnedUID ?? mic.defaultUID
                        next.scalar = next.scalar ?? next.deviceUID.flatMap { live.hal.inputVolume(uid: $0) }
                    }
                    mic.setLevelPin(next)
                }))
                .disabled(!mic.isRunning || (mic.pinnedUID ?? mic.defaultUID) == nil)
            if pin.enabled {
                HStack {
                    Slider(value: Binding(
                        get: { draftScalar ?? pin.scalar ?? 0.5 },
                        set: { draftScalar = $0 }), in: 0...1) { editing in
                        if !editing, let value = draftScalar {
                            var next = pin
                            next.scalar = (value * 100).rounded() / 100
                            mic.setLevelPin(next)
                            draftScalar = nil
                        }
                    }
                    Text(LuskoCameraMicStrings.MicCheck.percent(draftScalar ?? pin.scalar ?? 0)).monospacedDigit()
                }
                Picker(LuskoCameraMicStrings.Mic.modeLabel, selection: Binding(
                    get: { pin.mode },
                    set: { mode in var next = pin; next.mode = mode; mic.setLevelPin(next) })) {
                    Text(LuskoCameraMicStrings.Mic.modeReconnect).tag(LuskoMicLevelPinConfig.Mode.reconnect)
                    Text(LuskoCameraMicStrings.Mic.modeHold).tag(LuskoMicLevelPinConfig.Mode.hold)
                }
                .pickerStyle(.segmented)
                if pin.mode == .hold {
                    Text(LuskoCameraMicStrings.Mic.holdWarning).font(.caption).foregroundStyle(.secondary)
                }
                if mic.levelHold?.state == .suspended(.externalChanges) {
                    Text(LuskoCameraMicStrings.Mic.fight).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let uid = pin.deviceUID {
                    LabeledContent("Device", value: mic.devices.first { $0.uid == uid }?.name ?? uid)
                }
                Text(LuskoCameraMicStrings.Mic.mutedNote).font(.caption2).foregroundStyle(.secondary)
            }
        }

        LuskoColumnSection("Level and mic mode") {
            if captureEnabled {
                Toggle(LuskoCameraMicStrings.Mic.meter, isOn: Binding(
                    get: { capture.activity == .meter },
                    set: { $0 ? capture.startMeter() : capture.stopMeter() }))
                if capture.activity == .meter {
                    LuskoLevelBar(rms: capture.rmsDBFS, peak: capture.peakDBFS)
                    Text(String(format: "%.1f dBFS RMS · %.1f dBFS peak", locale: Locale(identifier: "en_US_POSIX"),
                                capture.rmsDBFS, capture.peakDBFS))
                        .font(.system(.caption, design: .monospaced))
                }
                Text(LuskoCameraMicStrings.Mic.meterNote).font(.caption2).foregroundStyle(.secondary)
                HStack {
                    Text(LuskoCameraMicStrings.Mic.currentMode(capture.modeName, active: capture.modeIsActive))
                    Spacer()
                    Button(LuskoCameraMicStrings.Mic.micModes) { capture.showMicModes() }
                        .disabled(!capture.isCapturing)
                }
                Text(capture.isCapturing ? LuskoCameraMicStrings.Mic.modeIsPerApp : LuskoCameraMicStrings.Mic.micModesHint)
                    .font(.caption2).foregroundStyle(.secondary)
                if let error = capture.errorText {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(LuskoCameraMicStrings.captureOffHint).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { capture.refreshMode() }
    }
}
