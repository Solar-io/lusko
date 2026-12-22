// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.3: backup archive writer (BackupArchive), archive reader (LuskoFlashArchiveReader,
// libarchive via dlopen), the archive rows of the restore source table, and the .sha256 /
// .lusko.json sidecars. Fixtures: Tests/Fixtures/flash (make-archive-fixtures.py). Every expected
// value is a hardcoded literal. Mutations B9, B13, B21 (Tests/LuskoFlashArchiveMutations.sh).

import CryptoKit
import Foundation

enum LuskoFlashArchiveTests {
    static let smallSHA = "d196c1c1428229128e04f1884d58a7dcd909103ec533bf71f2ef9135df4bff7b"
    static let smallBytes: UInt64 = 131_072
    static let sparseSHA = "05518621fc430c1b1003f0a16b1c74b231f91ec2f4ed45f5ab34f1c5ce2bd379"
    static var dir: URL { LuskoFlashPolicyTests.fixtures }
    static func fixture(_ name: String) -> String { dir.appendingPathComponent(name).path }

    static func tempDir(_ label: String) -> String {
        let path = NSTemporaryDirectory() + "lusko-archive-\(label)-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func remove(_ path: String) { try? FileManager.default.removeItem(atPath: path) }

    static func copy(_ name: String, to dest: String, as newName: String? = nil) -> String {
        let target = (dest as NSString).appendingPathComponent(newName ?? name)
        try? FileManager.default.copyItem(atPath: fixture(name), toPath: target)
        return target
    }

    static func prepared(_ path: String) throws -> FlashPreparedSource {
        try FlashSourceReader.prepare(plan: FlashSourceReader.plan(path: path))
    }

    static func planError(_ name: String) -> FlashSourceError? {
        do { _ = try FlashSourceReader.plan(path: fixture(name)); return nil } catch { return error as? FlashSourceError }
    }

    static func prepareError(_ path: String) -> FlashSourceError? {
        do { _ = try LuskoFlashRestoreSource.prepare(path: path); return nil } catch { return error as? FlashSourceError }
    }

    /// A fake bsdtar: a shell script that runs `body` with $OUT set to the `-f` argument.
    static func stubTool(in dir: String, body: String) -> String {
        let path = (dir as NSString).appendingPathComponent("fake-bsdtar")
        let script = "#!/bin/sh\nOUT=\"\"\nwhile [ $# -gt 0 ]; do if [ \"$1\" = \"-f\" ]; then OUT=\"$2\"; fi; shift; done\n\(body)\n"
        try? script.write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o755)
        return path
    }

    static func sha256(ofFile path: String) -> String? { try? LuskoFlashRestoreSource.fileSHA256(path: path) }

