// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.4 (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §4, LUSKO_FLASH_BACKUP_DESIGN.md §1). The pure half of
// the root tool's `--expand` phase: what to grow and how far, in what order, and what must be true of
// the helper programs before the tool executes them as root. Foundation, CryptoKit and Darwin only, no
// I/O of its own beyond lstat/open of the helper files and the spawn itself, so it links into the root
// tool and the test binary alike.
//
// The rules this file keeps (each is a named test and a named mutation, S14/S15/S19):
//  - resize2fs and e2fsck only ever name the BLOCK node `/dev/diskN` (never `/dev/rdiskN`, design H2),
//    always with `?offset=` for the partition and resize2fs with an EXPLICIT block count (H1);
//  - the partition table is rewritten FIRST and flushed, then the filesystem is grown: an interruption
//    leaves a valid small filesystem in a big partition, which boots;
//  - the helpers are exec'd only from `<tool dir>/e2fs/<name>`, as plain root-or-owner files that
//    nobody else can write, whose SHA-256 equals the value compiled into the tool;
//  - the tool does NOT hold /dev/rdiskN open while a helper runs: e2fsck -p and resize2fs open the block node
//    with O_EXCL, which fails with EBUSY while any other open of the same disk exists (found on a real disk, I8.4).
//    The raw node is released before each helper and re-opened, identity re-checked, to write the table.

import CryptoKit
import Darwin
import Foundation

// MARK: - Reasons

/// Why an expand did not happen (the card itself is written and verified, which is exit 10). The raw
/// value is the machine-readable part: the `error` line carries `code = "expand_<raw>"`.
enum FlashExpandReason: String, Error, Equatable, CaseIterable {
    /// The write was not verified, so what is on the card is not proven to be the image.
    case unverified
    /// The drive is no longer the one the user confirmed.
    case identity
    /// The raw device could not be opened again between two helpers.
    case reopen
    /// Device blocks are not 512 bytes.
    case blockSize
    case blockNode
    case helperMissing
    case helperHashMismatch
    case helperUnsafe
    case imageUnaligned
    case noTable
    /// Hybrid MBR, logical partitions, damaged GPT, overlapping partitions, ...
    case unsupportedLayout
    case notExt
    case rootNotLast
    /// e2fsck before the change did not come back clean.
    case fsckBefore
    case tableWrite
    /// The table read back from the card is not the one that was written.
    case tableReadback
    case resize
    /// The filesystem check after the resize did not come back clean.
    case postCheck
    case sync
    case cancelled

    var code: String { "expand_" + rawValue }

    var message: String {
        switch self {
        case .unverified: return "Card written, but not expanded: the write was not verified."
        case .identity: return "Card written and verified, but the drive changed afterwards, so it was not expanded."
        case .reopen: return "Card written and verified, but not expanded: the drive could not be opened again."
        case .blockSize: return "Card written and verified, but not expanded: the drive does not use 512-byte blocks."
        case .blockNode: return "Card written and verified, but not expanded: the drive's block device could not be checked."
        case .helperMissing: return "Card written and verified, but not expanded: the filesystem tools are not installed."
        case .helperHashMismatch: return "Card written and verified, but not expanded: the filesystem tools do not match this build."
        case .helperUnsafe: return "Card written and verified, but not expanded: the filesystem tools are not safe to run."
        case .imageUnaligned: return "Card written and verified, but not expanded: the image is not a whole number of sectors."
        case .noTable: return "Card written and verified, but not expanded: the image has no partition table."
        case .unsupportedLayout: return "Card written and verified, but not expanded: the partition layout cannot be grown safely."
        case .notExt: return "Card written and verified, but not expanded: the last partition is not ext2, ext3 or ext4."
        case .rootNotLast: return "Card written and verified, but not expanded: the ext partition is not the last one."
        case .fsckBefore: return "Card written and verified, but not expanded: the filesystem check before the change failed."
        case .tableWrite: return "Card written and verified, but the partition table could not be updated."
        case .tableReadback: return "Card written and verified, but the updated partition table did not read back correctly."
        case .resize: return "Card written and verified. The partition was grown but the filesystem could not be; it still boots at its old size."
        case .postCheck: return "Card written and verified, but the filesystem check after expanding failed. Run a filesystem check before relying on this card."
        case .sync: return "Card written and verified, but flushing the expanded card failed."
        case .cancelled: return "Card written and verified. Expansion was cancelled."
        }
    }

