// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-4 (docs/lusko/WPW-WRITER.md §4.2, §6.4). PURE and TEST-LINKED: Foundation only.
//
// What Strike has LEARNED about writing into each app, per bundle id. Every write attempt reports here. Three
// failures within ten minutes switch that app to Manual ("Manual (auto-switched)") with the reason on its row and
// a Reset. This is Charm's behaviour with our thresholds. Nothing here holds typed text: bundle ids, counts,
// timestamps and reason codes only.

import Foundation

enum LuskoWriterTriState: String, Codable, Equatable { case unknown, yes, no }

enum LuskoWriterFailureReason: String, Codable, Equatable {
    /// Retired (STEP 3): a disagreement found BEFORE a write is the shadow's stale belief, not the app's fault, and is never recorded. The
    /// case stays so a capability file written by an earlier build still decodes.
    case axMismatch
    case axTimeout
    /// The app refused an AX range write.
    case axWriteRejected
    /// An AX range write was accepted and then read back different.
    case axReadbackMismatch
    /// The key plan could not be posted.
    case keysRejected

    var summary: String {
        switch self {
        case .axMismatch: return "the text in the field did not match what Strike had recorded"
        case .axTimeout: return "the app was too slow to answer"
        case .axWriteRejected: return "the app refused the edit"
        case .axReadbackMismatch: return "the edit did not read back as written"
        case .keysRejected: return "the keystrokes could not be sent"
        }
    }
}

struct LuskoWriterCapability: Codable, Equatable {
    struct Failure: Codable, Equatable {
        var at: TimeInterval
        var reason: LuskoWriterFailureReason
    }

    var axRead: LuskoWriterTriState = .unknown
    var axWrite: LuskoWriterTriState = .unknown
    /// B2: whether a fix SELECTED through AX and PASTED over the span reads back (the clipboard fallback for an app that reads but refuses the
    /// AX write). Learned per app: field roles are never read (`LuskoWriterAXPolicy.forbiddenPrefixes`), so the app is the finest key there is.
    /// `.yes` makes the paste the first attempt (the slow, refused AX write is skipped); `.no` falls back to typed keys.
    var pasteWrite: LuskoWriterTriState = .unknown
    /// Key-plan writes that were checked against AX before they were sent.
    var keysVerified = 0
    var failures: [Failure] = []
    /// Set when the app was switched to Manual; cleared by Reset, or at `retryAt`.
    var downgradeReason: String?
    /// When a switch made by time-outs alone lapses by itself. Nil for every other switch: an app that refused an edit or did not read it
    /// back stays Manual until Reset. Never stored.
    var retryAt: TimeInterval?
    /// Time-out switches since the last fix that worked. Never stored.
    var timeoutTrips = 0

    var isDowngraded: Bool { downgradeReason != nil }

    /// `retryAt` and `timeoutTrips` are about this session only, so they are not keys.
    private enum CodingKeys: String, CodingKey {
        case axRead, axWrite, pasteWrite, keysVerified, failures, downgradeReason
    }

    init() {}

    /// A capability file written before `pasteWrite` existed still decodes.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        axRead = try c.decodeIfPresent(LuskoWriterTriState.self, forKey: .axRead) ?? .unknown
        axWrite = try c.decodeIfPresent(LuskoWriterTriState.self, forKey: .axWrite) ?? .unknown
        pasteWrite = try c.decodeIfPresent(LuskoWriterTriState.self, forKey: .pasteWrite) ?? .unknown
        keysVerified = try c.decodeIfPresent(Int.self, forKey: .keysVerified) ?? 0
        failures = try c.decodeIfPresent([Failure].self, forKey: .failures) ?? []
        downgradeReason = try c.decodeIfPresent(String.self, forKey: .downgradeReason)
    }
}

/// Thread-safe: written from the main thread (writes) and read from the tap thread (per-key resolution).
final class LuskoWriterCapabilityBook {
    /// Three failures ...
    static let failureThreshold = 3
    /// ... within ten minutes (inclusive of the boundary).
    static let failureWindow: TimeInterval = 600
    /// A switch made only by time-outs (a busy browser, a loaded Mac) lapses after this long, doubling each time it trips again with no
    /// fix that worked in between, up to `retryCeiling`. After a lapse ONE more time-out switches the app again.
    static let retryAfter: TimeInterval = 120
    static let retryCeiling: TimeInterval = 1800

    private let lock = NSLock()
    private var apps: [String: LuskoWriterCapability] = [:]
    private let clock: () -> TimeInterval
    /// WPW-7 delta (spec 1): an app the person reset after an automatic switch is not switched again in this session.
    private var resetThisSession = Set<String>()
    /// Called after every change with no lock held, e.g. to persist the book.
    var onChange: (() -> Void)?

    init(clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.clock = clock
    }

    // MARK: reading

    func capability(for bundleID: String) -> LuskoWriterCapability {
        lock.withLock { lapseLocked(bundleID); return apps[bundleID] ?? LuskoWriterCapability() }
    }

    func isDowngraded(_ bundleID: String) -> Bool {
        lock.withLock { lapseLocked(bundleID); return apps[bundleID]?.isDowngraded ?? false }
    }

    func downgradeReason(for bundleID: String) -> String? {
        lock.withLock { lapseLocked(bundleID); return apps[bundleID]?.downgradeReason }
    }

