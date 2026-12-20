// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H2. Reads and writes `state.json` (docs/lusko/WPH-CLOUD-MOUNT.md §7.3):
// the rcd pid, socket and rc credentials, and the live mounts H3 records. 0600,
// written atomically (temp file in the same 0700 directory, then rename), so a
// crash at any step leaves either the old record or the new one, never half of one.
// APP-ONLY. The shape is `LuskoCloudStateFile` (pure, tested in H1).

import Foundation
import Darwin

final class LuskoCloudStateStore {
    private let path: String

    init(path: String) { self.path = path }

    /// nil when there is no file, or it does not decode. An unreadable record is
    /// treated as no record: the supervisor then trusts nothing it cannot verify.
    func load() -> LuskoCloudStateFile? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(LuskoCloudStateFile.self, from: data)
    }

    @discardableResult
    func save(_ state: LuskoCloudStateFile) -> Bool {
        guard let data = try? JSONEncoder().encode(state) else { return false }
        let temp = path + ".tmp"
        unlink(temp)
        // O_EXCL + mode 0600: the file never exists with wider permissions.
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        var written = 0
        let ok: Bool = data.withUnsafeBytes { buffer in
            while written < data.count {
                let n = write(fd, buffer.baseAddress! + written, data.count - written)
                if n < 0 { if errno == EINTR { continue }; return false }
                written += n
            }
            return true
        }
        close(fd)
        guard ok, rename(temp, path) == 0 else { unlink(temp); return false }
        return true
    }

    /// Read-modify-write. H3 appends mount records through this; H2 never drops them.
    @discardableResult
    func update(_ change: (inout LuskoCloudStateFile) -> Void) -> Bool {
        var state = load() ?? LuskoCloudStateFile()
        change(&state)
        return save(state)
    }
}
