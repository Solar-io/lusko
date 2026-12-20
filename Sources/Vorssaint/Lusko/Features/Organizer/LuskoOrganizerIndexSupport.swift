// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, Phase 5 (docs/lusko/PLAN-AI-ORGANIZER.md §5). Small pure helpers the index relies on: turning values read from FILES into
// the bounded values the index stores, guessing a document type, and writing a spreadsheet-safe CSV. PURE, TEST-LINKED.
//
// EVERYTHING HERE ASSUMES ITS INPUT IS HOSTILE. A file decides what its text says: an amount of "1e999" or forty nines, a date in
// the year 9999 or 0, a vendor of ten thousand characters, a name that starts with "=HYPERLINK(". None of those may trap, grow the
// index without bound, or become a spreadsheet formula.

import Foundation

private extension Array where Element == String {
    /// Does this list of words contain the (possibly multi-word) phrase, in order?
    func contains(sequence phrase: String) -> Bool {
        let parts = phrase.split(separator: " ").map(String.init)
        guard parts.count > 1, count >= parts.count else { return false }
        for start in 0...(count - parts.count) where Array(self[start..<(start + parts.count)]) == parts { return true }
        return false
    }
}

enum LuskoOpenPolicy {
    /// Files that start a program when opened (a script in Terminal, an installer, a disk image, an AppleScript, an Automator
    /// workflow). A search result for one of these can be REVEALED in Finder but not opened from Organizer.
    static let programExtensions: Set<String> = [
        "command", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "tool", "pkg", "mpkg", "dmg", "iso", "app", "scpt", "scptd", "applescript", "workflow",
        "action", "terminal", "jar", "exe", "msi", "bat", "cmd", "ps1", "vbs", "wsf", "dylib", "so", "kext", "plugin", "prefpane", "saver", "service",
    ]

    /// May Organizer open this file? A plain regular file that is not marked executable and is not a kind that starts a program.
    static func mayOpen(path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        if info.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH) != 0 { return false }
        return !programExtensions.contains((path as NSString).pathExtension.lowercased())
    }
}
