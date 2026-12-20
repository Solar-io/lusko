// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G1. Writing a capture into the folder the user chose
// (docs/lusko/WPG-SHOTTR.md §5.2, §8).
//
// TEST-LINKED (Foundation and Darwin only). The guarantees, each with a named
// test and a mutation:
//
//   * NEVER A PARTIAL FILE AT THE FINAL NAME. The bytes go to a hidden
//     `.<uuid>.lusko-tmp` in the SAME directory, are fsync'ed, then renamed.
//     A sync client that watches the folder sees either nothing or the whole
//     file.
//   * NEVER AN OVERWRITE. The rename is `renameatx_np(..., RENAME_EXCL)`: the
//     kernel refuses it when anything, including a symlink or a dangling
//     symlink, already has that name, and the sink moves on to "name 2.png".
//     A check-then-write would race; this cannot.
//   * NEVER OUTSIDE THE FOLDER. The folder is opened once as a directory file
//     descriptor and every later call is relative to that descriptor
//     (`openat`, `renameatx_np`), so replacing the folder path with a symlink
//     mid-send cannot redirect the write. The file name is sanitised here to
//     one component whatever the caller passed, and the temp file is created
//     with O_EXCL | O_NOFOLLOW.
//   * A MISSING FOLDER IS AN ERROR, NOT A DIFFERENT FOLDER. Failing to open the
//     directory returns `.folderMissing`; nothing else is tried.
//   * NO LEFT-OVER TEMP FILE on any failure path this code reaches.
//
// Lusko is not sandboxed, so the folder is reached by its ordinary path.

import Darwin
import Foundation

struct LuskoFolderSink: LuskoDestinationSink {
    let folder: URL
    /// Largest "name N.png" counter tried before giving up. Matches upstream's
    /// `ScreenshotSupport.uniqueFileName`.
    var maxCounter = 9999
    /// Test seam: runs after the temp file is complete and before the rename,
    /// which is the instant a partial or misplaced write would be visible.
    var beforeCommit: (() -> Void)?

    func send(data: Data, preferredName: String) -> LuskoSendOutcome {
        let name = LuskoSendNaming.sanitized(preferredName, fallbackStem: "Screenshot",
                                             fileExtension: LuskoSendNaming.outputExtension(of: preferredName))
        // Tripwire: sanitising must have produced one safe component.
        guard LuskoSendNaming.isSingleSafeComponent(name) else { return .failed(.couldNotWrite) }

        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else {
            return .failed(errno == ENOENT || errno == ENOTDIR ? .folderMissing : .notWritable)
        }
        defer { close(directory) }

        let temporaryName = ".\(UUID().uuidString).mixer-tmp"
        // The mode is the usual new-file mode; the process umask narrows it, so
        // the result matches what `Data.write` leaves for a normal Save.
        let descriptor = openat(directory, temporaryName,
                                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
        guard descriptor >= 0 else {
            return .failed(errno == EACCES || errno == EPERM || errno == EROFS ? .notWritable : .couldNotWrite)
        }
        var finished = false
        defer { if !finished { unlinkat(directory, temporaryName, 0) } }

        guard Self.writeAll(data, to: descriptor), fsync(descriptor) == 0 else {
            close(descriptor)
            return .failed(.couldNotWrite)
        }
        guard close(descriptor) == 0 else { return .failed(.couldNotWrite) }

        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        beforeCommit?()
        for counter in 1...max(1, maxCounter) {
            let candidate = counter == 1 ? name : (ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)")
            if renameatx_np(directory, temporaryName, directory, candidate, UInt32(RENAME_EXCL)) == 0 {
                finished = true
                return .saved(url: folder.appendingPathComponent(candidate))
            }
            // EEXIST: that name is taken (by a file, a directory or a symlink,
            // dangling or not). Try the next. Anything else is a real failure.
            if errno != EEXIST {
                return .failed(errno == EACCES || errno == EPERM || errno == EROFS ? .notWritable : .couldNotWrite)
            }
        }
        return .failed(.noFreeName)
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return true }
            var remaining = raw.count
            while remaining > 0 {
                let written = write(descriptor, pointer, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                pointer += written
                remaining -= written
            }
            return true
        }
    }
}

/// The whole send decision for one destination, with the file system and the
/// sink injected so a test can prove what it does and, more to the point, what
/// it never does.
enum LuskoSendFlow {
    /// `makeSink` is called ONLY after the folder resolved. A destination that
    /// resolves to `.missing` never reaches a sink, so there is no code path on
    /// which the capture is written anywhere but the chosen folder.
    static func send(to destination: LuskoDestination, data: Data, preferredName: String,
                     resolver: LuskoFolderResolver,
                     makeSink: (URL) -> LuskoDestinationSink)
        -> (outcome: LuskoSendOutcome, refreshed: LuskoLocalDestination?) {
        switch destination {
        case .local(let local):
            switch resolver.resolve(local) {
            case .missing:
                return (.failed(.folderMissing), nil)
            case .folder(let url, let refreshed):
                return (makeSink(url).send(data: data, preferredName: preferredName), refreshed)
            }
        case .mega:
            // A MEGA destination is sent by `LuskoMegaSendFlow`; handing one to
            // the folder flow is a programming error and writes nothing.
            return (.failed(.couldNotWrite), nil)
        }
    }
}
