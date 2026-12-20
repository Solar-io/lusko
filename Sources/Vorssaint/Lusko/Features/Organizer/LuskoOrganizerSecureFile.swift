// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, Phase 4 (docs/lusko/PLAN-AI-ORGANIZER.md §3.1). The one way Organizer reads and writes its own small state files
// (schedule times, a paused run, ...). PURE up to the file system, TEST-LINKED.
//
// WHY ONE HELPER. These files sit in the app's container, but a container is a folder like any other: a link planted there, a
// file replaced by a pipe, or a file grown to gigabytes must not turn a state read into a hang or a write through a link.
//   * READ: `lstat` first (a link or anything that is not a regular file is refused), then open with `O_NOFOLLOW|O_NONBLOCK`,
//     `fstat` the descriptor (still a regular file, size at most `maxBytes`), and read no more than `maxBytes`.
//   * WRITE: the folder is made `0700`, the data goes to a new file created with `O_EXCL|O_NOFOLLOW` and mode `0600`, is
//     synced, and is renamed over the target. A reader sees the old file or the new one, never half of one, and a link at the
//     target is replaced by a file, never written through.

import Foundation

enum LuskoOrganizerSecureFile {
    enum Failure: Error, Equatable {
        case notARegularFile
        case tooLarge(Int)
        case unreadable(String)
    }

    /// Reads a small regular file. nil = it does not exist. Throws for a link, a special file, a file over `maxBytes` or a read error.
    static func read(_ url: URL, maxBytes: Int) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw Failure.unreadable(String(cString: strerror(errno)))
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.notARegularFile }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.notARegularFile }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG else { throw Failure.notARegularFile }
        guard opened.st_size <= Int64(maxBytes) else { throw Failure.tooLarge(Int(clamping: opened.st_size)) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= maxBytes {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, min($0.count, maxBytes + 1 - data.count)) }
            if count < 0 { if errno == EINTR { continue }; throw Failure.unreadable(String(cString: strerror(errno))) }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= maxBytes else { throw Failure.tooLarge(data.count) }
        return data
    }

    /// Writes `data` as the whole content of `url`: private folder, private file, atomic replace.
    static func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try makePrivateDirectory(directory)
        let temp = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure.unreadable(String(cString: strerror(errno))) }
        var finished = false
        defer { close(fd); if !finished { unlink(temp.path) } }
        var offset = 0
        try data.withUnsafeBytes { raw in
            while offset < raw.count {
                let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if written < 0 { if errno == EINTR { continue }; throw Failure.unreadable(String(cString: strerror(errno))) }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw Failure.unreadable(String(cString: strerror(errno))) }
        guard rename(temp.path, url.path) == 0 else { throw Failure.unreadable(String(cString: strerror(errno))) }
        finished = true
    }

    /// The folder exists, is a real folder (not a link) and is `0700`.
    static func makePrivateDirectory(_ directory: URL) throws {
        var info = stat()
        if lstat(directory.path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFDIR else { throw Failure.notARegularFile }
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        chmod(directory.path, 0o700)
    }

    /// The folder's real path, every link resolved by the C library. (`URL.resolvingSymlinksInPath` strips `/private`, which puts a link
    /// back: `/var` is a link to `/private/var`.)
    static func realDirectory(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else { return url }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    /// Removes a file if it is a regular file or a link (the link itself, never its target). Nothing else.
    @discardableResult
    static func remove(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFLNK else { return false }
        return unlink(url.path) == 0
    }
}
