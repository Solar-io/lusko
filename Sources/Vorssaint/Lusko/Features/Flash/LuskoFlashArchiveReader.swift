// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.3 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §3.2). Restore sources that macOS has no
// command-line decoder for: tar.* (gz, bz2, xz, lzip), 7z, rar (v4 and v5, unencrypted) and a
// bare `.lz`. They are read through the system libarchive, loaded at runtime with dlopen: the SDK
// ships `usr/lib/libarchive.tbd` but no `archive.h`, and a runtime load needs no build change and
// degrades to "not supported on this macOS" instead of failing to launch.
//
// The reader never extracts to disk: it walks entries and pumps one entry's bytes to a sink, so
// an archive entry name can never become a path. Pure rules (extension table, entry choice) live
// in `FlashArchiveSources` and are table-tested; this file is the dlopen binding. Foundation only.

import Foundation

/// Pure rules for the archive-backed source kinds.
enum FlashArchiveSources {
    /// Suffixes read through libarchive, longest first so `.tar.gz` wins over `.gz`.
    /// The bool is "single raw stream" (a bare `.lz`) as opposed to a container format.
    static let suffixes: [(suffix: String, singleStream: Bool)] = [
        (".tar.gz", false), (".tgz", false), (".tar.bz2", false), (".tbz", false),
        (".tar.xz", false), (".txz", false), (".tar.lz", false), (".tar", false),
        (".7z", false), (".rar", false), (".lz", true)]

    static func match(path: String) -> (suffix: String, singleStream: Bool)? {
        let lower = path.lowercased()
        return suffixes.first { lower.hasSuffix($0.suffix) }
    }

    static func isArchive(path: String) -> Bool { match(path: path) != nil }

    /// A bare `.lz` is one lzip stream of the image itself, not a container.
    static func isSingleStream(path: String) -> Bool { match(path: path)?.singleStream == true }

    /// The one image inside an archive, by the same rule as a zip (exactly one
    /// `.img/.iso/.raw/.bin/.dd/.dump`; noise like `__MACOSX/` and `._*` ignored). Several is a
    /// refusal that lists them, never "take the first".
    static func pickEntry(_ listing: [String]) -> Result<String, FlashSourceError> {
        switch FlashSources.pickZipEntry(listing) {
        case .success(let name): return .success(name)
        case .failure(.zipHasNoImage): return .failure(.archiveHasNoImage)
        case .failure(.zipHasSeveralImages(let names)): return .failure(.archiveHasSeveralImages(names))
        case .failure(let other): return .failure(other)
        }
    }
}

/// libarchive through dlopen. One loaded instance per process.
final class LuskoFlashArchiveReader {
    struct Entry: Equatable {
        var path: String
        var size: Int64
        var isRegularFile: Bool
        var isEncrypted: Bool
    }

    static let libraryPath = "/usr/lib/libarchive.2.dylib"
    static let shared: LuskoFlashArchiveReader? = LuskoFlashArchiveReader(libraryPath: libraryPath)

    /// False on a macOS whose libarchive lacks any symbol the reader needs.
    static var isAvailable: Bool { shared != nil }

    private typealias Handle = UnsafeMutableRawPointer
    private typealias NewFn = @convention(c) () -> Handle?
    private typealias SupportFn = @convention(c) (Handle) -> Int32
    private typealias OpenFdFn = @convention(c) (Handle, Int32, Int) -> Int32
    private typealias NextHeaderFn = @convention(c) (Handle, UnsafeMutablePointer<Handle?>) -> Int32
    private typealias EntrySizeFn = @convention(c) (Handle) -> Int64
    private typealias EntryPathFn = @convention(c) (Handle) -> UnsafePointer<CChar>?
    private typealias EntryTypeFn = @convention(c) (Handle) -> UInt32
    private typealias EntryFlagFn = @convention(c) (Handle) -> Int32
    private typealias ReadDataFn = @convention(c) (Handle, UnsafeMutableRawPointer, Int) -> Int
    private typealias FreeFn = @convention(c) (Handle) -> Int32
    private typealias ErrorFn = @convention(c) (Handle) -> UnsafePointer<CChar>?

