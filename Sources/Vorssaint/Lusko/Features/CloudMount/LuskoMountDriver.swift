// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. The seam every mount mechanism implements, so that the WebDAV
// fallback driver (§2.1 (d)) and the File Provider driver (H8) can be added without
// rewriting the feature (§7.2, `LuskoMountDriver`).
//
// TEST-LINKED and PURE. The NFS driver's unmount ORDER is decided here, so that a
// test can prove the plan never reaches for `diskutil` or rclone's own mount methods.
//
// The implementations are in Live/ (H3). Nothing in this file runs a process.

import Foundation

/// The mechanism that carries one mount.
enum LuskoMountDriverKind: String, Equatable, Sendable {
    /// rclone `serve nfs` plus Apple's NFS client. The v1 driver (D1).
    case nfs
    /// rclone `serve webdav` plus `mount_webdav`. The fallback driver.
    case webdav
    /// A File Provider extension. Phase 2 (H8); no implementation yet.
    case fileProvider
}

protocol LuskoMountDriver: AnyObject {
    var kind: LuskoMountDriverKind { get }
    /// Mounts one account at `mountPoint`, from a server already started for it.
    func mount(accountID: String, mountPoint: String, readOnly: Bool) throws
    /// Unmounts. `force` is allowed only after a plain unmount has failed.
    func unmount(mountPoint: String, force: Bool) throws
}

/// The NFS driver's pure decisions.
enum LuskoNFSMountPolicy {
    /// The argv for one unmount attempt. A plain attempt first; `-f` only on retry.
    /// Every attempt is `/sbin/umount`. This never returns `diskutil`, and the rc
    /// `mount/unmount` method does not exist in `LuskoRcMethod`.
    static func unmountAttempts(mountPoint: String) -> [[String]] {
        [LuskoMountPlan.umountArgv(mountPoint: mountPoint, force: false),
         LuskoMountPlan.umountArgv(mountPoint: mountPoint, force: true)]
    }

    /// The `mount_nfs` argv for a server on `port`.
    static func mountArgv(port: Int, mountPoint: String, readOnly: Bool) -> [String] {
        LuskoMountPlan.mountNFSArgv(port: port, mountPoint: mountPoint, readOnly: readOnly)
    }
}
