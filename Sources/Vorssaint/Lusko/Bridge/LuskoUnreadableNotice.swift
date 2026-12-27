// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A data file that could not be read is said on screen and kept in the app log. APP-ONLY.

import Foundation

enum LuskoUnreadableNotice {
    static let show: @Sendable (String) -> Void = { message in
        LuskoAppLog.shared.add("files", message)
        DispatchQueue.main.async { QuickToolHUD.show(icon: "exclamationmark.triangle", message: message) }
    }
}