    private let readNew: NewFn
    private let supportFilterAll: SupportFn
    private let supportFormatAll: SupportFn
    private let supportFormatRaw: SupportFn
    private let openFd: OpenFdFn
    private let nextHeader: NextHeaderFn
    private let entrySize: EntrySizeFn
    private let entryPath: EntryPathFn
    private let entryType: EntryTypeFn
    private let entryEncrypted: EntryFlagFn?
    private let readData: ReadDataFn
    private let readFree: FreeFn
    private let errorString: ErrorFn

    private static let ok: Int32 = 0
    private static let eof: Int32 = 1
    private static let warn: Int32 = -20
    private static let regularFileType: UInt32 = 0o100000
    private static let typeMask: UInt32 = 0o170000

    init?(libraryPath: String) {
        guard let lib = dlopen(libraryPath, RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, as: T.Type) -> T? {
            guard let raw = dlsym(lib, name) else { return nil }
            return unsafeBitCast(raw, to: T.self)
        }
        guard let readNew = symbol("archive_read_new", as: NewFn.self),
              let filterAll = symbol("archive_read_support_filter_all", as: SupportFn.self),
              let formatAll = symbol("archive_read_support_format_all", as: SupportFn.self),
              let formatRaw = symbol("archive_read_support_format_raw", as: SupportFn.self),
              let openFd = symbol("archive_read_open_fd", as: OpenFdFn.self),
              let nextHeader = symbol("archive_read_next_header", as: NextHeaderFn.self),
              let entrySize = symbol("archive_entry_size", as: EntrySizeFn.self),
              let entryPath = symbol("archive_entry_pathname", as: EntryPathFn.self),
              let entryType = symbol("archive_entry_filetype", as: EntryTypeFn.self),
              let readData = symbol("archive_read_data", as: ReadDataFn.self),
              let readFree = symbol("archive_read_free", as: FreeFn.self),
              let errorString = symbol("archive_error_string", as: ErrorFn.self)
        else { return nil }
        self.readNew = readNew; self.supportFilterAll = filterAll; self.supportFormatAll = formatAll
        self.supportFormatRaw = formatRaw; self.openFd = openFd; self.nextHeader = nextHeader
        self.entrySize = entrySize; self.entryPath = entryPath; self.entryType = entryType
        self.entryEncrypted = symbol("archive_entry_is_data_encrypted", as: EntryFlagFn.self)
        self.readData = readData; self.readFree = readFree; self.errorString = errorString
    }

    // MARK: session

    /// An open archive: fd + libarchive handle, both released by `close`.
    private struct Session {
        var handle: Handle
        var fd: Int32
    }

