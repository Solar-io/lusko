// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.3 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §2.6, §3.3). The two sidecars a backup
// writes beside its artifact, and the check a restore makes against them BEFORE the user is
// asked to erase anything:
//   <artifact>.sha256      `shasum -a 256` format: "<hex>  <filename>\n"
//   <artifact>.lusko.json  {v, imageSha256, imageBytes, artifactSha256, format, ...}
// Present and disagreeing => refuse ("the backup file is damaged"); absent => "no checksum file",
// shown as such and not an error. Foundation + CryptoKit only.

import CryptoKit
import Foundation

struct BackupMeta: Codable, Equatable {
    var v: Int
    var imageSha256: String
    var imageBytes: UInt64
    var artifactSha256: String
    var format: String
    var shrunk: Bool
    var sourceModel: String
    var sourceMediaBytes: UInt64
    var table: String          // "mbr" | "gpt" | "none"
    var created: String        // ISO 8601
    var luskoVersion: String
    /// Present (true) only when the shrink's filesystem repair fixed something, so a restore can say so.
    var repaired: Bool? = nil

    /// Explicit so the sidecar's JSON keys do not follow the property names. `luskoVersion` is stored in
    /// existing backups' sidecars and must stay spelled exactly so.
    private enum CodingKeys: String, CodingKey {
        case v = "v"
        case imageSha256 = "imageSha256"
        case imageBytes = "imageBytes"
        case artifactSha256 = "artifactSha256"
        case format = "format"
        case shrunk = "shrunk"
        case sourceModel = "sourceModel"
        case sourceMediaBytes = "sourceMediaBytes"
        case table = "table"
        case created = "created"
        case luskoVersion = "mixerVersion"
        case repaired = "repaired"
    }
}

enum RestoreChecksumState: Equatable {
    case absent
    case verified
}

struct RestorePrepared: Equatable {
    var source: FlashPreparedSource
    var checksum: RestoreChecksumState
    var meta: BackupMeta?
}

enum BackupSidecars {
    static func checksumPath(_ artifact: String) -> String { artifact + ".sha256" }
    static func metaPath(_ artifact: String) -> String { artifact + ".lusko.json" }
    /// Backups made before the rename to Lusko carry `.mixer.json`. Still read, never written.
    static func legacyMetaPath(_ artifact: String) -> String { artifact + ".mixer.json" }

    /// The backup's metadata sidecar and its suffix: `.lusko.json` when present, else the legacy `.mixer.json`.
    static func readMeta(_ artifact: String) -> (data: Data, suffix: String)? {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: metaPath(artifact))) { return (data, ".lusko.json") }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: legacyMetaPath(artifact))) { return (data, ".mixer.json") }
        return nil
    }

    /// `shasum -a 256 -c` accepts exactly this: hex, two spaces, file name.
    static func checksumLine(sha256: String, fileName: String) -> String { "\(sha256)  \(fileName)\n" }

    /// The hash in a checksum file: `<64 hex>[ *| ]<name>` or a bare hash. nil when malformed.
    static func parseChecksum(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first else { return nil }
        let token = first.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let hex = token.lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// Writes both sidecars atomically (partial file + rename). The artifact must already exist.
    static func write(artifactPath: String, meta: BackupMeta) throws {
        let name = (artifactPath as NSString).lastPathComponent
        try atomicWrite(Data(checksumLine(sha256: meta.artifactSha256, fileName: name).utf8), to: checksumPath(artifactPath))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try atomicWrite(try encoder.encode(meta), to: metaPath(artifactPath))
    }

    private static func atomicWrite(_ data: Data, to path: String) throws {
        let partial = path + ".partial"
        try data.write(to: URL(fileURLWithPath: partial))
        guard rename(partial, path) == 0 else {
            try? FileManager.default.removeItem(atPath: partial)
            throw FlashSourceError.unreadable("could not write \((path as NSString).lastPathComponent)")
        }
    }
}

enum LuskoFlashRestoreSource {
    /// Pure decision: compare the sidecars with what the file actually decoded to.
    /// `artifactSHA256` is lazy because hashing a 30 GB file is only worth doing when a sidecar asks.
    static func evaluate(checksumFile: String?, metaJSON: Data?, metaName: String = ".lusko.json", artifactSHA256: () throws -> String,
                         decodedSHA256: String, decodedBytes: UInt64) throws -> (RestoreChecksumState, BackupMeta?) {
        var state = RestoreChecksumState.absent
        var artifactHash: String?
        func artifact() throws -> String {
            if let artifactHash { return artifactHash }
            let value = try artifactSHA256(); artifactHash = value; return value
        }
        if let checksumFile {
            guard let expected = BackupSidecars.parseChecksum(checksumFile) else {
                throw FlashSourceError.damagedBackup("the .sha256 file is not a valid checksum")
            }
            if try artifact() != expected {
                throw FlashSourceError.damagedBackup("its SHA-256 does not match the .sha256 file")
            }
            state = .verified
        }
        var meta: BackupMeta?
        if let metaJSON {
            guard let parsed = try? JSONDecoder().decode(BackupMeta.self, from: metaJSON) else {
                throw FlashSourceError.damagedBackup("the \(metaName) file cannot be read")
            }
            if parsed.imageSha256.lowercased() != decodedSHA256 || parsed.imageBytes != decodedBytes {
                throw FlashSourceError.damagedBackup("the image inside does not match the \(metaName) file")
            }
            if try artifact() != parsed.artifactSha256.lowercased(), parsed.artifactSha256 != "" {
                throw FlashSourceError.damagedBackup("its SHA-256 does not match the \(metaName) file")
            }
            meta = parsed
        }
        return (state, meta)
    }

    /// Full restore pre-pass: decode + measure (as `FlashSourceReader.prepare`) and check sidecars.
    static func prepare(path: String, cancel: () -> Bool = { false }, progress: (UInt64) -> Void = { _ in },
                        observe: (UnsafeRawBufferPointer) throws -> Void = { _ in }) throws -> RestorePrepared {
        let plan = try FlashSourceReader.plan(path: path)
        let prepared = try FlashSourceReader.prepare(plan: plan, cancel: cancel, progress: progress, observe: observe)
        let checksum = try? String(contentsOfFile: BackupSidecars.checksumPath(path), encoding: .utf8)
        let sidecar = BackupSidecars.readMeta(path)
        let (state, parsed) = try evaluate(
            checksumFile: checksum, metaJSON: sidecar?.data, metaName: sidecar?.suffix ?? ".lusko.json",
            artifactSHA256: {
                // A raw image IS its own artifact: its decoded hash is the file hash.
                plan.kind == .raw ? prepared.sha256 : try fileSHA256(path: path, cancel: cancel)
            },
            decodedSHA256: prepared.sha256, decodedBytes: prepared.bytes)
        return RestorePrepared(source: prepared, checksum: state, meta: parsed)
    }

    static func fileSHA256(path: String, cancel: () -> Bool = { false }) throws -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw FlashSourceError.unreadable(path) }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if cancel() { throw FlashSourceError.cancelled }
            guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return FlashEngine.hex(hasher.finalize())
    }
}
