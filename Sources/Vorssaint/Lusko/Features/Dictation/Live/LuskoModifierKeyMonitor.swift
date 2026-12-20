// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Watches ONE lone modifier key (right Command, left Option, fn...) and reports press / release / cancel / tap through the pure
// `ModifierKeyTrigger`. APP-ONLY. Installed only while a hotkey is a lone modifier, removed otherwise, so nothing watches the
// keyboard for nothing. A Carbon hot key cannot be a modifier alone, so this is NSEvent monitors: the global one needs the
// Input Monitoring permission (the Writer's double tap needs the same), the local one covers our own windows.
//
// A press is held back `ModifierKeyTrigger.activationDelay` before it counts, so right Command + C never starts anything.

import AppKit

@MainActor
final class LuskoModifierKeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTap: (() -> Void)?

    private var trigger: ModifierKeyTrigger?
    private var monitors: [Any] = []
    private var activation: DispatchWorkItem?

    /// The key being watched, nil when stopped.
    var key: ModifierKey? { trigger?.key }

    /// Watches `key`; nil stops. Idempotent for the same key.
    func configure(key: ModifierKey?) {
        guard let key else { return stop() }
        if trigger?.key == key, !monitors.isEmpty { return }
        stop()
        trigger = ModifierKeyTrigger(key: key)
        start()
    }

    func stop() {
        activation?.cancel()
        activation = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        trigger = nil
    }

    private func start() {
        // Clicks in other apps spoil a held key; clicks in our own windows are left out of the local monitor, because a local
        // mouse-down monitor stops Lusko's menu bar items from opening (2026-11-22: every Lusko icon went dead).
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let localMask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, keyCode: Int64(event.keyCode),
                                                    rawFlags: UInt64(event.modifierFlags.rawValue)) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: localMask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, keyCode: Int64(event.keyCode),
                                                    rawFlags: UInt64(event.modifierFlags.rawValue)) }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func handle(type: NSEvent.EventType, keyCode: Int64, rawFlags: UInt64) {
        guard var current = trigger else { return }
        // A shortcut field is listening: the key being typed belongs to it, and must not start dictation.
        if ShortcutCapture.isCapturing {
            activation?.cancel()
            _ = current.otherInput()
            trigger = current
            return
        }
        let output = type == .flagsChanged
            ? current.flagsChanged(keyCode: keyCode, rawFlags: rawFlags)
            : current.otherInput()
        activation?.cancel()
        activation = nil
        if current.isArmed {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.activate() }
            }
            activation = work
            DispatchQueue.main.asyncAfter(deadline: .now() + ModifierKeyTrigger.activationDelay, execute: work)
        }
        trigger = current
        emit(output)
    }

    private func activate() {
        activation = nil
        guard var current = trigger else { return }
        let output = current.activate()
        trigger = current
        emit(output)
    }

    private func emit(_ output: ModifierKeyTrigger.Output?) {
        switch output {
        case .press: onPress?()
        case .release: onRelease?()
        case .cancel: onCancel?()
        case .tap: onTap?()
        case nil: break
        }
    }
}
