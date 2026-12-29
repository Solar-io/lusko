// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The rules about WHEN and WHAT Filer reads (docs/lusko/WPN-FILER-REBUILD.md §7 and §13 decisions 7, 9, 10 and 17). Foundation only, PURE and
// TEST-LINKED: every rule takes its inputs as arguments, so a test can break one and watch a named case fail.

import Foundation

/// How far a file has been read. The values are stored in `file.read_state`.
enum FilerReadState {
    static let new = "new"
    static let waiting = "waiting"
    static let content = "content"
    static let listing = "listing"
    /// Only the name, type and size could be used (a disk image, a movie): Rules may use it, Archive may not (decision 7).
    static let nameOnly = "name_only"
    static let unreadable = "unreadable"
    /// A state that counts as "read" for Archive and catch-alls (decision 7): content or an archive listing, never a name alone.
    static func countsAsRead(_ state: String) -> Bool { state == content || state == listing }
}

/// Library reading speed (decision 17): 500 files an hour, a hundred times that on this Mac. A sliding hour, so a burst cannot exceed it.
struct FilerReadBudget: Sendable {
    var perHour: Int
    private var stamps: [Date] = []

    init(perHour: Int) { self.perHour = perHour }

    /// The files an hour's limit that has been used up to now: stamps older than an hour fall away.
    private mutating func prune(_ now: Date) { stamps.removeAll { now.timeIntervalSince($0) >= 3_600 } }

    /// How many more files may be read right now.
    mutating func allowance(at now: Date) -> Int {
        prune(now)
        return max(0, perHour - stamps.count)
    }

    mutating func record(_ count: Int, at now: Date) { stamps.append(contentsOf: Array(repeating: now, count: max(0, count))) }

    /// When at least one more file may be read, or nil if one may be read now.
    mutating func nextAvailable(at now: Date) -> Date? {
        prune(now)
        guard stamps.count >= perHour, let oldest = stamps.min() else { return nil }
        return oldest.addingTimeInterval(3_600)
    }

    /// The effective hourly limit: the person's number, and much more for a provider on this Mac (nothing is sent, nothing is billed).
    static func limit(setting: Int, local: Bool) -> Int {
        let base = max(1, setting)
        return local ? max(base * 10, 5_000) : base
    }
}

/// Decision 9: pictures go to a CLOUD provider only if the person said so once in setup (`sendImages`, with consent to that destination);
/// they always go to a provider on this Mac. `LuskoAIProviderConfig.mayReceiveImages` is that rule; this is the one place Filer asks it.
enum FilerPictureGate {
    static func mayAttach(_ provider: LuskoAIProviderConfig?) -> Bool { provider?.mayReceiveImages ?? false }
}

/// Decision 10: a file stored only in iCloud (`SF_DATALESS`) is shown by name and never read, because reading it downloads it.
enum FilerDataless {
    static let flag: UInt32 = 0x4000_0000

    /// Whether the file at `path` is dataless NOW (the stored flag can be stale): `lstat`, which never fetches content.
    static func isDataless(path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_flags & flag) != 0
    }

    static let note = "In iCloud, not downloaded. Filer shows its name and does not read it."

    /// Apple's TN3150 offers a second guard besides checking the flag: tell the system not to materialize dataless files on THIS thread, so a
    /// stray read fails (EDEADLK) instead of downloading. Returns whether it was set.
    @discardableResult
    static func refuseMaterializationOnThisThread() -> Bool {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
    }

    /// The current per-thread policy: 1 = materialization is refused here.
    static func threadPolicy() -> Int32 { getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD) }
}

/// What the reader is doing, as one status line for the page (never a list of messages).
enum FilerReadStatus: Equatable, Sendable {
    case idle
    case reading(left: Int)
    /// Descriptions are in and Filer is working out where files go.
    case deciding(left: Int)
    /// The provider could not be reached or answered with an error that goes away: files wait, nothing is lost.
    case waitingForProvider(reason: String, retryAt: Date, left: Int)
    /// No usable provider (AI off, nothing chosen, no consent, no key).
    case needsProvider(reason: String, left: Int)
    case paused(left: Int)
    case limited(until: Date, left: Int)
    case onBattery(left: Int)

    var left: Int {
        switch self {
        case .idle: return 0
        case .reading(let n), .deciding(let n), .paused(let n), .onBattery(let n): return n
        case .waitingForProvider(_, _, let n), .needsProvider(_, let n), .limited(_, let n): return n
        }
    }

