// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The camera sections of the Camera & Mic page
// (docs/lusko/WPE-CAMERA-MIC.md §5.3).
//
// Camera picker and last re-apply; one row per supported control — a slider
// over the device's own GET_MIN…GET_MAX (snapped to GET_RES) for a numeric
// control, a switch for an auto — each written immediately and READ BACK;
// presets (save current, rename, delete, use); the three re-apply switches;
// the last ten results.
//
// Control values are read once when the camera is chosen (and on Refresh),
// never on a timer.

import SwiftUI

@MainActor
final class LuskoCameraControlsModel: ObservableObject {
    struct Row: Identifiable {
        let control: LuskoUVCControl
        var value: LuskoUVCValue?
        var range: LuskoUVCControlRange?
        var error: String?
        var id: String { control.name }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var camera: LuskoCameraIdentity?

    func load(_ camera: LuskoCameraIdentity?) {
        self.camera = camera
        guard let camera, let transport = LuskoCameraMicService.shared.transport(for: camera) else {
            rows = []
            return
        }
        let supported = transport.supportedControlNames ?? Set(LuskoUVCControlCatalog.all.map(\.name))
        rows = LuskoUVCControlCatalog.all.filter { supported.contains($0.name) }.map { control in
            var row = Row(control: control)
            do { row.value = try transport.get(control) } catch { row.error = "\(error)" }
            row.range = (try? transport.rangeIfNumeric(control)) ?? nil
            return row
        }
    }

    /// SET then GET, so the row shows what the camera actually holds.
    func write(_ control: LuskoUVCControl, _ value: LuskoUVCValue) {
        guard let camera, let transport = LuskoCameraMicService.shared.transport(for: camera),
              let index = rows.firstIndex(where: { $0.control.name == control.name }) else { return }
        do {
            try transport.set(control, value)
            rows[index].value = try transport.get(control)
            rows[index].error = nil
            // Zoom and pan/tilt are remembered (as the camera reports them) and
            // restored on launch, wake, replug and stream start.
            if let value = rows[index].value {
                LuskoCameraMicService.shared.rememberFraming(control.name, value, camera: camera)
            }
        } catch {
            rows[index].error = "\(error)"
        }
        // A manual change can flip the paired auto: refresh it too.
        if let pair = control.autoControl ?? control.manualControl,
           let pairIndex = rows.firstIndex(where: { $0.control.name == pair }) {
            rows[pairIndex].value = try? transport.get(rows[pairIndex].control)
        }
    }

    /// The current values worth keeping in a preset: image controls and the
    /// auto switches, never position (pan, tilt, zoom, roll, focus) — a
    /// colour preset must not move the camera (§4.9 "presets are partial").
    var presetValues: [String: LuskoUVCValue] {
        let positional = LuskoCameraConfig.positionalControls
        var out: [String: LuskoUVCValue] = [:]
        for row in rows where !positional.contains(row.control.name) {
            if let value = row.value { out[row.control.name] = value }
        }
        return out
    }
}

struct LuskoCameraSettingsView: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @StateObject private var controls = LuskoCameraControlsModel()
    @State private var selected: String = ""
    @State private var newPresetName = ""
    @State private var renaming: String?
    @State private var renameText = ""

    private var service: LuskoCameraMicService { live.camera }

    private var cameras: [LuskoCameraIdentity] { service.connected.keys.sorted { $0.key < $1.key } }
    private var current: LuskoCameraIdentity? { cameras.first { $0.key == selected } ?? cameras.first }

    private func entry(_ id: LuskoCameraIdentity) -> LuskoCameraConfig? {
        let config = service.config
        return config.cameraIndex(for: id).map { config.cameras[$0] }
    }

