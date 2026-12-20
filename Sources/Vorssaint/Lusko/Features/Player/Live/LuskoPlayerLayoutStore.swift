// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The one live copy of the appearance options. The Settings page writes through `update`, the
// menu bar pill and the panel observe `options`, and every write is persisted at once, so a change shows
// in both surfaces without a relaunch. APP-ONLY (Live/ is not in the test build); the options, their
// persistence and every layout decision are in `LuskoPlayerLayout.swift` and `LuskoPlayerLayoutDefaults`,
// which are tested.

import Combine
import Foundation

@MainActor
final class LuskoPlayerLayoutStore: ObservableObject {
    static let shared = LuskoPlayerLayoutStore()

    @Published private(set) var options: LuskoPlayerLayoutOptions

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = LuskoPlayerLayoutDefaults.load(defaults)
    }

    /// Applies one change. A change that leaves the options as they were is not written or published.
    func update(_ change: (inout LuskoPlayerLayoutOptions) -> Void) {
        var next = options
        change(&next)
        guard next != options else { return }
        options = next
        LuskoPlayerLayoutDefaults.save(next, defaults)
    }
}
