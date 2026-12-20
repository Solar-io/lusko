// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. "The Mac woke" (docs/lusko/WPE-CAMERA-MIC.md §4.4).
//
// APP-ONLY. `NSWorkspace.didWakeNotification` and `screensDidWakeNotification`,
// folded into one signal — upstream's own pattern (`BrightnessService`), since
// one wake usually arrives as both. A camera that stays enumerated across
// sleep produces no USB event, so wake is the only signal for it.
//
// The fold is a timestamp comparison, not a timer: a second notification
// within `foldWindow` of the first is dropped.

import AppKit

final class LuskoWakeWatcher: LuskoCameraEventSource {
    static let foldWindow: TimeInterval = 10

    private var observers: [NSObjectProtocol] = []
    private var lastWake: TimeInterval = -.infinity
    private var handler: ((LuskoCameraEvent) -> Void)?

    var isRegistered: Bool { !observers.isEmpty }

    func start(_ handler: @escaping (LuskoCameraEvent) -> Void) {
        guard observers.isEmpty else { return }
        self.handler = handler
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.fire()
            })
        }
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        handler = nil
    }

    private func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWake > Self.foldWindow else { return }
        lastWake = now
        handler?(.wake)
    }
}