    private func open(path: String, singleStream: Bool) throws -> Session {
        let fd = Foundation.open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw FlashSourceError.unreadable("could not open the archive (errno \(errno))") }
        guard let handle = readNew() else {
            Foundation.close(fd)
            throw FlashSourceError.decoderFailed("libarchive could not start")
        }
        _ = supportFilterAll(handle)
        // The raw format answers for ANY byte stream, so it is enabled only for a bare `.lz`; a
        // damaged tar must fail as a tar, not turn into "one entry of garbage".
        _ = singleStream ? supportFormatRaw(handle) : supportFormatAll(handle)
        guard openFd(handle, fd, 1 << 20) == Self.ok else {
            let message = text(handle)
            _ = readFree(handle); Foundation.close(fd)
            throw FlashSourceError.decoderFailed(message)
        }
        return Session(handle: handle, fd: fd)
    }

    private func close(_ session: Session) {
        _ = readFree(session.handle)
        Foundation.close(session.fd)
    }

    private func text(_ handle: Handle) -> String {
        guard let pointer = errorString(handle) else { return "the archive could not be read" }
        return String(cString: pointer)
    }

    private func header(_ session: Session) throws -> (entry: Handle, info: Entry)? {
        var entry: Handle?
        let status = nextHeader(session.handle, &entry)
        if status == Self.eof { return nil }
        // WARN is "readable but imperfect" (e.g. a rar without an end marker); worse is damage.
        guard status >= Self.warn, status <= Self.ok || status == Self.warn, let entry else {
            throw FlashSourceError.decoderFailed(text(session.handle))
        }
        let name = entryPath(entry).map { String(cString: $0) } ?? ""
        let info = Entry(path: name, size: entrySize(entry),
                         isRegularFile: entryType(entry) & Self.typeMask == Self.regularFileType,
                         isEncrypted: (entryEncrypted?(entry) ?? 0) != 0)
        return (entry, info)
    }

    // MARK: API

    /// Every entry of the archive, in order. Reads the whole container (a compressed tar has to
    /// be decompressed to find its next header), so this is a full pass over `.tar.xz`.
    func entries(path: String, cancel: () -> Bool = { false }) throws -> [Entry] {
        let single = FlashArchiveSources.isSingleStream(path: path)
        let session = try open(path: path, singleStream: single)
        defer { close(session) }
        var out: [Entry] = []
        while let next = try header(session) {
            if cancel() { throw FlashSourceError.cancelled }
            out.append(next.info)
            // Skipping an entry's data is libarchive's job on the next header call; a raw
            // stream has to be consumed to find out whether it is intact.
            if single { try drain(session, cancel: cancel) }
        }
        return out
    }

    /// The one entry of `path` to restore from, or the user-facing refusal.
    func chooseImage(path: String, cancel: () -> Bool = { false }) throws -> String? {
        let listing = try entries(path: path, cancel: cancel)
        if FlashArchiveSources.isSingleStream(path: path) {
            guard listing.count == 1 else { throw FlashSourceError.decoderFailed("the .lz file is empty or damaged") }
            return nil
        }
        if listing.contains(where: { $0.isEncrypted }) { throw FlashSourceError.encryptedArchive }
        let files = listing.filter { $0.isRegularFile }.map { $0.path }
        switch FlashArchiveSources.pickEntry(files) {
        case .success(let name): return name
        case .failure(let error): throw error
        }
    }

    /// Streams the bytes of `entry` (nil: the single stream of a bare `.lz`) to `sink` in
    /// chunks. A truncated or corrupt archive throws; so does an encrypted entry.
    func decode(path: String, entry: String?, cancel: () -> Bool,
                sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let session = try open(path: path, singleStream: entry == nil)
        defer { close(session) }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 1 << 20, alignment: 16384)
        defer { buffer.deallocate() }
        while let next = try header(session) {
            if let entry {
                guard next.info.isRegularFile, next.info.path == entry else { continue }
            }
            if next.info.isEncrypted { throw FlashSourceError.encryptedArchive }
            while true {
                if cancel() { throw FlashSourceError.cancelled }
                let n = readData(session.handle, buffer, 1 << 20)
                if n == 0 { return }
                // Negative: ARCHIVE_FATAL/FAILED/WARN. A short or damaged stream never passes.
                guard n > 0 else { throw FlashSourceError.decoderFailed(text(session.handle)) }
                try sink(UnsafeRawBufferPointer(start: buffer, count: n))
            }
        }
        throw FlashSourceError.decoderFailed("the image entry is missing from the archive")
    }

    private func drain(_ session: Session, cancel: () -> Bool) throws {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 1 << 20, alignment: 16384)
        defer { buffer.deallocate() }
        while true {
            if cancel() { throw FlashSourceError.cancelled }
            let n = readData(session.handle, buffer, 1 << 20)
            if n == 0 { return }
            guard n > 0 else { throw FlashSourceError.decoderFailed(text(session.handle)) }
        }
    }
}
