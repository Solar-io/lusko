// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I2 (docs/plans/LUSKO_FLASH_DESIGN.md §1-3), protocol v2 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §1).
// `lusko-flash`: the root helper that writes a disk image to up to eight whole disks, reads one whole
// disk, or clones one disk onto others. It exists only for the duration of a single job, started by
//
//     /usr/bin/sudo -k -A -p MIXER_FLASH_ASKPASS -- <bundle>/Contents/Helpers/lusko-flash write …
//
// Modes: `write` (image bytes on stdin, JSON lines on stdout), `read` (the drive's bytes on stdout,
// JSON lines on stderr), `clone` (source drive -> targets, JSON lines on stdout), `--protocol-version`,
// and `MIXER_FLASH_ASKPASS` (sudo runs this same binary as the password prompt, as the user).
// A testing build (`-D LUSKO_FLASH_TESTING`) adds `facts <diskN>`, the `--no-eject` flag and a
// registry-skew seam that simulates a drive swapped between the policy check and the open.
//
// It opens exactly one path, /dev/rdisk<N> built from a validated `^disk[0-9]+$` argument, and runs
// exactly one program, /usr/sbin/diskutil, by absolute path. The one exception is `write --expand`
// (WP-I8.4): after the image is written AND verified it runs the two pinned helpers
// `<this tool's directory>/e2fs/{e2fsck,resize2fs}` (absolute path, SHA-256 checked against the value
// compiled in, environment `LANG=C` only) against the block node /dev/disk<N> of the same drive. It reads no environment variable in a
// release build, opens no user path and no socket. The safety policy is FlashPolicy (shared with the
// app); every fact it judges is read here from IOKit, never taken from argv.
//
// Compiled with LuskoFlashCorePolicy/Protocol/Engine/Partition/ShrinkPlan/Expand.swift (Foundation + CryptoKit only)
// and the generated LuskoFlashE2fsPins.swift (Tools/lusko-flash-helper.sh).

import Darwin
import Foundation
import IOKit

// MARK: - process-wide state

/// Set by SIGTERM/SIGINT (sudo relays the app's SIGTERM), and when stdout can no longer be written
/// (the app is gone). Checked once per chunk by the engine.
nonisolated(unsafe) var cancelRequested: sig_atomic_t = 0

/// Where JSON event lines go: stdout (1) for write and clone, stderr (2) for read, whose stdout
/// carries the drive's bytes.
nonisolated(unsafe) var eventFD: Int32 = 1

func installSignalHandlers() {
    // No SA_RESTART: a signal must interrupt a read() that is waiting on a quiet pipe.
    var action = sigaction()
    action.__sigaction_u.__sa_handler = { _ in cancelRequested = 1 }
    sigemptyset(&action.sa_mask)
    action.sa_flags = 0
    sigaction(SIGTERM, &action, nil)
    sigaction(SIGINT, &action, nil)
    signal(SIGPIPE, SIG_IGN)
}

func emit(_ event: FlashEvent) {
    let line = FlashJSON.encode(event) + "\n"
    let ok = line.withCString { pointer -> Bool in
        var remaining = strlen(pointer)
        var cursor = pointer
        while remaining > 0 {
            let n = write(eventFD, cursor, remaining)
            if n < 0 { if errno == EINTR { continue }; return false }
            cursor += n
            remaining -= n
        }
        return true
    }
    if !ok { cancelRequested = 1 }  // the app is gone: stop writing
}

func finish(_ exit: FlashExit, code: String, message: String, wrote: UInt64 = 0) -> Never {
    emit(.error(code: code, message: message, wrote: wrote))
    Darwin.exit(exit.rawValue)
}

// MARK: - IOKit facts

func registryProperty(_ entry: io_registry_entry_t, _ key: String) -> CFTypeRef? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

/// Everything the policy judges, read fresh from the IOMedia node for `name`.
func readFacts(_ name: String) -> FlashDriveFacts? {
    guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { return nil }
    let service = IOServiceGetMatchingService(kIOMainPortDefault, match)  // consumes `match`
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    var registryID: UInt64 = 0
    guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS else { return nil }
    func flag(_ key: String) -> Bool { (registryProperty(service, key) as? Bool) ?? false }
    func number(_ key: String) -> UInt64? { (registryProperty(service, key) as? NSNumber)?.uint64Value }
    guard let size = number("Size"), let major = number("BSD Major"), let minor = number("BSD Minor") else { return nil }

    var interconnect = "", location = ""
    let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
    if let found = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Protocol Characteristics" as CFString,
                                                   kCFAllocatorDefault, options),
       let characteristics = found as? [String: Any] {
        interconnect = (characteristics["Physical Interconnect"] as? String) ?? ""
        location = (characteristics["Physical Interconnect Location"] as? String) ?? ""
    }
    return FlashDriveFacts(
        bsdName: name, model: "", isWholeDisk: flag("Whole"), isWritable: flag("Writable"),
        isRemovable: flag("Removable"), isEjectable: flag("Ejectable"), sizeBytes: size,
        registryID: registryID, interconnect: interconnect, location: location,
        bsdMajor: UInt32(major), bsdMinor: UInt32(minor))
}

