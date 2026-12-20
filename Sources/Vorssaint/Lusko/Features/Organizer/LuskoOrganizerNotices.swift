// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The menu bar icon's rules: when it exists and what its badge says. PURE, TEST-LINKED. The notification text that sat beside it went with
// the old Organizer engine (Slice 12); Filer's notices are `FilerNotices`.
//

import Foundation

enum LuskoOrganizerMenuBar {
    /// The menu bar icon exists when Organizer is installed and either the icon setting is on or menu-bar-only mode is: menu-bar-only
    /// means the menu bar IS the way in, so it cannot be left without an icon.
    static func statusItemWanted(installed: Bool, iconSetting: Bool, menuBarOnly: Bool) -> Bool {
        installed && (iconSetting || menuBarOnly)
    }

    /// The text next to the icon: how many files wait for review, " 7", up to " 99+". Nothing when none.
    static func badge(ready: Int) -> String {
        guard ready > 0 else { return "" }
        return ready > 99 ? " 99+" : " \(ready)"
    }
}
