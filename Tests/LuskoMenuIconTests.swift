// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Registered by the IA foundation (T0) with one real check so the suite cannot
// run empty. Track D (own menu bar icons) extends this file and is the only one
// that edits it; its suite line is already in MetricsTests.

import Foundation

enum LuskoMenuIconTests {
    static func run(_ suite: TestSuite) {
        let own = LuskoNavCatalog.all.filter { $0.supportedPlacements.contains(.ownIcon) }.map(\.id)
        suite.expect(!own.contains("systemMonitor") && !own.contains("mixerConfig") && own.contains("downloader"),
                     "menu icon: every item but System Monitor and Lusko Config can have its own icon")
    }
}
