// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H1. Every path, Keychain service and mount root Cloud Mount owns,
// derived from ONE input: the build variant (docs/lusko/WPH-CLOUD-MOUNT.md §5).
//
// TEST-LINKED and PURE. Nothing here touches the file system. The release build
// (`cloud.noet.lusko`) and the developer build (`cloud.noet.lusko.dev`) must share
// no path, no Keychain service and no mount root, so the two Luskos can run side
// by side and mount different accounts. `LuskoCloudMountTests` pins that.
//
// Stash's resources are never named here. Stash owns `online.noet.stash/…`, the
// `~/.stash` lock and its Keychain service; Lusko names nothing Stash could name.

import Foundation

/// Which Lusko build is running. The only input that changes any Cloud Mount name.
enum LuskoCloudVariant: String, Equatable, Sendable, CaseIterable {
    case release
    case developer

    /// The bundle identifier that keys every resource below.
    var bundleID: String {
        switch self {
        case .release:   return "cloud.noet.lusko"
        case .developer: return "cloud.noet.lusko.dev"
        }
    }

    /// Keychain service for the config passphrase (§6.1).
    var keychainService: String { bundleID + ".cloud" }

    /// The default mount root, as a tilde path. Finder shows the mount-point
    /// folder name, so the developer build's folder is visibly different.
    var defaultMountRoot: String {
        switch self {
        case .release:   return "~/Cloud"
        case .developer: return "~/Cloud (Developer)"
        }
    }
}

/// Every path Cloud Mount owns for one variant and one home directory.
struct LuskoCloudPaths: Equatable, Sendable {
    /// Longest `sun_path` that fits the 104-byte `sockaddr_un` with its NUL.
    static let maxSocketPathBytes = 103

    let variant: LuskoCloudVariant
    let home: String

    /// `nil` when the rc socket path would not fit `sockaddr_un`. Returning nil
    /// (rather than a path that fails later) keeps the refusal in one place.
    static func make(variant: LuskoCloudVariant, home: String) -> LuskoCloudPaths? {
        let paths = LuskoCloudPaths(variant: variant, home: home)
        return paths.socketPathFits ? paths : nil
    }

    private init(variant: LuskoCloudVariant, home: String) {
        self.variant = variant
        self.home = home
    }

    /// `~/Library/Application Support/<bundle id>/cloud`. Never `~/Library/Caches`:
    /// the system may purge caches, and the VFS cache holds unuploaded writes (§6.5).
    var supportDirectory: String {
        home + "/Library/Application Support/" + variant.bundleID + "/cloud"
    }

    /// Lusko's own rclone config. Always passed as `--config <this path>`.
    var configFile: String { supportDirectory + "/rclone.conf" }
    /// Machine-owned, 0600: pid, socket, rc credentials, live mounts.
    var stateFile: String { supportDirectory + "/state.json" }
    /// rc endpoint: a unix socket, so there is no TCP port for the port registry.
    var socket: String { supportDirectory + "/rc.sock" }
    /// Per-account VFS cache root; each account gets `<root>/<account id>`.
    var vfsCacheRoot: String { supportDirectory + "/vfs" }
    /// Per-account NFS handle cache; open handles survive a server restart (E4).
    var nfsHandleRoot: String { supportDirectory + "/nfs-handles" }
    var logDirectory: String { supportDirectory + "/logs" }
    var temporaryDirectory: String { supportDirectory + "/tmp" }
    /// rclone's own `--cache-dir` (WP-H H2). Holds nothing the user must keep.
    var rcloneCacheDirectory: String { supportDirectory + "/cache" }
    /// Lusko's own OAuth serialisation lock. Stash's lock is only read, never created.
    var oauthLock: String { supportDirectory + "/oauth.lock" }

    /// Where the per-account VFS cache lives.
    func vfsCacheDirectory(accountID: String) -> String { vfsCacheRoot + "/" + accountID }
    /// Where the per-account NFS handle cache lives.
    func nfsHandleDirectory(accountID: String) -> String { nfsHandleRoot + "/" + accountID }

    /// The Keychain service the config passphrase is stored under.
    var keychainService: String { variant.keychainService }

    /// The default mount root for this variant.
    var defaultMountRoot: String { Self.expand(variant.defaultMountRoot, home: home) }

    /// A mount root from `config.json`, or the variant default when absent.
    /// Only `~/` and absolute paths are accepted, and never `/` itself.
    static func mountRoot(configured: String?, variant: LuskoCloudVariant, home: String) -> String? {
        guard let configured else { return expand(variant.defaultMountRoot, home: home) }
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("~/") || trimmed.hasPrefix("/"), trimmed.count > 2 else { return nil }
        let expanded = expand(trimmed, home: home)
        return expanded == "/" ? nil : expanded
    }

    /// The mount point for one account: `<root>/<sanitised mount name>`.
    static func mountPoint(root: String, mountName: String) -> String {
        root + "/" + mountName
    }

    /// Whether the rc socket path fits `sockaddr_un`.
    var socketPathFits: Bool {
        socket.utf8.count <= Self.maxSocketPathBytes
    }

    /// Every path and name this variant owns, for the disjointness check.
    var ownedNames: [String] {
        [supportDirectory, configFile, stateFile, socket, vfsCacheRoot, nfsHandleRoot,
         logDirectory, temporaryDirectory, rcloneCacheDirectory, oauthLock, keychainService,
         defaultMountRoot]
    }

    private static func expand(_ path: String, home: String) -> String {
        path.hasPrefix("~/") ? home + String(path.dropFirst(1)) : path
    }
}
