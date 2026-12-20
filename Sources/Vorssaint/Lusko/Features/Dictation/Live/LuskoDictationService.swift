// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The single owner of Dictation's runtime. APP-ONLY. `sync()` is upstream's binding contract: idempotent, lazy, main
// thread. It is also `LuskoDictationFeature`'s `sync()` witness, so `LuskoRegistry.bindings` reaches it with no
// upstream FeatureRuntime edit. Uninstalling the feature unregisters the hotkey and drops a recording in progress.

import AppKit
import os

extension LuskoDictationFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoDictationService.shared.sync() }
    }
}

/// Strike's on-device model as the tidying pass (2026-11-21: "use the same model selected by strike, locally on
/// the host"). The words never leave the Mac: no address, key or consent is involved, and the provider chosen for text in
/// the AI settings is not used. The engine bridge lives on the main actor, so it is fetched there for every dictation.
private struct LuskoDictationStrikeCleanup: LuskoDictationCleaning {
    func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome {
        let provider = await MainActor.run { () -> any LuskoAIProvider in
            LuskoAIStrikeProvider(config: .strike, engine: LuskoWriterStrikeBridge.shared)
        }
        return await LuskoDictationAICleanup(provider: { .success(provider) }).clean(text, preferredSpellings: preferredSpellings)
    }
}

@MainActor
final class LuskoDictationService: ObservableObject {
    static let shared = LuskoDictationService()

    @Published private(set) var state: LuskoDictationSession.State = .idle
    @Published private(set) var lastMessage: String?

    private let indicator = LuskoDictationIndicator()
    private lazy var session: LuskoDictationSession = {
        let session = LuskoDictationSession(audio: LuskoDictationMicSource(),
                                            transcriber: LuskoDictationOnDeviceTranscriber(),
                                            permissions: LuskoDictationSystemPermissions(),
                                            output: LuskoDictationSystemOutput(),
                                            indicator: indicator,
                                            cleaner: LuskoDictationStrikeCleanup())
        session.onStateChange = { [weak self] state in self?.state = state }
        // The message names what happened, never the words.
        session.onResult = { [weak self] result in self?.lastMessage = result.message }
        indicator.onStop = { [weak self] in self?.session.stop() }
        return session
    }()

    private init() {}

    var isInstalled: Bool { AppFeature.dictation.isAvailable }
    var isRecording: Bool { if case .recording = state { return true } else { return false } }

    func sync() {
        LuskoDictationHotkeyDriver.shared.sync(active: isInstalled)
        if !isInstalled { session.shutdown() }
    }

    func hotkeyPressed() {
        guard isInstalled else { return }
        session.press()
    }

    func hotkeyReleased() {
        session.release()
    }

    func hotkeyCancelled() {
        session.cancelHold()
    }

    /// A lone modifier tapped and let go: it can only mean "stop", and only for a recording started from the Command Bar or
    /// the settings page. A tap while idle does nothing (a stray tap of Command must not start dictating).
    func hotkeyTapped() {
        if state == .recording(.toggle) { session.press() }
    }

    /// "Start dictating" from the Command Bar or the settings page: records until stopped (indicator click, the shortcut,
    /// the Stop button) or the time limit.
    func startToggled() {
        guard isInstalled else { return }
        session.startToggled()
    }

    func stop() {
        session.stop()
    }
}
