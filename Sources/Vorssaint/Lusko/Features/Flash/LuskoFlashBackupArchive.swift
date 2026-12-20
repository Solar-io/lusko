// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.3 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §0, §2.4-2.6). The compress + verify stages
// of a backup: image -> `img`, `img.gz/.xz/.bz2/.lz`, `zip`, `tar.gz/.bz2/.xz/.lz` (pax) or `7z`
// (lzma2), all written by the system bsdtar, then DECODED BACK with the restore decoder and
// compared with the image's hash. Why the decode: bsdtar `--format ustar` exits 0 with a 29-byte,
// empty archive for a file over 8 GiB, so an exit status proves nothing; and tar.* therefore
// always use `--format pax`.
//
// Output goes to a staging directory beside the destination and is renamed into place only after
// it verified. A cancel or failure removes the staging area and never touches the image.
// Foundation + CryptoKit only.

import CryptoKit
import Foundation

enum BackupArchiveFormat: String, CaseIterable, Equatable {
    case img, imgGz, imgXz, imgBz2, imgLz, zip, tarGz, tarBz2, tarXz, tarLz, sevenZ

    /// File extension appended to the base name ("pi" -> "pi.img.xz").
    var fileExtension: String {
        switch self {
        case .img: return "img"
        case .imgGz: return "img.gz"
        case .imgXz: return "img.xz"
        case .imgBz2: return "img.bz2"
        case .imgLz: return "img.lz"
        case .zip: return "zip"
        case .tarGz: return "tar.gz"
        case .tarBz2: return "tar.bz2"
        case .tarXz: return "tar.xz"
        case .tarLz: return "tar.lz"
        case .sevenZ: return "7z"
        }
    }

    /// bsdtar options that select the container and codec. nil for the uncompressed image.
    var bsdtarOptions: [String]? {
        switch self {
        case .img: return nil
        case .imgGz: return ["--format", "raw", "-z"]
        case .imgXz: return ["--format", "raw", "-J"]
        case .imgBz2: return ["--format", "raw", "-j"]
        case .imgLz: return ["--format", "raw", "--lzip"]
        case .zip: return ["--format", "zip"]
        // pax, never ustar: ustar silently produces an empty archive over 8 GiB.
        case .tarGz: return ["--format", "pax", "-z"]
        case .tarBz2: return ["--format", "pax", "-j"]
        case .tarXz: return ["--format", "pax", "-J"]
        case .tarLz: return ["--format", "pax", "--lzip"]
        case .sevenZ: return ["--format", "7zip", "--options", "7zip:compression=lzma2"]
        }
    }
}

/// Which half of `BackupArchive.write` is running (the backup pipeline shows them as two phases).
enum BackupArchiveStage: Equatable {
    case compressing
    case verifying
}

enum BackupArchiveError: Error, Equatable {
    case badEntryName(String)
    case toolFailed(String)
    case verificationFailed(String)
    case cancelled
}

struct BackupArtifact: Equatable {
    var path: String
    var format: BackupArchiveFormat
    var bytes: UInt64
    /// SHA-256 of the artifact file's bytes (what `.sha256` pins).
    var artifactSHA256: String
    var imageSHA256: String
    var imageBytes: UInt64
}

enum BackupArchive {
    static let bsdtarPath = "/usr/bin/bsdtar"

    static func fileName(base: String, format: BackupArchiveFormat) -> String { "\(base).\(format.fileExtension)" }

    /// The exact command line (element 0 is the executable). `entry` is a bare file name inside
    /// `dir`: no path, never an option.
    static func argv(format: BackupArchiveFormat, dir: String, entry: String, out: String,
                     bsdtar: String = bsdtarPath) -> [String]? {
        guard let options = format.bsdtarOptions else { return nil }
        return [bsdtar, "-c"] + options + ["--no-mac-metadata", "-f", out, "-C", dir, "--", entry]
    }

