// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. What a mount does, as data: the `mount_nfs` and `umount` argv,
// the rc `serve/start` parameters, the `state.json` record, and the stale-mount
// decision table (docs/lusko/WPH-CLOUD-MOUNT.md §6.4, experiments E1–E7, E10).
//
// TEST-LINKED and PURE. Nothing here runs a process. H3 executes the argv in Live/.
//
// WHY THESE OPTIONS. `soft`: a dead server fails access in about 8 s (E4); a
// `hard` mount hangs one process unkillably (E1, E3). `locallocks`: rclone's NFS
// server has no lock manager (§6.4.1). `port=P,mountport=P`: the one loopback
// port serves both mount and NFS. `nobrowse` is deliberately NOT set, so Finder
// lists the volume (§6.3, E7).
//
// WHY `umount`, NEVER `diskutil`. rclone's Darwin path calls `diskutil`, which
// hung for ~80 s and failed with "interrupted" (E6). `diskutil unmount force` also
// hung on a dead mount (E4). Unmount is `/sbin/umount`, run in a killable child.

import Foundation

enum LuskoMountPlan {
    static let mountNFSPath = "/sbin/mount_nfs"
    static let umountPath = "/sbin/umount"
    /// The NFS mount options, in the order the live check (H3) expects.
    static let nfsOptionsBase = ["tcp", "soft", "intr", "timeo=30", "retrans=3", "locallocks"]

    /// The `mount_nfs` argv. `port` is the loopback port `serve/start` returned.
    static func mountNFSArgv(port: Int, mountPoint: String, readOnly: Bool) -> [String] {
        var options = ["port=\(port)", "mountport=\(port)"] + nfsOptionsBase
        if readOnly { options.append("rdonly") }
        return [mountNFSPath, "-o", options.joined(separator: ","), "localhost:/", mountPoint]
    }

    /// The unmount argv. `force` is the `-f` fallback used only after a plain
    /// unmount has failed, and only in a child with a deadline (§6.4.2).
    static func umountArgv(mountPoint: String, force: Bool) -> [String] {
        force ? [umountPath, "-f", mountPoint] : [umountPath, mountPoint]
    }

    /// The rc `serve/start` parameters for one account's NFS server. The keys are
    /// rclone's flag names (E5, and re-checked against the 1.75.1 helper in H3).
    ///
    /// There is NO `cache_dir`: rc rejects it ("unknown parameters: cache_dir"). The
    /// VFS cache lives under the rcd's own `--cache-dir` (`LuskoCloudPaths.rcloneCacheDirectory`,
    /// inside Application Support) in `vfs/<remote>/…`, so each account still gets its
    /// own tree, named after its remote.
    ///
    /// - `fs`: the remote to serve. nil is the account's own remote, `lusko-<id>:`.
    ///   The live checks pass a `local` or `memory` remote here.
    /// - `port`: 0 asks the kernel for a free loopback port. Stale-mount recovery
    ///   passes the RECORDED port so the old mount finds its server again (E4).
    /// - `uid`, `gid`: the files appear as the user's own; `umask` 077 keeps other
    ///   users out of the mount (§6.3). nil omits all three.
    static func serveStartParams(accountID: String,
                                 cacheMode: LuskoCloudCacheMode,
                                 readOnly: Bool,
                                 nfsHandleDirectory: String,
                                 fs: String? = nil,
                                 port: Int = 0,
                                 uid: UInt32? = nil,
                                 gid: UInt32? = nil,
                                 cacheMaxGB: Int = LuskoCloudAccount.defaultCacheMaxGB) -> [String: LuskoJSONValue] {
        var params: [String: LuskoJSONValue] = [
            "type": .string("nfs"),
            "fs": .string(fs ?? "mixer-\(accountID):"),
            "addr": .string("127.0.0.1:\(port)"),
            "vfs_cache_mode": .string(cacheMode.vfsCacheMode),
            "vfs_cache_max_size": .string("\(cacheMaxGB)G"),
            "vfs_cache_max_age": .string("24h"),
            "nfs_cache_type": .string("disk"),
            "nfs_cache_dir": .string(nfsHandleDirectory),
        ]
        if let uid, let gid {
            params["uid"] = .int(Int(uid))
            params["gid"] = .int(Int(gid))
            params["umask"] = .string("077")
        }
        if readOnly { params["read_only"] = .bool(true) }
        return params
    }
}

