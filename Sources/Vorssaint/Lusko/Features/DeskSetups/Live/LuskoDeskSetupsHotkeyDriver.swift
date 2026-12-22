// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// One Carbon hot key per saved setup (`QuickToolHotkey`, ids 3700 to 3708). APP-ONLY. Nothing is registered
// while the module is not installed.

import AppKit

@MainActor
final class LuskoDeskSetupsHotkeyDriver {
    static let shared = LuskoDeskSetupsHotkeyDriver()

    private let hotkeys = (0..<LuskoDeskSetupsDefaults.maximumSetups).map {
        QuickToolHotkey(id: LuskoDeskSetupsDefaults.firstHotkeyID + UInt32($0))
    }

    /// Setups whose combination macOS refused.
    private(set) var refused: Set<String> = []

    private init() {}

    func sync(setups: [LuskoDeskSetup]) {
        // All off first: after a delete a combination moves to another slot.
        hotkeys.forEach { $0.unregister() }
        refused = []
        for (slot, id, shortcut) in LuskoDeskSetupsStore.registrations(setups) {
            hotkeys[slot].onPress = { MainActor.assumeIsolated { LuskoDeskSetupsService.shared.restore(id) } }
            if !hotkeys[slot].sync(enabled: true, shortcut: shortcut,
                                   storageKey: LuskoDeskSetupsDefaults.shortcutClaimKey(slot: slot)) {
                refused.insert(id)
            }
        }
    }
}
