// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.2 (docs/plans/LUSKO_FLASH_SHRINK_DESIGN.md §3, §4 last paragraph, §5). The unprivileged runner
// that shrinks (or expands) an ext2/3/4 root partition INSIDE AN IMAGE FILE: extract the root to its own
// file, repair it, resize it with the pinned resize2fs, compose a new image, rewrite the table, verify,
// and only then rename the result into place.
//
// What it will never do (each is a named test and a named mutation):
//  - touch the input image (it is read-only here; the output is a different file, written under a
//    private work directory and renamed at the very end);
//  - touch a device, or run with privileges (it only opens files the user can already read and write);
//  - run resize2fs on the image with `?offset=`: resize2fs truncates a regular file to its own size and
//    ignores the offset (design H1), so it only ever sees the extracted root, at offset 0;
//  - leave a partially resized or partially written output behind, on failure or on cancel.

import Foundation

/// The two pinned helpers (Contents/Helpers/e2fs/{e2fsck,resize2fs}).
struct LuskoFlashE2fsHelpers: Equatable {
    var e2fsck: URL
    var resize2fs: URL
}

/// A file as a `LuskoFlashByteSource`.
final class LuskoFlashFileSource: LuskoFlashByteSource {
    private let fd: Int32
    let length: UInt64

    init?(url: URL) {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size >= 0 else { close(descriptor); return nil }
        fd = descriptor
        length = UInt64(info.st_size)
    }

    deinit { close(fd) }

    func read(at offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= length, UInt64(count) <= length - offset else { return nil }
        var data = Data(count: count)
        var done = 0
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            while done < count {
                let n = pread(fd, raw.baseAddress!.advanced(by: done), count - done, off_t(offset) + off_t(done))
                if n < 0 { if errno == EINTR { continue }; return false }
                if n == 0 { return false }
                done += n
            }
            return true
        }
        return ok ? data : nil
    }
}

enum LuskoFlashShrinkFailure: Equatable {
    case spaceLow(neededBytes: UInt64)
    case outputIsInput
    case cannotRead(String)
    case helperMissing(String)
    /// The pre-resize repair (`e2fsck -f -y`) exited with this status; anything but 0 or 1 aborts.
    case fsck(exit: Int32)
    case minimumSizeUnreadable
    case resize(exit: Int32)
    /// resize2fs left a file that is not exactly target * block size (the H1 truncation trap).
    case resizedSizeWrong(expected: UInt64, actual: UInt64)
    /// `e2fsck -fn` on the resized filesystem did not exit 0.
    case postCheck(exit: Int32)
    case imageSizeWrong(expected: UInt64, actual: UInt64)
    case verify(String)
    case notLarger
    case io(String)
}

struct LuskoFlashShrinkReport: Equatable {
    var inputBytes: UInt64
    var outputBytes: UInt64
    var blockSize: UInt64
    var blocksBefore: UInt64
    var blocksAfter: UInt64
    /// `e2fsck -f -y` exited 1: it FIXED something in the extracted copy of the root filesystem (a journal
    /// replay can exit 0, but orphan clean-up, bitmap and count repairs exit 1). Repairs can drop data
    /// that was already damaged, so the caller shows this; the raw input is never touched either way.
    var repaired = false
}

enum LuskoFlashShrinkOutcome {
    case shrunk(LuskoFlashShrinkReport)
    /// Shrink: the filesystem is already near its minimum, the output was NOT created, use the input.
    case alreadyMinimal
    case refused(LuskoFlashShrinkRefusal)
    case failed(LuskoFlashShrinkFailure)
    case cancelled
}

struct LuskoFlashShrinkOptions {
    /// "Extra free space after shrink", 0...4096 MiB.
    var extraFreeMiB = LuskoFlashShrinkMath.defaultExtraFreeMiB
}

/// phase, overall fraction 0...1, optional human-readable detail
typealias LuskoFlashShrinkProgressHandler = (LuskoFlashShrinkPhase, Double, String?) -> Void

