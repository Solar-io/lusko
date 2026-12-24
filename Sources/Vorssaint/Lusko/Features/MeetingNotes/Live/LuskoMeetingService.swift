// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Meeting Notes while the app runs. APP-ONLY. It wires the session to the real capture, shows the indicator, ends a recording on
// sleep and quit, and holds what the settings page shows. The only ways into `start` are a person's presses: the page, the menu,
// the command bar and the shortcut.

import AppKit
import SwiftUI

enum LuskoMeetingJob: Equatable { case waitingForPermission, transcribing, downloading, summarizing }

@MainActor
final class LuskoMeetingService: ObservableObject {
    static let shared = LuskoMeetingService()

    let store = LuskoMeetingStore.standard
    @Published private(set) var meetings: [LuskoMeeting] = []
    @Published private(set) var phase = LuskoMeetingSession.Phase.idle
    /// Something the person should read, shown on the page.
    @Published var note: String?

    /// What is being worked on, and what went wrong, per meeting.
    @Published private(set) var jobs: [String: LuskoMeetingJob] = [:]
    @Published private(set) var problems: [String: String] = [:]
    /// What the person should know about one meeting's transcript, shown with that meeting.
    @Published private(set) var notices: [String: String] = [:]
    /// Meetings waiting for the person's yes to download Apple's speech for a language.
    @Published private(set) var downloads: [String: Locale] = [:]

    private var tasks: [String: Task<Void, Never>] = [:]
    private let speech: LuskoMeetingSpeech = LuskoMeetingDeviceSpeech()
    private let session: LuskoMeetingSession
    private let indicator = LuskoMeetingIndicator()
    private let hotkey = QuickToolHotkey(id: LuskoMeetingDefaults.hotkeyID)
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var isRecording: Bool { phase != .idle }

    private init() {
        session = LuskoMeetingSession(store: store, capture: LuskoMeetingSystemCapture(),
                                      noticeSeen: { UserDefaults.standard.bool(forKey: LuskoMeetingDefaults.noticeSeenKey) })
        session.onChange = { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        session.onFinished = { [weak self] id, reason in MainActor.assumeIsolated { self?.finished(id, reason) } }
        indicator.stop = { [weak self] in self?.stop() }
        hotkey.onPress = { MainActor.assumeIsolated { LuskoMeetingService.shared.toggle() } }
        watch(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) { $0.session.stop(.sleep) }
        // Both files are closed before this returns, so quitting keeps the recording.
        watch(.default, NSApplication.willTerminateNotification) { $0.session.stop(.quit) }
        reload()
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ handle: @escaping @MainActor (LuskoMeetingService) -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { if let self { handle(self) } }
        }
        observers.append((center, observer))
    }

    /// Idempotent. Uninstalling the feature ends a running recording.
    func sync(active: Bool) {
        if !active { session.stop() }
        let shortcutOn = active && UserDefaults.standard.bool(forKey: LuskoMeetingDefaults.hotkeyEnabledKey)
        let saved = UserDefaults.standard.string(forKey: LuskoMeetingDefaults.hotkeyShortcutKey)
        _ = hotkey.sync(enabled: shortcutOn,
                        shortcut: saved.flatMap(GlobalShortcut.init(storageValue:)) ?? LuskoMeetingDefaults.defaultHotkey,
                        storageKey: LuskoMeetingDefaults.hotkeyShortcutKey)
    }

    func reload() {
        store.recover(except: session.phase.id)
        meetings = store.list()
    }

    // MARK: Recording

    func toggle() {
        if isRecording { stop() } else { start() }
    }

    func stop() { session.stop() }

    func start() {
        guard AppFeature.meetingNotes.isAvailable else { return }
        note = nil
        let words = LuskoMeetingStrings.current
        let title = "\(words.title), \(DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short))"
        session.start(title: title) { [weak self] outcome in
            MainActor.assumeIsolated { self?.started(outcome) }
        }
    }

    private func started(_ outcome: LuskoMeetingStart) {
        let words = LuskoMeetingStrings.current
        switch outcome {
        case .started:
            // Asked now, while the person is here, not when the transcript is due.
            if RecorderTranscriber.needsPermission { Task { _ = await RecorderTranscriber.requestPermission() } }
        case .busy, .cancelled:
            break
        case .needsNotice:
            if readNotice() {
                UserDefaults.standard.set(true, forKey: LuskoMeetingDefaults.noticeSeenKey)
                start()
            }
        case .unsupported:
            alert(words.unsupported)
        case .failed(let error):
            switch error {
            case .microphoneDenied: alert(words.microphoneDenied)
            case .noMicrophone: alert(words.noMicrophone)
            case .noSystemAudio: alert(words.noSystemAudio)
            case .cannotWrite: alert(words.cannotWrite)
            }
        }
    }

