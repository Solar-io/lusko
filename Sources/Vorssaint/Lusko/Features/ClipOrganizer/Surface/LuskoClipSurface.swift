// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2. The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances: the claims in the descriptor made good. The test glob
// does not descend into `Surface/` and this needs `Lusko/Bridge`, which the test binary does not link, so the claim is checked where it can be:
// `--config-validate` in the real app. APP-ONLY. The views are in `LuskoClipSettingsPage.swift`.

import SwiftUI

extension LuskoClipFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoClipSettingsPage())
    }
}

extension LuskoClipFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(LuskoClipPanelSection())
    }
}
