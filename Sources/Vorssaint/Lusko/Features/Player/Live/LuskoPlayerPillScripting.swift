// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. `player pill status`: the pill's draw counters as JSON, so a run can show how often the menu
// bar pill really painted. APP-ONLY (Live/ is not in the test build); the counters are `LuskoPlayerPillCounters`.

import Foundation

@objc(LuskoPlayerPillStatusCommand)
final class LuskoPlayerPillStatusCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        MainActor.assumeIsolated { LuskoPlayerPillStats.counters.json }
    }
}