    init(refusal: LuskoFlashShrinkRefusal) {
        switch refusal {
        case .noPartitionTable: self = .noTable
        case .notExt: self = .notExt
        case .rootNotLast: self = .rootNotLast
        default: self = .unsupportedLayout
        }
    }
}

// MARK: - Byte sources

/// The first `length` bytes of another source: the written image on a card that is larger than it.
/// Without this a GPT image on a bigger card would look as if its backup header were missing.
struct LuskoFlashBoundedSource: LuskoFlashByteSource {
    var base: LuskoFlashByteSource
    var length: UInt64

    init(base: LuskoFlashByteSource, length: UInt64) {
        self.base = base
        self.length = min(length, base.length)
    }

    func read(at offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= length, UInt64(count) <= length - offset else { return nil }
        return base.read(at: offset, count: count)
    }
}

/// Reads arbitrary ranges through a device that only accepts block-aligned transfers.
final class LuskoFlashAlignedSource: LuskoFlashByteSource {
    let length: UInt64
    private let blockSize: UInt64
    private let rawRead: (_ offset: UInt64, _ count: Int) -> Data?
    private static let maxRead = 8 << 20

    /// `rawRead` is handed an aligned offset and an aligned count and returns exactly that many bytes or nil.
    init(length: UInt64, blockSize: Int, rawRead: @escaping (UInt64, Int) -> Data?) {
        self.length = length
        self.blockSize = UInt64(max(blockSize, 1))
        self.rawRead = rawRead
    }

    func read(at offset: UInt64, count: Int) -> Data? {
        guard count >= 0, count <= Self.maxRead, offset <= length, UInt64(count) <= length - offset else { return nil }
        if count == 0 { return Data() }
        let start = offset / blockSize * blockSize
        let end = (offset + UInt64(count) + blockSize - 1) / blockSize * blockSize
        guard end <= length, let data = rawRead(start, Int(end - start)),
              data.count == Int(end - start) else { return nil }
        let from = data.startIndex + Int(offset - start)
        return Data(data[from..<from + count])
    }
}

// MARK: - Commands

/// The argument lists for the two helpers. The device is always the block node.
enum FlashExpandCommands {
    /// `/dev/disk<N>`; nil for anything that is not a whole-disk name (no slice, no path, no `r`).
    static func blockNode(device: String) -> String? {
        FlashProtocol.isWholeDiskName(device) ? "/dev/" + device : nil
    }

    private static func partition(device: String, offset: UInt64) -> String? {
        blockNode(device: device).map { "\($0)?offset=\(offset)" }
    }

    /// `/dev/disk<N>s<K>`, the partition's own block node. nil for anything but a whole-disk name and a slice 1...128.
    static func sliceNode(device: String, slice: Int) -> String? {
        guard (1...128).contains(slice) else { return nil }
        return blockNode(device: device).map { "\($0)s\(slice)" }
    }

    /// Before the table is touched: replay the journal and repair what `-p` may repair on its own.
    /// `verifiedSlice` is the slice number of the root partition, passed ONLY once its node was proven to be that
    /// partition (`FlashExpand.sliceNodeMatches`). e2fsck's `?offset=` is lost when it re-opens the device after
    /// replaying a dirty journal ("Bad magic number ... while trying to re-open", exit 12, journal never cleared),
    /// so the slice node, which needs no offset, is used when it can be trusted; otherwise the offset form as before.
    static func fsckBefore(device: String, offset: UInt64, verifiedSlice: Int? = nil) -> [String]? {
        if let slice = verifiedSlice, let node = sliceNode(device: device, slice: slice) { return ["-f", "-p", "-C", "1", node] }
        return partition(device: device, offset: offset).map { ["-f", "-p", "-C", "1", $0] }
    }

