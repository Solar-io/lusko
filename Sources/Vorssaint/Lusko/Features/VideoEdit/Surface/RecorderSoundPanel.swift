// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Music and voice-over in the editor's side panel: add, then volume, fades and lowering under speech for each.

import SwiftUI

struct RecorderSoundPanel: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject var session: RecorderSoundSession
    @ObservedObject private var l10n = L10n.shared

    private var strings: LuskoSoundStrings { LuskoSoundStrings.for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Button { session.addMusic(prompt: strings.chooseMusic) } label: {
                Label(strings.addMusic, systemImage: "music.note").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(session.isImporting || session.isRecording || model.duration <= 0)
            Button { session.isRecording ? session.finish() : session.record() } label: {
                Label(session.isRecording ? strings.stopRecording : strings.recordVoice,
                      systemImage: session.isRecording ? "stop.fill" : "mic")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .tint(session.isRecording ? .red : nil)
            .disabled(session.isImporting || model.duration <= 0)
            .help(strings.recordHint)
            if let problem = session.problem {
                note(problem == .cannotRead ? strings.cannotRead
                     : problem == .cannotRecord ? strings.cannotRecord : strings.noMicrophone)
                if problem == .noMicrophone {
                    Button(strings.openSettings) { Permissions.shared.openMicrophoneSettings() }
                }
            }
            // Retakes are listed with their sentences.
            ForEach(model.document.sounds.filter { $0.kind != .retake }) { clip in
                Divider().opacity(0.35)
                row(clip)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ clip: RecorderSoundClip) -> some View {
        let title = clip.name.isEmpty ? (clip.kind == .music ? strings.music : strings.voiceOver) : clip.name
        // A voice-over's start is a moment of the recording; shown as where it falls in the video.
        let start = clip.kind == .music ? clip.start
            : RecorderSoundEnvelope.outputStart(pinnedTo: clip.start,
                                                in: model.timeMap) ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: clip.kind == .music ? "music.note" : "mic")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button { session.remove(clip.id) } label: {
                    Image(systemName: "trash").frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .help(strings.remove)
                .accessibilityLabel(strings.remove)
            }
            note(String(format: strings.startsAt, RecorderSupport.elapsedLabel(seconds: Int(start.rounded()))))
            slider(strings.volume, clip, \.gain, in: RecorderSupport.audioGainRange) { "\(Int(($0 * 100).rounded()))%" }
            slider(strings.fadeIn, clip, \.fadeIn, in: 0...5) { String(format: "%.1f s", locale: .current, $0) }
            slider(strings.fadeOut, clip, \.fadeOut, in: 0...5) { String(format: "%.1f s", locale: .current, $0) }
            if clip.kind == .music {
                Toggle(strings.lowers, isOn: Binding(get: { clip.lowersUnderSpeech },
                                                     set: { on in session.change(clip.id) { $0.lowersUnderSpeech = on } }))
                    .font(.system(size: 11))
                    .help(strings.lowersHint)
            }
            Button { session.startAtPlayhead(clip) } label: {
                Label(strings.startHere, systemImage: "arrow.right.to.line").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .help(strings.startHereHint)
        }
    }

    private func slider(_ title: String, _ clip: RecorderSoundClip, _ path: WritableKeyPath<RecorderSoundClip, Double>,
                        in range: ClosedRange<Double>, label: (Double) -> String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: label(clip[keyPath: path])).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            Slider(value: Binding(get: { clip[keyPath: path] },
                                  set: { moved in session.change(clip.id) { $0[keyPath: path] = (moved * 100).rounded() / 100 } }),
                   in: range) { editing in
                if editing { model.beginDrag() } else { model.endDrag() }
            }
            .controlSize(.small)
            .accessibilityLabel(title)
        }
    }
}
