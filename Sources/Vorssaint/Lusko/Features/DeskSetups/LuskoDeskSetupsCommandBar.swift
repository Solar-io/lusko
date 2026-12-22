// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar's Desk setups rows, as decisions: one per saved setup, plus Save. TEST-LINKED;
// `Live/LuskoDeskSetupsCommandBarLive.swift` turns each row into a `CommandBarEntry`.

import Foundation

enum LuskoDeskSetupsCommandBarRows {
    static let saveID = "action.deskSetups.save"

    struct Row: Equatable {
        let id: String
        let title: String
        let subtitle: String
        /// nil is the Save row.
        let setupID: String?
    }

    static func rows(installed: Bool, setups: [LuskoDeskSetup], strings: LuskoDeskSetupsStrings) -> [Row] {
        guard installed else { return [] }
        var rows = setups.map { setup in
            Row(id: "action.deskSetups.\(setup.id)", title: strings.bringBack(setup.name),
                subtitle: strings.summary(monitors: setup.monitors.count, windows: setup.windows.count),
                setupID: setup.id)
        }
        if setups.count < LuskoDeskSetupsDefaults.maximumSetups {
            rows.append(Row(id: saveID, title: strings.save, subtitle: strings.title, setupID: nil))
        }
        return rows
    }
}
