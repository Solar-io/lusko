// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. What the supervisor LAUNCHES, as data (docs/lusko/WPH-CLOUD-MOUNT.md
// §3, §5, §6.1, §6.4.4; port of Stash `rclone-daemon.ts`: the spawn argv, `childEnv`,
// the encrypted-config check and the orphan socket argv). The `Process` code that
// uses these is `Live/LuskoRcloneSupervisor.swift`.
//
// TEST-LINKED and PURE. Nothing here starts a process or touches the file system.
//
// THE PASSPHRASE IS NOT IN ANY ARGV OR ENVIRONMENT HERE. It goes to rclone on
// stdin, so the argv and environment builders take no passphrase and cannot
// contain it. `LuskoCloudSupervisorTests` pins both.

import Foundation

/// Where the bundled helper is, or that it is not there.
enum LuskoRcloneHelperLocation: Equatable, Sendable {
    case available(path: String)
    /// The build carries no helper (WP-H H0: an app built without Go). Not an
    /// error: the feature reports "unavailable: helper missing" and nothing runs.
    case missing(expected: String)

    static let relativePath = "Contents/Helpers/lusko-rclone"

    /// `bundlePath` is the app bundle; `isExecutable` is the file-system question,
    /// injected so a test needs no bundle.
    static func locate(bundlePath: String, isExecutable: (String) -> Bool) -> LuskoRcloneHelperLocation {
        let path = bundlePath + "/" + relativePath
        return isExecutable(path) ? .available(path: path) : .missing(expected: path)
    }
}

extension LuskoCloudVariant {
    /// The variant a bundle identifier names. Anything that is not the developer
    /// build is the release build, so a renamed bundle cannot reach `.dev` paths.
    static func forBundleIdentifier(_ identifier: String?) -> LuskoCloudVariant {
        identifier == LuskoCloudVariant.developer.bundleID ? .developer : .release
    }
}

/// Why the supervisor cannot run. Closed and secret-free, so it is safe to log.
enum LuskoRcloneUnavailableReason: String, Equatable, Sendable {
    case helperMissing = "helper_missing"
    case passphraseUnavailable = "passphrase_unavailable"
    case unencryptedConfig = "unencrypted_config"
    case invalidDirectory = "invalid_directory"
    case invalidConfigFile = "invalid_config_file"
    case configInitFailed = "config_init_failed"
    case spawnFailed = "spawn_failed"
    case startTimeout = "start_timeout"
    /// A leftover rcd of ours with recorded mounts that does not answer. It is
    /// left alone: stopping a server under a live mount is the E1/E3 hang.
    case orphanUnresponsive = "orphan_unresponsive"
}

enum LuskoRcloneState: Equatable, Sendable {
    /// Nothing started. The state of every Lusko that has no mounted account.
    case idle
    case starting
    case ready
    /// A crash is being waited out (backoff).
    case restarting
    /// Five crashes in five minutes: no more restarts until the owner asks.
    case parked
    case stopped
    case unavailable(LuskoRcloneUnavailableReason)

    /// One line for the owner. No path, no process id, nothing secret.
    var message: String {
        switch self {
        case .idle:        return "Cloud Mount starts when you mount an account."
        case .starting:    return "Cloud Mount is starting."
        case .ready:       return "Cloud Mount is ready."
        case .restarting:  return "Cloud Mount is restarting."
        case .parked:      return LuskoCloudMountStrings.parkedMessage
        case .stopped:     return "Cloud Mount is stopped."
        case .unavailable(let reason):
            switch reason {
            case .helperMissing:
                return LuskoCloudMountStrings.helperMissing
            case .unencryptedConfig:
                return LuskoCloudMountStrings.unencryptedConfig
            default:
                return "Cloud Mount unavailable: " + reason.rawValue.replacingOccurrences(of: "_", with: " ")
            }
        }
    }
}

enum LuskoRcloneLaunchPlan {
    /// The `--rc-addr` value for a unix socket.
    static func rcAddress(socket: String) -> String { "unix://" + socket }

    /// The arguments of `lusko-rclone rcd`. The rc credentials are in the
    /// environment, the passphrase is on stdin. Neither is here.
    static func rcdArguments(paths: LuskoCloudPaths) -> [String] {
        ["rcd",
         "--rc-addr", rcAddress(socket: paths.socket),
         "--config", paths.configFile,
         "--rc-job-expire-duration", "10m",
         "--cache-dir", paths.rcloneCacheDirectory,
         "--temp-dir", paths.temporaryDirectory,
         "--log-file", paths.logDirectory + "/rcd.log",
         "--log-level", "INFO"]
    }

