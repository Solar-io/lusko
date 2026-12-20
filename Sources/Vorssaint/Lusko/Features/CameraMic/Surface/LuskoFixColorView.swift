// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. *Fix my color* on the Camera & Mic page (docs/lusko/WPE-CAMERA-MIC.md
// §4.5 step 6, §5.3).
//
// Mode (neutral surfaces / my face, owner decision Q3), the calibratable skin
// hue target, Run / Cancel, progress, before and after thumbnails with K, hue
// and a*/b*, then Save as preset or Cancel — and Cancel restores the values the
// run started from, verified by read-back. Disabled while the Q6 switch is off.

import SwiftUI

struct LuskoFixColorView: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @AppStorage(LuskoCameraMicKeys.captureEnabled) private var captureEnabled = false
    @AppStorage(LuskoCameraMicKeys.colorMode) private var modeRaw = LuskoColorCastMode.neutral.rawValue
    @AppStorage(LuskoCameraMicKeys.skinHueTarget) private var skinHue = LuskoColorCastEstimator.defaultSkinHueTarget

    private var camera: LuskoCameraIdentity? {
        live.camera.connected.keys.sorted { $0.key < $1.key }.first
    }

    var body: some View {
        let _ = live.revision
        LuskoColumnSection(LuskoCameraMicStrings.FixColor.title) {
            Text(LuskoCameraMicStrings.FixColor.detail).font(.caption).foregroundStyle(.secondary)
            Picker("Measure", selection: $modeRaw) {
                Text(LuskoCameraMicStrings.FixColor.modeNeutral).tag(LuskoColorCastMode.neutral.rawValue)
                Text(LuskoCameraMicStrings.FixColor.modeFace).tag(LuskoColorCastMode.face.rawValue)
            }
            .pickerStyle(.segmented)
            if modeRaw == LuskoColorCastMode.face.rawValue {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(LuskoCameraMicStrings.FixColor.skinHue)
                        Slider(value: $skinHue, in: 20...90, step: 0.5)
                        Text(String(format: "%.1f°", locale: Locale(identifier: "en_US_POSIX"), skinHue))
                            .monospacedDigit()
                    }
                    Text(LuskoCameraMicStrings.FixColor.skinHueDetail).font(.caption2).foregroundStyle(.secondary)
                }
            }
            controls
            stateView
        }
    }

    @ViewBuilder
    private var controls: some View {
        if !captureEnabled {
            Text(LuskoCameraMicStrings.captureOffHint).font(.caption).foregroundStyle(.secondary)
        } else if camera == nil {
            Text(LuskoCameraMicStrings.FixColor.noCamera).font(.caption).foregroundStyle(.secondary)
        }
        HStack {
            if live.fix.isRunning {
                ProgressView().controlSize(.small)
                Button(LuskoCameraMicStrings.FixColor.cancel) { live.cancelFix() }
            } else {
                Button(LuskoCameraMicStrings.FixColor.run) {
                    if let camera {
                        live.startFix(camera: camera, mode: LuskoColorCastMode(rawValue: modeRaw) ?? .neutral)
                    }
                }
                .disabled(!captureEnabled || camera == nil)
            }
        }
    }

    @ViewBuilder
    private var stateView: some View {
        switch live.fix {
        case .idle:
            EmptyView()
        case let .running(text):
            Text(text).font(.caption).foregroundStyle(.secondary)
        case let .failed(text):
            Text(text).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Button("OK") { live.dismissFix() }
        case let .done(result, before, after, fellBack):
            HStack(alignment: .top, spacing: 12) {
                thumbnail(before, LuskoCameraMicStrings.FixColor.before, result.before)
                thumbnail(after, LuskoCameraMicStrings.FixColor.after, result.after)
            }
            Text(summary(result)).font(.caption)
            if fellBack {
                Text(LuskoCameraMicStrings.FixColor.fellBack).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(LuskoCameraMicStrings.FixColor.save) {
                    if let camera { live.saveFix(result, camera: camera) }
                }
                .buttonStyle(.luskoProminent)
                Button(LuskoCameraMicStrings.FixColor.cancel) {
                    if let camera { live.revertFix(result, camera: camera) }
                }
            }
        }
    }

    private func summary(_ result: LuskoColorTuneResult) -> String {
        var text = "White balance \(result.kelvin) K"
        if let hue = result.hue {
            text += " · hue \(hue)" + (result.hueChanged ? " (changed)" : " (unchanged)")
        }
        text += " · \(result.iterations) step(s)"
        if !result.reachedTarget { text += " · closest the camera can reach" }
        return text
    }

    private func thumbnail(_ image: CGImage?, _ title: String, _ cast: LuskoColorCast) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            Text(title).font(.caption.weight(.semibold))
            Text(String(format: "a* %.1f  b* %.1f", locale: Locale(identifier: "en_US_POSIX"), cast.a, cast.b))
                .font(.system(.caption2, design: .monospaced))
        }
    }
}
