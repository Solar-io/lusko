// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Start Over asks of the library (docs/lusko/WPN-FILER-REBUILD.md Slice 10, acceptance 4), and the counts under Library. TEST-LINKED. Rows only: no file is touched.

import Foundation

extension FilerStore {
    /// Start Over: every open proposal closes and nothing waits to be decided, so no proposal comes back from a file already in hand. Returns how many closed. History stays.
    @discardableResult
    func clearDecisions(now: Double = Date().timeIntervalSince1970) -> Int {
        lock.lock(); defer { lock.unlock() }
        let closed = (try? run("UPDATE proposal SET state = 'superseded', updated_at = ? WHERE state = 'open'", [.real(now)])) ?? 0
        _ = try? run("UPDATE file SET wants_decision = 0 WHERE wants_decision > 0")
        return closed
    }

    /// How Library's footer counts: files listed, files with a description, files still to be read. Workbench's own files are not Library's.
    func libraryCounts() -> (files: Int, described: Int, waiting: Int) {
        lock.lock(); defer { lock.unlock() }
        let listed = "f.origin != 'bench'"
        let files = (try? scalar("SELECT COUNT(*) FROM file f WHERE \(listed)")) ?? 0
        let described = (try? scalar("SELECT COUNT(*) FROM file f JOIN description d ON d.file_id = f.id WHERE \(listed)")) ?? 0
        let waiting = (try? scalar("SELECT COUNT(*) FROM file f WHERE \(listed) AND f.read_state IN ('new', 'waiting')")) ?? 0
        return (Int(files), Int(described), Int(waiting))
    }
}
