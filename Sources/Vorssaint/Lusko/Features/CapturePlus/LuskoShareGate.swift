// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. Hiding upstream's cloud share (docs/lusko/WPG-SHOTTR.md §6 U6).
//
// Upstream's share (upstream's hosted screenshot service) is guarded by two preferences,
// `screenshotSharingEnabled` and `recorderSharingEnabled`, and every share
// surface and service already checks them. So hiding it needs no edit to those
// surfaces: while Capture+ is installed this gate keeps both preferences OFF.
//
//   engage    remembers the two current values in Lusko's config FIRST, and
//             only then writes false. If the memory could not be saved nothing
//             is changed: losing the user's earlier choice is worse than a
//             visible share button.
//   reassert  while engaged, anything that turns either preference back on
//             (a settings import, a reset, upstream's own code) is turned off
//             again.
//   release   writes the remembered values back and forgets them. Idempotent:
//             a second release, or one with nothing remembered, changes nothing.
//
// TEST-LINKED and PURE: the preference domain and the memory are injected.

import Foundation

protocol LuskoShareGateStore {
    func load() -> LuskoShareGateMemory?
    /// Persists `memory` (nil forgets it). Returns false when it could not be
    /// made durable.
    func save(_ memory: LuskoShareGateMemory?) -> Bool
}

final class LuskoShareGate {
    private let defaults: UserDefaults
    private let store: LuskoShareGateStore
    private let screenshotKey: String
    private let recorderKey: String
    private var observer: NSObjectProtocol?
    private var reasserting = false

    /// Upstream registers `true` for both, so an unset key means "on".
    private static let upstreamDefault = true

    init(defaults: UserDefaults = .standard,
         store: LuskoShareGateStore,
         screenshotKey: String = DefaultsKey.screenshotSharingEnabled,
         recorderKey: String = DefaultsKey.recorderSharingEnabled) {
        self.defaults = defaults
        self.store = store
        self.screenshotKey = screenshotKey
        self.recorderKey = recorderKey
    }

    deinit { stopObserving() }

    /// The one entry point the service uses: engaged while `active`, released
    /// otherwise. Idempotent.
    func setActive(_ active: Bool) {
        if active {
            engage()
            startObserving()
        } else {
            stopObserving()
            release()
        }
    }

    func engage() {
        if store.load() == nil {
            let memory = LuskoShareGateMemory(screenshot: value(screenshotKey), recorder: value(recorderKey))
            guard store.save(memory) else { return }
        }
        switchOff()
    }

    func release() {
        guard let memory = store.load() else { return }
        defaults.set(memory.screenshot, forKey: screenshotKey)
        defaults.set(memory.recorder, forKey: recorderKey)
        // Forgotten only after the values are back, so a crash in between
        // leaves the memory in place and the next release repeats harmlessly.
        _ = store.save(nil)
    }

    /// Turns either preference back off if it is on. Returns whether it had to.
    @discardableResult
    func reassert() -> Bool {
        guard !reasserting else { return false }
        reasserting = true
        defer { reasserting = false }
        return switchOff()
    }

    @discardableResult
    private func switchOff() -> Bool {
        var changed = false
        for key in [screenshotKey, recorderKey] where value(key) {
            defaults.set(false, forKey: key)
            changed = true
        }
        return changed
    }

    private func value(_ key: String) -> Bool {
        (defaults.object(forKey: key) as? Bool) ?? Self.upstreamDefault
    }

    private func startObserving() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
        ) { [weak self] _ in
            self?.reassert()
        }
    }

    private func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}
