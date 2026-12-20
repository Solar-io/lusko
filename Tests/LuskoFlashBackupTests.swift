// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5: the backup pipeline (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §2). Everything here runs on
// files and a scripted stand-in for the root tool's `read` mode: no disk, no sudo. Expected values are
// hardcoded literals or come from independent tools (`shasum -c`, the restore decoder, file contents),
// never from the constant under test. Mutations B7, B8, B10, B11, B12 and X1-X4
// (Tests/LuskoFlashBackupMutations.sh) each name the case that must turn red.

import CryptoKit
import Foundation

enum LuskoFlashBackupTests {
    typealias S = BackupTestSupport
    static let mib = 1 << 20

    // MARK: helpers

    /// Streams `data` into a writer in odd-sized pieces and finishes it with the given tool values.
    static func writeThrough(_ data: Data, path: String, media: UInt64? = nil, toolBytes: UInt64? = nil,
                             toolSHA: String? = nil, piece: Int = 100_003) throws -> BackupRawSummary {
        guard let writer = BackupRawWriter(path: path) else { throw BackupRawWriterError.io(EACCES) }
        var offset = 0
        while offset < data.count {
            let count = min(piece, data.count - offset)
            try data.subdata(in: offset..<offset + count).withUnsafeBytes { try writer.append($0) }
            offset += count
        }
        return try writer.finish(mediaBytes: media ?? UInt64(data.count), toolBytes: toolBytes ?? UInt64(data.count),
                                 toolSHA256: toolSHA ?? S.sha256(data))
    }

    static func fileData(_ path: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }

    static func args(media: UInt64, force: Bool = false) -> FlashReadArgs {
        FlashReadArgs(source: FlashTarget(device: "disk5", registryID: 4242, mediaBytes: media), forceUnmount: force,
                      hashOnly: false, protocolVersion: FlashProtocol.version)
    }

    /// Runs a BackupReadSession over a scripted launcher into a fresh partial file.
    static func readSession(_ script: FakeBackupReadLauncher.Script, media: UInt64, free: UInt64? = nil,
                            force: Bool = false) -> (outcome: BackupReadOutcome, launcher: FakeBackupReadLauncher, dir: String, path: String) {
        let dir = S.tempDir("read")
        let path = dir + "/raw.partial"
        let launcher = FakeBackupReadLauncher(script)
        guard let writer = BackupRawWriter(path: path) else { return (.failed(.launch("no writer")), launcher, dir, path) }
        let session = BackupReadSession(helperPath: "/test/lusko-flash", args: args(media: media, force: force),
                                        driveLabel: "Test Card", writer: writer, launcher: launcher,
                                        freeSpace: { free })
        return (session.run(), launcher, dir, path)
    }

    static func pipeline(_ launcher: BackupReadLaunching, environment: BackupPreflightEnvironment = S.environment(),
                         bsdtar: String = BackupArchive.bsdtarPath, runner: FlashCommandRunning? = nil,
                         e2fs: LuskoFlashE2fsHelpers? = nil) -> BackupPipeline {
        BackupPipeline(launcher: launcher, e2fs: e2fs, environment: environment, bsdtar: bsdtar, runner: runner)
    }