    /// After the resize: read-only, must exit 0.
    static func fsckAfter(device: String, offset: UInt64) -> [String]? {
        partition(device: device, offset: offset).map { ["-f", "-n", "-C", "1", $0] }
    }

    /// The size is always explicit, in filesystem blocks (H1: resize2fs must never size itself from a
    /// device that includes the offset).
    static func resize(device: String, offset: UInt64, blocks: UInt64) -> [String]? {
        partition(device: device, offset: offset).map { ["-p", $0, String(blocks)] }
    }
}

// MARK: - Helper programs

struct FlashExpandHelperPaths: Equatable {
    var e2fsck: String
    var resize2fs: String
}

enum FlashExpandHelpers {
    static let names = ["e2fsck", "resize2fs"]

    /// SHA-256 of a file's bytes, nil when it cannot be read.
    static func sha256(ofFileAt path: String) -> String? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { break }
            hasher.update(data: Data(buffer[0..<n]))
        }
        return FlashEngine.hex(hasher.finalize())
    }

    /// `<toolDirectory>/e2fs/<name>` for both helpers, or the reason they may not be run. `pins` maps a
    /// helper name to the SHA-256 compiled into the tool; `trustedOwner` is the uid that owns the tool
    /// itself (root is always accepted). A helper must be a plain file (not a symlink), owned by root or
    /// the tool's owner, writable by nobody else, inside a directory that is the same.
    static func resolve(toolDirectory: String, pins: [String: String], trustedOwner: uid_t) -> Result<FlashExpandHelperPaths, FlashExpandReason> {
        guard names.allSatisfy({ pins[$0] != nil }) else { return .failure(.helperMissing) }
        let directory = toolDirectory + "/e2fs"
        var info = stat()
        guard lstat(directory, &info) == 0 else { return .failure(.helperMissing) }
        guard isTrusted(info, directory: true, trustedOwner: trustedOwner) else { return .failure(.helperUnsafe) }
        var paths: [String: String] = [:]
        for name in names {
            let path = directory + "/" + name
            var file = stat()
            guard lstat(path, &file) == 0 else { return .failure(.helperMissing) }
            guard isTrusted(file, directory: false, trustedOwner: trustedOwner) else { return .failure(.helperUnsafe) }
            guard let actual = sha256(ofFileAt: path), actual == pins[name] else { return .failure(.helperHashMismatch) }
            paths[name] = path
        }
        return .success(FlashExpandHelperPaths(e2fsck: paths["e2fsck"]!, resize2fs: paths["resize2fs"]!))
    }

    private static func isTrusted(_ info: stat, directory: Bool, trustedOwner: uid_t) -> Bool {
        let kind = info.st_mode & S_IFMT
        guard kind == (directory ? S_IFDIR : S_IFREG) else { return false }
        guard info.st_uid == 0 || info.st_uid == trustedOwner else { return false }
        return info.st_mode & (S_IWGRP | S_IWOTH) == 0
    }
}

// MARK: - Running a helper

