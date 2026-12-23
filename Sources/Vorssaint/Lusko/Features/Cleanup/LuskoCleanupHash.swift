// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, reading a file to compare it. TEST-LINKED.
//
// A read that goes wrong gives nothing, never the hash of the part that was read: two files that share only their start
// would pass for copies. A link is not followed, and a file that changed while it was read gives nothing either.

import CryptoKit
import Darwin
import Foundation

enum LuskoCleanupHash {
    static let chunk = 1 << 20
    /// How much of each end the first, cheap comparison reads.
    static let end: Int64 = 65_536

    typealias Read = @Sendable (Int32, UnsafeMutableRawPointer, Int) -> Int
    static let system: Read = { Darwin.read($0, $1, $2) }

    /// SHA-256 of the whole file. Only this makes two files copies.
    static func full(_ path: String, cancel: LuskoDUCancel, read: Read = LuskoCleanupHash.system) -> String? {
        digest(path, cancel: cancel, read: read) { size in [Span(from: 0, count: size)] }
    }

    /// SHA-256 of the first and last 64 KB, to set aside files that cannot be copies.
    static func ends(_ path: String, cancel: LuskoDUCancel, read: Read = LuskoCleanupHash.system) -> String? {
        digest(path, cancel: cancel, read: read) { size in
            size <= 2 * end ? [Span(from: 0, count: size)] : [Span(from: 0, count: end), Span(from: size - end, count: end)]
        }
    }

    private struct Span {
        var from: Int64
        var count: Int64
    }

    private static func digest(_ path: String, cancel: LuskoDUCancel, read: Read,
                               ranges: (Int64) -> [Span]) -> String? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        let before = LuskoCleanupStat(info)
        guard before.isRegularFile, !before.isPlaceholder else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        for range in ranges(before.size) {
            guard lseek(descriptor, off_t(range.from), SEEK_SET) == off_t(range.from) else { return nil }
            var left = range.count
            while left > 0 {
                if cancel.isCancelled { return nil }
                let count = read(descriptor, buffer, Int(min(Int64(chunk), left)))
                if count < 0, errno == EINTR { continue }
                // An error, or a file that ended early.
                guard count > 0 else { return nil }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: count))
                left -= Int64(count)
            }
        }
        var after = stat()
        guard fstat(descriptor, &after) == 0, LuskoCleanupStat(after).identity == before.identity else { return nil }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