// MARK: - diskutil

/// Runs /usr/sbin/diskutil (the only program this tool executes) and returns its stdout.
func diskutil(_ arguments: [String]) -> (status: Int32, output: Data) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
    process.arguments = arguments
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    do { try process.run() } catch { return (-1, Data()) }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, data)
}

func readBootStores() -> FlashBootStores? {
    let root = diskutil(["info", "-plist", "/"])
    let apfs = diskutil(["apfs", "list", "-plist"])
    guard root.status == 0, apfs.status == 0 else { return nil }
    return FlashDiskutilDecoder.bootStores(rootInfo: root.output, apfsList: apfs.output)
}

// MARK: - device ioctls

let dkiocGetBlockSize: UInt = 0x40046418       // _IOR('d', 24, uint32_t)
let dkiocSynchronize: UInt = 0x80186416        // _IOW('d', 22, dk_synchronize_t)

struct DKSynchronize {
    var offset: UInt64 = 0
    var length: UInt64 = 0  // 0 = the whole device
    var options: UInt32 = 0
}

func synchronizeDevice(_ fd: Int32) -> Bool {
    var request = DKSynchronize()
    if ioctl(fd, dkiocSynchronize, &request) == 0 { return true }
    // A device that does not implement DKIOCSYNCHRONIZE (an hdiutil disk image, and a real USB stick behind
    // a bridge: EINVAL) still honours fsync; the read-back verify proves the data. Any other failure is real.
    return FlashSync.fallsBackToFsync(afterIoctlErrno: errno) && fsync(fd) == 0
}

// MARK: - modes