    /// WPW-8: every app Strike has switched to Manual on its own, for the Apps table.
    var downgradedBundleIDs: [String] {
        lock.withLock {
            apps.keys.forEach(lapseLocked)
            return apps.filter { $0.value.isDowngraded }.map(\.key).sorted()
        }
    }

    /// A time-out switch whose wait is over is lifted here, on the next question about the app: no timer. The caller holds `lock`.
    private func lapseLocked(_ bundleID: String) {
        guard let retryAt = apps[bundleID]?.retryAt, clock() >= retryAt else { return }
        apps[bundleID]?.retryAt = nil
        apps[bundleID]?.downgradeReason = nil
        apps[bundleID]?.failures = []
    }

    // MARK: learning

    func recordAXRead(_ bundleID: String, works: Bool) {
        update(bundleID) { $0.axRead = works ? .yes : .no }
    }

    func recordAXWrite(_ bundleID: String, works: Bool) {
        update(bundleID) { $0.axWrite = works ? .yes : .no }
    }

    func recordPasteWrite(_ bundleID: String, works: Bool) {
        update(bundleID) { $0.pasteWrite = works ? .yes : .no }
    }

    func recordKeysVerified(_ bundleID: String) {
        update(bundleID) { $0.keysVerified += 1 }
    }

    /// A write that worked: the failures so far were not consecutive any more, so the count (and the time-out backoff) starts again.
    func recordSuccess(_ bundleID: String) {
        update(bundleID) { $0.failures = []; $0.timeoutTrips = 0 }
    }

    func wasResetThisSession(_ bundleID: String) -> Bool { lock.withLock { resetThisSession.contains(bundleID) } }

    /// Returns true when this failure is the one that switched the app to Manual.
    @discardableResult
    func recordFailure(_ bundleID: String, _ reason: LuskoWriterFailureReason) -> Bool {
        let now = clock()
        var switched = false
        let alreadyReset = wasResetThisSession(bundleID)
        lock.withLock { lapseLocked(bundleID) }
        update(bundleID) { cap in
            cap.failures.append(.init(at: now, reason: reason))
            cap.failures.removeAll { now - $0.at > Self.failureWindow }
            // Half-open: an app just let back after time-outs gets one try, not three.
            let halfOpen = reason == .axTimeout && cap.timeoutTrips > 0
            if !cap.isDowngraded, halfOpen || cap.failures.count >= Self.failureThreshold, !alreadyReset {
                if cap.failures.allSatisfy({ $0.reason == .axTimeout }) {
                    cap.retryAt = now + min(Self.retryCeiling, Self.retryAfter * pow(2, Double(min(cap.timeoutTrips, 10))))
                    cap.timeoutTrips += 1
                }
                cap.downgradeReason = Self.reasonText(cap.failures)
                switched = true
            }
            if cap.isDowngraded, reason != .axTimeout { cap.retryAt = nil }
        }
        return switched
    }

    /// The row's Reset button: forget the failures and lift the downgrade. The learned AX answers stay.
    func reset(_ bundleID: String) {
        lock.withLock { _ = resetThisSession.insert(bundleID) }
        update(bundleID) { cap in
            cap.failures = []
            cap.downgradeReason = nil
            cap.retryAt = nil
            cap.timeoutTrips = 0
        }
    }

    /// A person picking a mode for an auto-switched app: the downgrade sits on top of their rule, so it has to go or the pick does nothing.
    /// Returns true when there was a downgrade to lift.
    @discardableResult
    func liftDowngrade(_ bundleID: String) -> Bool {
        guard isDowngraded(bundleID) else { return false }
        reset(bundleID)
        return true
    }

    static func reasonText(_ failures: [LuskoWriterCapability.Failure]) -> String {
        var counts: [LuskoWriterFailureReason: Int] = [:]
        for failure in failures { counts[failure.reason, default: 0] += 1 }
        let parts = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.summary)\($0.value > 1 ? " (\($0.value)x)" : "")" }
        return "\(failures.count) failed \(failures.count == 1 ? "fix" : "fixes") in 10 minutes: " + parts.joined(separator: "; ")
    }

    // MARK: persistence (counts and reasons only)

    /// What is persisted is what was LEARNED about an app (can it be read, can it be written, how many key plans were verified). Failures
    /// and the automatic switch to Manual are about this session only: they are not stored, so a bad evening cannot follow Strike across
    /// launches, and a downgrade written by an earlier build (most of them from a stale buffer) is dropped at load.
    func encoded() -> Data? {
        var snapshot = lock.withLock { apps }
        for key in snapshot.keys {
            snapshot[key]?.failures = []
            snapshot[key]?.downgradeReason = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(snapshot)
    }

    func load(_ data: Data) {
        guard var decoded = try? JSONDecoder().decode([String: LuskoWriterCapability].self, from: data) else { return }
        // Migration: earlier builds persisted the downgrade and counted benign mismatches toward it. Neither survives a launch any more.
        for key in decoded.keys {
            decoded[key]?.failures = []
            decoded[key]?.downgradeReason = nil
        }
        lock.withLock { apps = decoded }
    }

    private func update(_ bundleID: String, _ change: (inout LuskoWriterCapability) -> Void) {
        guard !bundleID.isEmpty else { return }
        let changed: Bool = lock.withLock {
            var cap = apps[bundleID] ?? LuskoWriterCapability()
            let before = cap
            change(&cap)
            apps[bundleID] = cap
            return cap != before
        }
        if changed { onChange?() }
    }
}
