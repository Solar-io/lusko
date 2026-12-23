// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Fix That Line on screen: the sentences in the side panel, and over the picture the countdown, the words to say with the time
// left for them, and Keep, Again or Cancel.

import SwiftUI

struct RecorderRetakePanel: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject var session: RecorderRetakeSession
    @ObservedObject var captions: RecorderCaptionsSession
    @ObservedObject private var l10n = L10n.shared

    private var strings: LuskoRetakeStrings { LuskoRetakeStrings.for(l10n.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { session.isOpen.toggle() } label: {
                HStack {
                    Text(strings.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: session.isOpen ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(strings.explain)
            if session.isOpen { list }
        }
    }

    @ViewBuilder private var list: some View {
        note(strings.explain)
        if session.words() == nil {
            RecorderCaptionsPanel(model: model, session: captions, readsFor: strings.find)
        } else {
            note(strings.cameraHint)
            if model.hasAudio(.system), !model.hasAudio(.microphone) { note(strings.mixedWarning) }
            let sentences = session.sentences()
            if sentences.isEmpty { note(strings.none) }
            LazyVStack(spacing: 4) {
                ForEach(sentences) { row($0) }
            }
        }
    }

    private func row(_ sentence: RecorderRetake.Sentence) -> some View {
        let isSelected = session.selected?.id == sentence.id
        let retaken = session.isRetaken(sentence)
        return VStack(alignment: .leading, spacing: 6) {
            Button { session.select(sentence) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: retaken ? "mic.fill" : "play.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                    Text(sentence.text).font(.system(size: 12)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(strings.play)
            if isSelected {
                Button { session.record(sentence) } label: {
                    Label(strings.again, systemImage: "mic").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                if retaken {
                    Button { session.restore(sentence) } label: {
                        Label(strings.restore, systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.white.opacity(0.04)))
        .disabled(session.isBusy)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct RecorderRetakeOverlay: View {
    @ObservedObject var session: RecorderRetakeSession
    @ObservedObject private var l10n = L10n.shared

    private var strings: LuskoRetakeStrings { LuskoRetakeStrings.for(l10n.language) }

    var body: some View {
        if session.isBusy {
            VStack {
                Spacer()
                VStack(spacing: 12) { card }
                    .padding(16)
                    .frame(maxWidth: 620)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Clicks stop here: the picture behind must not start playing.
            .contentShape(Rectangle())
            .onTapGesture {}
        }
    }

    @ViewBuilder private var card: some View {
        switch session.phase {
        case .idle:
            EmptyView()
        case .countdown(let count):
            caption(strings.getReady)
            Text(verbatim: "\(count)").font(.system(size: 44, weight: .bold).monospacedDigit())
            words
            buttons { Button(strings.cancel) { session.cancel() } }
        case .recording:
            caption(strings.speak)
            words
            ProgressView(value: session.progress).tint(session.progress < 1 ? .red : .orange)
            buttons {
                Button(strings.done) { session.finish() }.buttonStyle(.borderedProminent)
                Button(strings.cancel) { session.cancel() }
            }
        case .fitting:
            ProgressView()
            caption(strings.working)
            buttons { Button(strings.cancel) { session.cancel() } }
        case .review:
            caption(strings.listen)
            if session.trial?.said == nil { caption(strings.oldWords) }
            buttons {
                Button(strings.keep) { session.keep() }.buttonStyle(.borderedProminent)
                Button(strings.play) { session.replay() }
                Button(strings.retry) { session.retry() }
                Button(strings.cancel) { session.cancel() }
            }
        case .tooLong(let seconds):
            failed(String(format: strings.tooLong, String(format: "%.1f", locale: .current, max(0.1, seconds))))
        case .nothingHeard:
            failed(strings.nothingHeard)
        case .cannotRecord:
            failed(strings.cannotRecord)
        case .noMicrophone:
            caption(strings.noMicrophone)
            buttons {
                Button(strings.openSettings) { Permissions.shared.openMicrophoneSettings() }.buttonStyle(.borderedProminent)
                Button(strings.cancel) { session.cancel() }
            }
        }
    }

    private var words: some View {
        Text(session.line)
            .font(.system(size: 22, weight: .semibold))
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func failed(_ message: String) -> some View {
        caption(message)
        words
        buttons {
            Button(strings.retry) { session.retry() }.buttonStyle(.borderedProminent)
            Button(strings.cancel) { session.cancel() }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func buttons<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10, content: content).controlSize(.large)
    }
}
