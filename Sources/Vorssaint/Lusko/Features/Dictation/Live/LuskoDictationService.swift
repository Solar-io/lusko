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

/// The tidying pass, by the model Lusko settings, AI Models names for Dictation (`tools.dictation`). It starts as the on-device model (migration pins
/// it), which needs no key and no agreement and sends nothing off this Mac. A model on the internet is used only when Dictation has its own agreement for it;
/// the shared gate checks that, the address and the key, so this file never decides it. The cleanup switch is the session's: it asks only when that is on.
/// Nothing is logged (no activity log is given), so the words reach nothing but the chosen model.
private struct LuskoDictationCentralCleanup: LuskoDictationCleaning {
    func clean(_ text: String, preferredSpellings: [String]) async -> LuskoDictationCleanOutcome {
        let answer = await MainActor.run { () -> Result<any LuskoAIProvider, LuskoAIError> in
            let config = LuskoAICentralStore.gateConfig(LuskoConfigStore.shared, tool: .dictation, toolEnabled: true)
            let keys = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild))
            return LuskoAIGate(keys: keys, log: nil, strikeEngine: LuskoWriterStrikeBridge.shared).provider(config: config, capability: .text)
        }
        return await LuskoDictationAICleanup(provider: { answer }).clean(text, preferredSpellings: preferredSpellings)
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
                                            cleaner: LuskoDictationCentralCleanup())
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