enum FlashHelperProcess {
    /// Runs `executable` (an absolute path) with `arguments`, an environment of exactly `LANG=C`, stdin on
    /// /dev/null, stdout and stderr merged into `onOutput`, in its own process group (a signal aimed at the
    /// tool must not stop a resize half way), and no inherited descriptor but 0/1/2. Returns the exit
    /// status (128 + signal when it was killed), or nil when it could not be started.
    static func run(executable: String, arguments: [String], onOutput: (Data) -> Void) -> Int32? {
        guard executable.hasPrefix("/") else { return nil }
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { return nil }
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, fds[1], 1)
        posix_spawn_file_actions_adddup2(&actions, fds[1], 2)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t(), empty = sigset_t()
        sigemptyset(&defaults); sigemptyset(&empty)
        for signalNumber in [SIGPIPE, SIGINT, SIGTERM, SIGHUP] { sigaddset(&defaults, signalNumber) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &empty)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP) | Int16(POSIX_SPAWN_SETSIGDEF)
            | Int16(POSIX_SPAWN_SETSIGMASK) | Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = [strdup("LANG=C"), nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(fds[1])
        guard status == 0 else { close(fds[0]); return nil }

        var buffer = [UInt8](repeating: 0, count: 1 << 14)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fds[0], $0.baseAddress, $0.count) }
            if n < 0 { if errno == EINTR { continue }; break }
            if n == 0 { break }
            onOutput(Data(buffer[0..<n]))
        }
        close(fds[0])
        var wait: Int32 = 0
        while waitpid(pid, &wait, 0) < 0 { if errno != EINTR { return nil } }
        if wait & 0x7f == 0 { return (wait >> 8) & 0xff }
        return 128 + (wait & 0x7f)
    }
}

extension FlashHelperProcess {
    /// A helper that could not even open the block node ("Resource busy": another process, typically
    /// DiskArbitration probing a disk we just wrote, holds it) has changed nothing, so it is safe to run
    /// again. Anything else, including any other failure, is returned as is.
    static func runRetryingWhileBusy(executable: String, arguments: [String], attempts: Int = 20, delayMicroseconds: UInt32 = 500_000,
                                     stop: () -> Bool = { false }, onOutput: (Data) -> Void) -> Int32? {
        var status: Int32?
        for attempt in 1...max(attempts, 1) {
            var text = Data()
            status = run(executable: executable, arguments: arguments) { text.append($0); onOutput($0) }
            guard let code = status, code != 0, String(decoding: text, as: UTF8.self).contains("Resource busy"),
                  attempt < attempts, !stop() else { return status }
            usleep(delayMicroseconds)
        }
        return status
    }
}

/// Reads `e2fsck -C 1` progress lines (`pass current max device`) out of arbitrary output chunks.
struct FlashFsckProgress {
    private var pending = ""

    /// Overall fraction (0...1) of the latest complete line in `text`, nil when it held none.
    mutating func feed(_ text: String) -> Double? {
        pending += text
        var parts = pending.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
        pending = parts.removeLast()
        var latest: Double?
        for line in parts {
            if let p = LuskoFlashShrinkProgress.parseFsckLine(line) {
                latest = LuskoFlashShrinkProgress.fsckFraction(pass: p.pass, current: p.current, total: p.max)
            }
        }
        return latest
    }
}

// MARK: - Plan

struct FlashExpandPlan {
    var tableKind: LuskoFlashTableKind
    var sectorSize: Int
    var startLBA: UInt64
    var startByte: UInt64
    var entryIndex: Int
    /// macOS slice number of the root partition (`/dev/disk<N>s<K>`): 1 + the used table entries before it.
    var sliceNumber: Int
    /// The root partition's size in 512-byte sectors before the grow (what its slice node must report).
    var rootSectors: UInt64
    var blockSize: UInt64
    var fromBlocks: UInt64
    var toBlocks: UInt64
    var layout: LuskoFlashShrinkLayout
    /// Table sectors to write, in the order they must be written.
    var writes: [LuskoFlashTableWrite]
    var deviceSectors: UInt64
    /// What must not change: the MBR disk signature, or the GPT disk GUID and the root entry's unique GUID.
    var identity: Data
}

enum FlashExpandDecision {
    case grow(FlashExpandPlan)
    /// The image already fills the card (or the filesystem already fills the room): nothing to do, success.
    case nothingToGrow
    case skip(FlashExpandReason)
}