func runAskpass() -> Never {
    // sudo runs the askpass program as the invoking user; a root askpass would be a mistake.
    if geteuid() == 0 { Darwin.exit(1) }
    let label = getenv("LUSKO_FLASH_DRIVE").map { String(cString: $0) } ?? ""
    let action = getenv("LUSKO_FLASH_ACTION").map { String(cString: $0) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", FlashElevation.askpassScript(driveLabel: label, action: action)]
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { Darwin.exit(1) }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { Darwin.exit(1) }  // Cancel
    FileHandle.standardOutput.write(data)
    Darwin.exit(0)
}

#if LUSKO_FLASH_TESTING
func runFacts(_ device: String) -> Never {
    guard FlashProtocol.isWholeDiskName(device), let f = readFacts(device) else {
        FileHandle.standardError.write(Data("no such disk\n".utf8)); Darwin.exit(1)
    }
    print("registry=\(f.registryID) media=\(f.sizeBytes) interconnect=\(f.interconnect) location=\(f.location) "
        + "whole=\(f.isWholeDisk) writable=\(f.isWritable) removable=\(f.isRemovable) ejectable=\(f.isEjectable) "
        + "major=\(f.bsdMajor) minor=\(f.bsdMinor)")
    Darwin.exit(0)
}

/// `expand-argv <diskN> <offset> <blocks>`: the three helper argument lists the expand phase would use, one per
/// line, so a device test can prove none of them names a raw device.
func runExpandArgv(_ device: String, _ offset: String, _ blocks: String) -> Never {
    guard let offset = UInt64(offset), let blocks = UInt64(blocks),
          let before = FlashExpandCommands.fsckBefore(device: device, offset: offset),
          let resize = FlashExpandCommands.resize(device: device, offset: offset, blocks: blocks),
          let after = FlashExpandCommands.fsckAfter(device: device, offset: offset) else {
        FileHandle.standardError.write(Data("bad expand-argv arguments\n".utf8)); Darwin.exit(1)
    }
    for line in [before, resize, after] { print(line.joined(separator: " ")) }
    Darwin.exit(0)
}
#endif

// MARK: - shared steps

/// The registry id as it is right now. A testing build can skew it (`LUSKO_FLASH_TEST_SKEW` = open | read)
/// to simulate a drive swapped after the policy check; the release build has no such seam.
func registryIDNow(_ name: String, stage: String) -> UInt64? {
    guard let id = readFacts(name)?.registryID else { return nil }
    #if LUSKO_FLASH_TESTING
    if getenv("LUSKO_FLASH_TEST_SKEW").map({ String(cString: $0) }) == stage { return id ^ 1 }
    #endif
    return id
}

func openedRdev(_ fd: Int32) -> (major: UInt32, minor: UInt32)? {
    var info = stat()
    return fstat(fd, &info) == 0 ? (UInt32(info.st_rdev >> 24) & 0xff, UInt32(info.st_rdev & 0xffffff)) : nil
}

func blockSize(of fd: Int32) -> Int? {
    var size: UInt32 = 0
    guard ioctl(fd, dkiocGetBlockSize, &size) == 0, size > 0, (1 << 20) % Int(size) == 0 else { return nil }
    return Int(size)
}

/// Progress lines at most ~4 a second, with a trailing report: the latest value is also sent by a timer, so a
/// stalled input (a quiet pipe) does not leave the app showing a stale figure. The last line always goes out.
final class ProgressThrottle {
    private let lock = NSLock()
    private var latest: (phase: String, done: UInt64, total: UInt64)?
    private var lastSent: (phase: String, done: UInt64)?
    private var lastReport: UInt64 = 0

    init() {
        let thread = Thread { [self] in
            while true { usleep(250_000); flush() }
        }
        thread.stackSize = 1 << 18
        thread.start()
    }

    func report(_ phase: String, _ done: UInt64, _ total: UInt64) {
        lock.lock(); defer { lock.unlock() }
        latest = (phase, done, total)
        let now = DispatchTime.now().uptimeNanoseconds
        if done == total || now &- lastReport >= 250_000_000 { send() }
    }

    private func flush() {
        lock.lock(); defer { lock.unlock() }
        send()
    }

    private func send() {
        guard let latest, lastSent?.phase != latest.phase || lastSent?.done != latest.done else { return }
        lastSent = (latest.phase, latest.done)
        lastReport = DispatchTime.now().uptimeNanoseconds
        emit(.progress(phase: latest.phase, done: latest.done, total: latest.total))
    }
}

func throttledProgress() -> (String, UInt64, UInt64) -> Void {
    let throttle = ProgressThrottle()
    return { throttle.report($0, $1, $2) }
}

func eventCode(for exit: FlashExit) -> String {
    switch exit {
    case .verifyMismatch: return "verify"
    case .cancelledOrShortInput: return "cancelled"
    case .identityMismatch: return FlashRefusal.identity.rawValue
    default: return "io"
    }
}

/// A drive the policy has approved and the tool has unmounted and opened.
struct OpenedDrive {
    var target: FlashTarget
    var facts: FlashDriveFacts
    var fd: Int32
}

/// Unmount, open exclusively and confirm identity for every target (all of it before the first byte is
/// moved). Any failure closes what was opened and ends the run: nothing has been written.
func openTargets(_ targets: [FlashTarget], facts: [FlashDriveFacts], mode: FlashMode) -> [OpenedDrive] {
    var opened: [OpenedDrive] = []
    func abort(_ exit: FlashExit, _ code: String, _ message: String) -> Never {
        opened.forEach { close($0.fd) }
        finish(exit, code: code, message: message)
    }
    emit(.phase("unmount"))
    for target in targets {
        let status = diskutil(FlashProtocol.unmountArguments(mode: mode, device: target.device, forceUnmount: true)).status
        guard status == 0 else { abort(.ioError, "unmount", "could not unmount \(target.device)") }
    }
    for (index, target) in targets.enumerated() {
        let fd = open("/dev/r" + target.device, O_RDWR | O_EXLOCK | O_CLOEXEC)
        guard fd >= 0 else { abort(.ioError, "open", "could not open /dev/r\(target.device) (errno \(errno))") }
        let facts = facts[index]
        guard FlashEngine.confirmOpenedDevice(
            openedRdev: openedRdev(fd), expectedRdev: (facts.bsdMajor, facts.bsdMinor),
            registryIDNow: registryIDNow(target.device, stage: "open"), expectedRegistryID: target.registryID)
        else {
            close(fd)
            abort(.identityMismatch, FlashRefusal.identity.rawValue, "\(target.device) changed while it was being opened")
        }
        opened.append(OpenedDrive(target: target, facts: facts, fd: fd))
    }
    return opened
}

/// Policy for EVERY target before anything is touched; returns each drive's facts in argv order.
func approveTargets(_ requests: [FlashRequest], bootStores: FlashBootStores) -> [FlashDriveFacts] {
    var facts: [FlashDriveFacts] = []
    for request in requests {
        guard let f = readFacts(request.device) else {
            finish(.refused, code: "notFound", message: "\(request.device) is not a disk")
        }
        facts.append(f)
    }
    if let refusal = FlashPolicy.evaluateEvery(
        targets: zip(facts, requests).map { (facts: $0, request: $1) }, bootStores: bootStores,
        seamPermitted: FlashTestingSeam.permitted) {
        let dev = requests[refusal.index].device
        finish(FlashExit(rawValue: refusal.reason.exitCode) ?? .refused, code: refusal.reason.rawValue,
               message: "\(dev) was refused: \(refusal.reason.rawValue)")
    }
    return facts
}

/// Reports the engine's per-target outcomes, ejects, and exits. `ejectEveryTarget` is false in the
/// testing build's `--no-eject`.
func finishCopy(_ outcome: FlashMultiOutcome, opened: [OpenedDrive], eject: Bool, singleWriteTarget: Bool,
                notExpanded: [Int: FlashExpandReason] = [:]) -> Never {
    opened.forEach { close($0.fd) }
    let exit = outcome.exit

    for (index, sink) in outcome.sinks.enumerated() where sink.outcome.exit != .ok {
        emit(.target(dev: opened[index].target.device, state: "failed", code: eventCode(for: sink.outcome.exit),
                     message: sink.outcome.message, wrote: sink.outcome.written))
    }

    // Release every target, the failed ones too.
    var ejectFailed = false
    if eject {
        emit(.phase("eject"))
        for (index, drive) in opened.enumerated() {
            if diskutil(["eject", "/dev/" + drive.target.device]).status != 0, outcome.sinks[index].outcome.exit == .ok {
                ejectFailed = true
            }
        }
    }

    for (index, sink) in outcome.sinks.enumerated() where sink.outcome.exit == .ok {
        let o = sink.outcome
        if singleWriteTarget {
            emit(.result(written: o.written, sha256: o.sha256, verified: o.verified))
        } else {
            emit(.deviceResult(dev: opened[index].target.device, written: o.written, sha256: o.sha256, verified: o.verified))
        }
    }

    // Written and verified, but at least one card was not expanded (WP-I8.4): each says why, and a run that
    // would otherwise be a success becomes exit 10. It outranks a failed eject (the app needs to know the card
    // is not full size) and yields to a partial write (exit 9 already names the failed drives).
    for index in notExpanded.keys.sorted() {
        let r = notExpanded[index]!
        emit(.target(dev: opened[index].target.device, state: "notExpanded", code: r.code, message: r.message,
                     wrote: outcome.sinks[index].outcome.written))
    }
    if exit == .ok, let first = notExpanded.keys.sorted().first, let reason = notExpanded[first] {
        finish(.notExpanded, code: reason.code, message: reason.message + (ejectFailed ? " The drive could not be ejected either." : ""),
               wrote: outcome.sinks.map(\.outcome.written).max() ?? 0)
    }

    switch exit {
    case .ok:
        if ejectFailed {
            finish(.ejectFailed, code: "eject", message: "written and verified, but a drive could not be ejected",
                   wrote: outcome.sinks.map(\.outcome.written).max() ?? 0)
        }
        Darwin.exit(0)
    case .partial:
        let failed = outcome.sinks.filter { $0.outcome.exit != .ok }
        finish(.partial, code: "partial", message: "\(failed.count) of \(outcome.sinks.count) drives failed",
               wrote: failed.map(\.outcome.written).max() ?? 0)
    default:
        let first = outcome.sinks.first { $0.outcome.exit != .ok }?.outcome
        finish(exit, code: exit == .verifyMismatch ? "verify" : "write", message: first?.message ?? "",
               wrote: outcome.sinks.map(\.outcome.written).max() ?? 0)
    }
}

// MARK: - expand (WP-I8.4)

/// The directory this executable lives in (symlinks resolved) and the uid that owns it.
func toolDirectory() -> (path: String, owner: uid_t)? {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size) + 1)
    guard _NSGetExecutablePath(&buffer, &size) == 0, let resolved = realpath(buffer, nil) else { return nil }
    defer { free(resolved) }
    let path = String(cString: resolved)
    var info = stat()
    guard stat(path, &info) == 0, let slash = path.lastIndex(of: "/") else { return nil }
    return (String(path[path.startIndex..<slash]), info.st_uid)
}

