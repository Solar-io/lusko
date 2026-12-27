// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H3. The NFS driver's decisions, as data (docs/lusko/WPH-CLOUD-MOUNT.md
// §6.2 to §6.6, experiments E1 to E7): which mount point is acceptable, which recovery
// step follows from what was observed, how an `umount` result reads, the deadlines
// every external command runs under, and the status an account shows.
//
// TEST-LINKED and PURE. Nothing here runs a process or touches the file system. The
// engine that applies these is `LuskoMountEngine.swift`, the child-process and
// file-system seams are in `Live/LuskoMountLive.swift`.

import Foundation

// MARK: Paths

enum LuskoMountPath {
    /// A mount-table path in one spelling. The kernel lists a mount made at `/tmp/x` as
    /// `/private/tmp/x` (and `/var`, `/etc` the same way), and `getfsstat` is the only
    /// witness we trust, so both sides of every comparison go through here.
    static func canonical(_ path: String) -> String {
        var parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.count >= 2, parts[0] == "private", ["tmp", "var", "etc"].contains(parts[1]) {
            parts.removeFirst()
        }
        return "/" + parts.joined(separator: "/")
    }

    static func same(_ a: String, _ b: String) -> Bool { canonical(a) == canonical(b) }

    static func isMounted(_ mountPoint: String, in table: [String]) -> Bool {
        table.contains { same($0, mountPoint) }
    }
}

// MARK: Mount point (§5: refuse non-empty, in the table, or not owned by the user)

/// The facts about a directory that is NOT in the mount table (a stat of a dead NFS
/// mount point can block, so these are never read for one that is).
struct LuskoMountPointFacts: Equatable, Sendable {
    var exists: Bool
    var isDirectory: Bool
    var isSymlink: Bool
    var ownerUID: UInt32
    /// Directory entries, or nil when the directory could not be read.
    var entries: [String]?

    static let absent = LuskoMountPointFacts(exists: false, isDirectory: false, isSymlink: false,
                                             ownerUID: 0, entries: [])
}

enum LuskoMountPointIssue: String, Equatable, Sendable {
    case inMountTable = "in_mount_table"
    case notDirectory = "not_directory"
    case symlink = "symlink"
    case notOwned = "not_owned"
    case notEmpty = "not_empty"
    case unreadable = "unreadable"
    case cannotCreate = "cannot_create"

    var message: String {
        switch self {
        case .inMountTable: return "Something is already mounted there."
        case .notDirectory: return "The mount point is not a folder."
        case .symlink:      return "The mount point is a link, not a folder."
        case .notOwned:     return "The mount point belongs to another user."
        case .notEmpty:     return "The mount folder is not empty."
        case .unreadable:   return "The mount folder cannot be read."
        case .cannotCreate: return "Cloud Mount could not create the mount folder."
        }
    }
}

enum LuskoMountPointDecision: Equatable, Sendable {
    /// Absent: create it, as the user, 0700.
    case create
    /// An empty folder the user owns.
    case usable
    case refuse(LuskoMountPointIssue)
}

enum LuskoMountPointPolicy {
    /// Names Finder or the system may leave in an otherwise empty folder.
    static let ignorableEntries: Set<String> = [".DS_Store", ".localized"]

    static func decide(facts: LuskoMountPointFacts, inMountTable: Bool, ourUID: UInt32) -> LuskoMountPointDecision {
        if inMountTable { return .refuse(.inMountTable) }
        guard facts.exists else { return .create }
        if facts.isSymlink { return .refuse(.symlink) }
        if !facts.isDirectory { return .refuse(.notDirectory) }
        if facts.ownerUID != ourUID { return .refuse(.notOwned) }
        guard let entries = facts.entries else { return .refuse(.unreadable) }
        if entries.contains(where: { !ignorableEntries.contains($0) }) { return .refuse(.notEmpty) }
        return .usable
    }
}

// MARK: Deadlines

/// Every external command and rc call has a hard deadline (§7.2 Threading). A stale
/// NFS call can block its caller for ever (E1), so the caller is always a child that
/// can be killed, and always off the main thread.
enum LuskoMountDeadlines {
    static let mountNFS: TimeInterval = 20
    static let umount: TimeInterval = 15
    /// `umount -f`, the last resort (§6.4.3).
    static let forceUmount: TimeInterval = LuskoStaleRecovery.forceUnmountDeadline
    /// One rc call during a mount operation.
    static let rc: TimeInterval = 5
    /// How long a drain of the dirty cache is waited for in one go, at quit and at launch.
    static let drainWait: TimeInterval = 60
    /// The most the app waits at termination to unmount (the rest is left for next launch).
    static let quitBudget: TimeInterval = 8
    /// The watchdog's period while anything is mounted (§6.4.7 uses 2 s).
    static let tick: TimeInterval = 2
}

