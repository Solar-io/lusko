// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ask AI's shortcut. APP-ONLY. A Carbon hot key (`QuickToolHotkey`, no Input Monitoring grant), the same mechanism as Ruler's and
// Measure's. Nothing is registered unless Ask AI is installed and its shortcut switch is on. `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoAskAIHotkeyDriver {
    static let shared = LuskoAskAIHotkeyDriver()

    /// Hot key ids are per-process; 3800 is Ask AI's (Dictation 3600, Strike 3500-3503).
    private let hotkey = QuickToolHotkey(id: 3800)

    /// True when the last `sync` could not register the combination (another app has it).
    private(set) var registrationFailed = false

    private init() {
        hotkey.onPress = { MainActor.assumeIsolated { LuskoAskAIService.shared.start() } }
    }

    func sync(active: Bool) {
        let on = active && LuskoAskAIDefaults.hotkeyEnabled()
        registrationFailed = !hotkey.sync(enabled: on,
                                          shortcut: LuskoAskAIDefaults.hotkey(),
                                          storageKey: LuskoAskAIDefaults.hotkeyShortcutKey)
    }
}

extension LuskoAskAIFeature {
    static func sync() {
        MainActor.assumeIsolated {
            LuskoAskAIHotkeyDriver.shared.sync(active: AppFeature.askAI.isAvailable)
        }
    }
}
