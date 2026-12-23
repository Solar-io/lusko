// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleanup, large and old files, and the rows a finder's results are shown as. TEST-LINKED.
//
// Listed: a file using 1 GB or more on disk, or 100 MB or more and untouched for 180 days. "Untouched" is the newest of
// modified, added to its folder, Spotlight last used and the last-opened attribute. Never access time, which only reading a
// file can change. Nothing is ever listed already ticked.

import Foundation

/// One file a finder offers. The person ticks it, or it stays.
struct LuskoCleanupRow: Identifiable, Equatable, Sendable {
    var path: String
    var identity: LuskoCleanupIdentity
    /// Space on disk.
    var bytes: Int64
    /// Whole days untouched, as far as macOS can tell; nil when it cannot.
    var days: Int?
    /// In a synced folder, so other devices lose it too.
    var synced: Bool
    var include = false
    /// False for a file that is shown but cannot be ticked.
    var offered = true

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    static func isSynced(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }
}

struct LuskoLargeOldFiles: Sendable {
    static let hugeBytes: Int64 = 1_000_000_000
    static let largeBytes: Int64 = 100_000_000
    static let oldDays = 180
    static let shown = 200

    var huge = Self.hugeBytes
    var large = Self.largeBytes
    var gate: LuskoCleanupGate
    var now = Date()
    var signals: @Sendable (String) -> FilerTrashSignals = { LuskoLargeOldFiles.signals($0) }

    static func signals(_ path: String) -> FilerTrashSignals { FilerTrashSignalReader.read(path: path) }

    /// No modification date means not old.
    func qualifies(bytes: Int64, days: Int?) -> Bool {
        bytes >= huge || (bytes >= large && (days ?? 0) >= Self.oldDays)
    }

    func row(for file: LuskoCleanupFile) -> LuskoCleanupRow? {
        guard file.stat.allocated >= min(large, huge) else { return nil }
        let days = FilerTrashAge.days(signals(file.path), now: now)
        guard qualifies(bytes: file.stat.allocated, days: days),
              case .success(let found) = gate.check(file.path) else { return nil }
        return LuskoCleanupRow(path: file.path, identity: found.identity, bytes: found.allocated, days: days,
                               synced: LuskoCleanupRow.isSynced(file.path))
    }
}

/// The found rows and what is ticked. One path is one row: a path the Cleaner already lists (or holds) is not shown here,
/// and a row that is not shown is never cleaned.
struct LuskoCleanupList: Equatable, Sendable {
    private(set) var rows: [LuskoCleanupRow] = []

    /// Keeps the largest, largest first. Ticks already made stay.
    mutating func add(_ found: [LuskoCleanupRow], limit: Int = LuskoLargeOldFiles.shown) {
        guard !found.isEmpty else { return }
        let known = Set(rows.map(\.path))
        rows += found.filter { !known.contains($0.path) }
        rows.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
        if rows.count > limit { rows.removeLast(rows.count - limit) }
    }

    mutating func setInclude(_ include: Bool, path: String) {
        guard let index = rows.firstIndex(where: { $0.path == path }) else { return }
        rows[index].include = include
    }

    func visible(excluding claimed: [String]) -> [LuskoCleanupRow] {
        guard !claimed.isEmpty else { return rows }
        return rows.filter { row in !claimed.contains { row.path == $0 || row.path.hasPrefix($0 + "/") } }
    }

    func chosen(excluding claimed: [String]) -> [LuskoCleanupRow] { visible(excluding: claimed).filter(\.include) }
}
