// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I (docs/plans/LUSKO_FLASH_DESIGN.md §4, I4). The unprivileged side of a flash: turn a
// user's image file (raw, gz, bz2, xz, zip, dmg) into a stream of raw bytes, and measure it
// (decoded size + SHA-256) in a FULL decode pass before anything is erased. The root helper
// never sees a user path; it reads these bytes from stdin.
//
// Pure rules (`FlashSources`) are separated from the process work (`FlashSourceReader`) so the
// rules are table-tested without spawning anything. Foundation + Compression + CryptoKit only.

import Compression
import CryptoKit
import Foundation

enum FlashSourceKind: Equatable {
    case raw, gzip, bzip2, xz, zip, dmg
    /// tar.*, 7z, rar, bare .lz: read through runtime-loaded libarchive (LuskoFlashArchiveReader).
    case archive
}

enum FlashSourceError: Error, Equatable {
    case unsupported(String)
    case encryptedDMG
    case sparseBundle
    case zipHasNoImage
    case zipHasSeveralImages([String])
    case unreadable(String)
    case decoderFailed(String)
    case emptyImage
    case cancelled
    case archiveHasNoImage
    case archiveHasSeveralImages([String])
    case encryptedArchive
    case archiveUnsupported
    /// A sidecar (.sha256 / .lusko.json) disagrees with the file: refuse before any prompt.
    case damagedBackup(String)
}

struct FlashSourcePlan: Equatable {
    var path: String
    var kind: FlashSourceKind
    /// For a zip: the single image entry inside it.
    var zipEntry: String?
    /// For an archive-kind source: the single image entry (nil for a bare .lz stream).
    var archiveEntry: String? = nil
}

struct FlashPreparedSource: Equatable {
    var plan: FlashSourcePlan
    /// Decoded size in bytes.
    var bytes: UInt64
    var sha256: String
}

enum FlashSources {
    static let rawExtensions: Set<String> = ["img", "iso", "bin", "raw", "dd", "dump"]

    static func kind(forPath path: String) -> FlashSourceKind? {
        if FlashArchiveSources.isArchive(path: path) { return .archive }
        let ext = (path as NSString).pathExtension.lowercased()
        if rawExtensions.contains(ext) { return .raw }
        switch ext {
        case "gz": return .gzip
        case "bz2", "bz": return .bzip2
        case "xz": return .xz
        case "zip": return .zip
        case "dmg": return .dmg
        default: return nil
        }
    }

    /// Exactly one `.img/.iso/.raw/.bin` entry, ignoring directories, `__MACOSX/` and `._*`
    /// resource forks; none or several is a refusal the user can understand.
    static func pickZipEntry(_ listing: [String]) -> Result<String, FlashSourceError> {
        let images = listing.filter { name in
            guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/") else { return false }
            let base = (name as NSString).lastPathComponent
            guard !base.hasPrefix("._") else { return false }
            return rawExtensions.contains((base as NSString).pathExtension.lowercased())
        }
        if images.isEmpty { return .failure(.zipHasNoImage) }
        if images.count > 1 { return .failure(.zipHasSeveralImages(images)) }
        return .success(images[0])
    }

