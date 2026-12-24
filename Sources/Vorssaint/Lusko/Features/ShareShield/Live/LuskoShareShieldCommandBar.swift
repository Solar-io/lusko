// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar's Share shield row. APP-ONLY.

import Foundation

@MainActor
enum LuskoShareShieldCommandBar {
    static func entries() -> [CommandBarEntry] {
        guard AppFeature.shareShield.isAvailable else { return [] }
        let words = LuskoShareShieldStrings.current
        return [CommandBarEntry(
            id: "action.shareShield.toggle",
            title: LuskoShareShieldService.shared.isOn ? words.turnOff : words.turnOn,
            subtitle: words.title,
            keywords: "share shield screen sharing present hide desktop icons apps notifications",
            icon: .symbol(LuskoShareShieldFeature.descriptor.symbolName),
            run: { _ in LuskoShareShieldService.shared.toggle() })]
    }
}
