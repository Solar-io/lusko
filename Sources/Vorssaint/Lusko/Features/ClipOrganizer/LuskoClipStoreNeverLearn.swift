// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Organizer's share of "Delete saved items from these apps": rows are found by the app each was copied from. TEST-LINKED.

import Foundation

extension LuskoClipStore {
    /// The rows of covered apps: the row to delete, and the id the clipboard history knows it by (so a clip both hold is counted once).
    func itemsFromNeverLearnApps(in defaults: UserDefaults = .standard) throws -> [(id: String, key: String)] {
        lock.lock(); defer { lock.unlock() }
        var out: [(id: String, key: String)] = []
        try query("SELECT id, upstream_id, source_bundle_id FROM items WHERE source_bundle_id IS NOT NULL", [], deadline: nil) {
            if let id = Self.text($0, 0), LuskoNeverLearn.covers(Self.text($0, 2), in: defaults) {
                out.append((id, Self.text($0, 1) ?? id))
            }
            return true
        }
        return out
    }

    /// Deletes them for good, pinned and collection items too, and the upgrade backup that would still hold their words.
    @discardableResult
    func deleteNeverLearnItems(in defaults: UserDefaults = .standard) throws -> Int {
        let removed = try purge(itemsFromNeverLearnApps(in: defaults).map(\.id))
        if removed > 0 { removeUpgradeBackups() }
        return removed
    }
}
