// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I8.2: LuskoFlashShrinkSession against the REAL pinned e2fsck/resize2fs and real ext2/3/4
// partition fixtures (Tests/Fixtures/shrink/make-fixtures.sh), on files only: nothing is attached,
// nothing needs root. Disk images are laid out around the fixtures by the independent writer in
// LuskoFlashShrinkCoreTests.swift. Oracles are NOT the code under test: `e2fsck -fn`, a `debugfs cat`
// hash of a file in the LAST block group (e2fsck alone cannot see a truncated tail, design H1), the
// exact st_size, `sgdisk -v` on GPT, and the input's SHA-256 before and after.
//
// Without the pinned build (Vendor/build-e2fsprogs) every case reports SKIPPED; with
// LUSKO_SHRINK_REQUIRE_HELPERS=1 a skip is a failure. Mutations: Tests/LuskoFlashShrinkMutations.sh --session.

import CryptoKit
import Foundation

enum LuskoFlashShrinkSessionTests {
    typealias F = LuskoFlashShrinkFixtures

    static let requireHelpers = ProcessInfo.processInfo.environment["LUSKO_SHRINK_REQUIRE_HELPERS"] == "1"
    static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let rootStart: UInt64 = 40_960              // sector where the ext partition starts in every fixture image
    static var rootOffset: UInt64 { rootStart * 512 }

    struct Env {
        var helpers: LuskoFlashE2fsHelpers
        var debugfs: URL
        var fixtures: URL
    }

    static let shared: Env? = {
        let bin = repoRoot.appendingPathComponent("Vendor/build-e2fsprogs/bin")
        let tools = ["e2fsck", "resize2fs", "debugfs", "mke2fs"].map { bin.appendingPathComponent($0) }
        guard FileManager.default.fileExists(atPath: repoRoot.appendingPathComponent("Vendor/build-e2fsprogs/.complete").path),
              tools.allSatisfy({ FileManager.default.isExecutableFile(atPath: $0.path) }) else { return nil }
        let fixtures = repoRoot.appendingPathComponent("build/shrink-fixtures")
        if !FileManager.default.fileExists(atPath: fixtures.appendingPathComponent(".complete").path) {
            _ = exec(repoRoot.appendingPathComponent("Tests/Fixtures/shrink/make-fixtures.sh"), [fixtures.path])
        }
        guard FileManager.default.fileExists(atPath: fixtures.appendingPathComponent(".complete").path) else { return nil }
        return Env(helpers: LuskoFlashE2fsHelpers(e2fsck: tools[0], resize2fs: tools[1]), debugfs: tools[2], fixtures: fixtures)
    }()

    // MARK: Oracles

