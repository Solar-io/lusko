// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-6 (docs/lusko/WPW-WRITER.md §5.3), extended in RW3 (plan section 7, decision 1). APP-ONLY. Strike's hotkeys:
//
//   fix      the Manual fix (default Control-Option-Command-V, stored in `mixer.writer.hotkey`). A chord, a double tap, or none.
//   rewrite  the Manual rewrite (default Control-Option-Command-R). A chord, or a double tap of one modifier.
//   toggle   Strike on or off. A chord, a double tap, or none.
//
// Chords use the same mechanism as Measure's, Float's and the Capture+ ruler's (`QuickToolHotkey`, a Carbon hot key: no Input
// Monitoring or Accessibility grant to register it). It is NOT a `GlobalShortcutRole`, because a role costs a marked line in each
// of upstream's exhaustive switches. Double taps go through `LuskoWriterDoubleTapMonitor`. A binding that collides with another of
// Strike's own actions (`LuskoWriterHotkeyConflicts`) is not registered. `sync(active:)` is idempotent.

import AppKit

@MainActor
final class LuskoWriterHotkeyDriver {
    static let shared = LuskoWriterHotkeyDriver()

    /// Hot key ids are per-process; 3100-3102 are Float's, 3200-3201 Capture+'s, 3300 Measure's, 3400 the Organizer's,
    /// 3500-3503 are Strike's; 10-80, 200+ and 1700+ upstream's.
    private let fixKey = QuickToolHotkey(id: 3500)
    private let rewriteKey = QuickToolHotkey(id: 3501)
    private let toggleKey = QuickToolHotkey(id: 3502)
    /// Decision 9: the offer's accept key. Registered only while an offer is pending (`syncAccept`), so it is swallowed then and
    /// reaches the app untouched the rest of the time.
    private let acceptKey = QuickToolHotkey(id: 3503)

    /// True when the last `sync` could not register a chord (another app has it).
    private(set) var registrationFailed = false

    private init() {
        fixKey.onPress = { MainActor.assumeIsolated { LuskoWriterService.shared.fixFrontmostFromHotkey() } }
        rewriteKey.onPress = { MainActor.assumeIsolated { LuskoWriterService.shared.rewriteFrontmostFromHotkey() } }
        toggleKey.onPress = { MainActor.assumeIsolated { LuskoWriterService.shared.toggleStrikeFromHotkey() } }
        acceptKey.onPress = { MainActor.assumeIsolated { LuskoWriterService.shared.acceptOfferFromHotkey() } }
        LuskoWriterDoubleTapMonitor.shared.onFire = { action in
            MainActor.assumeIsolated { Self.perform(action) }
        }
    }

    private static func perform(_ action: LuskoWriterHotkeyAction) {
        switch action {
        case .fix: LuskoWriterService.shared.fixFrontmostFromHotkey()
        case .rewrite: LuskoWriterService.shared.rewriteFrontmostFromHotkey()
        case .toggle: LuskoWriterService.shared.toggleStrikeFromHotkey()
        case .accept: LuskoWriterService.shared.acceptOfferFromHotkey()
        }
    }

    func sync(active: Bool) {
        let settings = LuskoWriterSettings.load()
        let bindings = settings.hotkeyBindings
        // Two of Strike's own actions on one key: the later one is left unregistered (the settings page refuses to save it).
        let clashing = Set(LuskoWriterHotkeyConflicts.collisions(bindings).map { $0.1 })
        func wanted(_ action: LuskoWriterHotkeyAction) -> LuskoWriterHotkeyBinding {
            active && !clashing.contains(action) ? (bindings[action] ?? .none) : .none
        }

        var failed = false
        let chords: [(LuskoWriterHotkeyAction, QuickToolHotkey, String)] = [
            (.fix, fixKey, LuskoWriterDefaults.hotkeyKey),
            (.rewrite, rewriteKey, LuskoWriterDefaults.rewriteHotkeyKey),
            (.toggle, toggleKey, LuskoWriterDefaults.toggleHotkeyKey),
        ]
        for (action, key, storageKey) in chords {
            var shortcut = LuskoWriterDefaults.defaultHotkey
            var enabled = false
            if case .chord(let chord) = wanted(action) { shortcut = chord; enabled = true }
            if !key.sync(enabled: enabled, shortcut: shortcut, storageKey: storageKey) { failed = true }
        }
        registrationFailed = failed

        var doubleTaps: [LuskoWriterDoubleTapModifier: LuskoWriterHotkeyAction] = [:]
        for action in LuskoWriterHotkeyConflicts.doubleTapActions {
            if case .doubleTap(let modifier) = wanted(action), doubleTaps[modifier] == nil { doubleTaps[modifier] = action }
        }
        // The accept key joins only while an offer is pending (a double tap that is already another action's keeps that action).
        let accept = LuskoWriterOfferKeyPlan.plan(binding: active && !clashing.contains(.accept) ? (bindings[.accept] ?? .none) : .none,
                                                  pending: offerPending)
        if let modifier = accept.doubleTap, doubleTaps[modifier] == nil { doubleTaps[modifier] = .accept }
        LuskoWriterDoubleTapMonitor.shared.configure(actions: doubleTaps, window: settings.doubleTapWindow)
        if !acceptKey.sync(enabled: accept.chord != nil, shortcut: accept.chord ?? LuskoWriterDefaults.defaultAcceptHotkey,
                           storageKey: LuskoWriterDefaults.acceptHotkeyKey) { failed = true }
        registrationFailed = failed
    }

    /// True while an offer is pending, set by `syncAccept`; `sync` keeps the accept key registered exactly then.
    private var offerPending = false

    /// Arms or releases the accept key as an offer appears or ends. Idempotent.
    func syncAccept(pending: Bool, active: Bool) {
        offerPending = pending
        sync(active: active)
    }
}
