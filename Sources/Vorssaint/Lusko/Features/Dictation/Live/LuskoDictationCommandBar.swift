// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's Command Bar entry. APP-ONLY. "Turn on/off Dictation" already exists for free (upstream makes a toggle row
// for every feature with one enable key); this adds the action. `CommandBarCatalog.build` calls `entries()` on one line.

import AppKit

@MainActor
enum LuskoDictationCommandBar {
    static func entries() -> [CommandBarEntry] {
        let service = LuskoDictationService.shared
        guard service.isInstalled else { return [] }
        return [
            CommandBarEntry(
                id: "action.dictation.start",
                title: LuskoDictationStrings.commandBarTitle,
                subtitle: LuskoDictationStrings.title,
                keywords: LuskoDictationStrings.commandBarKeywords,
                icon: .symbol("mic.fill"),
                run: { _ in
                    // After the Command Bar has closed and given focus back to the app the words are for.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        LuskoDictationService.shared.startToggled()
                    }
                }),
        ]
    }
}