    @discardableResult
    static func exec(_ url: URL, _ args: [String]) -> (status: Int32, out: Data) {
        let process = Process()
        process.executableURL = url
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, Data()) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func sha256(file url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        // FileHandle.read returns autoreleased data: without a pool per chunk, hashing GB-sized images piles up in memory.
        while autoreleasepool(invoking: { () -> Bool in
            guard let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func size(_ url: URL) -> UInt64? { LuskoFlashShrinkSession.fileSize(url) }

    /// `e2fsck -fn 'image?offset=N'` exit status. Read-only, so `?offset=` is safe here (design H1 is about resize2fs).
    static func fsckStatus(_ env: Env, _ image: URL, offset: UInt64) -> Int32 {
        exec(env.helpers.e2fsck, ["-f", "-n", "\(image.path)?offset=\(offset)"]).status
    }

    static func debugfsCatSHA(_ env: Env, _ image: URL, offset: UInt64, _ path: String) -> String {
        let result = exec(env.debugfs, ["-R", "cat \(path)", "\(image.path)?offset=\(offset)"])
        return result.status == 0 ? sha256(result.out) : "debugfs-failed-\(result.status)"
    }

    /// Filesystem size straight from the superblock bytes (not through the code under test).
    static func extSize(_ image: URL, offset: UInt64) -> (blocks: UInt64, blockSize: UInt64)? {
        guard let source = LuskoFlashFileSource(url: image), let sb = source.read(at: offset + 1024, count: 256) else { return nil }
        guard sb.flashLE16(0x38) == 0xEF53 else { return nil }
        return (UInt64(sb.flashLE32(4)), 1024 << UInt64(sb.flashLE32(0x18)))
    }

    static func expectations(_ env: Env, _ fixture: String) -> [String: String] {
        let text = (try? String(contentsOf: env.fixtures.appendingPathComponent("\(fixture).expect"), encoding: .utf8)) ?? ""
        var map: [String: String] = [:]
        for line in text.split(separator: "\n") { let parts = line.split(separator: "=", maxSplits: 1); if parts.count == 2 { map[String(parts[0])] = String(parts[1]) } }
        return map
    }

    static func sgdiskClean(_ image: URL) -> (ran: Bool, clean: Bool, text: String) {
        let candidates = ["/opt/homebrew/bin/sgdisk", "/usr/local/bin/sgdisk", "/usr/bin/sgdisk"]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return (false, true, "sgdisk not installed") }
        let result = exec(URL(fileURLWithPath: path), ["-v", image.path])
        let text = String(data: result.out, encoding: .utf8) ?? ""
        return (true, result.status == 0 && text.contains("No problems found"), text)
    }

    // MARK: Workspace and images

    final class Workspace {
        let url: URL
        /// LUSKO_SHRINK_KEEP=<dir> keeps every case's images under <dir> (for inspecting a result by hand).
        static let keep = ProcessInfo.processInfo.environment["LUSKO_SHRINK_KEEP"]
        init() {
            url = URL(fileURLWithPath: Workspace.keep ?? NSTemporaryDirectory()).appendingPathComponent("lusko-shrink-tests-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        func file(_ name: String) -> URL { url.appendingPathComponent(name) }
        func leftovers() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { $0.hasPrefix(".mixer-shrink") }
        }
        deinit { if Workspace.keep == nil { try? FileManager.default.removeItem(at: url) } }
    }

    /// Deterministic bytes (xorshift): the "boot partition" content and the bootloader gap.
    static func pattern(_ count: Int, seed: UInt64) -> Data {
        var state = seed | 1
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            let words = raw.bindMemory(to: UInt64.self)
            for index in 0..<count / 8 {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                words[index] = state
            }
        }
        return data
    }

    static func materialize(_ source: LuskoFlashSparseSource, to url: URL) -> Bool {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard ftruncate(fd, off_t(source.length)) == 0 else { return false }
        for region in source.regions {
            let ok = region.data.withUnsafeBytes { pwrite(fd, $0.baseAddress!, region.data.count, off_t(region.offset)) == region.data.count }
            if !ok { return false }
        }
        return true
    }

    static func writeBytes(_ data: Data, to url: URL, at offset: UInt64) {
        let fd = open(url.path, O_WRONLY)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = data.withUnsafeBytes { pwrite(fd, $0.baseAddress!, data.count, off_t(offset)) }
    }

    /// FAT boot (sectors 8192-40959, 4 MiB of recognisable data) + the fixture's ext partition at sector 40960.
    static func makeImage(_ env: Env, _ ws: Workspace, name: String = "in.img", fixture: String, gpt: Bool = false) -> URL? {
        let part = env.fixtures.appendingPathComponent("\(fixture).part")
        guard let partBytes = size(part) else { return nil }
        let rootSectors = partBytes / 512
        let rootEnd = rootStart + rootSectors - 1
        let disk = gpt ? (rootEnd + 1 + 33 + 2047) / 2048 * 2048 + 2048 : rootEnd + 1 + 4096
        let table: LuskoFlashSparseSource
        if gpt {
            table = F.gptImage(parts: [
                F.GPTPart(type: F.fatType, unique: F.uniqueGUID(1), first: 8192, last: 40_959, probe: nil),
                F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(2), first: rootStart, last: rootEnd, probe: nil),
            ], diskSectors: disk)
        } else {
            table = F.mbrImage(parts: [F.Part(type: 0x0C, start: 8192, sectors: 32_768, probe: nil), F.Part(start: rootStart, sectors: rootSectors, probe: nil)], diskSectors: disk)
        }
        let url = ws.file(name)
        guard materialize(table, to: url) else { return nil }
        writeBytes(pattern(4 << 20, seed: 0x1234_5678_9ABC), to: url, at: 8192 * 512)   // boot partition content
        writeBytes(pattern(4096, seed: 0xBEEF_CAFE), to: url, at: 64 * 512)             // bootloader gap before the first partition
        if case .failure = LuskoFlashShrinkSession.copyRegion(from: part, offset: 0, to: url, toOffset: rootOffset, length: partBytes, cancelled: { false }, progress: { _ in }) { return nil }
        return url
    }

    static func newSession(_ env: Env) -> LuskoFlashShrinkSession { LuskoFlashShrinkSession(helpers: env.helpers) }
    static let smallExtra = LuskoFlashShrinkOptions(extraFreeMiB: 16)

    // MARK: Filesystem tree (debugfs, no host filesystem)
    //
    // `debugfs rdump` onto macOS cannot be the oracle: APFS is case-insensitive, so Raspberry Pi OS's
    // man2/_Exit.2.gz and _exit.2.gz collapse into one file and WHICH one survives depends on directory
    // order, which e2fsck legitimately rewrites (pass 3A). So the tree is read through debugfs itself:
    // `ls -p` per directory, `stat` for fast symlinks, `cat` streamed into a SHA-256 per file.

    struct TreeEntry {
        var ino: UInt64
        var mode: UInt32
        var uid: String
        var gid: String
        var path: String
        var size: UInt64
    }

    static func treeHash(_ env: Env, image: URL, offset: UInt64, scratch: URL) -> String? {
        treeLines(env, image: image, offset: offset, scratch: scratch).map { sha256(Data($0.joined(separator: "\n").utf8)) }
    }

    /// One debugfs process running a command script; `consume` receives its stdout in order.
    static func debugfsScript(_ env: Env, image: URL, offset: UInt64, commands: [String], scratch: URL, consume: (Data) -> Void) -> Bool {
        let script = scratch.appendingPathComponent("cmds-\(UUID().uuidString).txt")
        guard (try? (commands.joined(separator: "\n") + "\n").write(to: script, atomically: true, encoding: .utf8)) != nil else { return false }
        defer { try? FileManager.default.removeItem(at: script) }
        let process = Process()
        process.executableURL = env.debugfs
        process.arguments = ["-f", script.path, "\(image.path)?offset=\(offset)"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return false }
        while autoreleasepool(invoking: { () -> Bool in
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { return false }
            consume(chunk)
            return true
        }) {}
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    static func treeLines(_ env: Env, image: URL, offset: UInt64, scratch: URL) -> [String]? {
        // 1. Directory walk, one debugfs run per level.
        var entries: [TreeEntry] = []
        var frontier: [(ino: UInt64, path: String)] = [(2, "")]
        var seenDirs: Set<UInt64> = [2]
        while !frontier.isEmpty {
            var text = Data()
            guard debugfsScript(env, image: image, offset: offset, commands: frontier.map { "ls -p <\($0.ino)>" }, scratch: scratch, consume: { text.append($0) }) else { return nil }
            var next: [(ino: UInt64, path: String)] = []
            var current: (ino: UInt64, path: String)?
            for line in String(decoding: text, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
                if line.hasPrefix("debugfs: ls -p <") {
                    let digits = line.dropFirst("debugfs: ls -p <".count).prefix { $0.isNumber }
                    current = frontier.first { String($0.ino) == digits }
                    continue
                }
                guard let dir = current, line.hasPrefix("/") else { continue }
                let fields = line.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 7, let ino = UInt64(fields[1]), let mode = UInt32(fields[2], radix: 8) else { return nil }
                let name = fields[5]
                if name == "." || name == ".." { continue }
                let path = dir.path + "/" + name
                entries.append(TreeEntry(ino: ino, mode: mode, uid: fields[3], gid: fields[4], path: path, size: UInt64(fields[6]) ?? 0))
                if mode & 0o170000 == 0o040000, seenDirs.insert(ino).inserted { next.append((ino, path)) }
            }
            frontier = next
        }
        // 2. Symlink targets (fast links live in the inode; slow ones are file content and are hashed below).
        let fast = Array(Set(entries.filter { $0.mode & 0o170000 == 0o120000 && $0.size < 60 }.map { $0.ino })).sorted()
        var targets: [UInt64: String] = [:]
        if !fast.isEmpty {
            var text = Data()
            guard debugfsScript(env, image: image, offset: offset, commands: fast.map { "stat <\($0)>" }, scratch: scratch, consume: { text.append($0) }) else { return nil }
            var current: UInt64?
            for line in String(decoding: text, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true) {
                if line.hasPrefix("debugfs: stat <") { current = UInt64(line.dropFirst("debugfs: stat <".count).prefix { $0.isNumber }); continue }
                if let ino = current, let range = line.range(of: "Fast link dest: \"") { targets[ino] = String(line[range.upperBound...].dropLast()) }
            }
        }
        // 3. Content hashes, streamed: after each `debugfs: cat <ino>` header come exactly `size` bytes.
        var sizes: [UInt64: UInt64] = [:]
        for entry in entries where entry.mode & 0o170000 == 0o100000 || (entry.mode & 0o170000 == 0o120000 && entry.size >= 60) { sizes[entry.ino] = entry.size }
        let order = sizes.keys.sorted()
        var hashes: [UInt64: String] = [:]
        var buffer = Data()
        var index = 0
        var remaining: UInt64 = 0
        var hasher = SHA256()
        var inBody = false
        var failed = false
        let ok = debugfsScript(env, image: image, offset: offset, commands: order.map { "cat <\($0)>" }, scratch: scratch) { chunk in
            guard !failed else { return }
            buffer.append(chunk)
            while !failed, !buffer.isEmpty {
                if inBody {
                    let take = Int(min(UInt64(buffer.count), remaining))
                    hasher.update(data: buffer.prefix(take))
                    buffer = Data(buffer.dropFirst(take))
                    remaining -= UInt64(take)
                    if remaining > 0 { return }
                    hashes[order[index]] = hex(hasher.finalize())
                    index += 1
                    inBody = false
                } else {
                    guard index < order.count else { failed = true; return }
                    guard let newline = buffer.firstIndex(of: 0x0A) else { return }
                    let header = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                    guard header == "debugfs: cat <\(order[index])>" else { failed = true; return }
                    buffer = Data(buffer[(newline + 1)...])
                    remaining = sizes[order[index]] ?? 0
                    hasher = SHA256()
                    if remaining == 0 {
                        hashes[order[index]] = hex(hasher.finalize())
                        index += 1
                    } else { inBody = true }
                }
            }
        }
        guard ok, !failed, index == order.count else { return nil }
        // 4. One line per path. Hard links share an inode, so they share a hash.
        var lines: [String] = []
        for entry in entries {
            let kind: String
            var detail = ""
            switch entry.mode & 0o170000 {
            case 0o100000: kind = "F"; detail = "\(entry.size) \(hashes[entry.ino] ?? "?")"
            case 0o040000: kind = "D"
            case 0o120000: kind = "L"; detail = targets[entry.ino] ?? hashes[entry.ino] ?? "?"
            default: kind = "S\(String(entry.mode & 0o170000, radix: 8))"
            }
            lines.append("\(kind) \(entry.path.isEmpty ? "/" : entry.path) \(String(entry.mode & 0o7777, radix: 8)) \(entry.uid):\(entry.gid) \(detail)")
        }
        return lines.sorted()
    }

    // MARK: Cases

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: @escaping (Env) -> Void) {
            count += 1
            suite.run(name) {
                guard let env = shared else {
                    if requireHelpers {
                        suite.expect(false, "\(name): the pinned e2fsprogs build or the fixtures are unavailable (LUSKO_SHRINK_REQUIRE_HELPERS=1)")
                    } else {
                        print("\(name): SKIPPED (no Vendor/build-e2fsprogs; run Tools/lusko-build-e2fsprogs.sh)")
                        suite.expect(true, "skipped")
                    }
                    return
                }
                body(env)
            }
        }

        named("shrink.lastGroupFileHash") { env in  // S1
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4") else { suite.expect(false, "image built"); return }
            let output = ws.file("out.img")
            let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
            guard case .shrunk = outcome else { suite.expect(false, "ext4 fixture shrinks: \(outcome)"); return }
            let want = expectations(env, "ext4")
            suite.expect(want["tail"]?.count == 64, "the fixture records the SHA-256 of the file in the last block group")
            suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/data/tail.bin") == want["tail"], "/data/tail.bin (last block group before the shrink) is byte-identical after")
            suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/data/blob.bin") == want["blob"], "/data/blob.bin is byte-identical")
            suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/etc/hostname") == want["hostname"], "/etc/hostname is byte-identical")
            suite.expect(fsckStatus(env, output, offset: rootOffset) == 0, "e2fsck -fn on the shrunk image exits 0")
        }

        named("shrink.imageSizeExact") { env in  // S1, S9
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4") else { suite.expect(false, "image built"); return }
            let output = ws.file("out.img")
            let inputSize = size(input) ?? 0
            let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
            guard case .shrunk(let report) = outcome, let fs = extSize(output, offset: rootOffset), let outSize = size(output) else { suite.expect(false, "ext4 fixture shrinks: \(outcome)"); return }
            suite.expect(fs.blockSize == 4096 && fs.blocks < 40_960, "the filesystem shrank from 40960 blocks: \(fs)")
            suite.expect(outSize == rootOffset + fs.blocks * fs.blockSize, "an MBR image ends exactly where the filesystem ends: size \(outSize), fs end \(rootOffset + fs.blocks * fs.blockSize)")
            suite.expect(outSize == report.outputBytes && report.inputBytes == inputSize && outSize < inputSize, "the report agrees with the file: \(report)")
            guard let source = LuskoFlashFileSource(url: output), let sector0 = source.read(at: 0, count: 512), let mbr = LuskoMBR.parse(sector: sector0) else { suite.expect(false, "output has an MBR"); return }
            suite.expect(mbr.entries[1].startLBA == 40_960 && UInt64(mbr.entries[1].sectors) * 512 == fs.blocks * fs.blockSize, "the table's root size is the filesystem size: \(mbr.entries[1])")
            suite.expect(mbr.entries[0].startLBA == 8192 && mbr.entries[0].sectors == 32_768, "the boot entry is untouched")
            print("    measured: input \(inputSize) B -> output \(outSize) B; ext4 \(report.blocksBefore) -> \(report.blocksAfter) blocks of \(report.blockSize)")
        }

        named("shrink.sourceUntouched") { env in  // S13
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4"), let before = sha256(file: input), let sizeBefore = size(input) else { suite.expect(false, "image built"); return }
            let outcome = newSession(env).shrink(input: input, output: ws.file("out.img"), options: smallExtra)
            guard case .shrunk = outcome else { suite.expect(false, "shrinks: \(outcome)"); return }
            suite.expect(sha256(file: input) == before && size(input) == sizeBefore, "the input image is byte-identical and the same size after the shrink")
            // The boot partition and the bootloader gap are untouched, and so is the MBR disk signature.
            guard let output = LuskoFlashFileSource(url: ws.file("out.img")), let original = LuskoFlashFileSource(url: input) else { suite.expect(false, "reopen"); return }
            suite.expect(output.read(at: 8192 * 512, count: 4 << 20) == original.read(at: 8192 * 512, count: 4 << 20), "the boot partition content is identical")
            suite.expect(output.read(at: 64 * 512, count: 4096) == original.read(at: 64 * 512, count: 4096), "the bootloader gap is identical")
            suite.expect(output.read(at: 0x1B8, count: 4)?.flashLE32(0) == 0xA1B2_C3D4, "the MBR disk signature is unchanged")
            suite.expect(output.read(at: 0, count: 446) == original.read(at: 0, count: 446), "the MBR boot code is unchanged")
        }

        named("shrink.gptRoundtrip") { env in
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4", gpt: true), let before = sha256(file: input) else { suite.expect(false, "GPT image built"); return }
            suite.expect(sgdiskClean(input).clean, "the GPT fixture itself is valid (sgdisk -v): \(sgdiskClean(input).text)")
            let output = ws.file("out.img")
            let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
            guard case .shrunk(let report) = outcome, let outSize = size(output), let fs = extSize(output, offset: rootOffset) else { suite.expect(false, "GPT ext4 fixture shrinks: \(outcome)"); return }
            let rootEnd = rootStart + fs.blocks * fs.blockSize / 512 - 1
            let lastLBA = (rootEnd + 1 + 33 + 2047) / 2048 * 2048 - 1
            suite.expect(outSize == (lastLBA + 1) * 512, "a GPT image ends at the 1 MiB-aligned last LBA: size \(outSize), expected \((lastLBA + 1) * 512)")
            let verdict = sgdiskClean(output)
            suite.expect(verdict.clean, "sgdisk -v is clean on the shrunk GPT image: \(verdict.text)")
            suite.expect(LuskoFlashFileSource(url: output)?.read(at: lastLBA * 512, count: 8) == Data("EFI PART".utf8), "the backup header is the last sector")
            guard case .gpt(let a, _) = LuskoFlashDiskTable.read(source: LuskoFlashFileSource(url: input)!), case .gpt(let b, _) = LuskoFlashDiskTable.read(source: LuskoFlashFileSource(url: output)!) else { suite.expect(false, "both parse as GPT"); return }
            suite.expect(a.diskGUID == b.diskGUID && a.entries.map(\.uniqueGUID) == b.entries.map(\.uniqueGUID), "DiskGUID and every UniquePartitionGUID are unchanged")
            suite.expect(a.entries.map(\.typeGUID) == b.entries.map(\.typeGUID) && a.entries.map(\.firstLBA) == b.entries.map(\.firstLBA), "type GUIDs and start LBAs are unchanged")
            let want = expectations(env, "ext4")
            suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/data/tail.bin") == want["tail"], "the last-group file survives on GPT")
            suite.expect(fsckStatus(env, output, offset: rootOffset) == 0, "e2fsck -fn exits 0")
            suite.expect(sha256(file: input) == before, "the GPT input is untouched")
            print("    measured (GPT): input \(size(input) ?? 0) B -> output \(outSize) B; ext4 \(report.blocksBefore) -> \(report.blocksAfter) blocks")
        }

        named("shrink.ext2AndExt3") { env in
            for fixture in ["ext3", "ext2"] {
                let ws = Workspace()
                guard let input = makeImage(env, ws, fixture: fixture) else { suite.expect(false, "\(fixture) image built"); continue }
                let output = ws.file("out.img")
                let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
                guard case .shrunk(let report) = outcome else { suite.expect(false, "\(fixture) shrinks: \(outcome)"); continue }
                let want = expectations(env, fixture)
                suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/data/tail.bin") == want["tail"] && debugfsCatSHA(env, output, offset: rootOffset, "/data/blob.bin") == want["blob"], "\(fixture): file contents survive")
                suite.expect(fsckStatus(env, output, offset: rootOffset) == 0 && report.blocksAfter < report.blocksBefore, "\(fixture): clean and smaller (\(report.blocksBefore) -> \(report.blocksAfter) blocks)")
            }
        }

        named("shrink.needsRecoveryFixture") { env in  // S2
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "needs-recovery"), let source = LuskoFlashFileSource(url: input),
                  let sb = source.read(at: rootOffset + 1024, count: 256) else { suite.expect(false, "image built"); return }
            suite.expect(sb.flashLE32(0x60) & 0x4 != 0, "precondition: the fixture really has needs_recovery set")
            let output = ws.file("out.img")
            let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
            guard case .shrunk = outcome else { suite.expect(false, "a filesystem that needs recovery still shrinks, because it is repaired first: \(outcome)"); return }
            suite.expect(((LuskoFlashFileSource(url: output)?.read(at: rootOffset + 1024 + 0x60, count: 4)?.flashLE32(0) ?? 0xFF) & 0x4) == 0, "the shrunk filesystem no longer needs recovery")
            suite.expect(fsckStatus(env, output, offset: rootOffset) == 0, "and it is clean")
            suite.expect(debugfsCatSHA(env, output, offset: rootOffset, "/data/tail.bin") == expectations(env, "needs-recovery")["tail"], "contents survive")
        }

