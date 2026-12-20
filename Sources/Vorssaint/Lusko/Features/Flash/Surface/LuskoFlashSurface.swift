// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, slice I5. The `LuskoSettingsSurface` conformance (the CLAIM in
// `LuskoFlashFeature.descriptor` made good) and the live wiring between the presentational views
// and `LuskoFlashLive`. APP-ONLY.
//
// Same split as `CloudMount/Surface/`: build.sh's test glob (`Features/*/*.swift`) does not descend
// into `Surface/`, and the conformance needs `Lusko/Bridge`, which the test binary does not link. So
// the claim is checked where it can be: `--config-validate` in the real app. Delete the
// conformance and it exits 1 naming "flash". v1 has no panel section (`panelSectionID` is nil).

import AppKit
import SwiftUI

extension LuskoFlashFeature: LuskoSettingsSurface {
    @MainActor
    static func settingsView(instanceID: String) -> AnyView {
        AnyView(LuskoFlashSettingsPage())
    }
}

/// IA track B: Flash leaves Settings. The window shows the flow; Settings keeps the options.
extension LuskoFlashFeature: LuskoAppSurface {
    @MainActor
    static func appView() -> AnyView {
        AnyView(LuskoFlashAppPage())
    }
}

/// The Settings page: the options only, read and written through the same live object as the window.
struct LuskoFlashSettingsPage: View {
    @ObservedObject private var live = LuskoFlashLive.shared

    var body: some View {
        let _ = live.revision
        LuskoFlashPageView(screen: live.screen, options: live.options, unavailable: live.unavailable,
                           actions: live.actions(), part: .settings)
    }
}

/// The Flash window's content. It holds no state of its own: the session lives in `LuskoFlashLive`, so
/// closing and reopening the window shows the same flow, with live progress, and touches nothing running.
struct LuskoFlashAppPage: View {
    @ObservedObject private var live = LuskoFlashLive.shared

    var body: some View {
        let _ = live.revision
        LuskoFlashPageView(screen: live.screen, options: live.options, unavailable: live.unavailable,
                           actions: live.actions(), part: .app)
            .onAppear { live.pageAppeared() }
    }
}
