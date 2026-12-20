// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where "Open Lusko" on the last setup step leads. The wizard used to close and leave the desktop bare. Now the configured panel opens
// (the notch's app panel when that is where the panel lives, else the menu bar panel under the icon) and Settings opens when the icon
// is hidden or not placed, so there is always a window to land in. Tests: ./build.sh --test-suite=lusko-shortcut-defaults.

import Foundation

enum LuskoSetupCompletion {
    enum Target: Equatable { case notchPanel, menuBarPanel, settings }

    static func target(notchPanelRoutes: Bool, notchAccepts: Bool, iconOnScreen: Bool) -> Target {
        if notchPanelRoutes && notchAccepts { return .notchPanel }
        return iconOnScreen ? .menuBarPanel : .settings
    }
}
