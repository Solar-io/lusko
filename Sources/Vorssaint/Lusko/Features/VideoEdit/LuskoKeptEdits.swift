// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Whether a video stays after its editor closes, and for how long. The rules only; `RecorderTakeStore` holds the
// files. TEST-LINKED.

import Foundation

enum LuskoEditRetention: String, CaseIterable, Sendable {
    case twoWeeks, untilDeleted, never
}

enum LuskoKeptEditDefaults {
    /// Has no registered value: absent means the person has not been asked yet, and nothing is deleted until then.
    static let retentionKey = "mixer.videoEdit.keep"
    static let limitKey = "mixer.videoEdit.keepLimitGB"
    /// In gigabytes; 0 is no limit.
    static let limits = [2, 5, 10, 20, 0]
    static let defaultLimit = 10

    static var registered: [String: Any] { [limitKey: defaultLimit] }

    static func retention(_ defaults: UserDefaults = .standard) -> LuskoEditRetention? {
        defaults.string(forKey: retentionKey).flatMap(LuskoEditRetention.init)
    }

    static func store(_ retention: LuskoEditRetention, _ defaults: UserDefaults = .standard) {
        defaults.set(retention.rawValue, forKey: retentionKey)
    }

    static func limitBytes(_ defaults: UserDefaults = .standard) -> Int64? {
        bytes(forLimit: defaults.object(forKey: limitKey) as? Int ?? defaultLimit)
    }

    static func bytes(forLimit gigabytes: Int) -> Int64? {
        gigabytes > 0 ? Int64(gigabytes) * 1_000_000_000 : nil
    }
}

enum LuskoKeptEditPolicy {
    static let twoWeeks: TimeInterval = 14 * 24 * 3600

    /// What closing the editor does with a video nobody asked to delete. A file that was opened and not changed
    /// has nothing to keep: the original is where it was. One that was already kept stays, whatever the setting
    /// says now, because looking at it again is not asking to delete it.
    static func keepsOnClose(retention: LuskoEditRetention?, wasKept: Bool, imported: Bool, edited: Bool) -> Bool {
        guard let retention else { return true }
        if wasKept { return true }
        guard retention != .never else { return false }
        return !imported || edited
    }

    static func isExpired(lastUsed: Date, retention: LuskoEditRetention?, now: Date) -> Bool {
        retention == .twoWeeks && now.timeIntervalSince(lastUsed) > twoWeeks
    }

    /// The oldest videos past the size limit. The newest one always stays, however large, and the limit only
    /// applies while the person has chosen to keep videos.
    static func overLimit(_ kept: [(id: UUID, lastUsed: Date, bytes: Int64)],
                          retention: LuskoEditRetention?, limit: Int64?) -> [UUID] {
        guard retention == .twoWeeks || retention == .untilDeleted, let limit else { return [] }
        var total: Int64 = 0
        var over: [UUID] = []
        for (index, item) in kept.sorted(by: { $0.lastUsed > $1.lastUsed }).enumerated() {
            total += item.bytes
            if index > 0, total > limit { over.append(item.id) }
        }
        return over
    }
}