// MARK: Unmount result

enum LuskoUnmountResult: Equatable, Sendable {
    case unmounted
    /// A process has files open there. The UI offers "Unmount anyway" (`umount -f`).
    case busy
    case timedOut
    case failed
}

enum LuskoUnmountClassifier {
    /// `exit` is nil when the command could not be started.
    static func classify(exit: Int32?, timedOut: Bool, output: String) -> LuskoUnmountResult {
        if timedOut { return .timedOut }
        if exit == 0 { return .unmounted }
        if output.range(of: "busy", options: .caseInsensitive) != nil { return .busy }
        return .failed
    }
}

// MARK: Recovery (§6.4.3, §6.4.5)

enum LuskoMountRecoveryAction: Equatable, Sendable {
    /// Nothing is mounted and nothing can be dirty. Drop the record, stop a stray server.
    case clear
    /// Nothing is mounted but a write may not have uploaded. Serve the account again
    /// (no mount) until the cache is empty, then stop and drop the record (§6.5).
    case drain
    /// The server answers. Unmount, then drain.
    case unmount
    /// The server is gone and its port is free: serve again on that port, then unmount.
    case reviveThenUnmount(port: Int)
    /// The server is gone and its port is free, and the mount is wanted: serve again on
    /// that port and KEEP the mount (helper crash while the app runs, §6.4.5).
    case reviveKeepMounted(port: Int)
    /// Server gone, port taken: `umount -f` in a killable child.
    case forceUnmount
    /// Mounted and served. Nothing to do.
    case keep
}

enum LuskoMountRecoveryPlan {
    /// The H1 table (`LuskoStaleRecovery`) decides everything about a mount that is
    /// in the table; this adds the two things the table does not know: the record's
    /// phase (so a reboot cannot lose a dirty write) and whether the mount is wanted.
    static func decide(_ observation: LuskoStaleRecovery.Observation,
                       phase: LuskoMountPhase?,
                       keepMounted: Bool) -> LuskoMountRecoveryAction {
        switch LuskoStaleRecovery.action(for: observation) {
        case .clearRecord:
            // Not in the mount table. `mounting` never reached a mount, so nothing can
            // be dirty. `mounted` and `draining` may hold writes that were never uploaded
            // (a reboot, or an ejected volume): serve the account again until it is empty.
            return phase == .mounting ? .clear : .drain
        case .unmount:
            return keepMounted ? .keep : .unmount
        case .reviveThenUnmount(let port):
            return keepMounted ? .reviveKeepMounted(port: port) : .reviveThenUnmount(port: port)
        case .forceUnmount:
            return .forceUnmount
        }
    }
}

// MARK: Status

enum LuskoMountFailure: Equatable, Sendable, Error {
    case helperUnavailable
    case helperParked
    case alreadyMounted
    case notMounted
    case mountPoint(LuskoMountPointIssue)
    case serveFailed
    case mountFailed
    case mountTimedOut
    /// Files are open on the volume. Offer "Unmount anyway".
    case busy
    case unmountFailed
    case unmountTimedOut
    case stateNotSaved
    // WP-H/MEGA M3 and M4. A MEGA mount's own failures.
    /// The MEGA session is gone or was refused (-15). Sign in again.
    case megaSignedOut
    /// The MEGA tree did not load in time.
    case megaNotReady
    /// MEGA's local server could not be started or did not answer.
    case megaServerUnavailable
    /// The folder lists more entries than the MEGA SDK's server can answer (about 4,500).
    case megaFolderTooLarge

    /// One closed line, no path, no port, nothing secret.
    var message: String {
        switch self {
        case .helperUnavailable: return "Cloud Mount is not available."
        case .helperParked:      return LuskoCloudMountStrings.parkedMessage
        case .alreadyMounted:    return "This account is already mounted."
        case .notMounted:        return "This account is not mounted."
        case .mountPoint(let issue): return issue.message
        case .serveFailed:       return "Cloud Mount could not start the connection."
        case .mountFailed:       return "macOS did not mount the account."
        case .mountTimedOut:     return "Mounting took too long and was stopped."
        case .busy:              return "Files on this account are in use."
        case .unmountFailed:     return "macOS did not unmount the account."
        case .unmountTimedOut:   return "Unmounting took too long and was stopped."
        case .stateNotSaved:     return "Cloud Mount could not save its state."
        case .megaSignedOut:     return LuskoCloudMountStrings.megaSignedOut
        case .megaNotReady:      return LuskoCloudMountStrings.megaNotReady
        case .megaServerUnavailable: return LuskoCloudMountStrings.megaServerUnavailable
        case .megaFolderTooLarge: return LuskoCloudMountStrings.megaFolderTooLarge
        }
    }
}

