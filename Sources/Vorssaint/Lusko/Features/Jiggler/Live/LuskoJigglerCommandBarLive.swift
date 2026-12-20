// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar entries for the Jiggler. APP-ONLY; the decisions are `LuskoJigglerCommandBarRows`.

import AppKit

@MainActor
enum LuskoJigglerCommandBar {
    static func entries() -> [CommandBarEntry] {
        LuskoJigglerCommandBarRows.rows(installed: AppFeature.jiggler.isAvailable,
                                        settings: LuskoJigglerSettings.read()).map { row in
            CommandBarEntry(
                id: row.id,
                title: row.title,
                subtitle: LuskoJigglerStrings.title,
                keywords: row.keywords,
                icon: .symbol("cursorarrow.motionlines"),
                trouble: (row.turnsOn && !AXIsProcessTrusted()) ? .needsPermission : nil,
                run: { _ in
                    UserDefaults.standard.set(row.turnsOn, forKey: LuskoJigglerCommandBarRows.key(for: row.kind))
                    LuskoJigglerService.shared.sync()
                    if row.turnsOn, !AXIsProcessTrusted() {
                        Permissions.shared.requestAccessibility()
                        Permissions.shared.openAccessibilitySettings()
                    }
                })
        }
    }
}
