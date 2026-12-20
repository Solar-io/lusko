// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §6.1). PURE: which rows go, for each event that removes something. Foundation only,
// TEST-LINKED. The store hands this a light summary of its rows and applies the plan it returns, so the table in §6.1 lives here and nowhere
// else. "Protected" means pinned, or in a collection with `confirmed = 1`; an unconfirmed AI filing protects nothing (it is only a proposal).
//
// Auto-clear is not an event here on purpose: it empties the pasteboard and touches no saved row (§6.2).

import Foundation

/// What retention needs to know about one row. Never any content.
struct LuskoClipCandidate: Equatable, Sendable {
    var id: String
    var lastCopiedAt: Double
    var pinned: Bool
    var confirmedMember: Bool
    var unconfirmedMember: Bool
    var inHistory: Bool
    var inUpstream: Bool
    var imageBytes: Int64 = 0
    var richBytes: Int64 = 0
    var richCapturedAt: Double = 0
}

/// What to do with rows. A deleted row takes its rich payload with it; `leaveHistory` keeps the row for its collection.
struct LuskoClipPlan: Equatable, Sendable {
    var delete: [String] = []
    var leaveHistory: [String] = []
    var dropRich: [String] = []
}

enum LuskoClipEvent: Equatable, Sendable {
    /// Rows last copied before this instant (`clipboardHistoryRetentionDays` ago).
    case retentionDays(cutoff: Double)
    case historyLimit(Int)
    case imageBudget(bytes: Int64)
    case richBudget(bytes: Int64)
    /// Clear: every row copied at or before `cutoff`, whether or not upstream still lists it (§6.3).
    case clear(cutoff: Double)
    /// The person deleted these rows from History.
    case deleteFromHistory(ids: Set<String>)
}

enum LuskoClipRetention {
    static let defaultHistoryLimit = 5_000
    static let defaultMaxImageBytes: Int64 = 2 * 1_024 * 1_024 * 1_024
    static let defaultMaxRichBytes: Int64 = 512 * 1_024 * 1_024

    /// Upstream's own setting, read by upstream's own key and its own sanitising function, so the two histories age together.
    static func days(defaults: UserDefaults = .standard) -> Int {
        Defaults.sanitizedClipboardHistoryRetentionDays(defaults.integer(forKey: DefaultsKey.clipboardHistoryRetentionDays))
    }

    /// The instant before which a row is too old; nil when retention is off (0 days).
    static func cutoff(days: Int, now: Date) -> Double? {
        days > 0 ? now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970 : nil
    }

    static func isProtected(_ row: LuskoClipCandidate) -> Bool { row.pinned || row.confirmedMember }

    static func plan(_ event: LuskoClipEvent, _ rows: [LuskoClipCandidate]) -> LuskoClipPlan {
        var plan = LuskoClipPlan()
        switch event {
        case .retentionDays(let cutoff):
            // Upstream keeps a row whose time is at or after the cutoff (`ClipboardHistorySupport.retainedEntries`).
            plan.delete = rows.filter { $0.inHistory && $0.lastCopiedAt < cutoff && !isProtected($0) }.map(\.id)
        case .historyLimit(let limit):
            guard limit > 0 else { return plan }
            // The limit counts the unpinned rows in History, as upstream's does; protected rows past it simply stay.
            let recent = rows.filter { $0.inHistory && !$0.pinned }.sorted { ($0.lastCopiedAt, $0.id) > ($1.lastCopiedAt, $1.id) }
            plan.delete = recent.dropFirst(limit).filter { !isProtected($0) }.map(\.id)
        case .imageBudget(let budget):
            var total = rows.reduce(Int64(0)) { $0 + $1.imageBytes }
            for row in rows.filter({ $0.imageBytes > 0 && !isProtected($0) }).sorted(by: { ($0.lastCopiedAt, $0.id) < ($1.lastCopiedAt, $1.id) }) {
                guard total > budget else { break }
                plan.delete.append(row.id)
                total -= row.imageBytes
            }
        case .richBudget(let budget):
            var total = rows.reduce(Int64(0)) { $0 + $1.richBytes }
            for row in rows.filter({ $0.richBytes > 0 && !isProtected($0) }).sorted(by: { ($0.richCapturedAt, $0.id) < ($1.richCapturedAt, $1.id) }) {
                guard total > budget else { break }
                plan.dropRich.append(row.id)
                total -= row.richBytes
            }
        case .clear(let cutoff):
            for row in rows where row.inHistory && row.lastCopiedAt <= cutoff {
                if row.pinned { continue }
                if row.confirmedMember { plan.leaveHistory.append(row.id) } else { plan.delete.append(row.id) }
            }
        case .deleteFromHistory(let ids):
            for row in rows where ids.contains(row.id) {
                if row.confirmedMember { plan.leaveHistory.append(row.id) } else { plan.delete.append(row.id) }
            }
        }
        return plan
    }
}
