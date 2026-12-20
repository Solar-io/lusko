// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The quit decision (docs/lusko/WPH-CLOUD-MOUNT.md §6.5, F6):
// quitting must never silently lose a write. The number that matters is
// `uploadsQueued + uploadsInProgress` from rc `vfs/stats` (field names verified in
// E5). Both count. A file that is queued has not reached the provider yet.
//
// TEST-LINKED and PURE. The `NSApplication` reply is in `AppDelegate`'s one marker
// line (U3, H4/H5), which calls `decide` here.

import Foundation

/// The dirty-write counts from one `vfs/stats` call, summed across accounts.
struct LuskoCloudDirtyCounts: Equatable, Sendable {
    var uploadsQueued: Int
    var uploadsInProgress: Int

    /// Every file that has not reached its provider.
    var pending: Int { uploadsQueued + uploadsInProgress }
}

enum LuskoCloudQuitDecision: Equatable, Sendable {
    /// Nothing is waiting to upload. Quit now.
    case quitNow
    /// Ask first. The user chooses Wait or Quit Anyway (§6.5).
    case confirm(pending: Int)
}

enum LuskoCloudQuitGate {
    static func decide(_ counts: LuskoCloudDirtyCounts) -> LuskoCloudQuitDecision {
        counts.pending > 0 ? .confirm(pending: counts.pending) : .quitNow
    }

    /// The sentence the sheet shows. Plain English, and it says the uploads continue later.
    static func message(pending: Int) -> String {
        pending == 1
            ? "1 file is still uploading. Quit anyway? It will finish the next time Lusko runs."
            : "\(pending) files are still uploading. Quit anyway? They will finish the next time Lusko runs."
    }
}