/// /dev/disk<N> must be a block device whose minor is the one IOKit gave for the drive.
func blockNodeMatches(device: String, expectedMinor: UInt32) -> Bool {
    guard let path = FlashExpandCommands.blockNode(device: device) else { return false }
    var info = stat()
    guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFBLK else { return false }
    return UInt32(info.st_rdev & 0xffffff) == expectedMinor
}

/// pread through the raw node: aligned buffer, whole blocks, retried on EINTR.
func rawRead(_ fd: Int32, offset: UInt64, count: Int) -> Data? {
    var memory: UnsafeMutableRawPointer?
    guard posix_memalign(&memory, 4096, count) == 0, let buffer = memory else { return nil }
    defer { free(buffer) }
    var done = 0
    while done < count {
        let n = pread(fd, buffer + done, count - done, off_t(offset) + off_t(done))
        if n < 0 { if errno == EINTR { continue }; return nil }
        if n == 0 { return nil }
        done += n
    }
    return Data(bytes: buffer, count: count)
}

func rawWrite(_ fd: Int32, offset: UInt64, data: Data) -> Bool {
    var memory: UnsafeMutableRawPointer?
    guard posix_memalign(&memory, 4096, max(data.count, 1)) == 0, let buffer = memory else { return false }
    defer { free(buffer) }
    data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: data.count)
    var done = 0
    while done < data.count {
        let n = pwrite(fd, buffer + done, data.count - done, off_t(offset) + off_t(done))
        if n < 0 { if errno == EINTR { continue }; return false }
        if n == 0 { return false }
        done += n
    }
    return true
}

