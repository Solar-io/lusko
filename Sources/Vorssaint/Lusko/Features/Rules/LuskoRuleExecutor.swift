// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-M, slice M6. The ONLY code that changes the file system on a rule's behalf.
// Foundation only, so it is test-linked and the tests run it against real scratch folders.
//
// WHAT IT CAN DO: move, copy, send to the Trash, set tags and a color label, make a zip.
// WHAT IT CANNOT DO: delete. There is no call in this file that erases a file; "Trash" is
// `trashItem`, and the resulting Trash path is journaled so undo can bring the file back. A test
// scans this file's text for the erasing calls, and a live check proves the file really lands in the
// Trash (the scan alone only proves what the text says).
//
// IT DOES NOT DECIDE. It performs the `LuskoPlannedOp`s it is handed, in order, and stops at the
// first failure. Collisions were resolved by the planner; a move or copy onto an existing name also
// fails inside FileManager, so a late race loses the operation, never the other file.
//
// TOCTOU: before the first operation it re-reads the file and refuses to act if the file is not
// the one that was planned (same volume+inode, same name/size/mtime).

import Foundation

/// Things a rule does that are not file-system changes. Injected so tests never open windows.
protocol LuskoRuleEffects {
    func open(_ path: String)
    func open(_ path: String, withApp app: String)
    func reveal(_ path: String)
    func notify(title: String, message: String)
}
