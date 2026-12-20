// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The `LuskoSettingsSurface` and `LuskoPanelSurface` conformances: the claims in Filer's descriptor (`LuskoRulesFeature`, id `folderRules`) made good. APP-ONLY.
// They lived next to the old rules page until Slice 12 removed it. The test glob does not descend into `Surface/` and these need `Lusko/Bridge`, which the test
// binary does not link, so the claim is checked where it can be: `--config-validate` in the real app.

import SwiftUI

/// Filer's page in Lusko's window IS its settings: providers, notifications, reading, Library, the sync server and setting up again. The
/// header's Open brings up the Filer window, which is the app; its gear comes back here.
extension LuskoRulesFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(FilerSettingsPage(service: FilerService.shared))
    }
}

/// The menu panel section, and so the free menu bar tool: Filer's status, drop target, what waits and the last run.
extension LuskoRulesFeature: LuskoPanelSurface {
    @MainActor
    static func panelBody(panelSectionID: String) -> AnyView {
        AnyView(FilerPanelSection())
    }
}