    /// A bsdtar stand-in. `body` runs with $OUT = the `-f` argument and "$@" = the real arguments.
    static func stubBsdtar(in dir: String, body: String) -> String {
        let path = dir + "/fake-bsdtar"
        let script = "#!/bin/sh\nOUT=\"\"\nprev=\"\"\nfor a in \"$@\"; do if [ \"$prev\" = \"-f\" ]; then OUT=\"$a\"; fi; prev=\"$a\"; done\n\(body)\n"
        try? script.write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o755)
        return path
    }

    static func shasumCheck(dir: String, file: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", "-c", file]
        process.currentDirectoryURL = URL(fileURLWithPath: dir)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Calls `body` on a background thread, waits up to `seconds` for `trigger` to become true, runs `action`,
    /// then joins. Returns the body's result.
    static func runCancelling<T>(seconds: TimeInterval = 20, trigger: @escaping () -> Bool, action: @escaping () -> Void,
                                 body: @escaping () -> T) -> T? {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { result = body(); done.signal() }
        let deadline = Date().addingTimeInterval(seconds)
        while !trigger(), Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        action()
        guard done.wait(timeout: .now() + 60) == .success else { return nil }
        return result
    }

    final class Collector<T> {
        private let lock = NSLock()
        private var items: [T] = []
        func add(_ item: T) { lock.lock(); items.append(item); lock.unlock() }
        var all: [T] { lock.lock(); defer { lock.unlock() }; return items }
    }

    // MARK: run

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        // MARK: BackupRawWriter

        named("BackupRawWriter.testSparseRoundTrip") {
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            // 2 random MiB around 60 all-zero MiB (APFS keeps a hole only when it is more than a few MiB wide).
            let data = S.drive(layout: "r" + String(repeating: "z", count: 60) + "r")
            let path = dir + "/r.img"
            guard let summary = try? writeThrough(data, path: path) else { suite.expect(false, "the writer finishes"); return }
            suite.expect(fileData(path) == data, "the file holds exactly the streamed bytes")
            suite.expect(summary.bytes == 62 * UInt64(mib) && summary.skippedChunks == 60, "62 MiB, sixty all-zero chunks skipped: \(summary)")
            suite.expect(summary.sha256 == S.sha256(data), "the hash covers every byte, written or skipped")
            let allocated = BackupRawWriter.allocatedBytes(path: path) ?? .max
            suite.expect(allocated < 8 * UInt64(mib), "the zero run is a hole: \(allocated) bytes allocated for 62 MiB of which 2 MiB are random")
        }

        named("BackupRawWriter.testNonzeroAtChunkEnd") {  // B7
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            // chunk 0: only its LAST byte is set; chunk 1: zero; chunk 2: only a byte in the MIDDLE; chunk 3: zero.
            var data = S.drive(layout: "ezzz")
            data[2 * mib + 524_288] = 0x55
            let path = dir + "/e.img"
            guard let summary = try? writeThrough(data, path: path) else { suite.expect(false, "the writer finishes"); return }
            let back = fileData(path)
            suite.expect(back?.count == 4 * mib, "size exact")
            suite.expect(back?[mib - 1] == 0x7F, "a chunk whose only non-zero byte is its last byte is kept, not skipped")
            suite.expect(back?[2 * mib + 524_288] == 0x55, "a chunk whose only non-zero byte is in the middle is kept")
            suite.expect(back == data, "the file equals the stream")
            suite.expect(summary.skippedChunks == 2, "only the two really-empty chunks (1 and 3) were skipped: \(summary.skippedChunks)")
        }

        named("BackupRawWriter.testTrailingZerosKeepTheSize") {
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            let data = S.drive(layout: "rzz") + Data(count: 12_345)
            let path = dir + "/t.img"
            guard (try? writeThrough(data, path: path)) != nil else { suite.expect(false, "the writer finishes"); return }
            var info = stat()
            suite.expect(stat(path, &info) == 0 && info.st_size == 3 * Int64(mib) + 12_345,
                         "the file ends at the medium's exact size although the tail was never written: \(info.st_size)")
        }

        named("BackupRawWriter.testPartialLastChunkIsKept") {
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            var data = S.drive(layout: "rz")
            var tail = Data(count: 4096)
            tail[100] = 9
            data.append(tail)
            let path = dir + "/p.img"
            guard (try? writeThrough(data, path: path)) != nil else { suite.expect(false, "the writer finishes"); return }
            suite.expect(fileData(path) == data, "a short last chunk with data in it is written")
        }

        named("BackupRawWriter.testToolHashMismatchFails") {  // B8
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            let abc = Data("abc".utf8)
            let literal = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"  // SHA-256("abc"), FIPS 180-2
            let wrong = String(repeating: "0", count: 64)
            do {
                _ = try writeThrough(abc, path: dir + "/w.img", toolSHA: wrong)
                suite.expect(false, "a tool hash that is not the app's hash must fail the image")
            } catch let error as BackupRawWriterError {
                suite.expect(error == .toolHashMismatch(app: literal, tool: wrong), "the error carries both hashes: \(error)")
            } catch { suite.expect(false, "unexpected error \(error)") }
            suite.expect((try? writeThrough(abc, path: dir + "/ok.img", toolSHA: literal))?.sha256 == literal, "the matching hash passes")
        }

        named("BackupRawWriter.testShortOrLongStreamFails") {
            let dir = S.tempDir("raw"); defer { S.remove(dir) }
            let data = S.drive(layout: "rrr")
            do {
                _ = try writeThrough(data, path: dir + "/s.img", media: 4 * UInt64(mib), toolBytes: 4 * UInt64(mib))
                suite.expect(false, "3 MiB of a 4 MiB medium must fail")
            } catch let error as BackupRawWriterError {
                suite.expect(error == .sizeMismatch(expected: 4 * UInt64(mib), got: 3 * UInt64(mib)), "short read reported: \(error)")
            } catch { suite.expect(false, "unexpected error \(error)") }
            do {
                _ = try writeThrough(data, path: dir + "/l.img", media: 3 * UInt64(mib), toolBytes: 2 * UInt64(mib))
                suite.expect(false, "a tool that says it sent a different byte count must fail")
            } catch let error as BackupRawWriterError {
                suite.expect({ if case .sizeMismatch = error { return true } else { return false } }(), "byte-count disagreement reported: \(error)")
            } catch { suite.expect(false, "unexpected error \(error)") }
        }

        // MARK: BackupReadSession

        named("BackupReadSession.testArgvAndEnvironmentAreTheWriteRules") {
            let data = S.drive(layout: "r")
            let r = readSession(.init(image: data), media: UInt64(mib))
            defer { S.remove(r.dir) }
            let want = ["/usr/bin/sudo", "-k", "-A", "-p", "MIXER_FLASH_ASKPASS", "--", "/test/lusko-flash", "read",
                        "--source", "disk5:4242:1048576", "--protocol", "2"]
            suite.expect(r.launcher.launches.first?.argv == want, "exact sudo line: \(String(describing: r.launcher.launches.first?.argv))")
            let env = r.launcher.launches.first?.environment ?? [:]
            suite.expect(env["LUSKO_FLASH_ACTION"] == "read" && env["SUDO_ASKPASS"] == "/test/lusko-flash"
                         && env["LUSKO_FLASH_DRIVE"] == "Test Card" && env["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin",
                         "askpass wording, helper and clean PATH: \(env)")
            let forced = readSession(.init(image: data), media: UInt64(mib), force: true)
            defer { S.remove(forced.dir) }
            suite.expect(forced.launcher.launches.first?.argv.contains("--force-unmount") == true && r.launcher.launches.first?.argv.contains("--force-unmount") == false,
                         "--force-unmount only when asked")
        }

        named("BackupReadSession.testStreamBecomesAVerifiedSparseImage") {
            let data = S.drive(layout: "rzer")
            let r = readSession(.init(image: data), media: UInt64(data.count))
            defer { S.remove(r.dir) }
            guard case .complete(let summary) = r.outcome else { suite.expect(false, "the read completes: \(r.outcome)"); return }
            suite.expect(summary.sha256 == S.sha256(data) && summary.bytes == UInt64(data.count), "hash and size: \(summary)")
            suite.expect(fileData(r.path) == data, "the image holds the drive's bytes")
        }

        named("BackupReadSession.testToolHashDisagreementFails") {
            let data = S.drive(layout: "rr")
            let bad = FlashJSON.encode(.readResult(bytes: UInt64(data.count), sha256: String(repeating: "0", count: 64)))
            let r = readSession(.init(image: data, resultLine: bad), media: UInt64(data.count))
            defer { S.remove(r.dir) }
            suite.expect(r.outcome == .failed(.writer(.toolHashMismatch(app: S.sha256(data), tool: String(repeating: "0", count: 64)))),
                         "a corrupted pipe is not accepted: \(r.outcome)")
        }

        named("BackupReadSession.testBusyIsReportedForTheForceRetry") {
            let line = FlashJSON.encode(.error(code: "busy", message: "disk5 is in use", wrote: 0))
            let r = readSession(.init(exit: 5, failAfter: 0, errorLine: line), media: UInt64(mib))
            defer { S.remove(r.dir) }
            suite.expect(r.outcome == .failed(.tool(code: "busy", message: "disk5 is in use", exit: 5)), "\(r.outcome)")
            suite.expect(BackupMessages.describe(BackupReadFailure.tool(code: "busy", message: "x", exit: 5)).contains("force"),
                         "the busy message offers the forced unmount")
        }

        named("BackupReadSession.testCancelledPasswordIsNotAuthorised") {
            let r = readSession(.init(events: [], omitResult: true, exit: 1,
                                      stderrTail: "sudo: no password was provided\nsudo: a password is required\n"), media: UInt64(mib))
            defer { S.remove(r.dir) }
            suite.expect(r.outcome == .failed(.notAuthorised), "\(r.outcome)")
            let silent = readSession(.init(events: [], omitResult: true, exit: 1, stderrTail: "something else"), media: UInt64(mib))
            defer { S.remove(silent.dir) }
            suite.expect(silent.outcome == .failed(.noResult(exit: 1, detail: "something else")), "\(silent.outcome)")
        }

        named("BackupReadSession.testMissingResultFails") {
            let data = S.drive(layout: "r")
            let r = readSession(.init(image: data, omitResult: true), media: UInt64(data.count))
            defer { S.remove(r.dir) }
            suite.expect(r.outcome == .failed(.noResult(exit: 0, detail: "")), "a clean exit without a result line is not a backup: \(r.outcome)")
        }

        named("BackupReadSession.testCancelTerminatesTheTool") {
            let data = S.drive(layout: "rrrr")
            let dir = S.tempDir("read"); defer { S.remove(dir) }
            let launcher = FakeBackupReadLauncher(.init(image: data, stallAfter: UInt64(mib)))
            guard let writer = BackupRawWriter(path: dir + "/raw.partial") else { suite.expect(false, "writer"); return }
            let session = BackupReadSession(helperPath: "/test/lusko-flash", args: args(media: UInt64(data.count)), driveLabel: "Test",
                                            writer: writer, launcher: launcher)
            let outcome = runCancelling(trigger: { !launcher.launches.isEmpty }, action: {
                Thread.sleep(forTimeInterval: 0.2); session.cancel()
            }, body: { session.run() })
            suite.expect(outcome == .cancelled, "a cancel mid-stream reports cancelled: \(String(describing: outcome))")
            suite.expect(launcher.wasTerminated, "the tool was sent SIGTERM")
        }

        named("BackupReadSession.testDiskFullStopsTheRead") {  // X2
            let media = UInt64(80 * mib)
            let r = readSession(.init(streamBytes: media, pieceSize: mib), media: media, free: 100 << 20)
            defer { S.remove(r.dir) }
            suite.expect(r.outcome == .failed(.destinationFull(freeBytes: 100 << 20)), "free space under 512 MiB stops the read: \(r.outcome)")
            suite.expect(r.launcher.wasTerminated, "and the tool is told to stop")
            let roomy = readSession(.init(streamBytes: media, pieceSize: mib), media: media, free: 100 << 30)
            defer { S.remove(roomy.dir) }
            if case .complete = roomy.outcome { suite.expect(true, "with room the same read completes") } else { suite.expect(false, "with room the same read completes: \(roomy.outcome)") }
        }

        named("BackupReadSystemLauncher.testStdoutIsDataStderrIsEvents") {
            let launcher = BackupReadSystemLauncher()
            let script = """
            printf 'sudo: a diagnostic\\n' >&2
            printf '{"v":2,"t":"phase","p":"read"}\\n' >&2
            head -c 2500000 /dev/zero
            printf '{"v":2,"t":"progress","p":"read","done":1,"total":2}\\n' >&2
            """
            let bytes = Collector<Int>(), lines = Collector<String>()
            guard let process = try? launcher.launch(argv: ["/bin/sh", "-c", script], environment: ["PATH": "/usr/bin:/bin"],
                                                     onData: { bytes.add($0.count); return true }, onEventLine: { lines.add($0) }) else {
                suite.expect(false, "the stand-in launches"); return
            }
            let status = process.waitForExit()
            suite.expect(status == 0, "exit 0, got \(status)")
            suite.expect(bytes.all.reduce(0, +) == 2_500_000, "every stdout byte reaches onData: \(bytes.all.reduce(0, +))")
            suite.expect(lines.all == ["{\"v\":2,\"t\":\"phase\",\"p\":\"read\"}", "{\"v\":2,\"t\":\"progress\",\"p\":\"read\",\"done\":1,\"total\":2}"],
                         "only the v2 event lines are events: \(lines.all)")
            suite.expect(process.stderrTail.contains("a diagnostic"), "sudo's own text is kept as diagnostics, not parsed")
        }

        // MARK: BackupPreflight

        named("BackupPreflight.testDestOnSourceRefused") {  // B12
            let input = BackupPreflightInput(destinationDirectory: "/Volumes/CARD/backups", baseName: "pi", sourceDevice: "disk4",
                                             mediaBytes: 8 << 30, rootPartitionBytes: nil, shrink: false)
            func decide(_ hosting: Set<String>) -> BackupPreflightDecision {
                BackupPreflight.evaluate(input, environment: S.environment(hosting: hosting))
            }
            suite.expect(decide(["disk4"]) == .refuse(.destinationOnSource), "a destination on the drive being read is refused")
            suite.expect(decide(["disk3", "disk4"]) == .refuse(.destinationOnSource), "including a volume backed by several disks (APFS stores)")
            suite.expect(decide(["disk40"]) == .proceed(shrink: false), "disk40 is not disk4")
            suite.expect(decide(["disk1"]) == .proceed(shrink: false), "another drive is fine")
            suite.expect(decide(["disk4"]).description.isEmpty == false, "the refusal has words")
            suite.expect(BackupPreflightRefusal.destinationOnSource.message.contains("another drive"), "and tells the user what to do")
        }

        named("BackupPreflight.testSpaceRules") {
            let gib = UInt64(1 << 30)
            func decide(free: UInt64, root: UInt64?, shrink: Bool) -> BackupPreflightDecision {
                let input = BackupPreflightInput(destinationDirectory: "/d", baseName: "pi", sourceDevice: "disk4",
                                                 mediaBytes: 8 * gib, rootPartitionBytes: root, shrink: shrink)
                return BackupPreflight.evaluate(input, environment: S.environment(free: free))
            }
            // media 8 GiB, root 2 GiB: plain needs 9 GiB, shrink needs 11 GiB.
            suite.expect(decide(free: 11 * gib, root: 2 * gib, shrink: true) == .proceed(shrink: true), "11 GiB: shrink fits")
            suite.expect(decide(free: 11 * gib - 1, root: 2 * gib, shrink: true) == .withoutShrinkOnly(neededWithShrink: 11 * gib), "just under 11 GiB: offer a backup without shrinking")
            suite.expect(decide(free: 9 * gib, root: 2 * gib, shrink: false) == .proceed(shrink: false), "9 GiB: a plain backup fits")
            suite.expect(decide(free: 9 * gib - 1, root: 2 * gib, shrink: false) == .refuse(.spaceLow(neededBytes: 9 * gib, freeBytes: 9 * gib - 1)), "under 9 GiB a plain backup is refused")
            suite.expect(decide(free: 8 * gib, root: 2 * gib, shrink: true) == .refuse(.spaceLow(neededBytes: 9 * gib, freeBytes: 8 * gib)), "not even a plain backup fits")
            suite.expect(decide(free: 15 * gib, root: nil, shrink: true) == .withoutShrinkOnly(neededWithShrink: 17 * gib), "an unknown root partition is assumed to be the whole medium")
        }

        named("BackupPreflight.testOtherRefusals") {
            let input = BackupPreflightInput(destinationDirectory: "/d", baseName: "pi", sourceDevice: "disk4",
                                             mediaBytes: 1 << 30, rootPartitionBytes: nil, shrink: false)
            var env = S.environment()
            env.jobRunning = { true }
            suite.expect(BackupPreflight.evaluate(input, environment: env) == .refuse(.busy), "one Flash job at a time")
            env = S.environment(); env.directoryExists = { _ in false }
            suite.expect(BackupPreflight.evaluate(input, environment: env) == .refuse(.destinationMissing), "missing folder")
            env = S.environment(); env.isWritableDirectory = { _ in false }
            suite.expect(BackupPreflight.evaluate(input, environment: env) == .refuse(.destinationNotWritable), "read-only folder")
            env = S.environment(); env.freeSpace = { _ in nil }
            suite.expect(BackupPreflight.evaluate(input, environment: env) == .refuse(.spaceUnknown), "unknown free space is not assumed fine")
            var bad = input; bad.baseName = "a/b"
            suite.expect(BackupPreflight.evaluate(bad, environment: S.environment()) == .refuse(.badName), "a name with a slash")
        }

        // MARK: BackupPipeline

        named("BackupPipeline.testPlainBackupEndsInARestorableArchive") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rzrezr")
            let launcher = FakeBackupReadLauncher(.init(image: data))
            let stages = Collector<BackupProgress>()
            let result = pipeline(launcher).run(S.request(media: UInt64(data.count), dir: dir, format: .tarXz)) { stages.add($0) }
            guard case .completed(let done) = result else { suite.expect(false, "the backup completes: \(result)"); return }
            suite.expect(S.listing(dir) == ["pi.tar.xz", "pi.tar.xz.lusko.json", "pi.tar.xz.sha256"], "only the artifact and its two sidecars remain: \(S.listing(dir))")
            suite.expect(done.artifactPath == dir + "/pi.tar.xz" && !done.shrunk && !done.repaired && done.keptImages.isEmpty, "\(done)")
            suite.expect(done.imageSHA256 == S.sha256(data) && done.imageBytes == UInt64(data.count), "image hash and size are the drive's")
            suite.expect(shasumCheck(dir: dir, file: "pi.tar.xz.sha256") == 0, "`shasum -a 256 -c` accepts the .sha256 sidecar")
            if let restored = try? LuskoFlashRestoreSource.prepare(path: dir + "/pi.tar.xz") {
                suite.expect(restored.source.sha256 == S.sha256(data) && restored.source.bytes == UInt64(data.count), "the archive decodes to the drive's bytes")
                suite.expect(restored.checksum == .verified, "the restore path accepts the sidecars")
                suite.expect(restored.meta?.format == "tar.xz" && restored.meta?.shrunk == false && restored.meta?.table == "none"
                             && restored.meta?.sourceMediaBytes == UInt64(data.count) && restored.meta?.sourceModel == "Test Card, 6 MiB"
                             && restored.meta?.repaired == nil && restored.meta?.imageSha256 == S.sha256(data), "sidecar metadata: \(String(describing: restored.meta))")
            } else { suite.expect(false, "the restore path can read the artifact") }
            let seen = stages.all
            var order: [BackupStage] = []
            for p in seen where order.last != p.stage { order.append(p.stage) }
            suite.expect(order == [.reading, .compressing, .verifying, .finishing], "phases run in order: \(order)")
            suite.expect(zip(seen, seen.dropFirst()).allSatisfy { $0.overall <= $1.overall + 1e-9 } && seen.last?.overall == 1, "overall progress never goes backwards and ends at 1")
        }

        named("BackupPipeline.testPlainImageFormat") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rzr")
            let stages = Collector<BackupProgress>()
            let result = pipeline(FakeBackupReadLauncher(.init(image: data))).run(S.request(media: UInt64(data.count), dir: dir, format: .img)) { stages.add($0) }
            guard case .completed(let done) = result else { suite.expect(false, "completes: \(result)"); return }
            suite.expect(S.listing(dir) == ["pi.img", "pi.img.lusko.json", "pi.img.sha256"], "\(S.listing(dir))")
            suite.expect(fileData(dir + "/pi.img") == data && done.artifactPath == dir + "/pi.img", "the artifact is the image itself")
            suite.expect(shasumCheck(dir: dir, file: "pi.img.sha256") == 0, "shasum -c accepts it")
            suite.expect(!stages.all.contains { $0.stage == .compressing } && stages.all.contains { $0.stage == .verifying }, "no compress phase, still a verify phase")
        }

        named("BackupPipeline.testCorruptArchiveCaught") {  // B10
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rrzr")
            // Runs the REAL bsdtar, exits 0, then cuts the archive in half: the "exit 0, wrong archive" failure.
            let stub = stubBsdtar(in: dir, body: "/usr/bin/bsdtar \"$@\"\nrc=$?\nsize=$(stat -f %z \"$OUT\")\ndd if=\"$OUT\" of=\"$OUT.cut\" bs=1 count=$((size / 2)) 2>/dev/null\nmv \"$OUT.cut\" \"$OUT\"\nexit $rc")
            let result = pipeline(FakeBackupReadLauncher(.init(image: data)), bsdtar: stub)
                .run(S.request(media: UInt64(data.count), dir: dir, format: .tarGz))
            guard case .failed(let failure) = result else { suite.expect(false, "a truncated archive must fail the backup, got \(result)"); return }
            suite.expect(failure.stage == .verifying, "caught by the verify stage: \(failure.stage)")
            if case .verify = failure.reason { suite.expect(true, "reported as a verification failure") } else { suite.expect(false, "reason: \(failure.reason)") }
            suite.expect(S.listing(dir) == ["fake-bsdtar", "pi.img"], "no artifact, no partial; the complete image is kept: \(S.listing(dir))")
            suite.expect(fileData(dir + "/pi.img") == data && failure.keptImages == [dir + "/pi.img"], "and it is the drive's bytes")
        }

        named("BackupPipeline.testCancelKeepsImage") {  // B11
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rzrr")
            let marker = dir + "/started"
            let stub = stubBsdtar(in: dir, body: "touch '\(marker)'\nexec sleep 60")
            let engine = pipeline(FakeBackupReadLauncher(.init(image: data)), bsdtar: stub)
            let request = S.request(media: UInt64(data.count), dir: dir, format: .tarXz)
            let result = runCancelling(trigger: { FileManager.default.fileExists(atPath: marker) }, action: { engine.cancel() },
                                       body: { engine.run(request) })
            guard case .cancelled(let cancelled)? = result else { suite.expect(false, "a cancel in compress reports cancelled: \(String(describing: result))"); return }
            suite.expect(cancelled.stage == .compressing, "cancelled while compressing: \(cancelled.stage)")
            suite.expect(cancelled.keptImages == [dir + "/pi.img"] && fileData(dir + "/pi.img") == data,
                         "the complete image is KEPT and byte-identical: \(cancelled.keptImages)")
            suite.expect(S.listing(dir) == ["fake-bsdtar", "pi.img", "started"], "the archive partial is gone and nothing else was made: \(S.listing(dir))")
        }

        named("BackupPipeline.testCancelDuringReadDeletesPartial") {  // X3
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rrrr")
            let launcher = FakeBackupReadLauncher(.init(image: data, stallAfter: UInt64(mib)))
            let engine = pipeline(launcher)
            let request = S.request(media: UInt64(data.count), dir: dir, format: .img)
            let result = runCancelling(trigger: { !launcher.launches.isEmpty }, action: { Thread.sleep(forTimeInterval: 0.2); engine.cancel() },
                                       body: { engine.run(request) })
            guard case .cancelled(let cancelled)? = result else { suite.expect(false, "cancelled: \(String(describing: result))"); return }
            suite.expect(cancelled.stage == .reading && cancelled.keptImages.isEmpty, "a cancel in the read keeps nothing: \(cancelled)")
            suite.expect(S.listing(dir).isEmpty, "the incomplete image is deleted (an incomplete disk image is a trap): \(S.listing(dir))")
        }

        named("BackupPipeline.testFailedReadLeavesNothing") {  // X4
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rrrr")
            let line = FlashJSON.encode(.error(code: "io", message: "read error", wrote: 0))
            let result = pipeline(FakeBackupReadLauncher(.init(image: data, exit: 5, failAfter: UInt64(mib), errorLine: line)))
                .run(S.request(media: UInt64(data.count), dir: dir, format: .img))
            guard case .failed(let failure) = result else { suite.expect(false, "a tool failure fails the backup: \(result)"); return }
            suite.expect(failure.stage == .reading && failure.reason == .read(.tool(code: "io", message: "read error", exit: 5)), "\(failure)")
            suite.expect(S.listing(dir).isEmpty, "the partial image is deleted: \(S.listing(dir))")
        }

        named("BackupPipeline.testHashDisagreementLeavesNothing") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rr")
            let bad = FlashJSON.encode(.readResult(bytes: UInt64(data.count), sha256: String(repeating: "f", count: 64)))
            let result = pipeline(FakeBackupReadLauncher(.init(image: data, resultLine: bad)))
                .run(S.request(media: UInt64(data.count), dir: dir, format: .img))
            if case .failed(let failure) = result, case .read(.writer(.toolHashMismatch)) = failure.reason { suite.expect(true, "rejected") }
            else { suite.expect(false, "a tool/app hash disagreement fails the backup: \(result)") }
            suite.expect(S.listing(dir).isEmpty, "and no image is left: \(S.listing(dir))")
        }

        named("BackupPipeline.testPreflightRefusalNeverStartsTheTool") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "r")
            let onSource = FakeBackupReadLauncher(.init(image: data))
            let r1 = pipeline(onSource, environment: S.environment(hosting: ["disk5"])).run(S.request(media: UInt64(data.count), dir: dir, format: .img))
            suite.expect(r1 == .failed(BackupFailure(stage: .preflight, reason: .preflight(.destinationOnSource), keptImages: [])), "\(r1)")
            let tight = FakeBackupReadLauncher(.init(image: data))
            let r2 = pipeline(tight, environment: S.environment(free: 1 << 20)).run(S.request(media: UInt64(data.count), dir: dir, format: .img))
            if case .failed(let failure) = r2, case .preflight(.spaceLow) = failure.reason { suite.expect(true, "space") } else { suite.expect(false, "low space refuses: \(r2)") }
            suite.expect(onSource.launches.isEmpty && tight.launches.isEmpty, "the tool (and so the password prompt) never ran")
            suite.expect(S.listing(dir).isEmpty, "nothing was created")
        }

        named("BackupPipeline.testShrinkThatCannotFitIsOfferedWithout") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "r")
            let launcher = FakeBackupReadLauncher(.init(image: data))
            let helpers = LuskoFlashE2fsHelpers(e2fsck: URL(fileURLWithPath: "/nonexistent/e2fsck"), resize2fs: URL(fileURLWithPath: "/nonexistent/resize2fs"))
            // 1 MiB medium: plain needs 1 MiB + 1 GiB; shrink adds the (assumed whole-medium) root partition.
            let free = UInt64(mib) + (1 << 30) + 1
            let result = pipeline(launcher, environment: S.environment(free: free), e2fs: helpers)
                .run(S.request(media: UInt64(data.count), dir: dir, format: .img, shrink: true))
            if case .failed(let failure) = result, case .shrinkDoesNotFit(let needed) = failure.reason {
                suite.expect(needed == 2 * UInt64(mib) + (1 << 30), "the shrink needs the root partition on top: \(needed)")
            } else { suite.expect(false, "expected the 'back up without shrinking' offer, got \(result)") }
            suite.expect(launcher.launches.isEmpty, "nothing was started")
        }

        named("BackupPipeline.testShrinkUnavailableStillBacksUpWithTheReason") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rz")
            let result = pipeline(FakeBackupReadLauncher(.init(image: data)))
                .run(S.request(media: UInt64(data.count), dir: dir, format: .zip, shrink: true))
            guard case .completed(let done) = result else { suite.expect(false, "completes unshrunk: \(result)"); return }
            suite.expect(!done.shrunk && done.shrinkNote?.contains("not available") == true, "the reason is in the result: \(String(describing: done.shrinkNote))")
            suite.expect(S.listing(dir) == ["pi.zip", "pi.zip.lusko.json", "pi.zip.sha256"], "\(S.listing(dir))")
        }

        named("BackupPipeline.testKeepUnshrunkImageOption") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rzr")
            var request = S.request(media: UInt64(data.count), dir: dir, format: .tarGz)
            request.keepRaw = true
            let result = pipeline(FakeBackupReadLauncher(.init(image: data))).run(request)
            guard case .completed(let done) = result else { suite.expect(false, "completes: \(result)"); return }
            suite.expect(done.keptImages == [dir + "/pi.img"] && fileData(dir + "/pi.img") == data, "the unshrunk image is kept on request: \(done.keptImages)")
        }

        named("BackupPipeline.testSourceIsRemountedOrEjectedAfterwards") {
            let data = S.drive(layout: "rz")
            for (afterwards, want) in [(BackupAfterwards.mount, "mountDisk"), (.eject, "eject")] {
                let dir = S.tempDir("pipe"); defer { S.remove(dir) }
                let runner = RecordingRunner()
                var request = S.request(media: UInt64(data.count), dir: dir, format: .img)
                request.afterwards = afterwards
                _ = pipeline(FakeBackupReadLauncher(.init(image: data)), runner: runner).run(request)
                suite.expect(runner.commands == [["/usr/sbin/diskutil", want, "/dev/disk5"]], "\(afterwards): \(runner.commands)")
            }
            // A failed read leaves the drive unmounted too, so it is remounted as well.
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let runner = RecordingRunner()
            let line = FlashJSON.encode(.error(code: "io", message: "x", wrote: 0))
            _ = pipeline(FakeBackupReadLauncher(.init(exit: 5, failAfter: 0, errorLine: line)), runner: runner)
                .run(S.request(media: UInt64(mib), dir: dir, format: .img))
            suite.expect(runner.commands == [["/usr/sbin/diskutil", "mountDisk", "/dev/disk5"]], "after a failure: \(runner.commands)")
        }

        named("BackupPipeline.testOneJobAtATime") {
            let dir = S.tempDir("pipe"); defer { S.remove(dir) }
            let data = S.drive(layout: "rrrr")
            let slow = FakeBackupReadLauncher(.init(image: data, stallAfter: UInt64(mib)))
            let first = pipeline(slow)
            let request = S.request(media: UInt64(data.count), dir: dir, format: .img)
            let second = FakeBackupReadLauncher(.init(image: data))
            let refused = runCancelling(trigger: { !slow.launches.isEmpty }, action: {
                _ = self.pipeline(second).run(request)
                first.cancel()
            }, body: { first.run(request) })
            suite.expect({ if case .cancelled? = refused { return true } else { return false } }(), "the first job ends cancelled: \(String(describing: refused))")
            suite.expect(second.launches.isEmpty, "a second backup never started while the first held the Flash lock")
            let again = self.pipeline(FakeBackupReadLauncher(.init(image: data))).run(request)
            if case .completed = again { suite.expect(true, "and the lock is released afterwards") } else { suite.expect(false, "lock released: \(again)") }
        }

        named("BackupProgressModel.testWeights") {
            func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
            suite.expect(close(BackupProgressModel.overall(stage: .reading, fraction: 0.5, shrink: true), 0.225), "read half-way with shrink")
            suite.expect(close(BackupProgressModel.overall(stage: .reading, fraction: 0.5, shrink: false), 0.3), "the shrink's share is redistributed when it is off")
            suite.expect(close(BackupProgressModel.overall(stage: .compressing, fraction: 0, shrink: true), 0.7), "compress starts at 70% with shrink")
            suite.expect(close(BackupProgressModel.overall(stage: .compressing, fraction: 0, shrink: false), 0.6), "and at 60% without")
            suite.expect(close(BackupProgressModel.overall(stage: .finishing, fraction: 1, shrink: true), 1), "finishing is 100%")
            suite.expect(close(BackupProgressModel.overall(stage: .shrinking, fraction: nil, shrink: false), 0.6), "an indeterminate stage counts as its start")
        }

        named("BackupMessages.testWording") {
            suite.expect(BackupMessages.describe(BackupReadFailure.writer(.io(ENOSPC))).contains("full"), "ENOSPC says the destination is full")
            suite.expect(BackupMessages.describe(BackupReadFailure.notAuthorised).contains("password"), "password cancelled")
            suite.expect(BackupMessages.describe(BackupFailureReason.shrink("x")).contains("unshrunk image was kept"), "a shrink failure says the raw image survived")
            suite.expect(BackupMessages.describe(BackupFailureReason.compress("x")).contains("image was kept"), "so does a compress failure")
            suite.expect(BackupMessages.describe(LuskoFlashShrinkFailure.fsck(exit: 8)) == "the filesystem check exited 8", "fsck status is named")
        }

        named("ShrinkImageResult.testSummaryCallsOutRepairs") {
            let clean = ShrinkImageResult.shrunk(inputBytes: 8_000_000_000, outputBytes: 2_000_000_000, repaired: false, outputPath: "/x")
            let repaired = ShrinkImageResult.shrunk(inputBytes: 8_000_000_000, outputBytes: 2_000_000_000, repaired: true, outputPath: "/x")
            suite.expect(!clean.summary.contains("repair"), "a clean shrink does not mention repairs: \(clean.summary)")
            suite.expect(repaired.summary.contains("repairs") && repaired.summary.contains("original file is unchanged"), "a repaired shrink says so: \(repaired.summary)")
            suite.expect(ShrinkImageResult.cancelled.summary.contains("unchanged"), "cancel leaves the file alone")
        }

        return count
    }
}

private extension BackupPreflightDecision {
    var description: String {
        switch self {
        case .refuse(let reason): return reason.message
        case .proceed: return "proceed"
        case .withoutShrinkOnly: return "without shrink"
        }
    }
}