/// One live mount, as recorded in `state.json` BEFORE `mount_nfs` runs (§6.4.1).
struct LuskoCloudMountRecord: Codable, Equatable, Sendable {
    let accountID: String
    var port: Int
    var serveID: String
    let mountPoint: String
    let mountedAt: String
    // WP-H H3. Optional, so a `state.json` written by H2 or by an older build still
    // decodes. They are what recovery needs to serve the same account again.
    /// Where this mount is in its life. nil reads as `mounted`.
    var phase: LuskoMountPhase? = nil
    /// The rclone remote that is served (`lusko-<id>:` for a real account).
    var fs: String? = nil
    var readOnly: Bool? = nil
    /// `LuskoCloudCacheMode.rawValue`.
    var cacheMode: String? = nil
    var cacheMaxGB: Int? = nil
    // WP-H/MEGA M3 and M4. Set for a MEGA mount. The port is the SDK's loopback WebDAV server, written
    // BEFORE rclone is told the URL, so a relaunch after a crash can start the server on the same
    // port and the remote rclone already holds answers again. Neither is a secret: the URL (which
    // holds the root handle) is only ever in rclone's encrypted config.
    var megaAccount: String? = nil
    var megaPort: Int? = nil
}

/// Where a recorded mount is in its life (§6.4, §6.5).
enum LuskoMountPhase: String, Codable, Equatable, Sendable {
    /// Recorded, `mount_nfs` not yet known to have succeeded.
    case mounting
    /// In the mount table.
    case mounted
    /// Unmounted, but the server stays up until the dirty cache has uploaded.
    case draining
}

/// The machine-owned `state.json` (0600). Written atomically before every side effect.
struct LuskoCloudStateFile: Codable, Equatable, Sendable {
    var version = 1
    var rcdPID: Int32?
    var socket: String?
    /// Random per start. Gives access only to Lusko's own socket (§6.4.4).
    var rcUser: String?
    var rcPass: String?
    var mounts: [LuskoCloudMountRecord] = []
}

/// What recovery does with one recorded mount.
enum LuskoStaleAction: Equatable, Sendable {
    /// Nothing is mounted at the recorded point any more. Drop the record.
    case clearRecord
    /// The server answers. Unmount it normally, then stop the server.
    case unmount
    /// The server is gone and the recorded port is free. Revive the server on that
    /// port, then `umount` (E4: this clears a dead mount in about 3 s).
    case reviveThenUnmount(port: Int)
    /// The server is gone and the port is taken. `umount -f` in a killable child, with a 20 s deadline.
    case forceUnmount
}

enum LuskoStaleRecovery {
    /// The full time bound for a forced unmount (§6.4.3).
    static let forceUnmountDeadline: TimeInterval = 20

    struct Observation: Equatable, Sendable {
        let record: LuskoCloudMountRecord
        /// The mount point is in the mount table (`getfsstat`).
        let mountedInTable: Bool
        /// The rc server for this record answers a health call.
        let serverAnswering: Bool
        /// The recorded loopback port can be bound by us right now.
        let recordedPortFree: Bool
    }

    /// The decision table, one row per observation. Kept as one function so the
    /// table is tested as a whole.
    static func action(for observation: Observation) -> LuskoStaleAction {
        guard observation.mountedInTable else { return .clearRecord }
        if observation.serverAnswering { return .unmount }
        if observation.recordedPortFree { return .reviveThenUnmount(port: observation.record.port) }
        return .forceUnmount
    }
}

/// The write-side rule for a server stop: never while its mount is in the mount table.
enum LuskoServerStopPolicy {
    /// True when a stop must be refused because a mount still sits on this point.
    /// Compared as canonical paths: the kernel lists `/private/tmp/x` for a mount made at `/tmp/x`.
    static func refuseStop(mountPoint: String, mountTable: [String]) -> Bool {
        mountTable.contains { LuskoMountPath.same($0, mountPoint) }
    }
}
