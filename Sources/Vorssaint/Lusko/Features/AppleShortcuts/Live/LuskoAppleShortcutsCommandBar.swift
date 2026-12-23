// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// App side of the Apple Shortcuts rows. APP-ONLY. Listing and running are `LuskoAppleShortcuts`; this
// turns them into Command Bar rows and says so when one fails.

import Foundation

enum LuskoAppleShortcutsCommandBar {
    static let index = LuskoAppleShortcuts.Index()

    static func entries() -> [CommandBarEntry] {
        let strings = LuskoAppleShortcutsStrings.current(L10n.shared.language)
        return index.shortcuts.map { shortcut in
            CommandBarEntry(
                id: shortcut.rowID, title: shortcut.name, subtitle: strings.kind,
                keywords: "\(strings.kind) \(strings.category)",
                icon: .symbol(CommandBarSource.shortcuts.symbolName),
                run: { _ in
                    LuskoAppleShortcuts.run(id: shortcut.id) { outcome in
                        guard outcome == .failed else { return }
                        QuickToolHUD.show(icon: "exclamationmark.triangle",
                                          message: String(format: strings.failedFormat, shortcut.name))
                    }
                })
        }
    }
}
