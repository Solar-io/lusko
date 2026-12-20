// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The single "Raycast" section on the Config card holds the extension install control. This is the pure half: which control each installer status shows. Titles and
// status text come from LuskoFloatStrings; the installer logic stays in LuskoRaycastInstaller.

import Foundation

enum LuskoRaycastRowSeverity: Equatable { case normal, warning, error }

struct LuskoRaycastRowModel: Equatable {
    let installTitle: String
    let installEnabled: Bool
    let showsRemove: Bool
    let severity: LuskoRaycastRowSeverity

    init(_ status: LuskoRaycastStatus) {
        installTitle = status.isOutdated ? LuskoFloatStrings.raycastUpdate
            : status.isInstalled ? LuskoFloatStrings.raycastReinstall : LuskoFloatStrings.raycastInstall
        installEnabled = status.canStartInstall
        showsRemove = status.isInstalled
        switch status {
        case .failed: severity = .error
        case .raycastNotFound, .nodeNotFound, .outdated: severity = .warning
        default: severity = .normal
        }
    }
}
