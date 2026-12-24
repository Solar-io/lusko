// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meeting Notes' one settings page: Start and Stop, the shortcut and the list of meetings. APP-ONLY.

import SwiftUI

extension LuskoMeetingNotesFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoMeetingNotesPage())
    }
}

struct LuskoMeetingNotesPage: View {
    @AppStorage(LuskoMeetingDefaults.hotkeyEnabledKey) private var hotkeyOn = true
    @AppStorage(LuskoMeetingDefaults.hotkeyShortcutKey) private var shortcutRaw = LuskoMeetingDefaults.defaultHotkey.storageValue
    @AppStorage(LuskoMeetingDefaults.languageKey) private var language = ""
    @AppStorage(LuskoMeetingDefaults.deleteAudioKey) private var deleteAudio = false
    @State private var languages: [Locale] = []
    @ObservedObject private var service = LuskoMeetingService.shared
    @State private var conflict: String?

    private let words = LuskoMeetingStrings.current

    var body: some View {
        Form {
            Section {
                Button { service.toggle() } label: {
                    Label(service.isRecording ? words.stop : words.start,
                          systemImage: service.isRecording ? "stop.fill" : "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .controlSize(.large)
                .accessibilityIdentifier("meetingNotes.toggle")
                Text(words.privacy).font(.caption).foregroundStyle(.secondary)
                if let note = service.note {
                    Label(note, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
            }

            Section {
                Picker(words.language, selection: $language) {
                    Text(words.macLanguage).tag("")
                    ForEach(languages, id: \.identifier) { locale in
                        Text(Self.name(locale.identifier)).tag(locale.identifier)
                    }
                }
                Toggle(words.deleteAudioSetting, isOn: $deleteAudio)
            }

            Section {
                LuskoAIModelLineView(tool: .meetingNotes, identifier: "meetingNotes.model")
                Text(words.modelLeaves).font(.callout)
            } header: {
                Text(words.modelHeader)
            }

            Section {
                Toggle(words.shortcutToggle, isOn: $hotkeyOn)
                    .onChange(of: hotkeyOn) { _, _ in LuskoMeetingNotesFeature.sync() }
                HStack {
                    Spacer()
                    ShortcutRecorderButton(
                        shortcut: GlobalShortcut(storageValue: shortcutRaw) ?? LuskoMeetingDefaults.defaultHotkey,
                        isEnabled: hotkeyOn,
                        waitingTitle: L10n.shared.s.shortcutPressKeys,
                        allowsModifierKey: false,
                        invalidAction: { conflict = L10n.shared.s.shortcutInvalid },
                        captureAction: save)
                        .frame(width: 140)
                    Button(words.shortcutReset) { apply(LuskoMeetingDefaults.defaultHotkey.storageValue) }
                }
                if let conflict {
                    Text(conflict).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                if service.meetings.isEmpty {
                    Text(words.noMeetings).foregroundStyle(.secondary)
                } else {
                    ForEach(service.meetings) { meeting in
                        LuskoMeetingRow(meeting: meeting, service: service)
                    }
                }
            } header: {
                Text(words.meetingsHeader)
            }
        }
        .formStyle(.grouped)
        .onAppear { service.reload() }
        .task {
            languages = await RecorderTranscriber.languages().sorted { Self.name($0.identifier) < Self.name($1.identifier) }
        }
    }

    private static func name(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    private func save(_ shortcut: GlobalShortcut) {
        if GlobalShortcutRole.conflict(for: shortcut, excluding: nil, includeInactive: false) != nil
            || (LuskoShortcutOwners.holder(of: shortcut).map { $0 != LuskoMeetingDefaults.shortcutOwnerTitle } ?? false) {
            conflict = words.shortcutConflict
            return
        }
        apply(shortcut.storageValue)
    }

    private func apply(_ raw: String) {
        conflict = nil
        shortcutRaw = raw
        LuskoMeetingNotesFeature.sync()
    }
}

private struct LuskoMeetingRow: View {
    let meeting: LuskoMeeting
    @ObservedObject var service: LuskoMeetingService
    @State private var open = false
    @State private var name = ""
    @State private var confirmingDelete = false
    @State private var confirmingAudio = false

    private let words = LuskoMeetingStrings.current

    private var live: Bool { service.phase.id == meeting.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(words.open)
            // Under the meeting it is about, open or not.
            if let notice = service.notices[meeting.id] {
                Label(notice, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            if open, !live { detail }
        }
    }

    private var subtitle: String {
        if live { return words.recording }
        var parts = [DateFormatter.localizedString(from: meeting.startedAt, dateStyle: .medium, timeStyle: .short),
                     LuskoMeetingIndicator.clock(meeting.seconds)]
        if meeting.interrupted { parts.append(words.interrupted) }
        if !service.store.hasAudio(meeting.id) { parts.append(words.noAudio) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var detail: some View {
        TextField(words.rename, text: $name)
            .onAppear { name = meeting.title }
            .onSubmit { service.rename(meeting.id, to: name) }
        if let job = service.jobs[meeting.id] {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                switch job {
                case .downloading: Text(words.downloading)
                case .waitingForPermission: Text(words.waitingForSpeech)
                case .transcribing: Text(words.transcribing)
                case .summarizing: Text(words.summarizing)
                }
            }
        }
        if let problem = service.problems[meeting.id] {
            Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
        }
        if let language = service.downloads[meeting.id] {
            Button(words.format(words.downloadSpeech, Locale.current.localizedString(forIdentifier: language.identifier) ?? language.identifier)) {
                service.download(meeting.id)
            }
            .controlSize(.large)
        }
        notesView
        transcriptView
        // Two rows: five large buttons do not fit one, and their names were cut off.
        HStack {
            if service.store.hasAudio(meeting.id) {
                Button(service.transcript(meeting.id) == nil ? words.transcribe : words.transcribeAgain) { service.transcribe(meeting.id) }
                    .disabled(service.jobs[meeting.id] != nil)
            }
            if service.transcript(meeting.id) != nil {
                Button(service.notes(meeting.id) == nil ? words.summarize : words.summarizeAgain) { service.summarize(meeting.id) }
                    .disabled(service.jobs[meeting.id] != nil)
            }
        }
        .controlSize(.large)
        if service.transcript(meeting.id) != nil {
            HStack {
                Button(words.copy) { service.copy(meeting) }
                Button(words.export) { service.export(meeting) }
                Button(words.openModels) { LuskoAIModelsRoute.open() }
            }
            .controlSize(.large)
        }
        HStack {
            Spacer()
            if service.store.hasAudio(meeting.id) {
                Button(words.deleteAudio) { confirmingAudio = true }
            }
            Button(words.delete, role: .destructive) { confirmingDelete = true }
        }
        .controlSize(.large)
        .confirmationDialog(words.deleteTitle, isPresented: $confirmingDelete) {
            Button(words.delete, role: .destructive) { service.delete(meeting.id) }
        } message: { Text(words.deleteBody) }
        .confirmationDialog(words.deleteAudioTitle, isPresented: $confirmingAudio) {
            Button(words.deleteAudio, role: .destructive) { service.deleteAudio(meeting.id) }
        } message: { Text(words.deleteAudioBody) }
    }

    @ViewBuilder
    private var notesView: some View {
        if let notes = service.notes(meeting.id) {
            VStack(alignment: .leading, spacing: 6) {
                Text(words.summaryHeader).font(.headline)
                Text(notes.summary).textSelection(.enabled)
                if !notes.decisions.isEmpty {
                    Text(words.decisions).font(.headline)
                    ForEach(Array(notes.decisions.enumerated()), id: \.offset) { _, decision in
                        Text("• \(decision)").textSelection(.enabled)
                    }
                }
                if !notes.todos.isEmpty {
                    Text(words.todos).font(.headline)
                    ForEach(Array(notes.todos.enumerated()), id: \.offset) { _, todo in
                        Text("☐ \(todo.task)" + (todo.who.isEmpty ? "" : " (\(todo.who == "Me" ? words.me : todo.who))"))
                            .textSelection(.enabled)
                    }
                }
                Text(words.format(words.writtenBy, notes.model)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var transcriptView: some View {
        if let transcript = service.transcript(meeting.id) {
            DisclosureGroup(words.transcript) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(transcript.turns.enumerated()), id: \.offset) { _, turn in
                            Text(LuskoMeetingTranscript.line(turn, me: words.me, others: words.others))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
    }
}
