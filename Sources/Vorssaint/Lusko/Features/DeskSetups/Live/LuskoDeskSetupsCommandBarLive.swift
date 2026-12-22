// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Command Bar entries for Desk setups. APP-ONLY; the decisions are `LuskoDeskSetupsCommandBarRows`.

import AppKit

@MainActor
enum LuskoDeskSetupsCommandBar {
    static func entries() -> [CommandBarEntry] {
        guard AppFeature.deskSetups.isAvailable else { return [] }
        let strings = LuskoDeskSetupsStrings.current
        return LuskoDeskSetupsCommandBarRows.rows(installed: true, setups: LuskoDeskSetupsStore().load(),
                                                  strings: strings).map { row in
            CommandBarEntry(
                id: row.id,
                title: row.title,
                subtitle: row.subtitle,
                keywords: strings.keywords,
                icon: .symbol(LuskoDeskSetupsFeature.descriptor.symbolName),
                trouble: AXIsProcessTrusted() ? nil : .needsPermission,
                run: { _ in
                    // After the Command Bar has closed, so it is not saved or in the way.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        if let id = row.setupID {
                            LuskoDeskSetupsService.shared.restore(id)
                        } else {
                            LuskoDeskSetupsService.shared.saveCurrent()
                        }
                    }
                })
        }
    }
}
