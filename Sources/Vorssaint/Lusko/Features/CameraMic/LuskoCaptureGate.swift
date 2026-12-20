// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Two small pieces of the live layer kept here, outside `Live/`, so the
// test binary can see them (docs/lusko/WPE-CAMERA-MIC.md §16.9).
//
// `LuskoCaptureGate` is the decision `LuskoMicCapture` makes when the
// microphone prompt answers. The prompt is asynchronous, so the Q6 enable key
// may have been switched off while it was up: a grant that arrives after
// disable must not start the meter or the check.
//
// `LuskoObserverBag` holds NotificationCenter tokens so `LuskoCameraMicLive`
// can remove every observer when the feature is uninstalled, leaving nothing
// registered (§4.2), and re-add them once on the next install.

import Foundation

enum LuskoCaptureGate {
    enum Decision: Equatable {
        case start
        case captureOff
        case denied
    }

    /// Re-checked inside the permission callback, not only before the prompt.
    static func afterPrompt(granted: Bool, captureEnabled: Bool) -> Decision {
        guard captureEnabled else { return .captureOff }
        return granted ? .start : .denied
    }
}

final class LuskoObserverBag {
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        self.center = center
    }

    var count: Int { tokens.count }
    var isEmpty: Bool { tokens.isEmpty }

    func add(_ name: Notification.Name, queue: OperationQueue? = .main,
             _ block: @escaping @Sendable (Notification) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: queue, using: block))
    }

    func removeAll() {
        tokens.forEach(center.removeObserver)
        tokens.removeAll()
    }

    deinit { removeAll() }
}
