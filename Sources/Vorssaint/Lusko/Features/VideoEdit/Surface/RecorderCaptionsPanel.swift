// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Captions in the editor's side panel: make them from the speech or type them, pick how they look, and fix any line with one click.

import SwiftUI

struct RecorderCaptionsPanel: View {
    @ObservedObject var model: RecorderEditorModel
    @ObservedObject var session: RecorderCaptionsSession
    @ObservedObject private var l10n = L10n.shared
    /// Set where only the words are wanted: the button's name, and no captions are added.
    var readsFor: String?

    private var strings: LuskoCaptionStrings { LuskoCaptionStrings.for(l10n.language) }
    private var names: Locale { Locale(identifier: l10n.language == .de ? "de" : "en") }
    private var captions: RecorderCaptions { model.document.captions }

    var body: some View {
        content
            .onAppear { session.loadLanguages() }
            .onChange(of: session.languageID) { old, _ in
                // A question or a failure was about the language before.
                if !old.isEmpty, !busy { session.cancel() }
            }
    }

    @ViewBuilder private var content: some View {
        if let readsFor {
            VStack(alignment: .leading, spacing: 10) {
                progress
                languagePicker
                if session.phase != .askDownload {
                    wideButton(readsFor, icon: "waveform") { session.make(addingLines: false) }
                        .disabled(busy)
                }
                note(strings.privacy)
            }
        } else {
            captionsContent
        }
    }

    private var captionsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(strings.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if !captions.lines.isEmpty {
                    Toggle(strings.show, isOn: binding(\.shown))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11))
                }
            }
            progress
            if captions.lines.isEmpty {
                languagePicker
                if session.phase != .askDownload {
                    wideButton(strings.make, icon: "waveform") { session.make() }
                        .disabled(busy)
                }
                note(strings.privacy)
                wideButton(strings.type, icon: "keyboard") { session.addAtPlayhead() }
            } else {
                styleControls
                LazyVStack(spacing: 4) {
                    ForEach(session.rows()) { row in
                        RecorderCaptionRow(row: row,
                                           isSelected: session.selectedLine == row.id,
                                           isShowing: model.sourceTime >= row.line.start && model.sourceTime < row.line.end,
                                           strings: strings,
                                           model: model,
                                           session: session)
                    }
                }
                wideButton(strings.addHere, icon: "plus") { session.addAtPlayhead() }
                languagePicker
                wideButton(strings.again, icon: "waveform") { session.make() }
                    .disabled(busy)
                wideButton(strings.removeAll, icon: "trash") { session.removeAll() }
            }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<RecorderCaptions, Value>) -> Binding<Value> {
        Binding {
            model.document.captions[keyPath: path]
        } set: { value in
            session.change { $0[keyPath: path] = value }
        }
    }

    private var busy: Bool { session.phase == .working || session.phase == .downloading }

    private var languageName: String {
        names.localizedString(forIdentifier: session.language.identifier) ?? session.language.identifier
    }

    @ViewBuilder private var progress: some View {
        switch session.phase {
        case .idle:
            EmptyView()
        case .working, .downloading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(session.phase == .working ? strings.working : strings.downloading).font(.system(size: 11))
                Spacer()
                Button(strings.cancel) { session.cancel() }
            }
        case .askDownload:
            VStack(alignment: .leading, spacing: 8) {
                note(String(format: strings.downloadQuestion, languageName))
                HStack {
                    Button(strings.download) { session.download() }.buttonStyle(.borderedProminent)
                    Button(strings.cancel) { session.cancel() }
                }
                .controlSize(.large)
            }
        case .failed(let failure):
            note(message(for: failure))
        }
    }

    private func message(for failure: RecorderTranscriber.Failure) -> String {
        switch failure {
        case .noSound: return strings.noSound
        case .noWords: return strings.noWords
        case .unsupported, .needsDownload: return String(format: strings.unsupported, languageName)
        case .notAllowed: return strings.notAllowed
        case .failed(let reason): return "\(strings.failed) (\(reason))"
        }
    }

    private var languagePicker: some View {
        Picker(strings.language, selection: $session.languageID) {
            ForEach(session.languages, id: \.identifier) { locale in
                Text(names.localizedString(forIdentifier: locale.identifier) ?? locale.identifier).tag(locale.identifier)
            }
        }
        .font(.system(size: 11))
        .disabled(busy)
    }

    private var styleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(strings.size, selection: binding(\.size)) {
                ForEach(RecorderCaptions.Size.allCases, id: \.self) { Text(strings.sizeName($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Picker(strings.place, selection: binding(\.place)) {
                Text(strings.bottom).tag(RecorderCaptions.Place.bottom)
                Text(strings.top).tag(RecorderCaptions.Place.top)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 6) {
                ForEach(RecorderTextOverlay.Palette.allCases, id: \.rawValue) { palette in
                    let parts = palette.components
                    Button {
                        session.change { $0.palette = palette }
                    } label: {
                        Circle()
                            .fill(Color(red: parts.red, green: parts.green, blue: parts.blue))
                            .overlay(Circle().strokeBorder(captions.palette == palette ? Color.accentColor : Color.white.opacity(0.25),
                                                           lineWidth: captions.palette == palette ? 2.5 : 1))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(strings.colour)
                }
            }
        }
    }

    private func wideButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .controlSize(.large)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A line in the list. One click shows its moment and opens its text and times.
private struct RecorderCaptionRow: View {
    let row: RecorderCaptionsSession.Row
    let isSelected: Bool
    let isShowing: Bool
    let strings: LuskoCaptionStrings
    let model: RecorderEditorModel
    let session: RecorderCaptionsSession
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isSelected {
                editor
            } else {
                Button { session.select(row) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        time(row.line.start)
                        Text(row.text.isEmpty ? strings.linePlaceholder : row.text)
                            .font(.system(size: 12))
                            .foregroundStyle(row.text.isEmpty ? .secondary : .primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isShowing || isSelected ? Color.accentColor.opacity(0.14) : Color.white.opacity(0.04)))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(strings.linePlaceholder,
                      text: Binding { row.text } set: { session.type($0, in: row.id) },
                      axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onChange(of: focused) { _, now in
                    if now { model.beginDrag() } else { session.finishTyping(in: row.id) }
                }
                .onSubmit { focused = false }
                .onDisappear { session.finishTyping(in: row.id) }
                .onAppear { DispatchQueue.main.async { focused = true } }
            edge(strings.start, row.line.start) { session.nudge(row.id, start: $0) }
            edge(strings.end, row.line.end) { session.nudge(row.id, end: $0) }
            HStack {
                Spacer()
                iconButton("trash", help: strings.delete) { session.delete(row.id) }
                iconButton("checkmark", help: strings.title) { session.selectedLine = nil }
            }
        }
    }

    private func edge(_ title: String, _ value: Double, nudge: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            time(value)
            iconButton("minus", help: strings.earlier) { nudge(-0.1) }
            iconButton("plus", help: strings.later) { nudge(0.1) }
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).frame(width: 22, height: 18).contentShape(Rectangle())
        }
        .help(help)
    }

    private func time(_ seconds: Double) -> some View {
        Text(String(format: "%d:%04.1f", locale: .current, Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60)))
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
    }
}
