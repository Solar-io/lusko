// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, Move to Trash. The ONLY way this module removes anything, and it never deletes outright: the item goes
// to the Trash (`FileManager.trashItem`), so Finder's Put Back works. Two guards sit in front of it, both tested:
//   1. `confirmed` must be true. The window asks first (an alert naming the item and its size); a call without it
//      touches nothing.
//   2. The item must still be a path INSIDE the scanned root: not the root itself, not a grouping ("Other",
//      "N other files"), no `..`, and its parent folder must resolve (symlinks included) to the root or below it, so a
//      folder swapped for a symlink since the scan cannot redirect the Trash to somewhere else.
//
// Mirrors Nolvi's rule (solar.io, Apache-2.0, usage/view.js `trash`): "The scanned folder itself cannot be moved to
// Trash from here."

import Foundation

enum LuskoDUTrash {
    enum Refusal: Error, Equatable {
        case notConfirmed
        case notAnItem  // empty path, a grouping, or a path with `..`
        case isRoot
        case outsideRoot
        case missing
        case failed(String)
    }

    /// The absolute path of `rel` below `root`, or why it must not be touched. Touches the disk only to resolve
    /// symlinks and to check that the item still exists.
    static func resolve(rel: String, root: String) -> Result<String, Refusal> {
        if rel.isEmpty { return .failure(.isRoot) }
        if rel.contains("\u{0}") || rel.hasPrefix("/") { return .failure(.notAnItem) }
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false)
        if parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return .failure(.notAnItem) }
        let realRoot = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        let abs = (realRoot as NSString).appendingPathComponent(rel)
        let parent = URL(fileURLWithPath: (abs as NSString).deletingLastPathComponent).resolvingSymlinksInPath().path
        guard parent == realRoot || parent.hasPrefix(realRoot.hasSuffix("/") ? realRoot : realRoot + "/") else {
            return .failure(.outsideRoot)
        }
        var st = stat()
        guard lstat(abs, &st) == 0 else { return .failure(.missing) }
        return .success(abs)
    }

    /// Moves one scanned item to the Trash. Returns where it landed.
    static func moveToTrash(rel: String, root: String, confirmed: Bool) -> Result<URL?, Refusal> {
        guard confirmed else { return .failure(.notConfirmed) }
        switch resolve(rel: rel, root: root) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let abs):
            var landed: NSURL?
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: abs), resultingItemURL: &landed)
                return .success(landed as URL?)
            } catch {
                return .failure(.failed(error.localizedDescription))
            }
        }
    }
}
