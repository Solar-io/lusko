// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The dictation state machine: press to record, release to stop, then transcribe, optionally tidy, and paste or copy.
// TEST-LINKED. It touches the outside only through `LuskoDictationPorts`.
//
//   idle --press--> recording(hold) --release--> working --> idle
//   idle --startToggled--> recording(toggle) --press / stopToggled / indicator click / time limit--> working --> idle
//
// A press that finds the microphone (or, before macOS 26, Speech Recognition) not yet decided asks for it and records
// nothing: the person lets go of the key to answer the dialog, so recording that press would only capture the dialog.

import Foundation

@MainActor
final class LuskoDictationSession {
    enum Trigger: Equatable { case hold, toggle }
    enum State: Equatable { case idle, recording(Trigger), working }

    private(set) var state: State = .idle

    private let audio: LuskoDictationAudioSource
    private let transcriber: LuskoDictationTranscribing
    private let permissions: LuskoDictationPermissions
    private let output: LuskoDictationOutput
    private let indicator: LuskoDictationIndicating
    private let cleaner: LuskoDictationCleaning?
    private let settings: () -> LuskoDictationSettings
    /// Whether the app being dictated into is "never learn from": its words are not handed to the tidying model.
    private let coveredTarget: () -> Bool
    private var startedCovered = false
    private let now: () -> Date

    /// Called once per dictation with what happened.
    var onResult: ((LuskoDictationResult) -> Void)?
    /// Called when the state changes (the service uses it to publish).
    var onStateChange: ((State) -> Void)?

    var minimumHold = LuskoDictationDefaults.minimumHold
    /// nil follows the setting, read when each recording starts.
    var maxSeconds: TimeInterval?
    /// How long a message stays in the indicator.
    var messageSeconds: TimeInterval = 2.5

    private var startedAt = Date()
    private var limitTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?

    init(audio: LuskoDictationAudioSource,
         transcriber: LuskoDictationTranscribing,
         permissions: LuskoDictationPermissions,
         output: LuskoDictationOutput,
         indicator: LuskoDictationIndicating,
         cleaner: LuskoDictationCleaning? = nil,
         settings: @escaping () -> LuskoDictationSettings = { LuskoDictationSettings.current() },
         coveredTarget: @escaping () -> Bool = { LuskoFocusedOwner.targetIsCovered() },
         now: @escaping () -> Date = Date.init) {
        self.audio = audio
        self.transcriber = transcriber
        self.permissions = permissions
        self.output = output
        self.indicator = indicator
        self.cleaner = cleaner
        self.settings = settings
        self.coveredTarget = coveredTarget
        self.now = now
    }

    var isBusy: Bool { state != .idle }

    // MARK: Inputs

    /// The hotkey went down. While a toggled recording runs, it stops it.
    func press() {
        switch state {
        case .recording(.toggle): finish()
        case .recording(.hold), .working: return
        case .idle: begin(.hold)
        }
    }

    /// The hotkey came up.
    func release() {
        if state == .recording(.hold) { finish() }
    }

    /// A held lone-modifier hotkey turned out to be a chord (right Command, then C): drop the recording, keep nothing, say
    /// nothing. Only a hold recording is dropped; a toggled one was started on purpose.
    func cancelHold() {
        guard state == .recording(.hold) else { return }
        limitTask?.cancel()
        audio.cancel()
        indicator.hide()
        set(.idle)
    }

    /// "Start dictating" from the Command Bar or the settings page: there is no key to let go of.
    func startToggled() {
        if state == .idle { begin(.toggle) }
    }

    /// Stops a recording from the indicator or a Stop button.
    func stop() {
        if case .recording = state { finish() }
    }

    /// The feature was switched off or uninstalled: drop everything, keep nothing.
    func shutdown() {
        limitTask?.cancel()
        hideTask?.cancel()
        if case .recording = state { audio.cancel() }
        indicator.hide()
        set(.idle)
    }

    // MARK: Recording

