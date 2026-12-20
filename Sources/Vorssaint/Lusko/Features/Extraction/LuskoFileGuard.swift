// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3. Only regular files are ever read. A named pipe (FIFO), a device node or a socket can
// block a reader forever (a FIFO with no writer never returns from open or read), and a file in a folder somebody
// else fills is not a file Organizer should trust to be one. `lstat` never blocks on any of them, and a descriptor
// opened with O_NONBLOCK is checked with `fstat` before a byte is read, so the check cannot be raced by swapping
// the file between the check and the open.
//
// A SYMBOLIC LINK is not a regular file here: `lstat` does not follow it and `O_NOFOLLOW` refuses to open it, so a link
// planted in an organized folder cannot make Organizer read (and send to a model) a file outside that folder, such as
// ~/.ssh. Rules already never touches links; this keeps Organizer consistent. Test-linked.

import Darwin
import Foundation

enum LuskoFileGuard {
    static func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// A read-only descriptor for a regular file, or nil for anything else (or if it cannot be opened). Opened
    /// non-blocking so even a FIFO with no writer returns at once, then checked on the descriptor itself.
    static func openRegular(_ path: String) -> Int32? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { close(fd); return nil }
        // A regular file never needs O_NONBLOCK; leave the descriptor in the normal mode for FileHandle.
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
        return fd
    }
}
