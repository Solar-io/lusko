// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Web Portal's one surface: its settings page (WEB-PORTAL-REDESIGN §0, §6). There is no Web Portal window any more
// (no `LuskoAppSurface`): every site is added, edited, removed and opened from this page, and opens in a panel under
// its menu bar icon.

import SwiftUI

extension LuskoWebPortalFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoWebSettingsPage().formStyle(.mixer))
    }
}
