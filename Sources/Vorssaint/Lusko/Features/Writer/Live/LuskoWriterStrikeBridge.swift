// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The "On-device: Strike's model" option of the Clipboard Organizer and Filer (`LuskoAIStrikeProvider`). APP-ONLY: it reaches `LuskoWriterService`.
//
// It lends Strike's ONE engine to the AI client: no second llama process, no second model in memory. The engine is Strike's, so its idle timer,
// circuit breaker, sleep/lock stop and crash limit all apply unchanged. A call starts the engine if the idle timer had unloaded it and waits for
// it (Strike's own jobs never wait; they fail open to rules, and still do while a clip or Filer request holds the helper's single slot). A call also counts as
// use, so the idle timer does not unload the model mid-batch. The wait and the call run on a background thread, never on the main actor.

import Foundation

final class LuskoWriterStrikeBridge: LuskoAIStrikeEngine, @unchecked Sendable {
    static let shared = LuskoWriterStrikeBridge()

    /// A cold start (load the model into memory) is the slow part; Strike measures seconds, a slow disk can take longer.
    static let startTimeout: TimeInterval = 60

    func availability() async -> LuskoAIStrikeAvailability {
        await MainActor.run { LuskoWriterService.shared.engineForOnDeviceAI().availability }
    }

    /// The model Strike has chosen reads pictures: its engine was started with a vision projector.
    func acceptsImages() async -> Bool {
        await MainActor.run { LuskoWriterService.shared.engineForOnDeviceAI().engine?.acceptsImages ?? false }
    }

    var chosenModelReadsPictures: Bool { Self.chosenModelReadsPictures() }

    /// Whether the model chosen in Strike's settings has a vision projector. Read from the saved choice each time; starts nothing and needs no actor.
    static func chosenModelReadsPictures(defaults: UserDefaults = .standard) -> Bool {
        LuskoWriterModelManifest.with(id: LuskoWriterSettings.load(from: defaults).modelID).acceptsImages
    }

    func chat(body: Data, timeout: TimeInterval) async -> LuskoAIStrikeResult {
        let found = await MainActor.run { LuskoWriterService.shared.engineForOnDeviceAI() }
        guard let engine = found.engine else { return .unavailable(found.availability) }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let started = ProcessInfo.processInfo.systemUptime
                guard engine.startAndWait(timeout: min(Self.startTimeout, timeout)) != nil else { continuation.resume(returning: .failed); return }
                let left = max(5, timeout - (ProcessInfo.processInfo.systemUptime - started))
                var cutOff = false
                switch engine.chat(body: body, timeout: left, onCutOff: { cutOff = true }) {
                case .text(let text): continuation.resume(returning: cutOff ? .cutOff(text) : .text(text))
                case .failed(.timeout): continuation.resume(returning: .timedOut)
                case .failed(.badResponse): continuation.resume(returning: .badResponse)
                case .failed(.unavailable): continuation.resume(returning: .failed)
                }
            }
        }
    }
}