/// What a mount or unmount call answers. (`Result<Void, _>` is not `Equatable`.)
enum LuskoMountOutcome: Equatable, Sendable {
    case done
    case failed(LuskoMountFailure)
}

enum LuskoMountStatus: Equatable, Sendable {
    case unmounted
    case mounting
    case mounted
    case unmounting
    /// Mounted, but the server is gone and is being brought back (§6.4.5).
    case reconnecting
    /// Unmounted; this many files are still uploading from the cache (§6.5).
    case finishingUploads(Int)
    case failed(LuskoMountFailure)
}

/// What the later UI (H5) reads for one account. Plain values.
struct LuskoMountSnapshot: Equatable, Sendable {
    var accountID: String
    var status: LuskoMountStatus = .unmounted
    /// `uploadsQueued + uploadsInProgress` from `vfs/stats`.
    var pendingUploads = 0
    /// Set while uploads keep failing; they still count in `pendingUploads`.
    var uploadFailure: LuskoCloudUploadFailure?
    var outOfSpace = false
    var loginReason: LuskoCloudLoginReason?
    /// WP-H/MEGA M4. MEGA's transfer or storage quota is what stops transfers (try again later).
    var transferQuota = false
    /// WP-H/MEGA M3. A folder listing recently stalled past the SDK server's cap; the mount stays up and
    /// every other folder works.
    var listingTooLarge = false
    /// WP-H/MEGA M4. PUTs the MEGA SDK is still uploading for the mount (a PUT answers only when
    /// its upload finishes). The quit gate counts them next to rclone's own queue.
    var sdkPuts = 0

    /// The one chip (H1 reducer). Reconnecting reads as offline: files are cached,
    /// the provider is not being reached.
    func chip(helperParked: Bool = false, offline: Bool = false) -> LuskoCloudChip {
        var input = LuskoCloudStatusInput()
        switch status {
        case .mounted, .unmounting:
            input.mounted = true
        case .reconnecting:
            input.mounted = true
            input.offline = true
        case .finishingUploads, .unmounted, .mounting, .failed:
            input.mounted = false
        }
        input.offline = input.offline || offline
        input.pendingUploads = pendingUploads
        input.failingUploads = uploadFailure?.files ?? 0
        input.loginReason = loginReason
        input.storageFull = outOfSpace
        input.transferQuota = transferQuota
        input.listingTooLarge = listingTooLarge
        input.helperParked = helperParked
        return LuskoCloudStatus.chip(for: input)
    }
}

// MARK: Sleep and wake (§6.4.6)

enum LuskoMountSleepPolicy {
    enum WakeStep: Equatable, Sendable {
        /// Re-read the mount table and the servers (the watchdog pass).
        case recheckMounts
        /// `operations/about` per account, to surface an expired sign-in early.
        case recheckSignIn
    }

    /// The loopback NFS needs no network, so sleep unmounts NOTHING (§6.4.6). A volume
    /// that vanishes at every lid close would also lose the open files of every app.
    static let unmountsOnSleep = false

    /// What wake does. With nothing mounted there is nothing to look at, and nothing starts.
    static func onWake(hasMounts: Bool) -> [WakeStep] {
        hasMounts ? [.recheckMounts, .recheckSignIn] : []
    }
}

// MARK: Stall meter (AC5)

/// Measures how long a thread that should wake every `interval` seconds was late.
/// The Live probe feeds it from a timer on the main queue; a main thread that waits
/// on a mount, a socket or a child shows up as a large `maxBlocked`.
struct LuskoStallMeter: Equatable, Sendable {
    /// The "blocked" bar the acceptance criterion sets (100 ms).
    static let threshold: TimeInterval = 0.1

    let interval: TimeInterval
    private(set) var lastTick: TimeInterval?
    private(set) var maxBlocked: TimeInterval = 0
    private(set) var stalls = 0
    private(set) var ticks = 0

    init(interval: TimeInterval) { self.interval = interval }

    mutating func tick(at now: TimeInterval) {
        ticks += 1
        defer { lastTick = now }
        guard let last = lastTick else { return }
        let late = max(0, now - last - interval)
        maxBlocked = max(maxBlocked, late)
        if late > Self.threshold { stalls += 1 }
    }
}
