// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.2). The ONE file in this feature that names the AI gate; a banned-token test over the rest of
// `ClipOrganizer/` enforces that, as it enforces that nothing else here builds an HTTP transport or starts a child process. It asks the gate about the copy of the
// central AI section that `LuskoClipAIConfig.centralGate` builds (our switch, the model chosen for this tool in Lusko settings, AI Models, and
// this tool's own agreement, no pictures), so there is still ONE enforcement point: the gate's own consent, address, cleartext and missing-key
// checks run unchanged, against OUR consent. The keys are the ones the providers use, in the login keychain. APP-ONLY: it talks to the Keychain,
// so the test binary does not link it; the copy it asks about is tested in `LuskoAICentralWiringTests`.

import Foundation

enum LuskoClipAIGateSetup {
    /// The gate's answer for this feature: a provider, or the reason there is none. `ours` off, no consent, no key: no provider, and no request exists.
    /// `gate` is `LuskoClipAIConfig.centralGate`, built from the live store at the moment of the run.
    static func provider(gate config: LuskoAIConfig, activity: URL = FilerService.directory.appendingPathComponent("activity", isDirectory: true),
                         keys: LuskoAIKeyStoring = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)))
        -> Result<any LuskoAIProvider, LuskoAIError> {
        // Filer's activity log (the app's one AI log): one log to read and export. `fileNames` stays empty, so no clip's text can reach it.
        LuskoAIGate(keys: keys, log: LuskoAIActivityLog(directory: activity), strikeEngine: LuskoWriterStrikeBridge.shared).provider(config: config, capability: .text)
    }

    private static func onMain<T>(_ body: () -> T) -> T { Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body) }

    /// A run over the live store, with the settings as config.json holds them right now; an absent `clipboardOrganizer` key is both switches off.
    /// The model is the one chosen for this tool in Lusko settings, AI Models; a held section means a closed gate.
    static func batch(store: LuskoClipStore, configStore: LuskoConfigStore = .shared) -> LuskoClipAIBatch {
        let document = configStore.document
        let ours = document.clipboardOrganizer?.ai ?? LuskoClipAIConfig()
        let limits = document.sharedAI
        let gate = ours.centralGate(from: configStore, limits: limits)
        // Asked on every request, from the store as it stands THEN: a revoked agreement, a new model or a switched-off tool takes effect on the next request.
        let current: @Sendable () -> LuskoAIConfig = { Self.onMain { LuskoClipAIConfig.liveGate(from: configStore) } }
        // What the run sizes itself by (on-device requests are small) is the model that will answer, not the legacy `provider` key.
        var chosen = ours
        chosen.provider = gate.textProvider
        return LuskoClipAIBatch(store: store, settings: LuskoClipAIRunSettings(chosen, batchSize: limits.batch.filesPerRequest),
                                provider: { provider(gate: current()) }, pictures: LuskoClipAIPictures.stored(in: store, engine: LuskoWriterStrikeBridge.shared, provider: gate.textProvider))
    }
}
