// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R14 (S19, G58). APP-ONLY. Listens for a double tap of one modifier and toggles the panel. It feeds Strike's pure recogniser
// (`LuskoWriterDoubleTapRecogniser`) from its OWN NSEvent monitors, so it never touches Strike's monitor or its bindings. Installed only while
// the setting is on, the feature is installed and the modifier is not one Strike uses (`LuskoClipActivation.decide`); removed otherwise, so
// nothing watches the keyboard for nothing. It re-reads the decision whenever defaults change, so the settings page needs no call into it.
//
// Global key monitoring needs Input Monitoring. When the setting is on and the permission is missing it asks once per run and stays quiet.

import AppKit
import CoreGraphics

@MainActor
final class LuskoClipDoubleTap {
    static let shared = LuskoClipDoubleTap()

    private var recogniser = LuskoWriterDoubleTapRecogniser()
    private var monitors: [Any] = []
    private var listening: LuskoWriterDoubleTapModifier?
    private var observer: NSObjectProtocol?
    private var askedForPermission = false

    /// What the settings row shows: whether the last decision is listening, and whether Input Monitoring is granted.
    private(set) var decision: LuskoClipActivation.Decision = .off
    var inputMonitoringGranted: Bool { CGPreflightListenEventAccess() }

    private init() {}

    /// Idempotent, main thread. Called from `LuskoClipService.sync()` and on every defaults change.
    func sync() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            }
        }
        decision = AppFeature.clipboardOrganizer.isAvailable ? LuskoClipActivation.decide() : .off
        guard case .listen(let modifier) = decision else {
            stop()
            return
        }
        if listening != modifier { stop() }
        listening = modifier
        if !inputMonitoringGranted, !askedForPermission {
            askedForPermission = true
            _ = CGRequestListenEventAccess()
        }
        start()
    }

    private func start() {
        guard monitors.isEmpty else { return }
        recogniser = LuskoWriterDoubleTapRecogniser()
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
        listening = nil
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
        guard let fired = recogniser.flagsChanged(down: down, at: event.timestamp), fired == listening else { return }
        _ = LuskoClipService.shared.toggleWindow()
    }
}
