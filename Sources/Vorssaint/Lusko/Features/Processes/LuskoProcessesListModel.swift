// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Processes module, §7: what the table shows for a given sort, filter chip and search. PURE and TEST-LINKED,
// so the view is only a drawing of the answer.

import Foundation

enum LuskoProcessSortKey: String, CaseIterable, Sendable {
    case memory, cpu, gpu, name, processes
}

enum LuskoProcessFilter: String, CaseIterable, Sendable {
    case all, apps, background, macOS
}

struct LuskoProcessesQuery: Equatable, Sendable {
    var sortKey: LuskoProcessSortKey = .memory
    var ascending = false
    var filter: LuskoProcessFilter = .all
    var search = ""

    /// Clicking the active column flips it; a different column starts at its natural direction
    /// (largest first for memory and count, A to Z for the name).
    mutating func toggleSort(_ key: LuskoProcessSortKey) {
        if sortKey == key {
            ascending.toggle()
        } else {
            sortKey = key
            ascending = key == .name
        }
    }
}

enum LuskoProcessesListModel {
    static func visible(_ groups: [LuskoProcessGroup], query: LuskoProcessesQuery) -> [LuskoProcessGroup] {
        let needle = query.search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = groups.filter { matches($0, filter: query.filter) && (needle.isEmpty || matches($0, search: needle)) }
        return filtered.sorted { lhs, rhs in
            let ordered: Bool
            switch query.sortKey {
            case .memory:
                if lhs.footprintBytes != rhs.footprintBytes { ordered = lhs.footprintBytes < rhs.footprintBytes }
                else { return tieBreak(lhs, rhs) }
            case .cpu:
                if lhs.cpuPercent != rhs.cpuPercent { ordered = lhs.cpuPercent < rhs.cpuPercent }
                else { return tieBreak(lhs, rhs) }
            case .gpu:
                if lhs.gpuPercent != rhs.gpuPercent { ordered = lhs.gpuPercent < rhs.gpuPercent }
                else { return tieBreak(lhs, rhs) }
            case .processes:
                if lhs.processCount != rhs.processCount { ordered = lhs.processCount < rhs.processCount }
                else { return tieBreak(lhs, rhs) }
            case .name:
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order == .orderedSame { return tieBreak(lhs, rhs) }
                ordered = order == .orderedAscending
            }
            return query.ascending ? ordered : !ordered
        }
    }

    /// The Flat view: every process of the groups the filter and search keep, one row each. Sorted by memory or
    /// by name (the process-count column does not apply to a single process and falls back to memory).
    static func flatMembers(_ groups: [LuskoProcessGroup], query: LuskoProcessesQuery) -> [LuskoProcessMember] {
        let needle = query.search.trimmingCharacters(in: .whitespaces).lowercased()
        let kept = groups.filter { matches($0, filter: query.filter) }
        var members: [LuskoProcessMember] = []
        for group in kept {
            let groupHit = needle.isEmpty || group.name.lowercased().contains(needle)
            members += group.members.filter { groupHit || matches($0, search: needle) }
        }
        return members.sorted { lhs, rhs in
            switch query.sortKey {
            case .name:
                let order = lhs.facts.name.localizedCaseInsensitiveCompare(rhs.facts.name)
                if order != .orderedSame { return (order == .orderedAscending) == query.ascending }
            case .cpu:
                let x = lhs.facts.cpuPercent ?? 0, y = rhs.facts.cpuPercent ?? 0
                if x != y { return (x < y) == query.ascending }
            case .gpu:
                let x = lhs.facts.gpuPercent ?? 0, y = rhs.facts.gpuPercent ?? 0
                if x != y { return (x < y) == query.ascending }
            case .memory, .processes:
                let x = lhs.facts.footprintBytes ?? 0, y = rhs.facts.footprintBytes ?? 0
                if x != y { return (x < y) == query.ascending }
            }
            return lhs.facts.pid < rhs.facts.pid
        }
    }

    static func matches(_ member: LuskoProcessMember, search needle: String) -> Bool {
        member.facts.name.lowercased().contains(needle)
            || (member.facts.path?.lowercased().contains(needle) ?? false)
            || (member.origin.label?.lowercased().contains(needle) ?? false)
            || (member.origin.plistPath?.lowercased().contains(needle) ?? false)
    }

    /// A stable order for equal rows, independent of the direction chosen.
    private static func tieBreak(_ lhs: LuskoProcessGroup, _ rhs: LuskoProcessGroup) -> Bool {
        lhs.id < rhs.id
    }

    static func matches(_ group: LuskoProcessGroup, filter: LuskoProcessFilter) -> Bool {
        switch filter {
        case .all: return true
        case .apps: return group.kind == .app
        case .background: return group.kind != .app && group.kind != .macOS
        case .macOS: return group.kind == .macOS
        }
    }

    /// The needle (already lowercased) against the group's name and each member's name, path and launchd label.
    static func matches(_ group: LuskoProcessGroup, search needle: String) -> Bool {
        if group.name.lowercased().contains(needle) { return true }
        return group.members.contains { matches($0, search: needle) }
    }

    static func percentOfMemory(_ bytes: UInt64, total: UInt64) -> Double {
        total > 0 ? Double(bytes) / Double(total) : 0
    }
}
