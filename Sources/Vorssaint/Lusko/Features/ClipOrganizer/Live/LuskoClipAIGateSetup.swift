// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.2). The ONE file in this feature that names the AI gate; a banned-token test over the rest of
// `ClipOrganizer/` enforces that, as it enforces that nothing else here builds an HTTP transport or starts a child process. It asks the gate about the copy of
// `filer.ai` that `LuskoClipAIConfig.gateConfig` builds (our switch, our provider, our consent, no pictures), so there is still ONE enforcement
// point: the gate's own consent, address, cleartext and missing-key checks run unchanged, against OUR consent. The keys are the ones Organizer
// uses, in the login keychain. APP-ONLY: it talks to the Keychain, so the test binary does not link it; the copy it asks about is tested in
// `LuskoClipConfig`.

import Foundation

enum LuskoClipAIGateSetup {
    /// The gate's answer for this feature: a provider, or the reason there is none. `ours` off, no consent, no key: no provider, and no request exists.
    static func provider(ours: LuskoClipAIConfig, base: LuskoAIConfig, activity: URL = FilerService.directory.appendingPathComponent("activity", isDirectory: true),
                         keys: LuskoAIKeyStoring = LuskoKeychainAIKeyStore(service: LuskoAIKeychainSpec.service(developerBuild: AppInfo.isDeveloperBuild)))
        -> Result<any LuskoAIProvider, LuskoAIError> {
        // Filer's activity log (the app's one AI log): one log to read and export. `fileNames` stays empty, so no clip's text can reach it.
        LuskoAIGate(keys: keys, log: LuskoAIActivityLog(directory: activity), strikeEngine: LuskoWriterStrikeBridge.shared).provider(config: ours.gateConfig(base: base), capability: .text)
    }

    /// A run over the live store, with the settings as config.json holds them right now; an absent `clipboardOrganizer` key is both switches off.
    static func batch(store: LuskoClipStore, document: LuskoConfigDocument = LuskoConfigStore.shared.document) -> LuskoClipAIBatch {
        let ours = document.clipboardOrganizer?.ai ?? LuskoClipAIConfig()
        let base = document.sharedAI
        return LuskoClipAIBatch(store: store, settings: LuskoClipAIRunSettings(ours, batchSize: base.batch.filesPerRequest),
                                provider: { provider(ours: ours, base: base) }, pictures: LuskoClipAIPictures.stored(in: store, engine: LuskoWriterStrikeBridge.shared, provider: ours.provider))
    }
}
