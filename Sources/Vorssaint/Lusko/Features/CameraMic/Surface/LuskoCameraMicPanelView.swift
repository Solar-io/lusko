// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The "Camera & Mic" menu panel section (docs/lusko/WPE-CAMERA-MIC.md
// §5.3; owner decision Q5).
//
// A 308 pt BODY, no header: `LuskoRegistry.panelView` wraps it in upstream's
// `PanelSection` (WPD-PANEL §3). Two rows and the Q6 switch:
//
//   Camera — name, active preset, last re-apply ("Verified 6200 K · 2 min
//            ago" / "Drifted: …" / "Camera not connected"), Reapply.
//   Mic    — pinned mic and who keeps it, level pin state, Show level (the
//            meter, only while this panel is open), Mic Modes…, Mic check…
//
// Everything longer lives on the Settings page.

import AppKit
import SwiftUI

struct LuskoCameraMicPanelView: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @ObservedObject private var capture = LuskoMicCapture.shared
    @AppStorage(LuskoCameraMicKeys.captureEnabled) private var captureEnabled = false
    @State private var showLevel = false
    @State private var now = ProcessInfo.processInfo.systemUptime

    private var camera: LuskoCameraMicService { live.camera }
    private var mic: LuskoMicService { live.mic }

    var body: some View {
        let _ = live.revision
        VStack(alignment: .leading, spacing: 10) {
            cameraRow
            Divider()
            micRow
            LuskoCaptureToggle(compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { now = ProcessInfo.processInfo.systemUptime }
        .onDisappear {
            showLevel = false
            capture.stopMeter()
        }
    }

    // MARK: Camera

    private var firstCamera: LuskoCameraIdentity? {
        camera.connected.keys.sorted { $0.key < $1.key }.first
    }

    @ViewBuilder
    private var cameraRow: some View {
        HStack(alignment: .top, spacing: 8) {
            icon("web.camera.fill")
            VStack(alignment: .leading, spacing: 4) {
                if let id = firstCamera {
                    Text(camera.connected[id] ?? id.key).font(.system(size: 12, weight: .semibold))
                    presetPicker(id)
                    Text(statusLine(id))
                        .font(.system(size: 10.5))
                        .foregroundStyle(statusTint(id))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(LuskoCameraMicStrings.Camera.notConnected).font(.system(size: 12, weight: .semibold))
                }
            }
            Spacer(minLength: 0)
            if let id = firstCamera, entry(id)?.activePreset != nil {
                Button(LuskoCameraMicStrings.Camera.reapply) { camera.reapplyNow(id) }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .font(.system(size: 11))
            }
        }
    }

    private func entry(_ id: LuskoCameraIdentity) -> LuskoCameraConfig? {
        let config = camera.config
        return config.cameraIndex(for: id).map { config.cameras[$0] }
    }

    @ViewBuilder
    private func presetPicker(_ id: LuskoCameraIdentity) -> some View {
        let presets = entry(id)?.presets ?? []
        if presets.isEmpty {
            EmptyView()
        } else if entry(id)?.activePreset == nil, presets.contains(where: { $0.id == LuskoCameraPreset.deskID }) {
            Button(LuskoCameraMicStrings.Camera.useDesk) {
                camera.setActivePreset(LuskoCameraPreset.deskID, camera: id)
            }
            .controlSize(.small)
            .font(.system(size: 11))
        } else {
            Picker(LuskoCameraMicStrings.Camera.presetLabel, selection: Binding(
                get: { entry(id)?.activePreset ?? "" },
                set: { camera.setActivePreset($0.isEmpty ? nil : $0, camera: id) })) {
                Text(LuskoCameraMicStrings.Camera.noPreset).tag("")
                ForEach(presets, id: \.id) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            .controlSize(.small)
            .font(.system(size: 11))
            .frame(maxWidth: 180)
        }
    }

    private func statusLine(_ id: LuskoCameraIdentity) -> String {
        guard let result = camera.lastResult[id.key] else { return LuskoCameraMicStrings.Camera.notApplied }
        return LuskoCameraMicStrings.Camera.status(result, now: ProcessInfo.processInfo.systemUptime)
    }

    private func statusTint(_ id: LuskoCameraIdentity) -> Color {
        switch camera.lastResult[id.key]?.outcome {
        case .verified?: return .green
        case .drifted?, .failed?: return .orange
        default: return .secondary
        }
    }

    // MARK: Mic

    @ViewBuilder
    private var micRow: some View {
        HStack(alignment: .top, spacing: 8) {
            icon("mic.fill")
            VStack(alignment: .leading, spacing: 4) {
                Text(pinnedName).font(.system(size: 12, weight: .semibold))
                Text(!mic.pinEnabled ? LuskoCameraMicStrings.Mic.pinOffNote
                        : mic.otherEnforcerSuspected ? LuskoCameraMicStrings.Mic.otherEnforcer
                        : LuskoMicPinPolicy.ownershipNote(mic.enforcer))
                    .font(.system(size: 10.5))
                    .foregroundStyle(mic.otherEnforcerSuspected ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(levelLine)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                if captureEnabled {
                    Toggle(LuskoCameraMicStrings.Mic.meter, isOn: Binding(
                        get: { showLevel && capture.activity == .meter },
                        set: { on in
                            showLevel = on
                            on ? capture.startMeter() : capture.stopMeter()
                        }))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                    if capture.activity == .meter {
                        LuskoLevelBar(rms: capture.rmsDBFS, peak: capture.peakDBFS)
                    }
                    Text(LuskoCameraMicStrings.Mic.currentMode(capture.modeName, active: capture.modeIsActive))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if captureEnabled {
                        Button(LuskoCameraMicStrings.Mic.micModes) { capture.showMicModes() }
                            .disabled(!capture.isCapturing)
                            .help(capture.isCapturing ? "" : LuskoCameraMicStrings.Mic.micModesHint)
                    }
                    Button(LuskoCameraMicStrings.Mic.check) { Self.openSettingsPage() }
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
    }

    private var pinnedName: String {
        guard mic.pinEnabled, let uid = mic.pinnedUID else { return LuskoCameraMicStrings.Mic.notPinned }
        if let device = mic.devices.first(where: { $0.uid == uid }) { return device.name }
        return "\(uid) (\(LuskoCameraMicStrings.Mic.unavailable))"
    }

    private var levelLine: String {
        LuskoCameraMicStrings.Mic.levelState(mic.levelHold?.config ?? camera.config.levelPin)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 18)
    }

    @MainActor
    static func openSettingsPage() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.mixer(LuskoCameraMicFeature.descriptor.id)),
                                      targetFeature: .cameraMic, sidebarFeature: nil)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}