    private func begin(_ trigger: Trigger) {
        hideTask?.cancel()
        switch permissions.microphone() {
        case .denied: return report(.microphoneDenied)
        case .needsPrompt:
            permissions.requestMicrophone { _ in }
            return report(.microphoneAsked)
        case .ready: break
        }
        switch permissions.speech() {
        case .denied: return report(.speechDenied)
        case .needsPrompt:
            permissions.requestSpeech { _ in }
            return report(.speechAsked)
        case .ready: break
        }
        do {
            try audio.start()
        } catch {
            return report(.failed(error.localizedDescription))
        }
        startedAt = now()
        startedCovered = coveredTarget()
        set(.recording(trigger))
        indicator.show(.listening(canClickToStop: trigger == .toggle))
        limitTask?.cancel()
        let limit = maxSeconds ?? LuskoDictationDefaults.maxSeconds()
        limitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.001, limit) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func finish() {
        limitTask?.cancel()
        let held = now().timeIntervalSince(startedAt)
        let url = audio.stop()
        guard held >= minimumHold, let url else {
            if let url { try? FileManager.default.removeItem(at: url) }
            set(.idle)
            return report(.tooShort)
        }
        set(.working)
        // The pill goes with the recording; the words arrive with nothing on screen.
        indicator.hide()
        let settings = settings()
        Task { [weak self] in
            guard let self else { return }
            let transcript = await self.transcriber.transcribe(audio: url, language: settings.language,
                                                           contextualStrings: LuskoDictationVocabulary.hints(settings.words))
            // The recording has been read; it goes now, whatever the answer was.
            try? FileManager.default.removeItem(at: url)
            await self.deliver(transcript, settings: settings)
        }
    }

    // MARK: Delivery

    private func deliver(_ transcript: LuskoDictationTranscript, settings: LuskoDictationSettings) async {
        guard state == .working else { return }   // shutdown() ran while the words were being read
        switch transcript {
        case .silent:
            set(.idle)
            report(.nothingHeard)
        case .unavailable(let reason):
            set(.idle)
            report(.unavailable(reason))
        case .text(let raw):
            var text = LuskoDictationVocabulary.apply(raw.trimmingCharacters(in: .whitespacesAndNewlines), words: settings.words)
            guard !text.isEmpty else {
                set(.idle)
                return report(.nothingHeard)
            }
            var note: String?
            // A covered app gets the raw on-device text.
            if settings.cleanup, !startedCovered, !coveredTarget() {
                if let cleaner {
                    switch await cleaner.clean(text, preferredSpellings: LuskoDictationVocabulary.preferredSpellings(settings.words)) {
                    case .cleaned(let tidy): text = LuskoDictationVocabulary.apply(tidy, words: settings.words)
                    case .skipped(let reason): note = LuskoDictationStrings.cleanupSkipped(reason)
                    }
                } else {
                    note = LuskoDictationStrings.cleanupNotReady
                }
                guard state == .working else { return }
            }
            let delivery = send(text, mode: settings.output)
            let count = text.count
            set(.idle)
            report(.delivered(delivery, characters: count, cleanupNote: note))
        }
    }

    private func send(_ text: String, mode: LuskoDictationOutputMode) -> LuskoDictationDelivery {
        switch mode {
        case .copy:
            output.copy(text)
            return .copied
        case .paste:
            guard permissions.canPaste else {
                output.copy(text)
                return .copiedNoAccessibility
            }
            if output.paste(text, keepOnClipboard: false) { return .pasted }
            output.copy(text)
            return .copiedPasteBusy
        case .both:
            output.copy(text)
            guard permissions.canPaste else { return .copiedNoAccessibility }
            return output.paste(text, keepOnClipboard: true) ? .pastedAndCopied : .copiedPasteBusy
        }
    }

    // MARK: Reporting

    private func set(_ new: State) {
        guard state != new else { return }
        state = new
        onStateChange?(new)
    }

    private func report(_ result: LuskoDictationResult) {
        hideTask?.cancel()
        guard let line = result.indicatorMessage else {
            indicator.hide()
            onResult?(result)
            return
        }
        indicator.show(.message(line))
        onResult?(result)
        let seconds = messageSeconds
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.001, seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.state == .idle else { return }
            self.indicator.hide()
        }
    }
}
