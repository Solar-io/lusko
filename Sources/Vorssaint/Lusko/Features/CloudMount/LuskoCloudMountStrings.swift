// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. English copy for Cloud Mount, from docs/lusko/WPH-CLOUD-MOUNT.md
// §7.5. Foundation only, so the test binary can pin the chip wording. The Settings
// page and the panel card (H5) read these strings.
//
// The network and local-reachability notice (§6.2, §6.3) is stated here because
// the add-account sheet and the Settings footer must say it plainly.

import Foundation

enum LuskoCloudMountStrings {
    static let title = "Cloud Mount"
    static let summary =
        "Connect cloud accounts and mount them as folders in Finder. Mounted accounts are reached over the network, and other apps on this Mac can reach them too."

    /// Shown in the add-account sheet and under the account list (§6.2, §6.3).
    static let networkNotice =
        "While an account is mounted, Lusko talks to that provider. Unmounted accounts make no traffic. Mounted accounts can be reached by other apps on this Mac."

    static let notBuiltIn = "This build does not include Cloud Mount"
    /// The H2 state for a build with no bundled helper (WP-H H0).
    static let helperMissing = "Cloud Mount unavailable: helper missing"
    static let parkedMessage = "Cloud Mount stopped after repeated crashes. Restart it to try again."

    // MARK: Chips (§7.5)

    static let mounted = "Mounted"
    static let notMounted = "Not mounted"
    static let offline = "Offline: cached files only"
    static let signedOut = "Signed out"
    static let storageFull = "Storage full: uploads paused"
    static let rateLimited = "Slowing down: too many requests"
    static let stopped = "Stopped after repeated crashes"
    static let quotaReached = "MEGA transfer quota reached (try again later)"

    // MARK: MEGA mount (WP-H/MEGA M3 and M4)

    static let megaSignedOut = "Signed out of MEGA. Sign in again."
    static let megaNotReady = "MEGA did not finish loading your files. Try again in a minute."
    static let megaServerUnavailable = "Lusko could not start its local MEGA connection."
    static let megaFolderTooLarge =
        "A MEGA folder has too many items to list (the limit is about 4,500). Move some into subfolders in MEGA, then mount again."

    static func uploading(_ count: Int) -> String {
        "Uploading \(count)"
    }

    static func finishingUploads(_ count: Int) -> String {
        count == 1 ? "Finishing 1 upload" : "Finishing \(count) uploads"
    }

    // MARK: Actions

    static let signInAgain = "Sign in again"
    static let restart = "Restart"
    static let unmountAnyway = "Unmount anyway"
    static let addAccount = "Add account…"
    static let remove = "Remove…"

    /// The name of the config passphrase item, as the Keychain prompt shows it.
    static let keychainLabel = "Lusko — Cloud Mount config key"

    static let unencryptedConfig =
        "Cloud config is not encrypted; Lusko will not overwrite it"
}