    static func validEntryName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".." && !name.contains("\0")
    }

    // MARK: write + verify

    /// Compress `imagePath` into `outPath`, verify by decoding, rename into place. `imageSHA256`
    /// is the image's hash if the caller already has it (the raw read hashed it); otherwise it is
    /// computed here. `bsdtar` is injectable for the corrupt-output test.
    static func write(format: BackupArchiveFormat, imagePath: String, outPath: String, imageSHA256: String? = nil,
                      bsdtar: String = bsdtarPath, cancel: () -> Bool = { false },
                      progress: (UInt64) -> Void = { _ in }, stage: (BackupArchiveStage) -> Void = { _ in },
                      verifyProgress: (UInt64) -> Void = { _ in }) throws -> BackupArtifact {
        let dir = (imagePath as NSString).deletingLastPathComponent
        let entry = (imagePath as NSString).lastPathComponent
        guard validEntryName(entry) else { throw BackupArchiveError.badEntryName(entry) }
        let imageHash = try imageSHA256 ?? LuskoFlashRestoreSource.fileSHA256(path: imagePath, cancel: cancel)
        var imageSize: UInt64 = 0
        if let attrs = try? FileManager.default.attributesOfItem(atPath: imagePath) {
            imageSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        }

        // Staging directory next to the destination, same file name, so the restore decoder
        // (which classifies by name) can read it before it is renamed into place.
        let staging = outPath + ".partial"
        try? FileManager.default.removeItem(atPath: staging)
        try FileManager.default.createDirectory(atPath: staging, withIntermediateDirectories: true)
        let staged = (staging as NSString).appendingPathComponent((outPath as NSString).lastPathComponent)
        func discard() { try? FileManager.default.removeItem(atPath: staging) }

        do {
            stage(.compressing)
            if let command = argv(format: format, dir: dir, entry: entry, out: staged, bsdtar: bsdtar) {
                try run(command, cancel: cancel, progress: progress, inputPath: imagePath)
            } else if FileManager.default.fileExists(atPath: staged) == false {
                guard (try? FileManager.default.copyItem(atPath: imagePath, toPath: staged)) != nil else {
                    throw BackupArchiveError.toolFailed("could not copy the image")
                }
            }
            if cancel() { throw BackupArchiveError.cancelled }

            // Decode it back with the RESTORE decoder; require the image's size and hash.
            stage(.verifying)
            try verifyDecode(staged: staged, imageHash: imageHash, imageSize: imageSize, cancel: cancel, progress: verifyProgress)
            let artifactHash = try LuskoFlashRestoreSource.fileSHA256(path: staged, cancel: cancel)
            let artifactBytes = (try? FileManager.default.attributesOfItem(atPath: staged)[.size] as? NSNumber)?.uint64Value ?? 0
            guard rename(staged, outPath) == 0 else { throw BackupArchiveError.toolFailed("could not move the archive into place") }
            discard()
            return BackupArtifact(path: outPath, format: format, bytes: artifactBytes, artifactSHA256: artifactHash,
                                  imageSHA256: imageHash, imageBytes: imageSize)
        } catch FlashSourceError.cancelled {
            discard(); throw BackupArchiveError.cancelled
        } catch {
            discard(); throw error
        }
    }

    /// The decode-back check: the archive must read back with the restore decoder to exactly the image.
    /// Guards the ustar-class "exit 0, wrong archive" failure; nothing else in the pipeline can see it.
    private static func verifyDecode(staged: String, imageHash: String, imageSize: UInt64,
                                     cancel: () -> Bool, progress: (UInt64) -> Void) throws {
        let decoded: FlashPreparedSource
        do {
            decoded = try FlashSourceReader.prepare(plan: FlashSourceReader.plan(path: staged), cancel: cancel, progress: progress)
        } catch FlashSourceError.cancelled {
            throw BackupArchiveError.cancelled
        } catch {
            throw BackupArchiveError.verificationFailed("the archive cannot be read back (\(error))")
        }
        guard decoded.sha256 == imageHash, decoded.bytes == imageSize else {
            throw BackupArchiveError.verificationFailed("the archive decodes to \(decoded.bytes) bytes, not the image's \(imageSize)")
        }
    }

    /// `write` plus the two sidecars; intermediates are the caller's (pipeline) business.
    static func writeWithSidecars(format: BackupArchiveFormat, imagePath: String, outPath: String,
                                  imageSHA256: String? = nil, meta: (BackupArtifact) -> BackupMeta,
                                  bsdtar: String = bsdtarPath, cancel: () -> Bool = { false }) throws -> BackupArtifact {
        let artifact = try write(format: format, imagePath: imagePath, outPath: outPath, imageSHA256: imageSHA256,
                                 bsdtar: bsdtar, cancel: cancel)
        try BackupSidecars.write(artifactPath: outPath, meta: meta(artifact))
        return artifact
    }

    // MARK: process

    private static func run(_ command: [String], cancel: () -> Bool, progress: (UInt64) -> Void,
                            inputPath: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.environment = ["LANG": "C", "PATH": "/usr/bin:/bin"]
        let errorFile = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-backup-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errorFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errorFile) }
        let errorHandle = try FileHandle(forWritingTo: errorFile)
        defer { try? errorHandle.close() }
        process.standardError = errorHandle
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw BackupArchiveError.toolFailed("could not run \(command[0])") }
        while process.isRunning {
            if cancel() { process.terminate(); process.waitUntilExit(); throw BackupArchiveError.cancelled }
            if let offset = inputOffset(pid: process.processIdentifier, path: inputPath) { progress(offset) }
            Thread.sleep(forTimeInterval: 0.2)
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let text = (try? String(contentsOf: errorFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw BackupArchiveError.toolFailed(text.isEmpty ? "bsdtar exited \(process.terminationStatus)" : text)
        }
    }

    // MARK: progress (input file offset of another process, same uid)

    /// How far `pid` has read `path`: the offset of its open descriptor on that file, from
    /// `proc_pidfdinfo`. nil when the process does not have it open (or the call is refused), so
    /// the caller shows an indeterminate bar.
    static func inputOffset(pid: Int32, path: String) -> UInt64? {
        let listBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard listBytes > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(listBytes) / MemoryLayout<proc_fdinfo>.stride + 8)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.stride))
        guard got > 0 else { return nil }
        let wanted = (path as NSString).resolvingSymlinksInPath
        for fd in fds.prefix(Int(got) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let size = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard size == Int32(MemoryLayout<vnode_fdinfowithpath>.size) else { continue }
            let vnodePath = withUnsafePointer(to: &info.pvip.vip_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if (vnodePath as NSString).resolvingSymlinksInPath == wanted { return UInt64(max(0, info.pfi.fi_offset)) }
        }
        return nil
    }
}
