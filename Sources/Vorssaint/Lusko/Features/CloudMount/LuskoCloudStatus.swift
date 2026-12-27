// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. One status chip per account (docs/lusko/WPH-CLOUD-MOUNT.md
// §6.6, §7.5). Pure reducer: its inputs are the facts the supervisor, the mount
// driver, the network monitor and the rc `vfs/stats` already report, and its
// output is the one chip the card and the panel show.
//
// TEST-LINKED and PURE.

import Foundation

/// The chip an account shows. Each case is one line of copy in `LuskoCloudMountStrings`.
enum LuskoCloudChip: Equatable, Sendable {
    case notMounted
    case mounted
    /// Mounted, with this many files waiting to upload.
    case uploading(Int)
    /// This many files keep failing to upload.
    case uploadFailing(Int)
    /// Not mounted, but dirty writes remain from an earlier session (§6.5).
    case finishingUploads(Int)
    case offline
    /// The provider refused the stored sign-in. Shows "Sign in again".
    case signedOut
    /// The provider or this Mac is out of space. Uploads are paused.
    case storageFull
    /// The provider is throttling requests.
    case rateLimited
    /// MEGA's transfer quota is used up. Reads fail until it resets; nothing is retried in a loop.
    case quotaReached
    /// A folder has more entries than the MEGA SDK's server can list. The rest of the mount works.
    case folderTooLarge
    /// The helper is parked after repeated crashes (§6.4, H2).
    case stopped
}

/// Every fact the reducer reads. Plain values, so the table is testable.
struct LuskoCloudStatusInput: Equatable, Sendable {
    var mounted = false
    var pendingUploads = 0
    var failingUploads = 0
    var offline = false
    var loginReason: LuskoCloudLoginReason?
    /// From `vfs/stats` `outOfSpace`, or a provider quota error.
    var storageFull = false
    /// WP-H/MEGA M4: the provider's transfer quota (MEGA error -17).
    var transferQuota = false
    /// WP-H/MEGA M3: a listing stalled past the SDK server's cap.
    var listingTooLarge = false
    var helperParked = false
}

enum LuskoCloudStatus {
    /// The first matching rule wins. Order is the precedence the user sees: a
    /// stopped helper or a bad sign-in outranks everything else.
    static func chip(for input: LuskoCloudStatusInput) -> LuskoCloudChip {
        if input.helperParked { return .stopped }
        switch input.loginReason {
        case .authExpired?, .badCredentials?, .certUntrusted?:
            return .signedOut
        case .rateLimited?:
            return .rateLimited
        default:
            break
        }
        if input.storageFull { return .storageFull }
        if input.transferQuota { return .quotaReached }
        if input.failingUploads > 0 { return .uploadFailing(input.failingUploads) }
        guard input.mounted else {
            return input.pendingUploads > 0 ? .finishingUploads(input.pendingUploads) : .notMounted
        }
        if input.offline { return .offline }
        if input.listingTooLarge { return .folderTooLarge }
        return input.pendingUploads > 0 ? .uploading(input.pendingUploads) : .mounted
    }
}