/// The drive's raw descriptor, which the expand phase closes and reopens (the helpers cannot open the block
/// node exclusively while it is held). -1 while released.
final class RawHandle {
    var fd: Int32
    init(_ fd: Int32) { self.fd = fd }
}

let dkiocGetBlockCount: UInt = 0x40086419      // _IOR('d', 25, uint64_t)

/// The root partition's slice number when `/dev/disk<N>s<K>` exists, is a block device, reports the planned sector
/// count and starts with the same 4 KiB the card holds at the partition's start (`cardHead`, read while the raw
/// node was still open); nil (offset form) otherwise. Read-only, no O_EXCL, closed before returning.
func verifiedSliceNumber(device: String, plan: FlashExpandPlan, cardHead: Data?) -> Int? {
    guard let path = FlashExpandCommands.sliceNode(device: device, slice: plan.sliceNumber) else { return nil }
    var info = stat()
    guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFBLK else { return nil }
    let fd = open(path, O_RDONLY | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var count: UInt64 = 0
    let sectors: UInt64? = blockSize(of: fd) == 512 && ioctl(fd, dkiocGetBlockCount, &count) == 0 ? count : nil
    let head = rawRead(fd, offset: 0, count: 4096)
    return FlashExpand.sliceNodeMatches(plan: plan, sliceSectors: sectors, sliceHead: head, cardHead: cardHead) ? plan.sliceNumber : nil
}

/// The slice nodes only appear once nothing holds the whole disk open (the kernel re-reads the table when the
/// tool's raw node closes), so this runs AFTER `releaseDevice` and waits a few seconds for the node.
func waitForVerifiedSlice(device: String, plan: FlashExpandPlan, cardHead: Data?, attempts: Int = 24) -> Int? {
    for attempt in 1...max(attempts, 1) {
        if let slice = verifiedSliceNumber(device: device, plan: plan, cardHead: cardHead) { return slice }
        if attempt < attempts { usleep(250_000) }
    }
    return nil
}

/// Grows one verified card. Every reason it may not is a `FlashExpandReason`; nil means "nothing to grow"
/// or "grown", i.e. exit 0 for this drive. `handle.fd` is whatever descriptor is open when this returns.
func expandDrive(_ drive: OpenedDrive, handle: RawHandle, imageBytes: UInt64, helpers: FlashExpandHelperPaths,
                 progress: @escaping (String, Double) -> Void) -> FlashExpandReason? {
    guard let block = blockSize(of: handle.fd) else { return .blockSize }
    guard blockNodeMatches(device: drive.target.device, expectedMinor: drive.facts.bsdMinor) else { return .blockNode }
    let deviceBytes = drive.facts.sizeBytes
    let device = drive.target.device
    let card = LuskoFlashAlignedSource(length: deviceBytes, blockSize: block) { rawRead(handle.fd, offset: $0, count: $1) }

    let plan: FlashExpandPlan
    switch FlashExpand.decide(written: card, imageBytes: imageBytes, deviceBytes: deviceBytes, deviceBlockSize: block) {
    case .skip(let reason): return reason
    case .nothingToGrow: return nil
    case .grow(let found): plan = found
    }

    // The pre-grow check prefers the partition's own slice node (see FlashExpandCommands.fsckBefore) but only once
    // that node is proven to be the root partition. What the card holds at the partition start is read now, while
    // the raw node is open; the slice node itself is checked in `checkBefore`, after the raw node was released.
    let cardHead = card.read(at: plan.startByte, count: 4096)
    guard FlashExpandCommands.fsckBefore(device: device, offset: plan.startByte) != nil,
          let fsckAfterArgs = FlashExpandCommands.fsckAfter(device: device, offset: plan.startByte),
          let resizeArgs = FlashExpandCommands.resize(device: device, offset: plan.startByte, blocks: plan.toBlocks)
    else { return .blockNode }

    func identityHolds(_ fd: Int32) -> Bool {
        FlashEngine.confirmOpenedDevice(
            openedRdev: openedRdev(fd), expectedRdev: (drive.facts.bsdMajor, drive.facts.bsdMinor),
            registryIDNow: registryIDNow(device, stage: "expand"), expectedRegistryID: drive.target.registryID)
    }

    /// Testing builds only: relay a helper's own output to stderr (the device tests read it when a case fails).
    func relay(_ data: Data) {
        #if LUSKO_FLASH_TESTING
        if getenv("LUSKO_FLASH_TEST_HELPER_LOG") != nil { FileHandle.standardError.write(data) }
        #endif
    }

    func fsck(_ arguments: [String], phase: String) -> Int32? {
        var parser = FlashFsckProgress()
        return FlashHelperProcess.runRetryingWhileBusy(executable: helpers.e2fsck, arguments: arguments, stop: { cancelRequested != 0 }) { data in
            relay(data)
            if let text = String(data: data, encoding: .utf8), let fraction = parser.feed(text) { progress(phase, fraction) }
        }
    }

    var effects = FlashExpand.Effects(
        identityStillTheSame: { identityHolds(handle.fd) },
        cancelled: { cancelRequested != 0 },
        releaseDevice: { if handle.fd >= 0 { close(handle.fd); handle.fd = -1 } },
        reacquireDevice: {
            guard handle.fd < 0 else { return nil }
            // Right after a helper closed the block node, DiskArbitration may be probing the disk: an exclusive
            // open then fails with EBUSY for a moment. Nothing has been written by this open, so wait and retry.
            var fd = open("/dev/r" + device, O_RDWR | O_EXLOCK | O_CLOEXEC)
            var attempts = 1
            while fd < 0, errno == EBUSY, attempts < 60 {
                usleep(250_000)
                fd = open("/dev/r" + device, O_RDWR | O_EXLOCK | O_CLOEXEC)
                attempts += 1
            }
            guard fd >= 0 else { relay(Data("reopen /dev/r\(device) failed: errno \(errno)\n".utf8)); return .reopen }
            guard identityHolds(fd) else { close(fd); return .identity }
            handle.fd = fd
            return nil
        },
        checkBefore: {
            let slice = waitForVerifiedSlice(device: device, plan: plan, cardHead: cardHead)
            relay(Data("fsck before: \(slice.map { "slice s\($0)" } ?? "offset form (no verified slice node)")\n".utf8))
            guard let args = FlashExpandCommands.fsckBefore(device: device, offset: plan.startByte, verifiedSlice: slice) else { return nil }
            return fsck(args, phase: "expand-fsck")
        },
        writeTable: { writes in writes.allSatisfy { rawWrite(handle.fd, offset: $0.offset, data: $0.data) } },
        synchronize: { synchronizeDevice(handle.fd) },
        tableReadsBack: { FlashExpand.tableMatches(plan: $0, card: card) },
        resize: { _ in
            var parser = LuskoFlashResizeProgress()
            return FlashHelperProcess.runRetryingWhileBusy(executable: helpers.resize2fs, arguments: resizeArgs) { data in
                relay(data)
                if let text = String(data: data, encoding: .utf8), let fraction = parser.feed(text) { progress("expand-resize", fraction) }
            }
        },
        checkAfter: { fsck(fsckAfterArgs, phase: "expand-check") },
        phase: { emit(.phase($0)) })
    #if LUSKO_FLASH_TESTING
    // Simulates the tool being killed right after the table reached the card (device test expand-table-before-fs).
    if getenv("LUSKO_FLASH_TEST_EXPAND_STOP").map({ String(cString: $0) }) == "afterTable" {
        effects.afterTableSynced = { Darwin._exit(97) }
    }
    // Raises SIGTERM once the first filesystem check is done: the cancel must be honoured before the table is touched.
    if getenv("LUSKO_FLASH_TEST_EXPAND_STOP").map({ String(cString: $0) }) == "selfTermBeforeTable" {
        let check = effects.checkBefore
        effects.checkBefore = { let status = check(); raise(SIGTERM); return status }
    }
    #endif
    return outcomeReason(FlashExpand.run(plan: plan, effects: effects))
}

func outcomeReason(_ outcome: FlashExpand.Outcome) -> FlashExpandReason? {
    if case .notExpanded(let reason) = outcome { return reason }
    return nil
}

/// Expands every target that was written and verified. Returns the drives (by index) that were not expanded.
func expandWrittenTargets(_ args: FlashWriteArgs, opened: inout [OpenedDrive], outcome: FlashMultiOutcome) -> [Int: FlashExpandReason] {
    var failures: [Int: FlashExpandReason] = [:]
    let candidates = outcome.sinks.indices.filter { outcome.sinks[$0].outcome.exit == .ok }
    guard !candidates.isEmpty else { return failures }
    emit(.phase("expand"))

    // The helpers are checked once, before anything on any card changes.
    var helpers: FlashExpandHelperPaths?
    var helperProblem = FlashExpandReason.helperMissing
    if let tool = toolDirectory() {
        switch FlashExpandHelpers.resolve(toolDirectory: tool.path, pins: FlashE2fsPins.sha256, trustedOwner: tool.owner) {
        case .success(let found): helpers = found
        case .failure(let reason): helperProblem = reason
        }
    }
    let progress = throttledProgress()
    for index in candidates {
        guard outcome.sinks[index].outcome.verified, args.verify else { failures[index] = .unverified; continue }
        guard let helpers else { failures[index] = helperProblem; continue }
        let handle = RawHandle(opened[index].fd)
        let reason = expandDrive(opened[index], handle: handle, imageBytes: args.size, helpers: helpers, progress: { phase, fraction in
            progress(phase, UInt64(min(max(fraction, 0), 1) * 1000), 1000)
        })
        opened[index].fd = handle.fd     // finishCopy closes whatever is open now (-1 if nothing)
        if let reason { failures[index] = reason }
    }
    return failures
}

// MARK: - write

func runWrite(_ args: FlashWriteArgs) -> Never {
    installSignalHandlers()

    emit(.phase("validate"))
    guard let bootStores = readBootStores() else {
        finish(.refused, code: FlashRefusal.boot.rawValue, message: "could not determine which disks the system runs from")
    }
    // Policy: all of it, for every target, before anything is touched.
    let facts = approveTargets(args.requests, bootStores: bootStores)
    if cancelRequested != 0 { finish(.cancelledOrShortInput, code: "cancelled", message: "cancelled before the drive was touched") }

    var opened = openTargets(args.targets, facts: facts, mode: .write)
    var block = 0
    for drive in opened {
        guard let b = blockSize(of: drive.fd) else {
            opened.forEach { close($0.fd) }
            finish(.ioError, code: "blocksize", message: "could not read the device block size of \(drive.target.device)")
        }
        block = max(block, b)
    }
    guard (1 << 20) % block == 0 else {
        opened.forEach { close($0.fd) }
        finish(.ioError, code: "blocksize", message: "unsupported device block size")
    }

    let config = FlashEngineConfig(size: args.size, expectedSHA256: args.sha256, verify: args.verify, blockSize: block)
    var io = FlashIO.system
    io.synchronize = { synchronizeDevice($0) }
    let outcome = FlashEngine.run(
        source: 0, sinks: opened.map { FlashSink(fd: $0.fd, label: $0.target.device) }, config: config, io: io,
        cancelled: { cancelRequested != 0 },
        phase: { emit(.phase($0)) },
        progress: throttledProgress())

    var eject = true
    #if LUSKO_FLASH_TESTING
    if args.noEject { eject = false }
    #endif
    let notExpanded = args.expand ? expandWrittenTargets(args, opened: &opened, outcome: outcome) : [:]
    finishCopy(outcome, opened: opened, eject: eject, singleWriteTarget: args.targets.count == 1, notExpanded: notExpanded)
}

// MARK: - clone

func runClone(_ args: FlashCloneArgs) -> Never {
    installSignalHandlers()

    emit(.phase("validate"))
    guard let bootStores = readBootStores() else {
        finish(.refused, code: FlashRefusal.boot.rawValue, message: "could not determine which disks the system runs from")
    }
    guard let sourceFacts = readFacts(args.source.device) else {
        finish(.refused, code: "notFound", message: "\(args.source.device) is not a disk")
    }
    if case .refuse(let reason) = FlashPolicy.evaluateRead(facts: sourceFacts, bootStores: bootStores,
                                                           request: args.readRequest, seamPermitted: FlashTestingSeam.permitted) {
        finish(FlashExit(rawValue: reason.exitCode) ?? .refused, code: reason.rawValue,
               message: "\(args.source.device) was refused as a source: \(reason.rawValue)")
    }
    let facts = approveTargets(args.requests, bootStores: bootStores)
    if cancelRequested != 0 { finish(.cancelledOrShortInput, code: "cancelled", message: "cancelled before the drives were touched") }

    // The source is released without force (it is the drive being preserved), then opened read-only.
    emit(.phase("unmount"))
    guard diskutil(FlashProtocol.unmountArguments(mode: .read, device: args.source.device, forceUnmount: false)).status == 0 else {
        finish(.ioError, code: "busy", message: "\(args.source.device) is in use and could not be unmounted")
    }
    let sourceFD = open("/dev/r" + args.source.device, O_RDONLY | O_EXLOCK | O_CLOEXEC)
    guard sourceFD >= 0 else {
        finish(.ioError, code: "open", message: "could not open /dev/r\(args.source.device) (errno \(errno))")
    }
    guard FlashEngine.confirmOpenedDevice(
        openedRdev: openedRdev(sourceFD), expectedRdev: (sourceFacts.bsdMajor, sourceFacts.bsdMinor),
        registryIDNow: registryIDNow(args.source.device, stage: "open"), expectedRegistryID: args.source.registryID)
    else {
        close(sourceFD)
        finish(.identityMismatch, code: FlashRefusal.identity.rawValue, message: "the source drive changed while it was being opened")
    }

    let opened = openTargets(args.targets, facts: facts, mode: .clone)
    var block = blockSize(of: sourceFD) ?? 0
    for drive in opened { block = max(block, blockSize(of: drive.fd) ?? 0) }
    guard block > 0, (1 << 20) % block == 0 else {
        close(sourceFD); opened.forEach { close($0.fd) }
        finish(.ioError, code: "blocksize", message: "could not read the device block size")
    }

    let config = FlashEngineConfig(size: args.source.mediaBytes, expectedSHA256: nil, verify: args.verify, blockSize: block)
    var io = FlashIO.system
    io.synchronize = { synchronizeDevice($0) }
    let outcome = FlashEngine.run(
        source: sourceFD, sinks: opened.map { FlashSink(fd: $0.fd, label: $0.target.device) }, config: config, io: io,
        cancelled: { cancelRequested != 0 },
        sourceStillTheSame: { registryIDNow(args.source.device, stage: "read") == args.source.registryID },
        phase: { emit(.phase($0)) },
        progress: throttledProgress())
    close(sourceFD)

    var eject = true
    #if LUSKO_FLASH_TESTING
    if args.noEject { eject = false }
    #endif
    finishCopy(outcome, opened: opened, eject: eject, singleWriteTarget: false)
}

// MARK: - read

func runRead(_ args: FlashReadArgs) -> Never {
    eventFD = 2  // stdout carries the drive's bytes
    installSignalHandlers()

    emit(.phase("validate"))
    guard let facts = readFacts(args.source.device) else {
        finish(.refused, code: "notFound", message: "\(args.source.device) is not a disk")
    }
    guard let bootStores = readBootStores() else {
        finish(.refused, code: FlashRefusal.boot.rawValue, message: "could not determine which disks the system runs from")
    }
    switch FlashPolicy.evaluateRead(facts: facts, bootStores: bootStores, request: args.request,
                                    seamPermitted: FlashTestingSeam.permitted) {
    case .allow: break
    case .refuse(let reason):
        finish(FlashExit(rawValue: reason.exitCode) ?? .refused, code: reason.rawValue,
               message: "\(args.source.device) was refused: \(reason.rawValue)")
    }
    if cancelRequested != 0 { finish(.cancelledOrShortInput, code: "cancelled", message: "cancelled before the drive was touched") }

    // Unmount WITHOUT force unless the user asked; a busy drive is reported, not forced.
    emit(.phase("unmount"))
    let unmount = FlashProtocol.unmountArguments(mode: .read, device: args.source.device, forceUnmount: args.forceUnmount)
    guard diskutil(unmount).status == 0 else {
        finish(.ioError, code: args.forceUnmount ? "unmount" : "busy",
               message: "\(args.source.device) is in use and could not be unmounted")
    }
    // Read-only: a locked SD card must back up too.
    let fd = open("/dev/r" + args.source.device, O_RDONLY | O_EXLOCK | O_CLOEXEC)
    guard fd >= 0 else {
        finish(.ioError, code: "open", message: "could not open /dev/r\(args.source.device) (errno \(errno))")
    }
    guard FlashEngine.confirmOpenedDevice(
        openedRdev: openedRdev(fd), expectedRdev: (facts.bsdMajor, facts.bsdMinor),
        registryIDNow: registryIDNow(args.source.device, stage: "open"), expectedRegistryID: args.source.registryID)
    else {
        close(fd)
        finish(.identityMismatch, code: FlashRefusal.identity.rawValue, message: "the drive changed while it was being opened")
    }
    guard let block = blockSize(of: fd) else {
        close(fd)
        finish(.ioError, code: "blocksize", message: "could not read the device block size")
    }

    let config = FlashReadConfig(size: facts.sizeBytes, blockSize: block, hashOnly: args.hashOnly)
    let outcome = FlashEngine.read(
        source: fd, output: 1, config: config, io: .system,
        cancelled: { cancelRequested != 0 },
        deviceStillTheSame: { registryIDNow(args.source.device, stage: "read") == args.source.registryID },
        phase: { emit(.phase($0)) },
        progress: throttledProgress())
    close(fd)
    guard outcome.exit == .ok else {
        finish(outcome.exit, code: eventCode(for: outcome.exit), message: outcome.message)
    }
    if !args.hashOnly { close(1) }  // the app sees end-of-data before the result line
    emit(.readResult(bytes: outcome.bytes, sha256: outcome.sha256))
    Darwin.exit(0)
}

// MARK: - entry

#if LUSKO_FLASH_TESTING
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "facts" { runFacts(CommandLine.arguments[2]) }
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "expand-argv" {
    runExpandArgv(CommandLine.arguments[2], CommandLine.arguments[3], CommandLine.arguments[4])
}
#endif

switch FlashProtocol.parse(argv: CommandLine.arguments) {
case .protocolVersion:
    print(FlashProtocol.version)
case .askpass:
    runAskpass()
case .write(let args):
    #if !LUSKO_FLASH_TESTING
    if args.noEject { finish(.usage, code: "usage", message: "--no-eject is not available") }
    #endif
    runWrite(args)
case .clone(let args):
    #if !LUSKO_FLASH_TESTING
    if args.noEject { finish(.usage, code: "usage", message: "--no-eject is not available") }
    #endif
    runClone(args)
case .read(let args):
    runRead(args)
case .usage(let message):
    FileHandle.standardError.write(Data("lusko-flash: \(message)\n".utf8))
    Darwin.exit(FlashExit.usage.rawValue)
}
