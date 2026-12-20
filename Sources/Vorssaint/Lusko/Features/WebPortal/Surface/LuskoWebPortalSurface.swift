// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C. The `LuskoSettingsSurface` conformance — the CLAIM in the descriptor's
// `settingsPageID` being made good.
//
// WHY THIS IS ITS OWN FILE, IN ITS OWN SUBDIRECTORY.
//
// `build.sh`'s `TEST_SOURCES` globs `Lusko/Features/WebPortal/*.swift`, which a
// subdirectory does NOT match. `Lusko/Bridge/*` — where `LuskoSettingsSurface`
// is declared — is deliberately absent from that list (WP-A's reasoning: it is
// the SwiftUI routing half and a test binary should not need upstream's
// Settings window to answer a question about a descriptor). So the conformance
// cannot live beside the rest of the portal without dragging the bridge into
// the test build.
//
// That split is not free, and the way it is PAID FOR is the point:
// `LuskoFeatureDescriptor.settingsPageID` is a claim that
// `LuskoRegistryIntegrity` check 4 verifies against this file, in the real
// binary, via `--config-validate`. Delete this conformance and the unit suite
// stays green while `--config-validate` exits 1 naming the page. That is WP-A's
// M8 mutation, and it is re-run for this feature in
// `docs/lusko/WPC-WEBPORTAL.md`.

import SwiftUI

extension LuskoWebPortalFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoWebPortalSettings(part: .settings).formStyle(.mixer))
    }
}

/// IA track B: the list of web apps (each keeps its own window) goes to the Web Portal window.
extension LuskoWebPortalFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        AnyView(LuskoWebPortalSettings(part: .app).formStyle(.mixer))
    }
}