        named("shrink.corruptAbortsRawIntact") { env in  // S3
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "corrupt"), let before = sha256(file: input) else { suite.expect(false, "image built"); return }
            let output = ws.file("out.img")
            let outcome = newSession(env).shrink(input: input, output: output, options: smallExtra)
            if case .failed(.fsck(let status)) = outcome { suite.expect(status == 8, "e2fsck -fy on the unrecoverable fixture exits 8, got \(status)") } else { suite.expect(false, "the shrink aborts at the repair step: \(outcome)") }
            suite.expect(!FileManager.default.fileExists(atPath: output.path), "no output file exists")
            suite.expect(ws.leftovers().isEmpty, "no work files are left behind: \(ws.leftovers())")
            suite.expect(sha256(file: input) == before, "the raw image is byte-identical")
        }

        named("shrink.postCheckGate") { env in  // S4
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4"), let before = sha256(file: input) else { suite.expect(false, "image built"); return }
            // A resize2fs that finishes normally and then damages the group descriptors: a fault injected
            // exactly where only the post-resize `e2fsck -fn` can see it.
            let stub = ws.file("resize2fs-faulty.sh")
            let script = """
            #!/bin/sh
            '\(env.helpers.resize2fs.path)' "$@"
            rc=$?
            # Only the real resize (-p) is damaged; the earlier `-P` probe must not be.
            if [ "$1" = "-p" ]; then
              file="$2"
              printf '\\377\\377\\377\\377\\377\\377\\377\\377' | dd of="$file" bs=1 seek=4128 conv=notrunc 2>/dev/null
            fi
            exit $rc
            """
            try? script.write(to: stub, atomically: true, encoding: .utf8)
            chmod(stub.path, 0o755)
            let session = LuskoFlashShrinkSession(helpers: LuskoFlashE2fsHelpers(e2fsck: env.helpers.e2fsck, resize2fs: stub))
            let output = ws.file("out.img")
            let outcome = session.shrink(input: input, output: output, options: smallExtra)
            if case .failed(.postCheck(let status)) = outcome { suite.expect(status >= 4, "the post-resize check reports the damage (exit \(status))") } else { suite.expect(false, "a damaged resize result is stopped by the post-resize check, not later: \(outcome)") }
            suite.expect(!FileManager.default.fileExists(atPath: output.path) && ws.leftovers().isEmpty, "no output and no work files")
            suite.expect(sha256(file: input) == before, "the input is untouched")
        }

        named("shrink.cancelDiscards") { env in  // S17
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4"), let before = sha256(file: input) else { suite.expect(false, "image built"); return }
            let output = ws.file("out.img")
            let earlier = Data("an earlier output".utf8)
            try? earlier.write(to: output)
            let session = newSession(env)
            var sawCompose = false
            let outcome = session.shrink(input: input, output: output, options: smallExtra) { phase, _, _ in
                if phase == .compose && !sawCompose { sawCompose = true; session.cancel() }
            }
            suite.expect(sawCompose, "the run reached the compose phase before it was cancelled")
            if case .cancelled = outcome { suite.expect(true, "cancelled") } else { suite.expect(false, "a cancel returns .cancelled: \(outcome)") }
            suite.expect((try? Data(contentsOf: output)) == earlier, "an earlier output is untouched: a cancel never publishes a partial file")
            suite.expect(ws.leftovers().isEmpty, "the work directory with root.ext4 and the partial image is deleted: \(ws.leftovers())")
            suite.expect(sha256(file: input) == before, "the input is untouched")
        }

        named("shrink.alreadyMinimal") { env in
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4"), let before = sha256(file: input) else { suite.expect(false, "image built"); return }
            let output = ws.file("out.img")
            let outcome = newSession(env).shrink(input: input, output: output, options: LuskoFlashShrinkOptions(extraFreeMiB: 4096))
            if case .alreadyMinimal = outcome { suite.expect(true, "already minimal") } else { suite.expect(false, "a margin larger than the free space leaves nothing to shrink: \(outcome)") }
            suite.expect(!FileManager.default.fileExists(atPath: output.path) && ws.leftovers().isEmpty && sha256(file: input) == before, "no output, no leftovers, input untouched")
        }

        named("shrink.refusedKeepsRaw") { env in
            let ws = Workspace()
            let cases: [(String, LuskoFlashSparseSource, LuskoFlashShrinkRefusal)] = [
                ("btrfs", F.mbrImage(parts: [F.Part(type: 0x0C, start: 2048, sectors: 8192, probe: nil), F.Part(start: 10_240, sectors: 118_784, probe: F.btrfs)], diskSectors: 131_072), .notExt(.btrfs)),
                ("luks", F.gptImage(parts: [F.GPTPart(type: F.linuxType, unique: F.uniqueGUID(1), first: 2048, last: 100_000, probe: F.luks)], diskSectors: 131_072), .notExt(.luks)),
                ("logical", F.mbrImage(parts: [F.Part(type: 0x0C, start: 2048, sectors: 8192, probe: nil), F.Part(type: 0x05, start: 10_240, sectors: 118_784, probe: nil)], diskSectors: 131_072), .logicalPartitions),
                ("rootNotLast", F.mbrImage(parts: [F.Part(start: 2048, sectors: 65_536, probe: F.extProbe(blocks: 8192)), F.Part(type: 0x0C, start: 67_584, sectors: 61_440, probe: nil)], diskSectors: 131_072), .rootNotLast),
            ]
            for (name, image, refusal) in cases {
                let input = ws.file("\(name).img")
                guard materialize(image, to: input), let before = sha256(file: input) else { suite.expect(false, "\(name) image written"); continue }
                let output = ws.file("\(name)-out.img")
                let outcome = newSession(env).shrink(input: input, output: output)
                if case .refused(let got) = outcome { suite.expect(got == refusal, "\(name): refused as \(refusal), got \(got)") } else { suite.expect(false, "\(name): must be refused, got \(outcome)") }
                suite.expect(!FileManager.default.fileExists(atPath: output.path) && ws.leftovers().isEmpty, "\(name): no output, no work files")
                suite.expect(sha256(file: input) == before, "\(name): the raw image is hash-identical")
            }
        }

        named("shrink.outputIsInputRefused") { env in
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4"), let before = sha256(file: input) else { suite.expect(false, "image built"); return }
            let session = newSession(env)
            if case .failed(.outputIsInput) = session.shrink(input: input, output: input) { suite.expect(true, "same path refused") } else { suite.expect(false, "shrinking onto the input path must be refused") }
            let alias = ws.file("alias.img")
            _ = link(input.path, alias.path)
            if case .failed(.outputIsInput) = session.shrink(input: input, output: alias) { suite.expect(true, "hard link refused") } else { suite.expect(false, "shrinking onto a hard link of the input must be refused") }
            suite.expect(sha256(file: input) == before && ws.leftovers().isEmpty, "the input is untouched and nothing was created")
        }

        named("shrink.spaceLowStartsNothing") { env in
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4") else { suite.expect(false, "image built"); return }
            let marker = ws.file("helper-ran")
            let spy = ws.file("spy.sh")
            try? "#!/bin/sh\ntouch '\(marker.path)'\nexit 0\n".write(to: spy, atomically: true, encoding: .utf8)
            chmod(spy.path, 0o755)
            let session = LuskoFlashShrinkSession(helpers: LuskoFlashE2fsHelpers(e2fsck: spy, resize2fs: spy), freeSpace: { _ in 1 << 20 })
            let output = ws.file("out.img")
            let outcome = session.shrink(input: input, output: output)
            if case .failed(.spaceLow(let needed)) = outcome { suite.expect(needed > 1 << 20, "the need is reported: \(needed)") } else { suite.expect(false, "no room means a space failure: \(outcome)") }
            suite.expect(!FileManager.default.fileExists(atPath: marker.path), "no helper was started")
            suite.expect(!FileManager.default.fileExists(atPath: output.path) && ws.leftovers().isEmpty, "nothing was created")
        }

        named("shrink.progressEvents") { env in
            let ws = Workspace()
            guard let input = makeImage(env, ws, fixture: "ext4") else { suite.expect(false, "image built"); return }
            var events: [(LuskoFlashShrinkPhase, Double)] = []
            let outcome = newSession(env).shrink(input: input, output: ws.file("out.img"), options: smallExtra) { phase, overall, _ in events.append((phase, overall)) }
            guard case .shrunk = outcome else { suite.expect(false, "shrinks: \(outcome)"); return }
            var order: [LuskoFlashShrinkPhase] = []
            for event in events where order.last != event.0 { order.append(event.0) }
            suite.expect(order == [.extract, .fsck, .resize, .postCheck, .compose, .verify], "phases run in order: \(order)")
            suite.expect(events.count >= 12, "progress is reported repeatedly, not once per phase: \(events.count) events")
            suite.expect(zip(events, events.dropFirst()).allSatisfy { $0.1.1 >= $0.0.1 - 1e-9 }, "overall progress never goes backwards")
            suite.expectClose(events.last?.1 ?? -1, 1.0, "the run ends at 100%")
            suite.expect(events.filter { $0.0 == .fsck }.count >= 3, "e2fsck progress lines are read")
            suite.expect(events.filter { $0.0 == .resize }.count >= 2, "resize2fs progress is read")
        }

        named("expand.fileRoundtrip") { env in
            let ws = Workspace()
            let want = expectations(env, "ext4")
            for gpt in [false, true] {
                let label = gpt ? "GPT" : "MBR"
                guard let input = makeImage(env, ws, name: "in-\(label).img", fixture: "ext4", gpt: gpt), let before = sha256(file: input) else { suite.expect(false, "\(label) image built"); continue }
                let grown = ws.file("grown-\(label).img")
                let target: UInt64 = 400 << 20
                let session = newSession(env)
                guard case .shrunk(let report) = session.expand(input: input, output: grown, toBytes: target) else { suite.expect(false, "\(label): expand to 400 MiB"); continue }
                suite.expect(size(grown) == target, "\(label): the grown image is exactly 400 MiB: \(size(grown) ?? 0)")
                suite.expect(report.blocksAfter > 40_960 && fsckStatus(env, grown, offset: rootOffset) == 0, "\(label): the filesystem grew (\(report.blocksBefore) -> \(report.blocksAfter) blocks) and is clean")
                if gpt { suite.expect(sgdiskClean(grown).clean, "\(label): sgdisk -v is clean on the expanded image: \(sgdiskClean(grown).text)") }
                suite.expect(debugfsCatSHA(env, grown, offset: rootOffset, "/data/tail.bin") == want["tail"] && debugfsCatSHA(env, grown, offset: rootOffset, "/data/blob.bin") == want["blob"], "\(label): contents survive the expand")
                suite.expect(sha256(file: input) == before, "\(label): the expand input is untouched")
                if !gpt, let source = LuskoFlashFileSource(url: grown), let mbr = source.read(at: 0, count: 512).flatMap(LuskoMBR.parse) {
                    suite.expect(mbr.entries[1].sectors == 778_240 && mbr.diskSignature == 0xA1B2_C3D4, "MBR: the root fills the image (778240 sectors) and the signature is unchanged: \(mbr.entries[1])")
                }
                // And back down: shrink the grown image, then compare the whole file tree with the original.
                let shrunkAgain = ws.file("again-\(label).img")
                guard case .shrunk = session.shrink(input: grown, output: shrunkAgain, options: smallExtra) else { suite.expect(false, "\(label): shrink after expand"); continue }
                suite.expect(fsckStatus(env, shrunkAgain, offset: rootOffset) == 0, "\(label): expand then shrink is clean")
                if !gpt {
                    // The oracle itself must be able to fail: one extra file and one changed byte each change the tree.
                    let control = ws.file("control.img")
                    try? FileManager.default.copyItem(at: input, to: control)
                    let base = treeLines(env, image: control, offset: rootOffset, scratch: ws.url) ?? []
                    _ = exec(env.debugfs, ["-w", "-R", "write /etc/hosts /etc/extra", "\(control.path)?offset=\(rootOffset)"])
                    let added = treeLines(env, image: control, offset: rootOffset, scratch: ws.url) ?? []
                    suite.expect(!base.isEmpty && added.count == base.count + 1 && added != base, "oracle control: the tree listing sees an added file (\(base.count) -> \(added.count) entries)")
                    _ = exec(env.debugfs, ["-w", "-R", "rm /etc/extra", "\(control.path)?offset=\(rootOffset)"])
                    _ = exec(env.debugfs, ["-w", "-R", "write /dev/null /etc/hostname2", "\(control.path)?offset=\(rootOffset)"])
                    let emptyFile = treeLines(env, image: control, offset: rootOffset, scratch: ws.url) ?? []
                    suite.expect(emptyFile != base && emptyFile.count == base.count + 1, "oracle control: an empty file is seen too")
                }
                let againLines = treeLines(env, image: shrunkAgain, offset: rootOffset, scratch: ws.url) ?? []
                let originalLines = treeLines(env, image: input, offset: rootOffset, scratch: ws.url) ?? []
                suite.expect(againLines == originalLines && !originalLines.isEmpty, "\(label): the debugfs rdump tree after expand + shrink equals the original (\(originalLines.count) entries); first difference: \(zip(againLines, originalLines).first { $0.0 != $0.1 }.map { "\($0.0) vs \($0.1)" } ?? "count \(againLines.count) vs \(originalLines.count)")")
            }
        }

        named("pi.roundtrip") { env in
            let pi = env.fixtures.appendingPathComponent("pi.img")
            guard FileManager.default.fileExists(atPath: pi.path) else {
                print("    pi.roundtrip: NOT RUN (no \(pi.path); Tests/Fixtures/shrink/fetch-pi-image.sh fetches the pinned Raspberry Pi OS Lite image)")
                suite.expect(true, "not run")
                return
            }
            let ws = Workspace()
            guard let table = LuskoFlashFileSource(url: pi), case .candidate(let candidate) = LuskoFlashShrinkAssess.assess(source: table) else { suite.expect(false, "the Pi image is a shrink candidate"); return }
            let offset = candidate.startByte
            guard let originalLines = treeLines(env, image: pi, offset: offset, scratch: ws.url) else { suite.expect(false, "rdump of the original Pi image"); return }
            let piBefore = sha256(file: pi)
            let session = newSession(env)
            let grown = ws.file("pi-8g.img")
            let t0 = Date()
            guard case .shrunk(let grow) = session.expand(input: pi, output: grown, toBytes: 8 << 30) else { suite.expect(false, "expand the Pi image to 8 GiB"); return }
            suite.expect(size(grown) == 8 << 30 && fsckStatus(env, grown, offset: offset) == 0, "expanded to exactly 8 GiB and clean (\(grow.blocksBefore) -> \(grow.blocksAfter) blocks)")
            let small = ws.file("pi-small.img")
            guard case .shrunk(let shrink) = session.shrink(input: grown, output: small) else { suite.expect(false, "shrink the expanded Pi image"); return }
            suite.expect(fsckStatus(env, small, offset: offset) == 0, "the shrunk Pi image is clean")
            let finalLines = treeLines(env, image: small, offset: offset, scratch: ws.url) ?? []
            let onlyOriginal = Set(originalLines).subtracting(finalLines).sorted().prefix(5), onlyFinal = Set(finalLines).subtracting(originalLines).sorted().prefix(5)
            suite.expect(finalLines == originalLines && originalLines.count > 1000, "the debugfs rdump tree (\(originalLines.count) entries) after expand-to-8GiB + shrink equals the original; only in original: \(Array(onlyOriginal)); only in final: \(Array(onlyFinal)) (final has \(finalLines.count))")
            suite.expect(sha256(file: pi) == piBefore, "the pinned image was not modified")
            print("    measured (Raspberry Pi OS): original \(size(pi) ?? 0) B -> 8 GiB -> \(size(small) ?? 0) B; ext4 \(shrink.blocksBefore) -> \(shrink.blocksAfter) blocks; \(Int(Date().timeIntervalSince(t0))) s")
        }

        return count
    }
}