    var body: some View {
        let _ = live.revision
        LuskoColumnSection(LuskoCameraMicStrings.Camera.section) {
            if let id = current {
                if cameras.count > 1 {
                    Picker("Camera", selection: $selected) {
                        ForEach(cameras, id: \.key) { Text(service.connected[$0] ?? $0.key).tag($0.key) }
                    }
                } else {
                    LabeledContent("Camera", value: service.connected[id] ?? id.key)
                }
                presetRow(id)
                LabeledContent("Last re-apply") {
                    Text(service.lastResult[id.key].map {
                        LuskoCameraMicStrings.Camera.status($0, now: ProcessInfo.processInfo.systemUptime)
                    } ?? LuskoCameraMicStrings.Camera.notApplied)
                }
                Text(LuskoCameraMicStrings.Camera.tccNote).font(.caption).foregroundStyle(.secondary)
                Text(LuskoCameraMicStrings.Camera.iContactNote).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(LuskoCameraMicStrings.Camera.noCamera).foregroundStyle(.secondary)
                if !live.isAvailable {
                    Text("Install Camera & Mic in Settings → Features to use it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { controls.load(current) }
        .onChange(of: current?.key) { _ in controls.load(current) }

        if let id = current {
            controlsSection
            presetsSection(id)
            reapplySection(id)
            historySection
        }
    }

    // MARK: Active preset

    @ViewBuilder
    private func presetRow(_ id: LuskoCameraIdentity) -> some View {
        let presets = entry(id)?.presets ?? []
        HStack {
            Picker(LuskoCameraMicStrings.Camera.presetLabel, selection: Binding(
                get: { entry(id)?.activePreset ?? "" },
                set: { service.setActivePreset($0.isEmpty ? nil : $0, camera: id) })) {
                Text(LuskoCameraMicStrings.Camera.noPreset).tag("")
                ForEach(presets, id: \.id) { Text($0.name).tag($0.id) }
            }
            Button(LuskoCameraMicStrings.Camera.reapply) {
                service.reapplyNow(id)
            }
            .disabled(entry(id)?.activePreset == nil)
        }
    }

    // MARK: Controls

    private var controlsSection: some View {
        LuskoColumnSection(LuskoCameraMicStrings.Camera.controls) {
            ForEach(controls.rows) { row in
                controlRow(row)
            }
            Button("Refresh") { controls.load(current) }
            if let id = current, !(entry(id)?.framing.isEmpty ?? true) {
                Text(LuskoCameraMicStrings.Camera.framingNote).font(.caption).foregroundStyle(.secondary)
                Button(LuskoCameraMicStrings.Camera.forgetFraming) { service.clearFraming(camera: id) }
            }
        }
    }

    @ViewBuilder
    private func controlRow(_ row: LuskoCameraControlsModel.Row) -> some View {
        let control = row.control
        if control.isAuto {
            Toggle(isOn: Binding(
                get: { row.value.map { control.isAutoOn($0) } ?? false },
                set: { on in
                    // auto-exposure-mode is a bitmap: 1 = manual, 8 = aperture priority.
                    let value = on ? (control.name == "auto-exposure-mode" ? 8 : 1) : (control.autoOffValue ?? 0)
                    controls.write(control, LuskoUVCValue(value))
                })) {
                rowLabel(row)
            }
        } else if let range = row.range, let low = range.minimum.scalar, let high = range.maximum.scalar,
                  low < high, let value = row.value?.scalar {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    rowLabel(row)
                    Spacer()
                    Text("\(value)").monospacedDigit()
                }
                Slider(value: Binding(
                    get: { Double(value) },
                    set: { new in
                        let fitted = LuskoCameraPreset.fit(LuskoUVCValue(Int(new.rounded())), to: range)
                        controls.write(control, fitted)
                    }), in: Double(low)...Double(high))
                .disabled(isAutoOn(control))
                Text("min \(low) · max \(high) · step \(range.resolution.scalar ?? 1) · default \(range.defaultValue.scalar ?? 0)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent {
                Text(row.value.map { "\($0)" } ?? (row.error ?? LuskoCameraMicStrings.Camera.readFailed))
                    .monospacedDigit()
            } label: {
                rowLabel(row)
            }
        }
    }

    private func isAutoOn(_ control: LuskoUVCControl) -> Bool {
        guard let autoName = control.autoControl,
              let auto = controls.rows.first(where: { $0.control.name == autoName }),
              let value = auto.value else { return false }
        return auto.control.isAutoOn(value)
    }

    private func rowLabel(_ row: LuskoCameraControlsModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.control.name).font(.system(.body, design: .monospaced))
            if let error = row.error {
                Text(error).font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    // MARK: Presets

    private func presetsSection(_ id: LuskoCameraIdentity) -> some View {
        LuskoColumnSection(LuskoCameraMicStrings.Camera.presets) {
            ForEach(entry(id)?.presets ?? [], id: \.id) { preset in
                HStack {
                    if renaming == preset.id {
                        TextField(LuskoCameraMicStrings.Camera.presetNamePlaceholder, text: $renameText)
                            .onSubmit { rename(preset.id, id) }
                        Button("OK") { rename(preset.id, id) }
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.name)
                            Text(preset.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                                    .joined(separator: " · "))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if entry(id)?.activePreset == preset.id {
                            Text(LuskoCameraMicStrings.Camera.active).font(.caption).foregroundStyle(.green)
                        } else {
                            Button(LuskoCameraMicStrings.Camera.setActive) { service.setActivePreset(preset.id, camera: id) }
                        }
                        Button(LuskoCameraMicStrings.Camera.rename) { renaming = preset.id; renameText = preset.name }
                        Button(LuskoCameraMicStrings.Camera.delete, role: .destructive) { delete(preset.id, id) }
                    }
                }
            }
            HStack {
                TextField(LuskoCameraMicStrings.Camera.presetNamePlaceholder, text: $newPresetName)
                Button(LuskoCameraMicStrings.Camera.saveCurrent) { saveCurrent(id) }
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty || controls.rows.isEmpty)
            }
        }
    }

    private func saveCurrent(_ camera: LuskoCameraIdentity) {
        let name = newPresetName.trimmingCharacters(in: .whitespaces)
        let base = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let values = controls.presetValues
        service.updateConfig { config in
            let index = config.cameraIndex(for: camera) ?? {
                config.cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(camera),
                                                        name: service.connected[camera] ?? camera.key,
                                                        activePreset: nil))
                return config.cameras.count - 1
            }()
            var id = String(base)
            var n = 2
            while config.cameras[index].presets.contains(where: { $0.id == id }) { id = "\(base)-\(n)"; n += 1 }
            config.cameras[index].presets.append(LuskoCameraPreset(id: id, name: name, values: values))
        }
        newPresetName = ""
    }

