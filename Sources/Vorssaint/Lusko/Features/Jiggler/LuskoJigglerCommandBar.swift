// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar's jiggler rows, as decisions. Upstream generates a toggle row only for a feature with exactly one
// enable key; the Jiggler has two (mouse and key), so it contributes its own pair. Foundation-only: the tests drive
// this, `Live/LuskoJigglerCommandBar.swift` turns each row into a `CommandBarEntry`.

import Foundation

enum LuskoJigglerCommandBarRows {
    struct Row: Equatable {
        let id: String
        let title: String
        let kind: LuskoJigglerKind
        /// The state the row sets when run.
        let turnsOn: Bool
        let keywords: String
    }

    static func rowID(_ kind: LuskoJigglerKind) -> String {
        kind == .mouse ? "action.jiggler.mouse" : "action.jiggler.key"
    }

    /// Nothing while the module is not installed; otherwise one row per jiggler that flips its switch.
    static func rows(installed: Bool, settings: LuskoJigglerSettings) -> [Row] {
        guard installed else { return [] }
        return LuskoJigglerKind.allCases.map { kind in
            let isOn = kind == .mouse ? settings.mouseEnabled : settings.keyEnabled
            return Row(id: rowID(kind),
                       title: isOn ? LuskoJigglerStrings.turnOff(kind) : LuskoJigglerStrings.turnOn(kind),
                       kind: kind,
                       turnsOn: !isOn,
                       keywords: kind == .mouse ? "jiggler mouse jiggle pointer keep awake active"
                                                : "jiggler keyboard key jiggle keep awake active")
        }
    }

    /// The defaults key a row flips.
    static func key(for kind: LuskoJigglerKind) -> String {
        kind == .mouse ? LuskoJigglerDefaults.mouseEnabledKey : LuskoJigglerDefaults.keyEnabledKey
    }
}