enum FlashExpand {
    /// Decides from the table the card now carries (`written` is the card, any length) and the size of
    /// the image that was written to it.
    static func decide(written: LuskoFlashByteSource, imageBytes: UInt64, deviceBytes: UInt64, deviceBlockSize: Int) -> FlashExpandDecision {
        guard deviceBlockSize == 512 else { return .skip(.blockSize) }
        guard imageBytes > 0, imageBytes % 512 == 0, deviceBytes % 512 == 0 else { return .skip(.imageUnaligned) }
        let image = LuskoFlashBoundedSource(base: written, length: imageBytes)
        guard image.length == imageBytes else { return .skip(.imageUnaligned) }
        switch LuskoFlashShrinkAssess.assess(source: image) {
        case .refused(let refusal):
            return .skip(FlashExpandReason(refusal: refusal))
        case .candidate(let candidate):
            guard let layout = LuskoFlashShrinkMath.expandLayout(candidate: candidate, toBytes: deviceBytes) else { return .nothingToGrow }
            // The grown root must lie inside the card and hold the grown filesystem.
            guard candidate.startLBA + layout.newRootSectors <= deviceBytes / 512,
                  layout.targetBlocks * candidate.ext.blockSize <= layout.newRootSectors * 512 else { return .skip(.unsupportedLayout) }
            return .grow(FlashExpandPlan(
                tableKind: candidate.tableKind, sectorSize: candidate.sectorSize, startLBA: candidate.startLBA,
                startByte: candidate.startByte, entryIndex: candidate.entryIndex,
                sliceNumber: sliceNumber(of: candidate), rootSectors: candidate.sectors, blockSize: candidate.ext.blockSize,
                fromBlocks: candidate.ext.blocksCount, toBlocks: layout.targetBlocks, layout: layout,
                writes: orderedForSafety(LuskoFlashShrinkMath.tableWrites(candidate: candidate, layout: layout)),
                deviceSectors: deviceBytes / 512, identity: identity(of: candidate)))
        }
    }

    /// macOS numbers a disk's slices in table order, skipping empty entries (the same "used" test the assessment
    /// uses): slice = 1 + the used entries before the root's.
    static func sliceNumber(of candidate: LuskoFlashShrinkCandidate) -> Int {
        switch candidate.table {
        case .mbr(let mbr):
            return 1 + mbr.entries.filter { !$0.isEmpty && $0.sectors > 0 && $0.index < candidate.entryIndex }.count
        case .gpt(let gpt, _):
            return 1 + gpt.entries.filter { $0.lastLBA >= $0.firstLBA && $0.index < candidate.entryIndex }.count
        default:
            return candidate.entryIndex + 1
        }
    }

    /// Is the slice node the root partition we planned to check? Its sector count must equal the partition's and its
    /// first 4 KiB (which holds the ext superblock) must equal what the card holds at the partition's start. Anything
    /// less (e.g. a stale node left from before the write) falls back to the offset form.
    static func sliceNodeMatches(plan: FlashExpandPlan, sliceSectors: UInt64?, sliceHead: Data?, cardHead: Data?) -> Bool {
        guard let sectors = sliceSectors, sectors == plan.rootSectors, let a = sliceHead, let b = cardHead,
              a.count >= 4096, a == b else { return false }
        return true
    }

    /// Highest offset first: for a GPT that is the new backup header and entries (in space nothing uses
    /// yet), then the primary entries, then the primary header, then the protective MBR. At every point
    /// at least one complete, valid copy of the table exists.
    static func orderedForSafety(_ writes: [LuskoFlashTableWrite]) -> [LuskoFlashTableWrite] {
        writes.sorted { $0.offset > $1.offset }
    }

    private static func identity(of candidate: LuskoFlashShrinkCandidate) -> Data {
        switch candidate.table {
        case .mbr(let mbr):
            var data = Data(count: 4)
            data.flashPutLE32(mbr.diskSignature, at: 0)
            return data
        case .gpt(let gpt, _):
            return gpt.diskGUID + gpt.entry(at: candidate.entryIndex).uniqueGUID
        default:
            return Data()
        }
    }

