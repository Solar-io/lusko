// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike RW3 (plan section 7, decision 1). APP-ONLY. Feeds the pure double-tap recogniser (`LuskoWriterDoubleTap.swift`) from
// NSEvent monitors, so a modifier double tap can fire a Strike action (the manual rewrite, the on/off toggle). Installed only while
// a double-tap binding exists; removed otherwise, so Strike never watches the keyboard for nothing.
//
// Global key monitoring needs the Input Monitoring permission, the same one the Writer tap already needs. Without it the key-down
// half never arrives and a shift-letter could count as a tap. The settings page says so.

import AppKit

@MainActor
final class LuskoWriterDoubleTapMonitor {
    static let shared = LuskoWriterDoubleTapMonitor()

    /// Called on the main thread when a double tap completes for a bound action.
    var onFire: ((LuskoWriterHotkeyAction) -> Void)?

    private var actions: [LuskoWriterDoubleTapModifier: LuskoWriterHotkeyAction] = [:]
    private var recogniser = LuskoWriterDoubleTapRecogniser()
    private var monitors: [Any] = []

    private init() {}

    /// `actions` maps each double-tapped modifier to its action. Empty stops the monitors.
    func configure(actions: [LuskoWriterDoubleTapModifier: LuskoWriterHotkeyAction], window: TimeInterval) {
        self.actions = actions
        recogniser = LuskoWriterDoubleTapRecogniser(window: window)
        if actions.isEmpty { stop() } else { start() }
    }

    private func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func handle(_ event: NSEvent) {
        if event.type == .keyDown {
            recogniser.keyDown()
            return
        }
        let flags = event.modifierFlags
        var down = Set<LuskoWriterDoubleTapModifier>()
        if flags.contains(.shift) { down.insert(.shift) }
        if flags.contains(.control) { down.insert(.control) }
        if flags.contains(.option) { down.insert(.option) }
        if flags.contains(.command) { down.insert(.command) }
        if let fired = recogniser.flagsChanged(down: down, at: event.timestamp), let action = actions[fired] {
            onFire?(action)
        }
    }
}