    /// The single line shown under the page, or nil when there is nothing to say.
    func line(clock: (Date) -> String = FilerReadStatus.clockTime) -> String? {
        switch self {
        case .idle: return nil
        case .reading(let n): return String(format: n == 1 ? LuskoToolWords.text("Still reading: %@ file to go.") : LuskoToolWords.text("Still reading: %@ files to go."), "\(n.formatted())")
        case .deciding(let n): return String(format: n == 1 ? LuskoToolWords.text("Choosing places: %@ file to go.") : LuskoToolWords.text("Choosing places: %@ files to go."), "\(n.formatted())")
        case .waitingForProvider(let reason, let at, let n): return String(format: n == 1 ? LuskoToolWords.text("Waiting for the AI provider: %@. %@ file wait; trying again at %@.") : LuskoToolWords.text("Waiting for the AI provider: %@. %@ files wait; trying again at %@."), "\(reason)", "\(n.formatted())", "\(clock(at))")
        case .needsProvider(let reason, let n): return String(format: n == 1 ? LuskoToolWords.text("%@ file not read yet: %@") : LuskoToolWords.text("%@ files not read yet: %@"), "\(n.formatted())", "\(reason)")
        case .paused(let n): return String(format: n == 1 ? LuskoToolWords.text("Paused. %@ file not read yet.") : LuskoToolWords.text("Paused. %@ files not read yet."), "\(n.formatted())")
        case .limited(let until, let n): return String(format: LuskoToolWords.text("Reading is limited to a set number of files an hour. %@ to go; more at %@."), "\(n.formatted())", "\(clock(until))")
        case .onBattery(let n): return String(format: LuskoToolWords.text("Reading Library waits while this Mac is on battery. %@ to go."), "\(n.formatted())")
        }
    }

    /// How many files Inbox is still waiting on: the reader's count, or the organizer's when the reader has none.
    static func inboxWaiting(read: FilerReadStatus, organizer: FilerReadStatus) -> Int {
        read.left > 0 ? read.left : organizer.left
    }

    /// The line for files that are waiting on something the person can fix (no place, no provider, the provider down), or nil when nothing is stuck.
    var stuckLine: String? {
        switch self {
        case .needsProvider, .waitingForProvider: return line()
        default: return nil
        }
    }

    static func clockTime(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(LuskoToolWords.locale())) }

    /// Why the provider failed, in plain words for the status line. Never a raw response body: a server's own text (JSON, HTML, an
    /// error page) is not for the person to read, and it can carry anything. Errors that are already Filer's or Lusko's own sentences
    /// (AI off, no key, not signed in, blocked address) keep their wording.
    static func plainReason(for error: LuskoAIError) -> String {
        switch error {
        case .http(let status, _):
            switch status {
            case 0: return LuskoToolWords.text("it could not be reached")
            case 401, 403: return String(format: LuskoToolWords.text("it refused the key (%@)"), "\(status)")
            case 404: return LuskoToolWords.text("its address or model was not found (404)")
            case 408, 429: return String(format: LuskoToolWords.text("it is limiting requests (%@)"), "\(status)")
            case 500...599: return String(format: LuskoToolWords.text("it is unavailable (%@)"), "\(status)")
            default: return String(format: LuskoToolWords.text("it answered with an error (%@)"), "\(status)")
            }
        case .rateLimited(let after): return LuskoToolWords.text("it is limiting requests") + (after.map { String(format: LuskoToolWords.text(", try again in %@ seconds"), "\(Int($0))") } ?? "")
        case .usageLimit: return LuskoToolWords.text("its usage limit was reached")
        case .timedOut: return LuskoToolWords.text("it did not answer in time")
        case .badOutput(let detail):
            if detail.contains("filled the model's context window") { return LuskoToolWords.text("its reply ran into the model's context window before it finished") }
            if detail.contains("was cut off at its output limit") { return LuskoToolWords.text("its reply was cut off at its output limit") }
            return LuskoToolWords.text("its answer could not be used")
        case .cancelled: return LuskoToolWords.text("the request was cancelled")
        case .notEnabled, .missingKey, .notFound, .notLoggedIn, .unsupported, .policyBlocked: return LuskoAIStrings.message(for: error)
        }
    }
}