    static func hexOf(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    static func run(_ suite: TestSuite) -> Int {
        var count = 0
        func named(_ name: String, _ body: () -> Void) { count += 1; suite.run(name, body) }

        // MARK: source table

        named("FlashArchiveSources.testExtensionTable") {
            let table: [(String, FlashSourceKind?)] = [
                ("a.dd", .raw), ("a.RAW", .raw), ("a.dump", .raw), ("a.img", .raw),
                ("a.bz", .bzip2), ("a.img.bz2", .bzip2), ("a.img.gz", .gzip), ("a.img.xz", .xz),
                ("a.img.lz", .archive), ("a.LZ", .archive),
                ("a.tar", .archive), ("a.tar.gz", .archive), ("a.tgz", .archive), ("a.tar.bz2", .archive),
                ("a.tbz", .archive), ("a.tar.xz", .archive), ("a.txz", .archive), ("a.tar.lz", .archive),
                ("a.TAR.GZ", .archive), ("a.7z", .archive), ("a.rar", .archive),
                ("a.gz", .gzip), ("a.zip", .zip), ("a.tar.zst", nil), ("a.zst", nil), ("a.txt", nil)]
            for (name, kind) in table {
                suite.expect(FlashSources.kind(forPath: name) == kind, "\(name) -> \(String(describing: kind))")
            }
            suite.expect(FlashArchiveSources.isSingleStream(path: "x.img.lz"), "a bare .lz is a single stream")
            suite.expect(!FlashArchiveSources.isSingleStream(path: "x.tar.lz"), "a .tar.lz is a container")
            suite.expect(!FlashArchiveSources.isSingleStream(path: "x.7z"), "a .7z is a container")
        }

        named("ArchiveReader.testPickEntryRules") {
            func pick(_ names: [String]) -> Result<String, FlashSourceError> { FlashArchiveSources.pickEntry(names) }
            suite.expect(pick(["README", "pi/a.dd"]) == .success("pi/a.dd"), "one .dd among noise")
            suite.expect(pick(["x.dump"]) == .success("x.dump"), "a .dump")
            suite.expect(pick(["notes.txt"]) == .failure(.archiveHasNoImage), "no image")
            suite.expect(pick(["a.img", "b.iso"]) == .failure(.archiveHasSeveralImages(["a.img", "b.iso"])), "two images")
            suite.expect(pick(["._a.img", "__MACOSX/b.img"]) == .failure(.archiveHasNoImage), "resource forks ignored")
        }

        // B21: several images in one archive must be refused, never "first wins".
        named("ArchiveReader.testSeveralImagesRefused") {
            suite.expect(LuskoFlashArchiveReader.isAvailable, "libarchive loads on this macOS")
            let both = FlashSourceError.archiveHasSeveralImages(["a.img", "b.iso"])
            suite.expect(planError("two-images.tar.gz") == both, "tar.gz with two images: \(String(describing: planError("two-images.tar.gz")))")
            suite.expect(planError("two-images.7z") == both, "7z with two images: \(String(describing: planError("two-images.7z")))")
        }

        named("ArchiveReader.testNoImageRefused") {
            suite.expect(planError("no-image.7z") == .archiveHasNoImage, "7z without an image: \(String(describing: planError("no-image.7z")))")
            suite.expect(planError("archive/libarchive-rar5-stored.rar") == .archiveHasNoImage, "rar5 holding only helloworld.txt")
        }

        named("ArchiveReader.testEveryRestoreFormatDecodesToThePinnedImage") {
            let tmp = tempDir("formats"); defer { remove(tmp) }
            // The tar is made here with bsdtar so a 128 KiB .tar is not committed.
            let tarPath = (tmp as NSString).appendingPathComponent("image.tar")
            let stage = tempDir("stage"); defer { remove(stage) }
            let unpack = Process()
            unpack.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
            unpack.arguments = ["-xf", fixture("image.tar.gz"), "-C", stage]
            try? unpack.run(); unpack.waitUntilExit()
            let make = Process()
            make.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
            make.arguments = ["-c", "--format", "pax", "-f", tarPath, "-C", stage, "--", "image.img"]
            try? make.run(); make.waitUntilExit()
            let small = stage + "/image.img"
            for ext in ["dd", "dump", "raw"] { try? FileManager.default.copyItem(atPath: small, toPath: tmp + "/pi.\(ext)") }
            let names = ["image.tar.gz", "image.tgz", "image.tar.bz2", "image.tbz", "image.tar.xz", "image.txz",
                         "image.tar.lz", "image.7z", "image.img.lz", "image.img.bz", "image-v4.rar", "image-v5.rar"]
            var paths = names.map { fixture($0) }
            paths += [tarPath, tmp + "/pi.dd", tmp + "/pi.dump", tmp + "/pi.raw"]
            suite.expect(paths.count == 16, "sixteen restore source formats are exercised, got \(paths.count)")
            for path in paths {
                let result = try? prepared(path)
                suite.expect(result?.bytes == smallBytes && result?.sha256 == smallSHA,
                             "\((path as NSString).lastPathComponent): \(String(describing: result))")
            }
        }

        named("ArchiveReader.testPaxSparseTarDecodesToTheFullLogicalImage") {
            let p = try? prepared(fixture("sparse.tar.gz"))
            suite.expect(p?.bytes == 16_777_216 && p?.sha256 == sparseSHA, "16 MiB sparse tar.gz: \(String(describing: p))")
        }

        named("ArchiveReader.testThirdPartyRarSamples") {
            guard let reader = LuskoFlashArchiveReader.shared else { suite.expect(false, "libarchive unavailable"); return }
            func decoded(_ name: String, _ entry: String) -> (Int, String)? {
                var hasher = SHA256(); var total = 0
                do {
                    try reader.decode(path: fixture(name), entry: entry, cancel: { false }) { bytes in
                        hasher.update(bufferPointer: bytes); total += bytes.count
                    }
                } catch { return nil }
                return (total, hexOf(hasher.finalize()))
            }
            let v4 = decoded("archive/libarchive-rar4-noeof.rar", "test.txt")
            suite.expect(v4?.0 == 20 && v4?.1 == "5a5f16e01faf8adf92eb4499a2d3e93010c4b41dbb7f698f4a8466d9f58e6dd2", "rar v4: \(String(describing: v4))")
            let v5s = decoded("archive/libarchive-rar5-stored.rar", "helloworld.txt")
            suite.expect(v5s?.0 == 29 && v5s?.1 == "fef9ad8cf601b43f76c6320075f62267c6e5c0a526d750a70b80c919a4a0aad8", "rar v5 stored: \(String(describing: v5s))")
            let v5c = decoded("archive/libarchive-rar5-compressed.rar", "test.bin")
            suite.expect(v5c?.0 == 1200 && v5c?.1 == "588870a2dade35c2650fbb7898c9a9c7f21fce7c281198604e8d0c9737f2c375", "rar v5 compressed: \(String(describing: v5c))")
            let entries = try? reader.entries(path: fixture("archive/libarchive-rar5-compressed.rar"))
            suite.expect(entries?.map { $0.path } == ["test.bin"] && entries?.first?.size == 1200, "entry listing: \(String(describing: entries))")
        }

        named("ArchiveReader.testDamagedAndEncryptedAreRefused") {
            let truncated = (try? prepared(fixture("truncated.tar.xz")))
            suite.expect(truncated == nil, "a truncated tar.xz must not yield a hash")
            if case .decoderFailed? = prepareError(fixture("truncated.tar.xz")) {} else {
                suite.expect(false, "truncated.tar.xz is a decoderFailed, got \(String(describing: prepareError(fixture("truncated.tar.xz"))))")
            }
            let enc = prepareError(fixture("encrypted.7z"))
            suite.expect(enc == .encryptedArchive || { if case .decoderFailed? = enc { return true } else { return false } }(),
                         "an encrypted 7z is refused before any prompt: \(String(describing: enc))")
            suite.expect(LuskoFlashArchiveReader(libraryPath: "/nonexistent/libarchive.dylib") == nil,
                         "a missing library degrades to unavailable instead of crashing")
        }

        // MARK: writer

        named("BackupArchive.testArgvIsExact") {
            let a = { (f: BackupArchiveFormat) in BackupArchive.argv(format: f, dir: "/d", entry: "pi.img", out: "/o/pi.x") }
            let tail = ["--no-mac-metadata", "-f", "/o/pi.x", "-C", "/d", "--", "pi.img"]
            suite.expect(a(.img) == nil, "the plain image runs no tool")
            suite.expect(a(.imgGz) == ["/usr/bin/bsdtar", "-c", "--format", "raw", "-z"] + tail, "img.gz")
            suite.expect(a(.imgXz) == ["/usr/bin/bsdtar", "-c", "--format", "raw", "-J"] + tail, "img.xz")
            suite.expect(a(.imgBz2) == ["/usr/bin/bsdtar", "-c", "--format", "raw", "-j"] + tail, "img.bz2")
            suite.expect(a(.imgLz) == ["/usr/bin/bsdtar", "-c", "--format", "raw", "--lzip"] + tail, "img.lz")
            suite.expect(a(.zip) == ["/usr/bin/bsdtar", "-c", "--format", "zip"] + tail, "zip")
            suite.expect(a(.tarGz) == ["/usr/bin/bsdtar", "-c", "--format", "pax", "-z"] + tail, "tar.gz is pax")
            suite.expect(a(.tarBz2) == ["/usr/bin/bsdtar", "-c", "--format", "pax", "-j"] + tail, "tar.bz2 is pax")
            suite.expect(a(.tarXz) == ["/usr/bin/bsdtar", "-c", "--format", "pax", "-J"] + tail, "tar.xz is pax")
            suite.expect(a(.tarLz) == ["/usr/bin/bsdtar", "-c", "--format", "pax", "--lzip"] + tail, "tar.lz is pax")
            suite.expect(a(.sevenZ) == ["/usr/bin/bsdtar", "-c", "--format", "7zip", "--options", "7zip:compression=lzma2"] + tail, "7z lzma2")
            let dash = BackupArchive.argv(format: .tarGz, dir: "/d", entry: "-rf.img", out: "/o/x")
            suite.expect(dash?.suffix(2) == ["--", "-rf.img"], "an entry that looks like an option follows `--`")
            suite.expect(BackupArchive.validEntryName("pi.img") && !BackupArchive.validEntryName("a/b.img") && !BackupArchive.validEntryName(""),
                         "entry names are bare file names")
            suite.expect(BackupArchive.fileName(base: "pi", format: .tarXz) == "pi.tar.xz" && BackupArchive.fileName(base: "pi", format: .sevenZ) == "pi.7z",
                         "output names")
            suite.expect(BackupArchiveFormat.allCases.count == 11, "eleven formats")
        }

        named("BackupArchive.testEveryFormatRoundTripsThroughTheRestoreDecoder") {
            let tmp = tempDir("rt"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            var done = 0
            for format in BackupArchiveFormat.allCases {
                let out = tmp + "/" + BackupArchive.fileName(base: "pi-\(format.rawValue)", format: format)
                do {
                    let artifact = try BackupArchive.write(format: format, imagePath: image, outPath: out,
                                                           imageSHA256: LuskoFlashSourcesTests.imageSHA)
                    let back = try prepared(out)
                    suite.expect(back.bytes == LuskoFlashSourcesTests.imageBytes && back.sha256 == LuskoFlashSourcesTests.imageSHA,
                                 "\(format): decodes back to the pinned image")
                    suite.expect(artifact.artifactSHA256 == sha256(ofFile: out) && artifact.imageBytes == LuskoFlashSourcesTests.imageBytes,
                                 "\(format): artifact hash matches the file")
                    suite.expect(!FileManager.default.fileExists(atPath: out + ".partial"), "\(format): staging removed")
                    done += 1
                } catch { suite.expect(false, "\(format): \(error)") }
            }
            suite.expect(done == 11, "all eleven formats round-tripped, got \(done)")
            suite.expect(FileManager.default.fileExists(atPath: image), "the image is untouched")
        }

        // B9: tar.* must be pax. A 9 GiB sparse image through ustar leaves a 29-byte, empty archive
        // and bsdtar exits 0; only the decode-back catches it.
        named("BackupArchive.testPax9GiB") {
            let tmp = tempDir("big"); defer { remove(tmp) }
            let image = tmp + "/big.img"
            let size: UInt64 = 9 * 1024 * 1024 * 1024
            FileManager.default.createFile(atPath: image, contents: nil)
            var sparseOK = false
            if let handle = FileHandle(forWritingAtPath: image) {
                let mark = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
                for offset: UInt64 in [0, 8 * 1024 * 1024 * 1024 + 4096, size - 4096] {
                    try? handle.seek(toOffset: offset); try? handle.write(contentsOf: mark)
                }
                try? handle.close()
                var st = stat()
                sparseOK = stat(image, &st) == 0 && UInt64(st.st_size) == size && UInt64(st.st_blocks) * 512 < 64 * 1024 * 1024
            }
            suite.expect(sparseOK, "a 9 GiB sparse file could be created (the filesystem keeps holes)")
            guard sparseOK else { return }
            let expected = (try? LuskoFlashRestoreSource.fileSHA256(path: image)) ?? "unhashed"
            let out = tmp + "/big.tar.gz"
            do {
                let artifact = try BackupArchive.write(format: .tarGz, imagePath: image, outPath: out, imageSHA256: expected)
                suite.expect(artifact.imageBytes == size, "the artifact records 9663676416 bytes: \(artifact.imageBytes)")
                suite.expect(artifact.bytes > 100 && artifact.bytes < 1_000_000, "a sparse pax archive is small but not empty: \(artifact.bytes)")
                let back = try prepared(out)
                suite.expect(back.bytes == size && back.sha256 == expected, "decodes to all 9 GiB with the same hash")
            } catch { suite.expect(false, "a 9 GiB tar.gz must be written and verified: \(error)") }
        }

        named("BackupArchive.testCorruptArchiveCaughtByTheDecodeBack") {
            let tmp = tempDir("corrupt"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let stub = stubTool(in: tmp, body: "printf 'not an archive' > \"$OUT\"; exit 0")
            var failure: BackupArchiveError?
            do {
                _ = try BackupArchive.write(format: .tarXz, imagePath: image, outPath: tmp + "/pi.tar.xz", bsdtar: stub)
            } catch { failure = error as? BackupArchiveError }
            if case .verificationFailed? = failure {} else { suite.expect(false, "a tool that exits 0 with garbage must fail verification, got \(String(describing: failure))") }
            suite.expect(!FileManager.default.fileExists(atPath: tmp + "/pi.tar.xz"), "nothing was published")
            suite.expect(!FileManager.default.fileExists(atPath: tmp + "/pi.tar.xz.partial"), "staging removed")
            suite.expect(FileManager.default.fileExists(atPath: image), "the image is kept")
            // A tool that exits 0 with a VALID but different archive: only the hash comparison notices.
            let other = stubTool(in: tmp, body: "printf 'a different image' | /usr/bin/gzip -n > \"$OUT\"; exit 0")
            var wrong: BackupArchiveError?
            do {
                _ = try BackupArchive.write(format: .imgGz, imagePath: image, outPath: tmp + "/pi.img.gz",
                                            imageSHA256: LuskoFlashSourcesTests.imageSHA, bsdtar: other)
            } catch { wrong = error as? BackupArchiveError }
            if case .verificationFailed? = wrong {} else { suite.expect(false, "a valid archive of other bytes must fail verification, got \(String(describing: wrong))") }
            suite.expect(!FileManager.default.fileExists(atPath: tmp + "/pi.img.gz"), "the wrong archive was not published")
        }

        named("BackupArchive.testCancelKeepsTheImage") {
            let tmp = tempDir("cancel"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let stub = stubTool(in: tmp, body: "printf x > \"$OUT\"; exec sleep 30")
            var failure: BackupArchiveError?
            let started = Date()
            do {
                _ = try BackupArchive.write(format: .tarXz, imagePath: image, outPath: tmp + "/pi.tar.xz", bsdtar: stub,
                                            cancel: { Date().timeIntervalSince(started) > 0.5 })
            } catch { failure = error as? BackupArchiveError }
            suite.expect(failure == .cancelled, "cancel throws cancelled: \(String(describing: failure))")
            suite.expect(Date().timeIntervalSince(started) < 10, "the tool was terminated, not waited for")
            suite.expect(FileManager.default.fileExists(atPath: image), "the image survives a cancelled compress")
            suite.expect(!FileManager.default.fileExists(atPath: tmp + "/pi.tar.xz.partial"), "staging removed")
        }

        named("BackupArchive.testToolFailureReportsItsStderr") {
            let tmp = tempDir("toolfail"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let stub = stubTool(in: tmp, body: "echo 'disk full' >&2; exit 1")
            var failure: BackupArchiveError?
            do { _ = try BackupArchive.write(format: .zip, imagePath: image, outPath: tmp + "/pi.zip", bsdtar: stub) } catch { failure = error as? BackupArchiveError }
            suite.expect(failure == .toolFailed("disk full"), "stderr surfaces: \(String(describing: failure))")
        }

        named("BackupArchive.testInputOffsetReadsAnotherProcessesFileOffset") {
            let tmp = tempDir("offset"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "exec 3< \"$1\"; dd bs=1 count=5000 <&3 >/dev/null 2>&1; sleep 20", "sh", image]
            try? process.run()
            defer { process.terminate(); process.waitUntilExit() }
            var offset: UInt64?
            for _ in 0..<50 {
                offset = BackupArchive.inputOffset(pid: process.processIdentifier, path: image)
                if offset == 5000 { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            suite.expect(offset == 5000, "the child has read exactly 5000 bytes: \(String(describing: offset))")
            suite.expect(BackupArchive.inputOffset(pid: process.processIdentifier, path: tmp + "/other") == nil, "another path is not found")
        }

        // MARK: sidecars

        named("BackupSidecars.testShasumFormatAndRealShasumAccepts") {
            let hash = "d196c1c1428229128e04f1884d58a7dcd909103ec533bf71f2ef9135df4bff7b"
            suite.expect(BackupSidecars.checksumLine(sha256: hash, fileName: "pi.tar.xz") == "\(hash)  pi.tar.xz\n", "shasum line")
            suite.expect(BackupSidecars.parseChecksum("\(hash)  pi.tar.xz\n") == hash, "parse with name")
            suite.expect(BackupSidecars.parseChecksum("\(hash.uppercased()) *pi\n") == hash, "parse binary-mode, uppercase")
            suite.expect(BackupSidecars.parseChecksum(hash) == hash, "bare hash")
            suite.expect(BackupSidecars.parseChecksum("zz") == nil && BackupSidecars.parseChecksum("") == nil, "malformed")
            let tmp = tempDir("shasum"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let out = tmp + "/pi.tar.xz"
            do {
                _ = try BackupArchive.writeWithSidecars(format: .tarXz, imagePath: image, outPath: out,
                                                        imageSHA256: LuskoFlashSourcesTests.imageSHA,
                                                        meta: { a in sampleMeta(a) })
                let check = Process()
                check.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
                check.arguments = ["-a", "256", "-c", "pi.tar.xz.sha256"]
                check.currentDirectoryURL = URL(fileURLWithPath: tmp)
                check.standardOutput = FileHandle.nullDevice
                try check.run(); check.waitUntilExit()
                suite.expect(check.terminationStatus == 0, "`shasum -a 256 -c` accepts the sidecar (exit \(check.terminationStatus))")
                let json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: out + ".lusko.json")))) as? [String: Any]
                suite.expect(json?["v"] as? Int == 1 && json?["format"] as? String == "tar.xz" && json?["table"] as? String == "mbr"
                             && json?["imageSha256"] as? String == LuskoFlashSourcesTests.imageSHA, "lusko.json keys: \(String(describing: json))")
            } catch { suite.expect(false, "\(error)") }
        }

        // B13: a present sidecar that disagrees refuses the backup before any prompt.
        named("RestoreSource.testSidecarMismatchRefused") {
            let tmp = tempDir("sidecar"); defer { remove(tmp) }
            let file = copy("image.img.gz", to: tmp)
            let wrong = String(repeating: "0", count: 64)
            // absent: a plain note, not an error
            let none = try? LuskoFlashRestoreSource.prepare(path: file)
            suite.expect(none?.checksum == .absent && none?.meta == nil && none?.source.sha256 == LuskoFlashSourcesTests.imageSHA,
                         "no sidecars: not an error, shown as no checksum file: \(String(describing: none))")
            // .sha256 disagrees
            try? "\(wrong)  image.img.gz\n".write(toFile: file + ".sha256", atomically: true, encoding: .utf8)
            if case .damagedBackup? = prepareError(file) {} else { suite.expect(false, "a wrong .sha256 must refuse, got \(String(describing: prepareError(file)))") }
            // .sha256 right
            let real = sha256(ofFile: file) ?? "nohash"
            try? "\(real)  image.img.gz\n".write(toFile: file + ".sha256", atomically: true, encoding: .utf8)
            let ok = try? LuskoFlashRestoreSource.prepare(path: file)
            suite.expect(ok?.checksum == .verified, "a matching .sha256 verifies: \(String(describing: ok))")
            // .lusko.json says a different image
            var meta = sampleMeta(BackupArtifact(path: file, format: .imgGz, bytes: 1, artifactSHA256: real,
                                                 imageSHA256: LuskoFlashSourcesTests.imageSHA, imageBytes: LuskoFlashSourcesTests.imageBytes))
            meta.imageSha256 = wrong
            try? JSONEncoder().encode(meta).write(to: URL(fileURLWithPath: file + ".lusko.json"))
            if case .damagedBackup? = prepareError(file) {} else { suite.expect(false, "a wrong imageSha256 must refuse, got \(String(describing: prepareError(file)))") }
            meta.imageSha256 = LuskoFlashSourcesTests.imageSHA
            try? JSONEncoder().encode(meta).write(to: URL(fileURLWithPath: file + ".lusko.json"))
            let both = try? LuskoFlashRestoreSource.prepare(path: file)
            suite.expect(both?.checksum == .verified && both?.meta?.imageSha256 == LuskoFlashSourcesTests.imageSHA, "consistent sidecars pass")
            // unreadable json and malformed checksum are damaged too
            try? Data("{".utf8).write(to: URL(fileURLWithPath: file + ".lusko.json"))
            if case .damagedBackup? = prepareError(file) {} else { suite.expect(false, "broken json must refuse") }
            // pure rule, no files
            do {
                _ = try LuskoFlashRestoreSource.evaluate(checksumFile: "\(wrong)  x\n", metaJSON: nil, artifactSHA256: { real },
                                                         decodedSHA256: "d", decodedBytes: 1)
                suite.expect(false, "evaluate must throw on a mismatching checksum file")
            } catch { suite.expect(error as? FlashSourceError == .damagedBackup("its SHA-256 does not match the .sha256 file"), "\(error)") }
        }

        // A backup made before the rename to Lusko has `.mixer.json` beside it. It must still verify, still catch damage,
        // and lose to `.lusko.json` when both exist.
        named("RestoreSource.testLegacyLuskoJsonSidecarStillVerifiesAndRestores") {
            let tmp = tempDir("legacy-sidecar"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let out = tmp + "/pi.tar.xz"
            do {
                _ = try BackupArchive.writeWithSidecars(format: .tarXz, imagePath: image, outPath: out,
                                                        imageSHA256: LuskoFlashSourcesTests.imageSHA, meta: { sampleMeta($0) })
                suite.expect(FileManager.default.fileExists(atPath: out + ".lusko.json")
                             && !FileManager.default.fileExists(atPath: out + ".mixer.json"), "new backups write .lusko.json only")
                // Rename to the old name: what a pre-rename backup looks like.
                try FileManager.default.moveItem(atPath: out + ".lusko.json", toPath: out + ".mixer.json")
                let old = try LuskoFlashRestoreSource.prepare(path: out)
                suite.expect(old.checksum == .verified && old.meta?.format == "tar.xz"
                             && old.source.sha256 == LuskoFlashSourcesTests.imageSHA, "an old backup with .mixer.json verifies: \(old)")
                // Damage in the legacy sidecar is still caught, and named as the file the user has.
                var meta = sampleMeta(BackupArtifact(path: out, format: .tarXz, bytes: 1, artifactSHA256: "",
                                                     imageSHA256: LuskoFlashSourcesTests.imageSHA, imageBytes: LuskoFlashSourcesTests.imageBytes))
                meta.imageSha256 = String(repeating: "0", count: 64)
                try JSONEncoder().encode(meta).write(to: URL(fileURLWithPath: out + ".mixer.json"))
                suite.expect(prepareError(out) == .damagedBackup("the image inside does not match the .mixer.json file"),
                             "legacy mismatch refused: \(String(describing: prepareError(out)))")
                // Both present: .lusko.json is the one read.
                try Data("{".utf8).write(to: URL(fileURLWithPath: out + ".lusko.json"))
                suite.expect(prepareError(out) == .damagedBackup("the .lusko.json file cannot be read"),
                             "new sidecar wins over the old: \(String(describing: prepareError(out)))")
            } catch { suite.expect(false, "\(error)") }
        }

        named("RestoreSource.testBackupThenRestoreRoundTripAndDamage") {
            let tmp = tempDir("restore"); defer { remove(tmp) }
            let image = copy("image.img", to: tmp, as: "pi.img")
            let out = tmp + "/pi.tar.xz"
            do {
                _ = try BackupArchive.writeWithSidecars(format: .tarXz, imagePath: image, outPath: out,
                                                        imageSHA256: LuskoFlashSourcesTests.imageSHA, meta: { sampleMeta($0) })
                let back = try LuskoFlashRestoreSource.prepare(path: out)
                suite.expect(back.checksum == .verified && back.meta?.format == "tar.xz"
                             && back.source.sha256 == LuskoFlashSourcesTests.imageSHA && back.source.bytes == LuskoFlashSourcesTests.imageBytes,
                             "restore of our own backup verifies: \(back)")
            } catch { suite.expect(false, "\(error)") }
            // flip one byte in the middle of the artifact: refused before any prompt, by the decoder or the checksum
            if let handle = FileHandle(forUpdatingAtPath: out) {
                try? handle.seek(toOffset: 5000)
                let byte = (try? handle.read(upToCount: 1))?.first ?? 0
                try? handle.seek(toOffset: 5000); try? handle.write(contentsOf: Data([byte ^ 0xFF])); try? handle.close()
            }
            suite.expect(prepareError(out) != nil, "a damaged backup is refused: \(String(describing: prepareError(out)))")
        }

        return count
    }

    static func sampleMeta(_ artifact: BackupArtifact) -> BackupMeta {
        BackupMeta(v: 1, imageSha256: artifact.imageSHA256, imageBytes: artifact.imageBytes, artifactSha256: artifact.artifactSHA256,
                   format: artifact.format.fileExtension, shrunk: false, sourceModel: "SD Card", sourceMediaBytes: 31_914_983_424,
                   table: "mbr", created: "2026-10-16T12:00:00Z", luskoVersion: "test")
    }
}
