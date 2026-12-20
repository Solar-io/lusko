// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I I7.5 (docs/plans/LUSKO_FLASH_BACKUP_DESIGN.md §2.2). The sparse raw image a backup reads the
// drive into. The root tool's `read` mode streams the whole medium to the app; this writer
//  - cuts the stream into 1 MiB chunks and tests EVERY byte of a chunk for zero (a full-length compare
//    against a zero page, never a sample): an all-zero chunk is skipped by leaving the file offset
//    where it is, so empty parts of a card cost no disk space;
//  - hashes every byte of the stream, written or not;
//  - at the end sets the file to the medium's exact size (the skipped tail becomes a hole) and
//    requires the app's hash to equal the hash the root tool reported. A mismatch means the bytes
//    were corrupted in the pipe or the pty between the two processes, and the image is rejected.
// Foundation + CryptoKit only.

import CryptoKit
import Darwin
import Foundation

enum BackupRawWriterError: Error, Equatable {
    /// open/pwrite/ftruncate/fsync failed (errno). ENOSPC is the one the user can act on.
    case io(Int32)
    /// The stream ended with a different number of bytes than the medium holds.
    case sizeMismatch(expected: UInt64, got: UInt64)
    /// The tool's hash of the stream is not the app's hash of the bytes it received.
    case toolHashMismatch(app: String, tool: String)
}

struct BackupRawSummary: Equatable {
    var bytes: UInt64
    var sha256: String
    /// Chunks that were all zero and therefore not written.
    var skippedChunks: UInt64
}

final class BackupRawWriter {
    static let chunkSize = 1 << 20

    let path: String
    private var fd: Int32
    private var hasher = SHA256()
    private var buffer: UnsafeMutableRawPointer
    private var filled = 0
    /// File offset the buffered chunk belongs at.
    private var position: UInt64 = 0
    private var received: UInt64 = 0
    private var skipped: UInt64 = 0
    private let zeroPage: UnsafeMutableRawPointer

    /// Creates (truncating) `path`, mode 0600. nil if it cannot be created.
    init?(path: String) {
        let descriptor = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        self.path = path
        fd = descriptor
        buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.chunkSize, alignment: 4096)
        zeroPage = UnsafeMutableRawPointer.allocate(byteCount: Self.chunkSize, alignment: 4096)
        memset(zeroPage, 0, Self.chunkSize)
    }

    deinit {
        if fd >= 0 { close(fd) }
        buffer.deallocate()
        zeroPage.deallocate()
    }

    var bytesReceived: UInt64 { received }

    /// Whether `count` bytes at `pointer` are all zero. The whole range is compared, so a single
    /// non-zero byte anywhere in a chunk (including its last byte) keeps the chunk.
    static func isAllZero(_ pointer: UnsafeRawPointer, count: Int, zeroPage: UnsafeRawPointer) -> Bool {
        memcmp(pointer, zeroPage, count) == 0
    }

    /// Accepts the next piece of the stream (any size).
    func append(_ bytes: UnsafeRawBufferPointer) throws {
        guard let base = bytes.baseAddress, bytes.count > 0 else { return }
        hasher.update(bufferPointer: bytes)
        received += UInt64(bytes.count)
        var offset = 0
        while offset < bytes.count {
            let room = Self.chunkSize - filled
            let take = min(room, bytes.count - offset)
            memcpy(buffer + filled, base + offset, take)
            filled += take
            offset += take
            if filled == Self.chunkSize { try flushChunk() }
        }
    }

    private func flushChunk() throws {
        guard filled > 0 else { return }
        if Self.isAllZero(buffer, count: filled, zeroPage: zeroPage) {
            skipped += 1
        } else {
            var done = 0
            while done < filled {
                let n = pwrite(fd, buffer + done, filled - done, off_t(position) + off_t(done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw BackupRawWriterError.io(errno)
                }
                done += n
            }
        }
        position += UInt64(filled)
        filled = 0
    }

    /// Finishes the image: writes the last partial chunk, sets the exact size, syncs, and checks the
    /// stream against what the root tool said it sent. Closes the file.
    func finish(mediaBytes: UInt64, toolBytes: UInt64, toolSHA256: String) throws -> BackupRawSummary {
        try flushChunk()
        guard received == mediaBytes, toolBytes == mediaBytes else {
            throw BackupRawWriterError.sizeMismatch(expected: mediaBytes, got: received)
        }
        // Trailing zero chunks were never written: the file's length must still be the medium's.
        guard ftruncate(fd, off_t(mediaBytes)) == 0 else { throw BackupRawWriterError.io(errno) }
        guard fsync(fd) == 0 else { throw BackupRawWriterError.io(errno) }
        let digest = FlashEngine.hex(hasher.finalize())
        guard close(fd) == 0 else { fd = -1; throw BackupRawWriterError.io(errno) }
        fd = -1
        guard digest == toolSHA256 else { throw BackupRawWriterError.toolHashMismatch(app: digest, tool: toolSHA256) }
        return BackupRawSummary(bytes: received, sha256: digest, skippedChunks: skipped)
    }

    /// Closes the file without finishing (the caller deletes the partial).
    func abandon() {
        if fd >= 0 { close(fd); fd = -1 }
    }

    /// Bytes the file really occupies on disk (`st_blocks`), for the sparse tests and the space watch.
    static func allocatedBytes(path: String) -> UInt64? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return UInt64(info.st_blocks) * 512
    }
}