    private func rename(_ presetID: String, _ camera: LuskoCameraIdentity) {
        let name = renameText.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            service.updateConfig { config in
                guard let index = config.cameraIndex(for: camera),
                      let p = config.cameras[index].presets.firstIndex(where: { $0.id == presetID }) else { return }
                config.cameras[index].presets[p].name = name
            }
        }
        renaming = nil
    }

    private func delete(_ presetID: String, _ camera: LuskoCameraIdentity) {
        service.updateConfig { config in
            guard let index = config.cameraIndex(for: camera) else { return }
            config.cameras[index].presets.removeAll { $0.id == presetID }
            if config.cameras[index].activePreset == presetID { config.cameras[index].activePreset = nil }
        }
    }

    // MARK: Re-apply switches and history

    private func reapplySection(_ id: LuskoCameraIdentity) -> some View {
        LuskoColumnSection(LuskoCameraMicStrings.Camera.reapplyHeader) {
            reapplyToggle(id, LuskoCameraMicStrings.Camera.onConnect, \.onConnect)
            reapplyToggle(id, LuskoCameraMicStrings.Camera.onWake, \.onWake)
            reapplyToggle(id, LuskoCameraMicStrings.Camera.onStreamStart, \.onStreamStart)
        }
    }

    private func reapplyToggle(_ id: LuskoCameraIdentity, _ title: String,
                               _ path: WritableKeyPath<LuskoCameraReapplyOptions, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { entry(id)?.reapply[keyPath: path] ?? true },
            set: { on in
                service.updateConfig { config in
                    let index = config.cameraIndex(for: id) ?? {
                        config.cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(id),
                                                                name: service.connected[id] ?? id.key,
                                                                activePreset: nil))
                        return config.cameras.count - 1
                    }()
                    config.cameras[index].reapply[keyPath: path] = on
                }
            }))
    }

    private var historySection: some View {
        LuskoColumnSection(LuskoCameraMicStrings.Camera.history) {
            if service.history.isEmpty {
                Text(LuskoCameraMicStrings.Camera.noHistory).foregroundStyle(.secondary)
            }
            ForEach(Array(service.history.enumerated()), id: \.offset) { _, result in
                Text(result.logLine).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}
