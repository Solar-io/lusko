// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko's own copy of an item a person said yes to, made before it is zipped or uploaded. TEST-LINKED.
//
// WHY. The app that asked could put another file, or a link to one, in the item's place at any moment after the
// answer, also while it is being read. So the item is opened once, the opened file is compared with the approved one,
// and everything is read through that opened file and never by its path again. No link is followed on the way.
// On a Mac's own disk the copy is a clone, which takes no time and no space.

import Foundation

enum LuskoShareApprovedCopy {
    private static let reading = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC

    /// Copies `item` into `folder`, which is made, and returns the copy. `leftOut` counts special files.
    static func make(of item: URL, _ approved: LuskoShareIdentity, in folder: URL, leftOut: inout Int,
                     isCancelled: () -> Bool) throws -> URL {
        let name = item.lastPathComponent
        let opened = open(item.path, reading), reason = errno
        let source = Descriptor(opened)
        guard source.isOpen else {
            throw reason == EACCES || reason == EPERM ? LuskoShareError.unreadable(name) : .changedWhileAsking
        }
        guard LuskoShareIdentity(descriptor: source.number) == approved else { throw LuskoShareError.changedWhileAsking }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let target = Descriptor(open(folder.path, reading | O_DIRECTORY))
        guard target.isOpen else { throw LuskoShareError.failed }
        if isCancelled() { throw LuskoShareError.cancelled }
        if approved.isFolder {
            try copyFolder(source, name, to: target, leftOut: &leftOut, isCancelled)
        } else {
            try copyFile(source, name, to: target, isCancelled)
        }
        return folder.appendingPathComponent(name)
    }

    private static func copyFolder(_ source: Descriptor, _ name: String, to parent: Descriptor, leftOut: inout Int,
                                   _ isCancelled: () -> Bool) throws {
        // Lusko's folder can always be written to, whatever the original says, so it can be deleted again.
        guard mkdirat(parent.number, name, 0o700) == 0 else { throw LuskoShareError.unreadable(name) }
        let target = Descriptor(openat(parent.number, name, reading | O_DIRECTORY))
        guard target.isOpen, let list = fdopendir(dup(source.number)) else { throw LuskoShareError.unreadable(name) }
        defer { closedir(list) }
        while true {
            if isCancelled() { throw LuskoShareError.cancelled }
            errno = 0
            guard let entry = readdir(list) else {
                if errno != 0 { throw LuskoShareError.unreadable(name) }
                return
            }
            let child = String(cString: UnsafeRawPointer(entry)
                .advanced(by: MemoryLayout<dirent>.offset(of: \.d_name)!).assumingMemoryBound(to: CChar.self))
            if child == "." || child == ".." { continue }
            var info = stat()
            guard fstatat(source.number, child, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw LuskoShareError.unreadable(child)
            }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                let folder = Descriptor(openat(source.number, child, reading | O_DIRECTORY))
                guard folder.isOpen else { throw LuskoShareError.unreadable(child) }
                try copyFolder(folder, child, to: target, leftOut: &leftOut, isCancelled)
            case S_IFREG:
                let file = Descriptor(openat(source.number, child, reading))
                guard file.isOpen else { throw LuskoShareError.unreadable(child) }
                try copyFile(file, child, to: target, isCancelled)
            case S_IFLNK:
                // Copied as a link. `LuskoShareSource` decides whether it may stay.
                var path = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
                guard readlinkat(source.number, child, &path, Int(PATH_MAX)) > 0,
                      symlinkat(path, target.number, child) == 0 else { throw LuskoShareError.unreadable(child) }
            default:
                leftOut += 1
            }
        }
    }

    private static func copyFile(_ source: Descriptor, _ name: String, to folder: Descriptor,
                                 _ isCancelled: () -> Bool) throws {
        var info = stat()
        guard fstat(source.number, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw LuskoShareError.unreadable(name)
        }
        // A file that is still in iCloud has nothing to clone. Reading it brings it down.
        if info.st_flags & UInt32(SF_DATALESS) == 0, fclonefileat(source.number, folder.number, name, 0) == 0 {
            // A clone of a file locked in Finder is locked too, and could not be deleted.
            let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
            if info.st_flags & locks != 0 {
                let copy = Descriptor(openat(folder.number, name, reading))
                _ = fchflags(copy.number, info.st_flags & ~locks)
            }
            return
        }
        let copy = Descriptor(openat(folder.number, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600))
        guard copy.isOpen else { throw LuskoShareError.unreadable(name) }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            if isCancelled() { throw LuskoShareError.cancelled }
            let count = read(source.number, &buffer, buffer.count)
            if count == 0 { break }
            guard count > 0 else {
                if errno == EINTR { continue }
                throw LuskoShareError.unreadable(name)
            }
            var written = 0
            while written < count {
                let more = buffer.withUnsafeBytes { write(copy.number, $0.baseAddress! + written, count - written) }
                if more < 0, errno == EINTR { continue }
                guard more > 0 else { throw LuskoShareError.failed }
                written += more
            }
        }
        _ = fchmod(copy.number, info.st_mode & 0o777)
        _ = futimens(copy.number, [info.st_atimespec, info.st_mtimespec])
    }

    /// An open file, closed when it is no longer used.
    private final class Descriptor {
        let number: Int32
        var isOpen: Bool { number >= 0 }
        init(_ number: Int32) { self.number = number }
        deinit { if isOpen { close(number) } }
    }
}
