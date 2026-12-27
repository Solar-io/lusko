// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The guided 10-second mic check (docs/lusko/WPE-CAMERA-MIC.md §4.8,
// §5.3).
//
// Prompts during the run, then the numbers, plain-language verdicts, what the
// result was measured with (Voice Isolation or not — owner decision Q4), the
// level suggestion, and **Apply suggested level**, which turns the level pin on
// with the suggested scalar. Nothing is applied without that press.

import SwiftUI

struct LuskoMicCheckView: View {
    @ObservedObject private var live = LuskoCameraMicLive.shared
    @ObservedObject private var capture = LuskoMicCapture.shared
    @AppStorage(LuskoCameraMicKeys.captureEnabled) private var captureEnabled = false
    @State private var headphones = false
    @State private var appliedAt: Date?

    private var mic: LuskoMicService { live.mic }

    var body: some View {
        let _ = live.revision
        group(LuskoCameraMicStrings.CheckRun.title) {
            Text(LuskoCameraMicStrings.CheckRun.detail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !captureEnabled {
                Text(LuskoCameraMicStrings.captureOffHint).font(.caption).foregroundStyle(.secondary)
            } else {
                Toggle(LuskoCameraMicStrings.CheckRun.headphones, isOn: $headphones)
                runRow
                if case let .check(phase) = capture.activity {
                    Text(phase.prompt).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    LuskoLevelBar(rms: capture.rmsDBFS, peak: capture.peakDBFS)
                }
                if let error = capture.errorText {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Text(LuskoCameraMicStrings.CheckRun.duckingNote).font(.caption2).foregroundStyle(.secondary)
            }
        }
        if let result = capture.lastResult {
            resultSection(result)
        }
    }

    /// Not `LuskoColumnSection`: its columns `Form` does not hold a long line to
    /// the card's width, so a sentence like "No speech was heard" pushed the
    /// page off the window.
    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        LuskoNavGroup(title) {
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var runRow: some View {
        HStack {
            if case .check = capture.activity {
                Button(LuskoCameraMicStrings.CheckRun.stop) { capture.stopAll() }
            } else if let uid = mic.pinnedUID {
                Button(LuskoCameraMicStrings.CheckRun.start) {
                    appliedAt = nil
                    capture.runCheck(uid: uid, headphones: headphones, hal: live.hal)
                }
                .buttonStyle(.luskoProminent)
                if mic.defaultUID != uid {
                    Text(LuskoCameraMicStrings.CheckRun.notPinned).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text(LuskoCameraMicStrings.CheckRun.noPin).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func db(_ value: Double?, _ unit: String) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f %@", locale: Locale(identifier: "en_US_POSIX"), value, unit)
    }

    private func resultSection(_ result: LuskoMicCapture.CheckResult) -> some View {
        typealias S = LuskoCameraMicStrings.CheckRun
        let m = result.metrics
        return group("Result") {
            Label(result.headline.text, systemImage: symbol(result.headline.grade))
                .foregroundStyle(tint(result.headline.grade))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(result.label).font(.caption).foregroundStyle(.secondary)
            Text(LuskoCameraMicStrings.MicCheck.modeLine(result.micMode)).font(.caption).foregroundStyle(.secondary)
            if let hint = result.modeHint {
                HStack {
                    Text(hint).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(LuskoCameraMicStrings.Mic.micModes) { capture.openMicModes() }
                }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                row(S.speech, db(m.speechLUFS, "LUFS"))
                row(S.peak, db(m.peakDBFS, "dBFS") + (m.clipRuns > 0 ? " · \(m.clipRuns) clip(s)" : ""))
                row(S.noise, db(m.noiseFloorDBFS, "dBFS"))
                row(S.snr, db(m.snrDB, "dB"))
                row(S.echo, m.echoResidualDB.map { db($0, "dB above floor") + ungraded(result) } ?? "skipped")
                row(S.tail, m.tailSeconds.map { "\(Int(($0 * 1000).rounded())) ms" + ungraded(result) }
                    ?? "skipped")
            }
            ForEach(Array(result.verdicts.enumerated()), id: \.offset) { _, verdict in
                Label(verdict.text, systemImage: symbol(verdict.grade))
                    .foregroundStyle(tint(verdict.grade))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(result.levelFromRaw ? LuskoCameraMicStrings.MicCheck.levelSource
                 : LuskoCameraMicStrings.MicCheck.rawUnavailable)
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let suggestion = result.suggestion {
                Text(suggestion.text).fixedSize(horizontal: false, vertical: true)
                if suggestion.kind == .change {
                    Button(S.apply) {
                        var pin = mic.levelHold?.config ?? live.camera.config.levelPin
                        pin.enabled = true
                        pin.deviceUID = result.deviceUID
                        pin.scalar = (suggestion.newScalar * 1000).rounded() / 1000
                        mic.setLevelPin(pin)
                        appliedAt = Date()
                    }
                    .buttonStyle(.luskoProminent)
                    if appliedAt != nil {
                        Text(S.applied).font(.caption).foregroundStyle(.green)
                    }
                }
            }
            if let path = result.wavPath {
                Text(S.wavNote + " " + path).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ungraded(_ result: LuskoMicCapture.CheckResult) -> String {
        result.echoCancelled ? "" : " · " + LuskoCameraMicStrings.MicCheck.ungraded
    }

    private func symbol(_ grade: LuskoMicCheckAnalysis.Grade) -> String {
        switch grade {
        case .good: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.circle.fill"
        case .bad: return "xmark.octagon.fill"
        }
    }

    private func tint(_ grade: LuskoMicCheckAnalysis.Grade) -> Color {
        switch grade {
        case .good: return .green
        case .warn: return .orange
        case .bad: return .red
        }
    }
}
