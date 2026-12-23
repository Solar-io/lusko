// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Colour in the editor's side panel: Improve in one click, then four sliders for the whole video.

import SwiftUI

struct RecorderColorPanel: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject private var l10n = L10n.shared
    @State private var improving = false
    @State private var note: Note?

    private enum Note { case alreadyGood, failed }

    private var strings: LuskoColorStrings { LuskoColorStrings.for(l10n.language) }
    private var look: RecorderColorLook { model.document.color }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Button(action: improve) {
                Label(improving ? strings.working : strings.improve, systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(improving || model.duration <= 0)
            .help(strings.improveHint)
            if let note {
                Text(note == .alreadyGood ? strings.alreadyGood : strings.failed)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            slider(strings.brightness, \.brightness)
            slider(strings.contrast, \.contrast)
            slider(strings.saturation, \.saturation)
            slider(strings.warmth, \.warmth)
            if !look.isNeutral {
                Button { set(RecorderColorLook()) } label: {
                    Label(strings.reset, systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<RecorderColorLook, Double>) -> some View {
        let value = look[keyPath: path]
        let shown = Int((value * 100).rounded())
        return VStack(spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(verbatim: shown > 0 ? "+\(shown)" : "\(shown)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            Slider(value: Binding(get: { value }, set: { moved in
                note = nil
                // The middle is easy to come back to.
                model.document.color[keyPath: path] = abs(moved) < 0.02 ? 0 : (moved * 100).rounded() / 100
            }), in: -1...1) { editing in
                if editing { model.beginDrag() } else { model.endDrag() }
            }
            .controlSize(.small)
            .accessibilityLabel(title)
        }
    }

    /// One step of undo.
    private func set(_ look: RecorderColorLook) {
        note = nil
        model.endDrag()
        model.document.color = look
    }

    private func improve() {
        let asset = model.sourceAsset
        let map = model.document.timeMap(duration: model.duration)
        improving = true
        note = nil
        Task { @MainActor in
            defer { improving = false }
            do {
                let found = try await RecorderColorLook.improved(for: asset, timeMap: map)
                // A clip was added meanwhile: these frames are no longer the video.
                guard asset === model.sourceAsset else { return }
                if found.isNeutral { note = .alreadyGood } else { set(found) }
            } catch {
                note = .failed
            }
        }
    }
}