    /// `config encryption set`: creates the encrypted, empty config. The passphrase
    /// is written twice to stdin (set + confirm).
    static func configInitArguments(paths: LuskoCloudPaths) -> [String] {
        ["config", "encryption", "set", "--config", paths.configFile]
    }

    /// The only environment the helper gets. Lusko's own environment is never
    /// forwarded, so no `RCLONE_*` or `STASH_*` variable of the user's reaches it (§5).
    static func environment(paths: LuskoCloudPaths, rcUser: String, rcPass: String) -> [String: String] {
        ["HOME": paths.home,
         "PATH": "/usr/bin:/bin",
         "TMPDIR": paths.temporaryDirectory,
         "RCLONE_RC_USER": rcUser,
         "RCLONE_RC_PASS": rcPass]
    }

    /// The environment of the one-shot `config encryption set`: no rc credentials at all.
    static func configInitEnvironment(paths: LuskoCloudPaths) -> [String: String] {
        ["HOME": paths.home, "PATH": "/usr/bin:/bin", "TMPDIR": paths.temporaryDirectory]
    }

    /// What the orphan rule expects of our own rcd. The socket is matched as the
    /// whole `--rc-addr` argument, so it carries the `unix://` prefix.
    static func orphanExpectation(paths: LuskoCloudPaths, recordedPID: Int32, ourUID: UInt32,
                                  resolvedHelperPath: String) -> LuskoRcloneSupervisorPolicy.OrphanExpectation {
        .init(recordedPID: recordedPID, ourUID: ourUID,
              socketPath: rcAddress(socket: paths.socket), helperPath: resolvedHelperPath)
    }

    /// The passphrase is written to a pipe as a line, so it must not contain a
    /// line break or NUL. The generated one (base64url) never does.
    static func passphraseIsUsable(_ passphrase: Data) -> Bool {
        !passphrase.isEmpty && !passphrase.contains(where: { $0 == 0x0A || $0 == 0x0D || $0 == 0x00 })
    }

    /// The bytes written to stdin: the passphrase and a newline.
    static func stdinLine(_ passphrase: Data) -> Data { passphrase + Data([0x0A]) }

    /// The bytes for `config encryption set`: passphrase and confirmation.
    static func configInitStdin(_ passphrase: Data) -> Data { stdinLine(passphrase) + stdinLine(passphrase) }
}

/// What `sync()` does (docs/lusko/WPH-CLOUD-MOUNT.md §6.2, §7.1). The rule that keeps
/// an idle Lusko from ever starting anything, as a function a test can pin.
enum LuskoCloudSyncPlan {
    enum Action: Equatable, Sendable {
        /// Installed: look for a leftover rcd of ours to adopt. Starts nothing.
        case adoptLeftover
        /// Uninstalled with something to end: a supervisor exists, or a state file does.
        case stopDaemon
        /// Uninstalled and nothing exists: do not even create a supervisor.
        case nothing
    }

    static func action(installed: Bool, supervisorExists: Bool, stateFileExists: Bool) -> Action {
        if installed { return .adoptLeftover }
        return (supervisorExists || stateFileExists) ? .stopDaemon : .nothing
    }
}

/// What an rclone config file's text is (WP-H §6.1: always encrypted, never overwritten).
enum LuskoCloudConfigFile {
    enum Kind: Equatable, Sendable {
        /// No file, or zero bytes. Safe to initialise.
        case empty
        case encrypted
        /// Anything else. NEVER overwritten: it may hold the owner's only copy of a credential.
        case plaintext
    }

    static let encryptedHeader = "RCLONE_ENCRYPT_V0:"

    /// Stash's rule: drop `#` comment lines, trim leading space, then the header
    /// must open the file and be followed by a line break.
    static func classify(_ text: String) -> Kind {
        if text.isEmpty { return .empty }
        // Swift treats "\r\n" as ONE Character, so normalise before splitting on "\n".
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n")
        let body = unix.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("#") }
            .joined(separator: "\n")
            .drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" })
        guard body.hasPrefix(encryptedHeader) else { return .plaintext }
        return body.dropFirst(encryptedHeader.count).hasPrefix("\n") ? .encrypted : .plaintext
    }
}

/// Whether a supervisor stop may proceed (§6.4: never stop a server whose mount is live).
enum LuskoCloudShutdownPolicy {
    /// True when any recorded mount is still in the mount table. H3 unmounts first.
    static func mountsBlockStop(recorded: [LuskoCloudMountRecord], mountTable: [String]) -> Bool {
        recorded.contains { LuskoServerStopPolicy.refuseStop(mountPoint: $0.mountPoint, mountTable: mountTable) }
    }
}