final class LuskoFlashShrinkSession {
    private let helpers: LuskoFlashE2fsHelpers
    private let freeSpace: (URL) -> UInt64?
    private let lock = NSLock()
    private var cancelRequested = false
    private var running: Process?

    /// `freeSpace` is injectable so the preflight can be exercised without filling a disk.
    init(helpers: LuskoFlashE2fsHelpers, freeSpace: @escaping (URL) -> UInt64? = LuskoFlashShrinkSession.volumeFreeBytes) {
        self.helpers = helpers
        self.freeSpace = freeSpace
    }

    static func volumeFreeBytes(at url: URL) -> UInt64? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        return UInt64(info.f_bavail) * UInt64(info.f_bsize)
    }

    /// Stops the running helper and discards all work files; the input and any earlier output stay untouched.
    func cancel() {
        lock.lock()
        cancelRequested = true
        let process = running
        lock.unlock()
        process?.terminate()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelRequested
    }

    // MARK: - Public operations

    func shrink(input: URL, output: URL, options: LuskoFlashShrinkOptions = LuskoFlashShrinkOptions(),
                progress: LuskoFlashShrinkProgressHandler? = nil) -> LuskoFlashShrinkOutcome {
        perform(mode: .shrink(options), input: input, output: output, progress: progress)
    }

    /// "Expand existing .img to N bytes": the same machinery in reverse, on files.
    func expand(input: URL, output: URL, toBytes: UInt64, progress: LuskoFlashShrinkProgressHandler? = nil) -> LuskoFlashShrinkOutcome {
        perform(mode: .expand(toBytes), input: input, output: output, progress: progress)
    }

    private enum Mode {
        case shrink(LuskoFlashShrinkOptions)
        case expand(UInt64)
    }

    // MARK: - The run

    private func perform(mode: Mode, input: URL, output: URL, progress: LuskoFlashShrinkProgressHandler?) -> LuskoFlashShrinkOutcome {
        lock.lock(); cancelRequested = false; lock.unlock()
        let fm = FileManager.default
        let report: (LuskoFlashShrinkPhase, Double, String?) -> Void = { phase, fraction, detail in
            progress?(phase, LuskoFlashShrinkProgress.overall(phase: phase, fraction: fraction, includesReadDisk: false), detail)
        }

        guard fm.isExecutableFile(atPath: helpers.e2fsck.path) else { return .failed(.helperMissing("e2fsck")) }
        guard fm.isExecutableFile(atPath: helpers.resize2fs.path) else { return .failed(.helperMissing("resize2fs")) }
        if Self.sameFile(input, output) { return .failed(.outputIsInput) }
        guard let source = LuskoFlashFileSource(url: input) else { return .failed(.cannotRead(input.path)) }

        let candidate: LuskoFlashShrinkCandidate
        switch LuskoFlashShrinkAssess.assess(source: source) {
        case .refused(let refusal): return .refused(refusal)
        case .candidate(let found): candidate = found
        }

        let outputDirectory = output.deletingLastPathComponent()
        let work = outputDirectory.appendingPathComponent(".mixer-shrink-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: work, withIntermediateDirectories: false) } catch { return .failed(.io("cannot create a work directory next to the output: \(error.localizedDescription)")) }
        let rootFile = work.appendingPathComponent("root.ext4")
        let partial = work.appendingPathComponent("out.img.partial")

        func finish(_ outcome: LuskoFlashShrinkOutcome) -> LuskoFlashShrinkOutcome {
            try? fm.removeItem(at: work)
            return outcome
        }
        func cancelled() -> Bool { isCancelled }

        // Room for the extracted root and the output, measured on what is really allocated.
        let allocatedRoot = Self.allocatedBytes(of: input, from: candidate.startByte, length: candidate.partitionBytes)
        if case .shrink = mode {
            let estimate = min(allocatedRoot, candidate.partitionBytes)
            guard let free = freeSpace(outputDirectory), LuskoFlashSpace.decideAfterRaw(freeBytes: free, allocatedRootBytes: allocatedRoot, estimatedTargetBytes: estimate) else {
                return finish(.failed(.spaceLow(neededBytes: allocatedRoot + estimate + LuskoFlashSpace.afterRawReserve)))
            }
        }

        // 1. Extract the root partition to its own file (holes stay holes).
        report(.extract, 0, nil)
        switch Self.copyRegion(from: input, offset: candidate.startByte, to: rootFile, toOffset: 0, length: candidate.partitionBytes, cancelled: cancelled, progress: { done in
            report(.extract, Double(done) / Double(max(candidate.partitionBytes, 1)), nil)
        }) {
        case .failure(let error): return finish(cancelled() ? .cancelled : .failed(.io(error.message)))
        case .success: break
        }
        // Trailing zero chunks are holes and were never written: give the file its full length.
        if let failure = Self.setLength(rootFile, candidate.partitionBytes) { return finish(.failed(failure)) }
        if cancelled() { return finish(.cancelled) }

        // 2. Repair: resize2fs refuses a filesystem that needs recovery, and `-f` forces the check.
        report(.fsck, 0, nil)
        let fixExit = runHelper(helpers.e2fsck, ["-f", "-y", "-C", "1", rootFile.path]) { text in
            for line in text.split(separator: "\n") {
                if let p = LuskoFlashShrinkProgress.parseFsckLine(String(line)) {
                    report(.fsck, LuskoFlashShrinkProgress.fsckFraction(pass: p.pass, current: p.current, total: p.max), nil)
                }
            }
        }
        if cancelled() { return finish(.cancelled) }
        guard let fixCode = fixExit.exit, fixCode == 0 || fixCode == 1 else { return finish(.failed(.fsck(exit: fixExit.exit ?? -1))) }
        let repaired = fixCode == 1

        // 3. The target size.
        let layout: LuskoFlashShrinkLayout
        let blocksBefore = candidate.ext.blocksCount
        switch mode {
        case .shrink(let options):
            let probe = runHelper(helpers.resize2fs, ["-P", rootFile.path], nil)
            if cancelled() { return finish(.cancelled) }
            guard let minBlocks = Self.parseMinimumBlocks(probe.output) else { return finish(.failed(.minimumSizeUnreadable)) }
            guard let planned = LuskoFlashShrinkMath.layout(candidate: candidate, minBlocks: minBlocks, extraFreeMiB: options.extraFreeMiB) else { return finish(.alreadyMinimal) }
            layout = planned
        case .expand(let toBytes):
            guard let planned = LuskoFlashShrinkMath.expandLayout(candidate: candidate, toBytes: toBytes) else { return finish(.failed(.notLarger)) }
            layout = planned
        }

        // 4. Resize the EXTRACTED file at offset 0 (H1: never the image with ?offset).
        report(.resize, 0, nil)
        var resizeProgress = LuskoFlashResizeProgress()
        let resized = runHelper(helpers.resize2fs, ["-p", rootFile.path, String(layout.targetBlocks)]) { text in
            if let fraction = resizeProgress.feed(text) { report(.resize, fraction, nil) }
        }
        if cancelled() { return finish(.cancelled) }
        guard let resizeCode = resized.exit, resizeCode == 0 else { return finish(.failed(.resize(exit: resized.exit ?? -1))) }
        let expectedFsBytes = layout.targetBlocks * candidate.ext.blockSize
        let actualFsBytes = Self.fileSize(rootFile)
        guard actualFsBytes == expectedFsBytes else { return finish(.failed(.resizedSizeWrong(expected: expectedFsBytes, actual: actualFsBytes ?? 0))) }

        // 5. The resized filesystem must be clean before it goes anywhere.
        report(.postCheck, 0, nil)
        let post = runHelper(helpers.e2fsck, ["-f", "-n", "-C", "1", rootFile.path]) { text in
            for line in text.split(separator: "\n") {
                if let p = LuskoFlashShrinkProgress.parseFsckLine(String(line)) {
                    report(.postCheck, LuskoFlashShrinkProgress.fsckFraction(pass: p.pass, current: p.current, total: p.max), nil)
                }
            }
        }
        if cancelled() { return finish(.cancelled) }
        guard post.exit == 0 else { return finish(.failed(.postCheck(exit: post.exit ?? -1))) }

        // 6. Compose: the head of the input, the resized root, then the rewritten table.
        report(.compose, 0, nil)
        let headBytes = candidate.startByte
        let total = headBytes + expectedFsBytes
        func composeProgress(_ done: UInt64) { report(.compose, Double(done) / Double(max(total, 1)), nil) }
        switch Self.copyRegion(from: input, offset: 0, to: partial, toOffset: 0, length: headBytes, cancelled: cancelled, progress: { composeProgress($0) }) {
        case .failure(let error): return finish(cancelled() ? .cancelled : .failed(.io(error.message)))
        case .success: break
        }
        switch Self.copyRegion(from: rootFile, offset: 0, to: partial, toOffset: headBytes, length: expectedFsBytes, cancelled: cancelled, progress: { composeProgress(headBytes + $0) }) {
        case .failure(let error): return finish(cancelled() ? .cancelled : .failed(.io(error.message)))
        case .success: break
        }
        if cancelled() { return finish(.cancelled) }
        if let failure = Self.writeTable(to: partial, writes: LuskoFlashShrinkMath.tableWrites(candidate: candidate, layout: layout), finalSize: layout.imageBytes) {
            return finish(.failed(failure))
        }
        guard Self.fileSize(partial) == layout.imageBytes else { return finish(.failed(.imageSizeWrong(expected: layout.imageBytes, actual: Self.fileSize(partial) ?? 0))) }

        // 7. Verify the artifact before it is allowed to become the output.
        report(.verify, 0, nil)
        if let failure = verify(partial: partial, input: source, candidate: candidate, layout: layout) { return finish(.failed(failure)) }
        if cancelled() { return finish(.cancelled) }
        report(.verify, 1, nil)

        // 8. Atomic publish. The work directory sits next to the output (same volume), and a rename either
        // happens entirely or not at all, replacing any earlier output in one step.
        if rename(partial.path, output.path) != 0 { return finish(.failed(.io("cannot move the result into place (errno \(errno))"))) }
        let outcome = LuskoFlashShrinkReport(inputBytes: source.length, outputBytes: layout.imageBytes, blockSize: candidate.ext.blockSize,
                                             blocksBefore: blocksBefore, blocksAfter: layout.targetBlocks, repaired: repaired)
        return finish(.shrunk(outcome))
    }

    // MARK: - Verification

    private func verify(partial: URL, input: LuskoFlashByteSource, candidate: LuskoFlashShrinkCandidate, layout: LuskoFlashShrinkLayout) -> LuskoFlashShrinkFailure? {
        guard let out = LuskoFlashFileSource(url: partial) else { return .verify("the composed image cannot be reopened") }
        // The table must read back as the plan says, on the same partition, with identities unchanged.
        guard case .candidate(let found) = LuskoFlashShrinkAssess.assess(source: out) else { return .verify("the composed image's partition table does not parse") }
        guard found.startLBA == candidate.startLBA, found.sectors == layout.newRootSectors, found.entryIndex == candidate.entryIndex,
              found.ext.blocksCount == layout.targetBlocks else {
            return .verify("the composed table describes the wrong partition (start \(found.startLBA), sectors \(found.sectors), blocks \(found.ext.blocksCount))")
        }
        switch (candidate.table, found.table) {
        case (.mbr(let before), .mbr(let after)):
            guard before.diskSignature == after.diskSignature else { return .verify("the MBR disk signature changed") }
        case (.gpt(let before, _), .gpt(let after, _)):
            guard before.diskGUID == after.diskGUID, before.entries.map(\.uniqueGUID) == after.entries.map(\.uniqueGUID) else { return .verify("a GPT GUID changed") }
        default:
            return .verify("the table type changed")
        }
        // Everything before the root, except the table sectors, is byte-identical to the input.
        let tableSectors: UInt64
        switch candidate.table {
        case .gpt(let gpt, _): tableSectors = 2 + gpt.entriesSectors
        default: tableSectors = 1
        }
        let skip = tableSectors * UInt64(candidate.sectorSize)
        var offset = skip
        let chunk = 1 << 20
        while offset < candidate.startByte {
            let count = Int(min(UInt64(chunk), candidate.startByte - offset))
            guard let a = input.read(at: offset, count: count), let b = out.read(at: offset, count: count) else { return .verify("cannot compare the head of the image") }
            if a != b { return .verify("the bytes before the root partition changed (near byte \(offset))") }
            offset += UInt64(count)
        }
        // The filesystem inside the composed image must be clean.
        let check = runHelper(helpers.e2fsck, ["-f", "-n", "\(partial.path)?offset=\(candidate.startByte)"], nil)
        if check.exit != 0 { return .verify("e2fsck -fn on the composed image exited \(check.exit ?? -1)") }
        return nil
    }

    // MARK: - Helpers

    private func runHelper(_ executable: URL, _ arguments: [String], _ onOutput: ((String) -> Void)?) -> (exit: Int32?, output: String) {
        lock.lock()
        if cancelRequested { lock.unlock(); return (nil, "") }
        let process = Process()
        running = process
        lock.unlock()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["LANG": "C"]
        process.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let collected = NSMutableData()
        let collectLock = NSLock()
        let outputLock = NSLock()
        let consume: (Data) -> Void = { data in
            guard !data.isEmpty else { return }
            collectLock.lock(); collected.append(data); collectLock.unlock()
            if let onOutput, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                outputLock.lock(); onOutput(text); outputLock.unlock()  // stdout and stderr arrive on different queues
            }
        }
        outPipe.fileHandleForReading.readabilityHandler = { consume($0.availableData) }
        errPipe.fileHandleForReading.readabilityHandler = { consume($0.availableData) }
        defer {
            lock.lock(); running = nil; lock.unlock()
        }
        do { try process.run() } catch { return (nil, "") }
        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        consume(outPipe.fileHandleForReading.readDataToEndOfFile())
        consume(errPipe.fileHandleForReading.readDataToEndOfFile())
        let status: Int32 = process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
        collectLock.lock(); defer { collectLock.unlock() }
        return (status, String(data: collected as Data, encoding: .utf8) ?? "")
    }

    static func parseMinimumBlocks(_ output: String) -> UInt64? {
        for line in output.split(separator: "\n") where line.hasPrefix("Estimated minimum size of the filesystem:") {
            return UInt64(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "")
        }
        return nil
    }

    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL.path == b.standardizedFileURL.path { return true }
        var sa = stat(), sb = stat()
        guard stat(a.path, &sa) == 0, stat(b.path, &sb) == 0 else { return false }
        return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino
    }

    static func fileSize(_ url: URL) -> UInt64? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_size >= 0 else { return nil }
        return UInt64(info.st_size)
    }

    /// Bytes of `url` in [from, from + length) that are really allocated (SEEK_DATA / SEEK_HOLE).
    /// Falls back to `length` when the filesystem cannot tell.
    static func allocatedBytes(of url: URL, from: UInt64, length: UInt64) -> UInt64 {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return length }
        defer { close(fd) }
        let end = off_t(from + length)
        var cursor = off_t(from)
        var total: UInt64 = 0
        while cursor < end {
            let data = lseek(fd, cursor, SEEK_DATA)
            if data < 0 { if errno == ENXIO { break }; return length }
            if data >= end { break }
            let hole = lseek(fd, data, SEEK_HOLE)
            if hole < 0 { return length }
            let stop = min(hole, end)
            total += UInt64(stop - data)
            cursor = stop
        }
        return total
    }

    struct CopyError: Error { var message: String }

    /// Copies [offset, offset + length) of `source` to `destination` at `toOffset`, 1 MiB at a time, never
    /// writing an all-zero chunk (it stays a hole in the sparse destination). The destination is created
    /// if it is not there; it is NOT truncated, so the caller owns its final size.
    static func copyRegion(from source: URL, offset: UInt64, to destination: URL, toOffset: UInt64, length: UInt64,
                           cancelled: () -> Bool, progress: (UInt64) -> Void) -> Result<Void, CopyError> {
        let inFD = open(source.path, O_RDONLY)
        guard inFD >= 0 else { return .failure(CopyError(message: "cannot open \(source.lastPathComponent)")) }
        defer { close(inFD) }
        let outFD = open(destination.path, O_WRONLY | O_CREAT, 0o600)
        guard outFD >= 0 else { return .failure(CopyError(message: "cannot create \(destination.lastPathComponent)")) }
        defer { close(outFD) }
        let chunk = 1 << 20
        var buffer = [UInt8](repeating: 0, count: chunk)
        var done: UInt64 = 0
        while done < length {
            if cancelled() { return .failure(CopyError(message: "cancelled")) }
            let want = Int(min(UInt64(chunk), length - done))
            var got = 0
            while got < want {
                let n = buffer.withUnsafeMutableBytes { pread(inFD, $0.baseAddress!.advanced(by: got), want - got, off_t(offset + done) + off_t(got)) }
                if n < 0 { if errno == EINTR { continue }; return .failure(CopyError(message: "read failed (errno \(errno))")) }
                if n == 0 { return .failure(CopyError(message: "the input ended \(want - got) bytes early")) }
                got += n
            }
            let allZero = buffer.withUnsafeBytes { raw -> Bool in
                let words = raw.bindMemory(to: UInt64.self)
                for index in 0..<(want / 8) where words[index] != 0 { return false }
                for index in (want / 8 * 8)..<want where raw[index] != 0 { return false }
                return true
            }
            if !allZero {
                var written = 0
                while written < want {
                    let n = buffer.withUnsafeBytes { pwrite(outFD, $0.baseAddress!.advanced(by: written), want - written, off_t(toOffset + done) + off_t(written)) }
                    if n < 0 { if errno == EINTR { continue }; return .failure(CopyError(message: "write failed (errno \(errno))")) }
                    written += n
                }
            }
            done += UInt64(want)
            progress(done)
        }
        return .success(())
    }

    static func setLength(_ url: URL, _ bytes: UInt64) -> LuskoFlashShrinkFailure? {
        let fd = open(url.path, O_WRONLY | O_CREAT, 0o600)
        guard fd >= 0 else { return .io("cannot open \(url.lastPathComponent)") }
        defer { close(fd) }
        return ftruncate(fd, off_t(bytes)) == 0 ? nil : .io("cannot set the size of \(url.lastPathComponent) (errno \(errno))")
    }

    /// Writes the table sectors into the composed image and sets its final length (the H1 guard checks it).
    static func writeTable(to url: URL, writes: [LuskoFlashTableWrite], finalSize: UInt64) -> LuskoFlashShrinkFailure? {
        let fd = open(url.path, O_WRONLY)
        guard fd >= 0 else { return .io("cannot reopen the composed image") }
        defer { close(fd) }
        // Size first, so a table write beyond the old end (the GPT backup at the new last LBA) lands in the file.
        guard ftruncate(fd, off_t(finalSize)) == 0 else { return .io("cannot set the image size (errno \(errno))") }
        for write in writes {
            var done = 0
            while done < write.data.count {
                let n = write.data.withUnsafeBytes { pwrite(fd, $0.baseAddress!.advanced(by: done), write.data.count - done, off_t(write.offset) + off_t(done)) }
                if n < 0 { if errno == EINTR { continue }; return .io("cannot write the partition table (errno \(errno))") }
                done += n
            }
        }
        return nil
    }
}