    /// `unzip` treats an entry name as a glob; neutralise the glob characters.
    static func unzipLiteral(_ name: String) -> String {
        var out = ""
        for character in name {
            if "*?[]\\".contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// True when the image (or anything it is staged on) lives on the drive about to be erased.
    static func sourceIsOnTarget(sourceWholeDisks: Set<String>, target: String) -> Bool {
        sourceWholeDisks.contains(target)
    }

    /// Whole disks behind one `diskutil info -plist` answer: its parent whole disk plus, for a
    /// synthesized APFS volume, every physical store's whole disk.
    static func wholeDisks(infoPlist: Data) -> Set<String> {
        guard let dict = (try? PropertyListSerialization.propertyList(from: infoPlist, format: nil)) as? [String: Any]
        else { return [] }
        var out = Set<String>()
        if let parent = dict["ParentWholeDisk"] as? String { out.insert(parent) }
        for store in (dict["APFSPhysicalStores"] as? [[String: Any]]) ?? [] {
            if let id = store["APFSPhysicalStore"] as? String,
               let whole = FlashDiskutilDecoder.wholeDisk(of: id) { out.insert(whole) }
        }
        return out
    }

    /// The BSD device a path lives on, from `statfs` ("/dev/disk3s5" -> "disk3s5").
    static func deviceIdentifier(ofPath path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let from = withUnsafePointer(to: &info.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return from.hasPrefix("/dev/") ? String(from.dropFirst(5)) : nil
    }
}

enum FlashSourceReader {
    static let chunkBytes = 1 << 20
    private static let dkiocGetBlockSize: UInt = 0x40046418
    private static let dkiocGetBlockCount: UInt = 0x40086419

    // MARK: plan

    /// Decide how a file will be decoded. A zip is listed here so a wrong archive is refused
    /// before anything else happens.
    static func plan(path: String) throws -> FlashSourcePlan {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw FlashSourceError.unreadable("no such file")
        }
        let ext = (path as NSString).pathExtension.lowercased()
        if isDirectory.boolValue || ext == "sparsebundle" || ext == "sparseimage" { throw FlashSourceError.sparseBundle }
        guard let kind = FlashSources.kind(forPath: path) else {
            throw FlashSourceError.unsupported(ext.isEmpty ? "no extension" : ".\(ext)")
        }
        var entry: String?
        var archiveEntry: String?
        if kind == .archive {
            guard let reader = LuskoFlashArchiveReader.shared else { throw FlashSourceError.archiveUnsupported }
            archiveEntry = try reader.chooseImage(path: path)
        }
        if kind == .zip {
            let listing = try capture("/usr/bin/unzip", ["-Z1", path])
            switch FlashSources.pickZipEntry(listing.split(separator: "\n").map(String.init)) {
            case .success(let name): entry = name
            case .failure(let error): throw error
            }
        }
        if kind == .dmg, (try? capture("/usr/bin/hdiutil", ["isencrypted", path]))?.contains("encrypted: YES") == true {
            throw FlashSourceError.encryptedDMG
        }
        return FlashSourcePlan(path: path, kind: kind, zipEntry: entry, archiveEntry: archiveEntry)
    }

    /// The full decode pass: decoded size and SHA-256. A truncated or corrupt archive fails here,
    /// before the user is asked to erase anything.
    /// `observe` sees every decoded chunk after it is hashed (the app inspects the first bytes and
    /// can stage a raw copy); anything it throws aborts the pass.
    static func prepare(plan: FlashSourcePlan, cancel: () -> Bool = { false },
                        progress: (UInt64) -> Void = { _ in },
                        observe: (UnsafeRawBufferPointer) throws -> Void = { _ in }) throws -> FlashPreparedSource {
        var hasher = SHA256()
        var total: UInt64 = 0
        try decode(plan: plan, cancel: cancel) { bytes in
            hasher.update(bufferPointer: bytes)
            try observe(bytes)
            total += UInt64(bytes.count)
            progress(total)
        }
        guard total > 0 else { throw FlashSourceError.emptyImage }
        return FlashPreparedSource(plan: plan, bytes: total, sha256: FlashEngine.hex(hasher.finalize()))
    }

    // MARK: decode

    /// Pumps the decoded bytes of `plan` to `sink`, in chunks. Throws on a decoder failure,
    /// a truncated stream, a cancel, or anything `sink` throws (the helper's pipe closing).
    static func decode(plan: FlashSourcePlan, cancel: () -> Bool,
                       sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        switch plan.kind {
        case .raw:
            try readFile(path: plan.path, cancel: cancel, sink: sink)
        case .gzip:
            try runDecoder("/usr/bin/gunzip", ["-c", plan.path], cancel: cancel, sink: sink)
        case .bzip2:
            try runDecoder("/usr/bin/bzip2", ["-dc", plan.path], cancel: cancel, sink: sink)
        case .zip:
            guard let entry = plan.zipEntry else { throw FlashSourceError.zipHasNoImage }
            try runDecoder("/usr/bin/unzip", ["-p", plan.path, FlashSources.unzipLiteral(entry)], cancel: cancel, sink: sink)
        case .xz:
            try decodeXZ(path: plan.path, cancel: cancel, sink: sink)
        case .dmg:
            try decodeDMG(path: plan.path, cancel: cancel, sink: sink)
        case .archive:
            guard let reader = LuskoFlashArchiveReader.shared else { throw FlashSourceError.archiveUnsupported }
            try reader.decode(path: plan.path, entry: plan.archiveEntry, cancel: cancel, sink: sink)
        }
    }

    private static func readFile(path: String, cancel: () -> Bool,
                                 sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw FlashSourceError.unreadable(path) }
        defer { try? handle.close() }
        while true {
            if cancel() { throw FlashSourceError.cancelled }
            let data: Data?
            do { data = try handle.read(upToCount: chunkBytes) } catch { throw FlashSourceError.unreadable(path) }
            // read(upToCount:) answers nil, not empty Data, at end of file.
            guard let data, !data.isEmpty else { return }
            try data.withUnsafeBytes { try sink($0) }
        }
    }

    private static func decodeXZ(path: String, cancel: () -> Bool,
                                 sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let handle = FileHandle(forReadingAtPath: path) else { throw FlashSourceError.unreadable(path) }
        defer { try? handle.close() }
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw FlashSourceError.decoderFailed("libcompression could not start")
        }
        defer { compression_stream_destroy(&stream) }
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkBytes)
        defer { out.deallocate() }
        // An empty final chunk still needs a valid pointer for the C API.
        let emptyInput = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { emptyInput.deallocate() }
        var finished = false
        var inputEnded = false
        while !finished {
            if cancel() { throw FlashSourceError.cancelled }
            let input = (try? handle.read(upToCount: chunkBytes)) ?? Data()
            if input.isEmpty { inputEnded = true }
            try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                stream.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(emptyInput)
                stream.src_size = raw.count
                let flags = inputEnded ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
                while true {
                    stream.dst_ptr = out
                    stream.dst_size = chunkBytes
                    let status = compression_stream_process(&stream, flags)
                    let produced = chunkBytes - stream.dst_size
                    if produced > 0 { try sink(UnsafeRawBufferPointer(start: out, count: produced)) }
                    if status == COMPRESSION_STATUS_END { finished = true; return }
                    if status == COMPRESSION_STATUS_ERROR { throw FlashSourceError.decoderFailed("the .xz archive is corrupt") }
                    // OK: more output may be pending while input remains or the output buffer was full.
                    if stream.src_size == 0 && stream.dst_size > 0 { return }
                }
            }
            if inputEnded && !finished { throw FlashSourceError.decoderFailed("the .xz archive is truncated") }
        }
    }

    private static func runDecoder(_ executable: String, _ arguments: [String], cancel: () -> Bool,
                                   sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        let errorFile = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-flash-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errorFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errorFile) }
        let errorHandle = try FileHandle(forWritingTo: errorFile)
        defer { try? errorHandle.close() }
        process.standardOutput = pipe
        process.standardError = errorHandle
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw FlashSourceError.decoderFailed("could not run \(executable)") }
        let reader = pipe.fileHandleForReading
        var failure: Error?
        while failure == nil {
            if cancel() { failure = FlashSourceError.cancelled; break }
            guard let data = try? reader.read(upToCount: chunkBytes), !data.isEmpty else { break }
            do { try data.withUnsafeBytes { try sink($0) } } catch { failure = error }
        }
        if failure != nil { process.terminate() }
        process.waitUntilExit()
        if let failure { throw failure }
        if process.terminationStatus != 0 {
            let text = (try? String(contentsOf: errorFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw FlashSourceError.decoderFailed(text.isEmpty ? "\(executable) exited \(process.terminationStatus)" : text)
        }
    }

    private static func decodeDMG(path: String, cancel: () -> Bool,
                                  sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        // No -noverify: a UDZO image's own checksums are its integrity check.
        attach.arguments = ["attach", "-nomount", "-readonly", "-noautoopen", "-plist", path]
        let out = Pipe()
        attach.standardOutput = out
        attach.standardError = FileHandle.nullDevice
        attach.standardInput = FileHandle.nullDevice
        do { try attach.run() } catch { throw FlashSourceError.decoderFailed("could not run hdiutil") }
        let plist = out.fileHandleForReading.readDataToEndOfFile()
        attach.waitUntilExit()
        guard attach.terminationStatus == 0, let whole = wholeDevice(fromAttachPlist: plist) else {
            throw FlashSourceError.decoderFailed("hdiutil could not attach the dmg")
        }
        defer { detach(whole) }

        let fd = open("/dev/r" + whole, O_RDONLY)
        guard fd >= 0 else { throw FlashSourceError.decoderFailed("could not read the attached dmg (errno \(errno))") }
        defer { close(fd) }
        var blockSize: UInt32 = 0, blockCount: UInt64 = 0
        guard ioctl(fd, dkiocGetBlockSize, &blockSize) == 0, ioctl(fd, dkiocGetBlockCount, &blockCount) == 0, blockSize > 0
        else { throw FlashSourceError.decoderFailed("could not size the attached dmg") }
        var remaining = UInt64(blockSize) * blockCount
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkBytes, alignment: 16384)
        defer { buffer.deallocate() }
        while remaining > 0 {
            if cancel() { throw FlashSourceError.cancelled }
            let want = Int(min(UInt64(chunkBytes), remaining))
            var got = 0
            while got < want {
                let n = read(fd, buffer + got, want - got)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw FlashSourceError.decoderFailed("reading the attached dmg failed at \(got) (errno \(errno))") }
                got += n
            }
            try sink(UnsafeRawBufferPointer(start: buffer, count: got))
            remaining -= UInt64(got)
        }
    }

    /// "disk5" from `hdiutil attach -plist`: the entry that is a whole disk, not a slice.
    static func wholeDevice(fromAttachPlist data: Data) -> String? {
        guard let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let entities = dict["system-entities"] as? [[String: Any]] else { return nil }
        for entity in entities {
            guard let entry = entity["dev-entry"] as? String, entry.hasPrefix("/dev/") else { continue }
            let name = String(entry.dropFirst(5))
            if FlashProtocol.isWholeDiskName(name) { return name }
        }
        return nil
    }

    private static func detach(_ whole: String) {
        for extra in [[], ["-force"]] as [[String]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = ["detach", "/dev/" + whole] + extra
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            process.waitUntilExit()
            if process.terminationStatus == 0 { return }
        }
    }

    private static func capture(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw FlashSourceError.unreadable("could not run \(executable)") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FlashSourceError.unreadable("\(executable) could not read the archive") }
        return String(decoding: data, as: UTF8.self)
    }
}
