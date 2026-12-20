// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F additions. Registers the three Float hotkeys (APP-ONLY). Same mechanism
// as upstream's other quick-tool shortcuts (`QuickToolHotkey`, a Carbon hot
// key: no Input Monitoring or Accessibility needed to receive it). Which window
// or float a press means is decided by the pure `LuskoFloatControl`.
//
// Nothing is registered unless Float is active AND the user turned on "Global
// hotkeys". `sync(active:)` is idempotent, like every sync in this tree.

import AppKit

@MainActor
final class LuskoFloatHotkeyDriver {
    static let shared = LuskoFloatHotkeyDriver()

    /// Hot key ids are per-process; 3100 and up are unused by upstream's
    /// quick tools (10-80, 200+, 1700+).
    private let hotkeys: [LuskoFloatHotkeyAction: QuickToolHotkey]

    /// True when the last `sync` could not register a combination (another app
    /// has it). The settings page shows a line for it.
    private(set) var registrationFailed = false

    private init() {
        var made: [LuskoFloatHotkeyAction: QuickToolHotkey] = [:]
        for (index, action) in LuskoFloatHotkeyAction.allCases.enumerated() {
            let hotkey = QuickToolHotkey(id: UInt32(3100 + index))
            hotkey.onPress = { MainActor.assumeIsolated { LuskoFloatHotkeyDriver.shared.perform(action) } }
            made[action] = hotkey
        }
        hotkeys = made
    }

    func sync(active: Bool) {
        let on = active && UserDefaults.standard.bool(forKey: LuskoFloatKeys.hotkeysEnabled)
        var failed = false
        for (action, hotkey) in hotkeys {
            let role = LuskoFloatHotkeys.role(for: action)
            if !hotkey.sync(enabled: on, shortcut: role.savedShortcut, storageKey: role.storageKey) {
                failed = true
            }
        }
        registrationFailed = failed
    }

    func perform(_ action: LuskoFloatHotkeyAction) {
        let service = LuskoFloatService.shared
        guard service.isActive else { return }
        switch action {
        case .pin:
            Task { @MainActor in
                if case .failed = await service.pinFrontmost() { NSSound.beep() }
            }
        case .release:
            if service.releaseFrontmostOrNewest() == nil { NSSound.beep() }
        case .releaseAll:
            if service.records.isEmpty { NSSound.beep() } else { service.closeAll() }
        }
    }
}
