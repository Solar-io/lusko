// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The live side of Add in the Capture+ mode palette (LuskoCaptureModes). It
// installs through `LuskoNavFeatures.install`, the call behind the + on the
// Additional applications page, so first-install enabling and every binding
// run exactly as they do there.

import AppKit

enum LuskoCaptureModesLive {
    final class Installer: LuskoCaptureModeInstalling {
        func install(navItemID: String) {
            guard let item = LuskoNavCatalog.item(forID: navItemID) else { return }
            MainActor.assumeIsolated { LuskoNavFeatures.install(item) }
        }

        /// Additional applications, with the mode's row outlined.
        func showInAdditionalApplications(featureID: String) {
            guard let feature = AppFeature(rawValue: featureID) else { return }
            feature.showInFeatures()
            (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        }
    }

    /// Only the permissions `LuskoCaptureModes.permissionsToStart` names are
    /// ever asked about.
    static func isGranted(_ permission: AppPermission) -> Bool {
        switch permission {
        case .screenRecording: return Permissions.shared.screenRecording
        case .accessibility: return Permissions.shared.accessibility
        default: return false
        }
    }
}