    /// The first time: they must tell the others, with a line to paste. True when they choose to record.
    private func readNotice() -> Bool {
        let words = LuskoMeetingStrings.current
        let alert = NSAlert()
        alert.messageText = words.noticeTitle
        alert.informativeText = "\(words.noticeBody)\n\n“\(words.consentLine)”"
        alert.addButton(withTitle: words.startRecording)
        alert.addButton(withTitle: words.copyLine)
        alert.addButton(withTitle: words.cancel)
        NSApp.activate(ignoringOtherApps: true)
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn: return true
            case .alertSecondButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(words.consentLine, forType: .string)
            default: return false
            }
        }
    }

    private func alert(_ message: String) {
        note = message
        let alert = NSAlert()
        alert.messageText = LuskoMeetingStrings.current.title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func changed() {
        phase = session.phase
        if case .recording(_, let since) = phase { indicator.show(since: since) } else { indicator.hide() }
        meetings = store.list()
    }

    private func finished(_ id: String, _ reason: LuskoMeetingEnd) {
        let words = LuskoMeetingStrings.current
        switch reason {
        case .deviceLost: note = words.endedDeviceLost
        case .writeFailed: note = words.endedWriteFailed
        case .person, .sleep, .quit: break
        }
        // Not on the way to sleep or out: the meeting keeps its Transcribe button.
        if reason != .sleep, reason != .quit { transcribe(id) }
    }

    // MARK: Transcript

    func transcript(_ id: String) -> LuskoMeetingTranscript? {
        store.read(LuskoMeetingTranscript.self, id: id, name: LuskoMeetingTranscript.fileName)
    }

    func transcribe(_ id: String) {
        guard jobs[id] == nil, id != phase.id else { return }
        let words = LuskoMeetingStrings.current
        let language = LuskoMeetingDefaults.language()
        let name = Locale.current.localizedString(forIdentifier: language.identifier) ?? language.identifier
        problems[id] = nil
        notices[id] = nil
        downloads[id] = nil
        run(id, .transcribing, then: { [weak self] in self?.summarize(id) }) { [self] in
            let allowed = await LuskoMeetingSpeechPermission.ensure(
                needed: RecorderTranscriber.needsPermission, waiting: { jobs[id] = .waitingForPermission },
                request: { await RecorderTranscriber.requestPermission() })
            guard !Task.isCancelled else { return }
            guard allowed else {
                problems[id] = words.speechNotAllowed
                return
            }
            jobs[id] = .transcribing
            switch await RecorderTranscriber.readiness(for: language) {
            case .needsDownload:
                // Never fetched without a yes: the row offers it.
                downloads[id] = language
                return
            case .unsupported:
                problems[id] = words.format(words.speechUnsupported, name)
                return
            case .notAllowed:
                problems[id] = words.speechNotAllowed
                return
            case .ready:
                break
            }
            do {
                let silent = !LuskoMeetingAudio.hasSound(at: store.audio(id, .others))
                try await LuskoMeetingTranscription.run(id: id, store: store, speech: speech, language: language,
                                                        deleteAudio: UserDefaults.standard.bool(forKey: LuskoMeetingDefaults.deleteAudioKey))
                if silent { notices[id] = words.othersSilent }
                if UserDefaults.standard.bool(forKey: LuskoMeetingDefaults.deleteAudioKey), store.hasAudio(id) { notices[id] = words.audioKept }
            } catch is CancellationError {
            } catch RecorderTranscriber.Failure.noWords {
                problems[id] = words.noWords
            } catch RecorderTranscriber.Failure.notAllowed {
                problems[id] = words.speechNotAllowed
            } catch RecorderTranscriber.Failure.failed(let reason) {
                problems[id] = words.format(words.speechFailed, reason)
            } catch {
                problems[id] = words.format(words.speechFailed, error.localizedDescription)
            }
        }
    }

    /// The person said yes to Apple's download for this language.
    func download(_ id: String) {
        guard jobs[id] == nil, let language = downloads[id] else { return }
        problems[id] = nil  // a failed try would otherwise keep a good one from going on to the transcript
        run(id, .downloading, then: { [weak self] in self?.transcribe(id) }) { [self] in
            do {
                try await RecorderTranscriber.install(language)
                downloads[id] = nil
            } catch {
                problems[id] = LuskoMeetingStrings.current.format(LuskoMeetingStrings.current.speechFailed, error.localizedDescription)
            }
        }
    }

    /// One job per meeting. `then` runs after it, unless it was cancelled or left a problem or a question.
    private func run(_ id: String, _ job: LuskoMeetingJob, then: (() -> Void)? = nil, _ work: @escaping @MainActor () async -> Void) {
        jobs[id] = job
        tasks[id] = Task { @MainActor [weak self] in
            await work()
            guard let self, !Task.isCancelled else { return }
            self.jobs[id] = nil
            self.tasks[id] = nil
            self.meetings = self.store.list()
            if self.problems[id] == nil, self.downloads[id] == nil { then?() }
        }
    }

    private func cancelJob(_ id: String) {
        tasks.removeValue(forKey: id)?.cancel()
        jobs[id] = nil
    }

    // MARK: Summary

    func notes(_ id: String) -> LuskoMeetingNotes? {
        store.read(LuskoMeetingNotes.self, id: id, name: LuskoMeetingNotes.fileName)
    }

    /// Sends the transcript's text to the model chosen for Meeting Notes, only if the gate opens for it.
    func summarize(_ id: String) {
        guard jobs[id] == nil, let transcript = transcript(id) else { return }
        let words = LuskoMeetingStrings.current
        problems[id] = nil
        // The speakers are named in English to the model, whose prompt says who "Me" is.
        let lines = transcript.turns.map { LuskoMeetingTranscript.line($0, me: "Me", others: "Others") }
        run(id, .summarizing) { [self] in
            let gate = LuskoMeetingGate.make()
            let outcome = await LuskoMeetingSummary.run(lines: lines, central: { await LuskoMeetingGate.central() }, gate: gate,
                                                        installed: { await MainActor.run { AppFeature.meetingNotes.isAvailable } })
            guard !Task.isCancelled, store.meeting(id) != nil else { return }
            switch outcome {
            case .notes(let notes):
                do { try store.write(notes, id: id, name: LuskoMeetingNotes.fileName) } catch { problems[id] = words.cannotWrite }
            case .noModel: problems[id] = words.noModel
            case .notSent where !AppFeature.meetingNotes.isAvailable: break
            case .notSent(let error):
                if case .policyBlocked(let reason) = error {
                    problems[id] = words.format(words.notAgreed, reason)
                } else {
                    problems[id] = words.format(words.notAgreed, words.modelFailed)
                }
            case .failed: problems[id] = words.modelFailed
            case .cutOff: problems[id] = words.cutOff
            case .noAnswer: problems[id] = words.noAnswer
            case .cancelled: break
            }
        }
    }

    // MARK: Out

    func markdown(_ meeting: LuskoMeeting) -> String {
        LuskoMeetingExport.markdown(meeting: meeting,
                                    date: DateFormatter.localizedString(from: meeting.startedAt, dateStyle: .long, timeStyle: .short),
                                    notes: notes(meeting.id), transcript: transcript(meeting.id), words: .current)
    }

    func copy(_ meeting: LuskoMeeting) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown(meeting), forType: .string)
    }

    func export(_ meeting: LuskoMeeting) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LuskoMeetingExport.fileName(meeting.title)
        let text = markdown(meeting)
        panel.beginOnKeyWindow { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                self?.note = error.localizedDescription
            }
        }
    }

    // MARK: Meetings

    func rename(_ id: String, to title: String) {
        try? store.rename(id, to: title)
        meetings = store.list()
    }

    func delete(_ id: String) {
        guard id != phase.id else { return }
        cancelJob(id)
        problems[id] = nil
        notices[id] = nil
        downloads[id] = nil
        try? store.delete(id)
        meetings = store.list()
    }

    func deleteAudio(_ id: String) {
        guard id != phase.id, jobs[id] == nil else { return }
        try? store.deleteAudio(id)
        notices[id] = nil
        meetings = store.list()
        objectWillChange.send()
    }
}

@MainActor
enum LuskoMeetingGate {
    static func make() -> LuskoAIGate {
        LuskoAIGate(keys: LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)),
                    log: LuskoAIActivityLog(directory: FilerService.directory.appendingPathComponent("activity", isDirectory: true)),
                    strikeEngine: LuskoWriterStrikeBridge.shared)
    }

    /// The AI settings as they are at this moment.
    static func central() -> LuskoAICentralConfig? { LuskoConfigStore.shared.effectiveCentralAI }
}

extension LuskoMeetingNotesFeature {
    static func sync() {
        MainActor.assumeIsolated {
            LuskoMeetingService.shared.sync(active: AppFeature.meetingNotes.isAvailable)
        }
    }
}
