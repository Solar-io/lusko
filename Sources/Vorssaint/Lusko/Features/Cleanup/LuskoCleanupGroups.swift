// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, files that are offered as a group: one of each group always stays. The page cannot tick the last one, and the
// engine refuses a group that has no unticked file. TEST-LINKED.

import Foundation

struct LuskoCleanupGroup: Identifiable, Equatable, Sendable {
    var id: String
    /// The suggested one first.
    var rows: [LuskoCleanupRow]
    /// The one suggested to keep.
    var suggested: String
    /// What the whole of each file hashed to when they are duplicates; nil for files that only look alike.
    var sha: String?

    init(rows: [LuskoCleanupRow]) {
        self.rows = rows
        suggested = rows.first?.path ?? ""
        id = suggested
    }

    /// What ticking everything but the suggested one would free.
    var reclaimable: Int64 { rows.filter { $0.offered && $0.path != suggested }.reduce(0) { $0 + $1.bytes } }
}

struct LuskoCleanupGroups: Equatable, Sendable {
    private(set) var groups: [LuskoCleanupGroup] = []

    /// Largest first. Ticks already made stay.
    mutating func add(_ found: [LuskoCleanupGroup]) {
        guard !found.isEmpty else { return }
        let known = Set(paths)
        groups += found.filter { group in !group.rows.contains { known.contains($0.path) } }
        groups.sort { $0.reclaimable != $1.reclaimable ? $0.reclaimable > $1.reclaimable : $0.id < $1.id }
    }

    /// Every file in every group: none of them is listed anywhere else.
    var paths: [String] { groups.flatMap { $0.rows.map(\.path) } }

    /// Without what the Cleaner already lists. A group with one file left is no group.
    func visible(excluding claimed: [String]) -> [LuskoCleanupGroup] {
        guard !claimed.isEmpty else { return groups }
        return groups.compactMap { group in
            var group = group
            group.rows.removeAll { row in claimed.contains { row.path == $0 || row.path.hasPrefix($0 + "/") } }
            return group.rows.count > 1 ? group : nil
        }
    }

    /// The groups with something ticked, whole, so the engine can pick which file to keep.
    func chosen(excluding claimed: [String]) -> [LuskoCleanupGroup] {
        visible(excluding: claimed).filter { $0.rows.contains(where: \.include) }
    }

    /// False for the last unticked file of its group, and for a file that is never offered.
    func canTick(_ path: String, excluding claimed: [String] = []) -> Bool {
        guard let group = visible(excluding: claimed).first(where: { $0.rows.contains { $0.path == path } }),
              let row = group.rows.first(where: { $0.path == path }), row.offered else { return false }
        return row.include || group.rows.contains { $0.path != path && !$0.include }
    }

    mutating func setInclude(_ include: Bool, path: String, excluding claimed: [String] = []) {
        if include, !canTick(path, excluding: claimed) { return }
        for index in groups.indices {
            if let row = groups[index].rows.firstIndex(where: { $0.path == path }) { groups[index].rows[row].include = include }
        }
    }

    /// Ticks all but the suggested file of one group, or of every group when `id` is nil.
    mutating func selectExtras(_ id: String? = nil, excluding claimed: [String] = []) {
        for group in visible(excluding: claimed) where id == nil || group.id == id {
            let keep = group.rows.first { $0.path == group.suggested } ?? group.rows[0]
            setInclude(false, path: keep.path)
            for row in group.rows where row.path != keep.path { setInclude(true, path: row.path, excluding: claimed) }
        }
    }

    /// After a pass: the groups as the disk has them now, with nothing ticked. A group with one file left is gone, so it
    /// cannot be taken next.
    mutating func rebuild(gate: LuskoCleanupGate) {
        groups = groups.compactMap { group in
            var group = group
            group.rows.removeAll { row in
                if case .success = gate.check(row.path, expected: row.identity) { return false }
                return true
            }
            for index in group.rows.indices { group.rows[index].include = false }
            return group.rows.count > 1 ? group : nil
        }
    }
}