    /// Does the card, read back after the table write, describe exactly the planned layout, with the
    /// same disk signature / GUIDs and the filesystem untouched?
    static func tableMatches(plan: FlashExpandPlan, card: LuskoFlashByteSource) -> Bool {
        guard case .candidate(let now) = LuskoFlashShrinkAssess.assess(source: card) else { return false }
        return now.tableKind == plan.tableKind && now.startLBA == plan.startLBA && now.entryIndex == plan.entryIndex
            && now.sectors == plan.layout.newRootSectors && identity(of: now) == plan.identity
            && now.ext.blocksCount == plan.fromBlocks && card.length / 512 == plan.deviceSectors
    }

    // MARK: run

    enum Outcome: Equatable {
        case expanded(blocks: UInt64)
        case notExpanded(FlashExpandReason)
    }

    /// Everything the runner does to the world, so its ORDER can be tested without a disk.
    struct Effects {
        var identityStillTheSame: () -> Bool
        var cancelled: () -> Bool
        /// Close /dev/rdiskN so a helper can open the block node exclusively.
        var releaseDevice: () -> Void = {}
        /// Open /dev/rdiskN again (exclusively) and re-check the drive's identity. nil = ready.
        var reacquireDevice: () -> FlashExpandReason? = { nil }
        /// `e2fsck -f -p` on the old geometry; its exit status (nil = could not run).
        var checkBefore: () -> Int32?
        var writeTable: ([LuskoFlashTableWrite]) -> Bool
        /// Flush the device (DKIOCSYNCHRONIZE).
        var synchronize: () -> Bool
        /// Test seam hook, called once the table is on the card and flushed.
        var afterTableSynced: () -> Void = {}
        /// Re-read the table from the card and compare it with the plan.
        var tableReadsBack: (FlashExpandPlan) -> Bool
        /// `resize2fs -p <block node>?offset=… <blocks>`; not cancellable.
        var resize: (UInt64) -> Int32?
        /// `e2fsck -f -n` after the resize; must be 0.
        var checkAfter: () -> Int32?
        var phase: (String) -> Void = { _ in }
    }

    static func run(plan: FlashExpandPlan, effects e: Effects) -> Outcome {
        guard e.identityStillTheSame() else { return .notExpanded(.identity) }
        if e.cancelled() { return .notExpanded(.cancelled) }

        // 1. Check the filesystem at its old size. Nothing on the card has changed yet.
        e.phase("expand-fsck")
        e.releaseDevice()
        guard let before = e.checkBefore(), before == 0 || before == 1 else { return .notExpanded(.fsckBefore) }
        // The last point at which a cancel is honoured.
        if e.cancelled() { return .notExpanded(.cancelled) }

        // 2. TABLE FIRST, flushed. An interruption from here on leaves a valid filesystem at its old size
        //    inside a bigger partition (boots; raspi-config can grow it).
        e.phase("expand-table")
        if let reason = e.reacquireDevice() { return .notExpanded(reason) }
        guard e.writeTable(plan.writes) else { return .notExpanded(.tableWrite) }
        guard e.synchronize() else { return .notExpanded(.sync) }
        e.afterTableSynced()
        guard e.tableReadsBack(plan) else { return .notExpanded(.tableReadback) }

        // 3. Grow the filesystem. Not cancellable: half a resize is the one state that is not safe.
        e.phase("expand-resize")
        e.releaseDevice()
        guard let resized = e.resize(plan.toBlocks), resized == 0 else { return .notExpanded(.resize) }

        // 4. It must come back clean, and be on the card.
        e.phase("expand-check")
        guard let after = e.checkAfter(), after == 0 else { return .notExpanded(.postCheck) }
        if let reason = e.reacquireDevice() { return .notExpanded(reason) }
        guard e.synchronize() else { return .notExpanded(.sync) }
        return .expanded(blocks: plan.toBlocks)
    }
}
