// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Trash, by opt-in (docs/lusko/WPN-FILER-REBUILD.md §0.2 "Trash needs approval", §0.16 decision 35, Slice 9). TEST-LINKED: Foundation, CoreServices, SQLite via `FilerStore`.
//
// Trash is not an action kind and is never in a reply schema. A reply can say `no_home` ("nothing fits"), and that is all it can say: whether such a file is ever LISTED for Trash is
// decided here, in Swift, from things Swift worked out:
//
//   * the person set Trash up (the Rules page's own sheet; a plain setting cannot), and ticked the agreement there
//   * the reply said `no_home`, with nothing wrong with the row. `hold` is never listed. A reply that says it is unsure is never listed
//   * the file was READ (content or an archive listing): a name alone never earns Trash (decision 7)
//   * the file is old enough, by decision 4: the latest of content modified, date added, Spotlight last-used and the `com.apple.lastuseddate#PS` attribute. Never access time,
//     which Filer's own read can change. A signal macOS does not have is left out, and it can only ever make a file look NEWER, never older
//
// Listing is not acting. Sending a file to the Trash takes a `PersonApproval` (FilerMover.trash), which only a click can make, in an Auto folder too. This file holds no mover.

import CoreServices
import Darwin
import Foundation

// MARK: - what macOS knows about when a file was last touched

struct FilerTrashSignals: Equatable, Sendable {
    /// Content modification time. Without it nothing can be said, so a file with no modification time is never old enough.
    var modified: Date?
    /// When it arrived in its folder.
    var added: Date?
    /// Spotlight's last-used date, when Spotlight has one.
    var spotlightLastUsed: Date?
    /// `com.apple.lastuseddate#PS`, which apps set when they open a file.
    var lastUsedAttribute: Date?

    /// The most recent sign of anyone touching the file, or nil when its modification time is unknown.
    var latest: Date? {
        guard modified != nil else { return nil }
        return [modified, added, spotlightLastUsed, lastUsedAttribute].compactMap { $0 }.max()
    }
}

enum FilerTrashSignalReader {
    static let lastUsedAttributeName = "com.apple.lastuseddate#PS"

    static func read(path: String) -> FilerTrashSignals {
        let url = URL(fileURLWithPath: path)
        var signals = FilerTrashSignals()
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey]) {
            signals.modified = values.contentModificationDate
            signals.added = values.addedToDirectoryDate
        }
        if let item = MDItemCreateWithURL(nil, url as CFURL), let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date { signals.spotlightLastUsed = date }
        signals.lastUsedAttribute = attributeDate(path: path)
        return signals
    }

    /// The attribute holds a `timespec`: seconds and nanoseconds, 16 bytes. Anything else is ignored.
    static func attributeDate(path: String) -> Date? {
        var buffer = [UInt8](repeating: 0, count: 16)
        let count = getxattr(path, lastUsedAttributeName, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        guard count == 16 else { return nil }
        let seconds = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int64.self) }
        let nanos = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Int64.self) }
        guard seconds > 0, nanos >= 0, nanos < 1_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9)
    }

    /// For a test: writes the attribute the way an app does.
    @discardableResult
    static func writeAttribute(path: String, date: Date) -> Bool {
        var spec = timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0)
        return withUnsafeBytes(of: &spec) { setxattr(path, lastUsedAttributeName, $0.baseAddress, 16, 0, XATTR_NOFOLLOW) } == 0
    }
}

enum FilerTrashAge {
    /// Whole days since the file was last touched, or nil when that cannot be told. A date in the future is zero days.
    static func days(_ signals: FilerTrashSignals, now: Date) -> Int? {
        guard let latest = signals.latest else { return nil }
        return max(0, Int(now.timeIntervalSince(latest) / 86_400))
    }
}

// MARK: - the settings and the verdict

struct FilerTrashSettings: Equatable, Sendable {
    var on: Bool
    var afterDays: Int

    init(on: Bool, afterDays: Int) {
        self.on = on
        self.afterDays = afterDays
    }

    init(_ settings: FilerWhenNothingFits) {
        on = settings.noRule == .trash
        afterDays = settings.trashAfterDays
    }

    /// The wait periods the sheet offers.
    static let waitChoices = [30, 60, 90, 180, 365]
}

/// What the organize pass hands the proposal maker so a `no_home` row can be judged for Trash.
struct FilerTrashContext: Sendable {
    var settings: FilerTrashSettings
    var now: Date
    var signals: @Sendable (String) -> FilerTrashSignals

    init(settings: FilerTrashSettings, now: Date = Date(), signals: @escaping @Sendable (String) -> FilerTrashSignals = { FilerTrashSignalReader.read(path: $0) }) {
        self.settings = settings
        self.now = now
        self.signals = signals
    }
}

enum FilerTrashVerdict: Equatable, Sendable {
    /// Not a Trash candidate, whatever the age. The reason is for a test and for a log; the row goes where it would have gone.
    case no(String)
    /// Old enough: it is listed in Inbox as Ready for Trash.
    case ready(days: Int)
    /// A candidate that is too new. It stays where it is, with no Inbox row, and the daily check lists it once old enough.
    case waits(days: Int)
}

enum FilerTrashPolicy {
    static func verdict(doing: FilerPlanRow.Doing, said: String, problem: String?, readState: String, path: String, settings: FilerTrashSettings, signals: FilerTrashSignals, now: Date) -> FilerTrashVerdict {
        guard settings.on else { return .no(LuskoToolWords.text("Trash is off.")) }
        guard doing == .noHome else { return .no(LuskoToolWords.text("Only a file with no home can be listed.")) }
        guard problem == nil else { return .no(LuskoToolWords.text("The answer for this file had a problem.")) }
        guard said.lowercased() != "unsure" else { return .no(LuskoToolWords.text("Filer was unsure.")) }
        guard FilerReadState.countsAsRead(readState) else { return .no(LuskoToolWords.text("A file Filer only knew by name is never listed.")) }
        guard !isInATrash(path) else { return .no(LuskoToolWords.text("It is in a Trash already.")) }
        guard let days = FilerTrashAge.days(signals, now: now) else { return .no(LuskoToolWords.text("macOS did not say when it was last changed.")) }
        return days >= max(1, settings.afterDays) ? .ready(days: days) : .waits(days: days)
    }

    static func isInATrash(_ path: String) -> Bool {
        path.contains("/.Trash/") || path.contains("/.Trashes/") || path.hasSuffix("/.Trash")
    }

    static func readyWords(days: Int) -> String {
        String(format: days == 1 ? LuskoToolWords.text("No place fits, and it has not been opened or changed for %@ day, as far as macOS can tell.") : LuskoToolWords.text("No place fits, and it has not been opened or changed for %@ days, as far as macOS can tell."), "\(days)")
    }
}

// MARK: - the Finder setting (decision 8)

enum FilerFinderTrash {
    static let key = "FXRemoveOldTrashItems"

    /// Whether Finder is set to empty the Trash after 30 days. `nil` when the answer cannot be read. A hint only: History always checks the real file.
    static func emptiesItself(read: (String, String) -> Any? = { key, domain in CFPreferencesCopyAppValue(key as CFString, domain as CFString) }) -> Bool? {
        guard let value = read(key, "com.apple.finder") else { return false }
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    static func footer(_ setting: Bool?) -> String {
        switch setting {
        case true?: return LuskoToolWords.text("Finder is set to empty the Trash after 30 days, so a file Filer puts there is erased for good after that. You can turn that off in Finder, under Settings, Advanced.")
        case false?: return LuskoToolWords.text("Finder does not empty the Trash by itself, as far as macOS reports. A file stays there until you empty it.")
        case nil: return LuskoToolWords.text("Filer could not tell whether Finder empties the Trash by itself. Check Finder, under Settings, Advanced.")
        }
    }
}

// MARK: - the sheet

/// What the Set Up Trash sheet shows and does. The button stays off until the box is ticked, and `setUp` refuses without it: the model does not trust the view.
final class FilerTrashModel: ObservableObject {
    @Published var agreed = false
    @Published var days: Int
    @Published private(set) var counts: [Int: Int] = [:]
    let finderNote: String

    private let apply: (Int) -> Bool
    private let count: (Int) -> Int

    /// The sentence-for-sentence safety list. The sheet shows these as they are.
    static var safety: [String] {
        [
            LuskoToolWords.text("Filer never erases anything. It moves a file to the Trash, and you empty the Trash yourself."),
            LuskoToolWords.text("Only files Filer read and found no place for are ever listed. Files it is unsure about, could not read or knew only by name are never listed."),
            LuskoToolWords.text("A file is listed only when it has not been opened or changed for the days you choose, as far as macOS can tell."),
            LuskoToolWords.text("Nothing goes to the Trash until you click Move to Trash. Automatic folders ask you too."),
            LuskoToolWords.text("History can put a file back, as long as it is still in the Trash."),
        ]
    }
    static var agreement: String { LuskoToolWords.text("I understand. Filer lists files for the Trash, and nothing moves until I click.") }

    init(days: Int = 90, finder: Bool? = FilerFinderTrash.emptiesItself(), count: @escaping (Int) -> Int = { _ in 0 }, apply: @escaping (Int) -> Bool) {
        self.days = FilerTrashSettings.waitChoices.contains(days) ? days : 90
        finderNote = FilerFinderTrash.footer(finder)
        self.count = count
        self.apply = apply
        refreshCounts()
    }

    func refreshCounts() {
        var next: [Int: Int] = [:]
        for choice in FilerTrashSettings.waitChoices { next[choice] = count(choice) }
        counts = next
    }

    var canSetUp: Bool { agreed }

    func countLabel(_ choice: Int) -> String {
        let n = counts[choice] ?? 0
        return String(format: LuskoToolWords.text("%@ in watched folders last changed over %@ days ago"), "\(FilerBenchLook.plural(n, "file"))", "\(choice)")
    }

    /// True when Trash was turned on. Without the agreement nothing is called.
    @discardableResult
    func setUp() -> Bool {
        guard agreed else { return false }
        return apply(days)
    }
}

// MARK: - the library side

extension FilerStore {
    /// Files in watched folders and dropped files that nobody changed for `days` (modified and added both older), for the sheet's counts. A coarse count: the age check
    /// that decides listing also asks Spotlight, which would be slow for the whole library.
    func countUntouched(olderThanDays days: Int, now: Date = Date()) -> Int {
        let cutoff = now.timeIntervalSince1970 - Double(days) * 86_400
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalar("SELECT COUNT(*) FROM file WHERE origin IN ('watched', 'dropped') AND modified < ? AND added < ?", [.real(cutoff), .real(cutoff)])) ?? 0)
    }

    /// Candidates too new to list: kept as `waiting` proposals, which Inbox never shows. The daily check lists them once old enough.
    func waitingTrashProposals() -> [FilerProposal] {
        proposals("WHERE p.state = 'waiting' AND p.bucket = 'trash' ORDER BY p.id")
    }

    /// A waiting proposal becomes an open one, unless the file has an open one already.
    @discardableResult
    func releaseWaiting(id: Int64, why: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let changed = (try? run("""
            UPDATE proposal SET state = 'open', why = ?, updated_at = ? WHERE id = ? AND state = 'waiting'
              AND NOT EXISTS (SELECT 1 FROM proposal o WHERE o.file_id = proposal.file_id AND o.state = 'open')
            """, [.text(why), .real(now), .int(id)])) ?? 0
        return changed > 0
    }

    func closeWaiting(id: Int64, state: String = "superseded", now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET state = ?, updated_at = ? WHERE id = ? AND state = 'waiting'", [.text(state), .real(now), .int(id)])
    }

    /// An open Ready for Trash row goes back to Needs a look (Trash was turned off, or the file was touched). Its reason says so.
    func returnToLook(id: Int64, why: String, now: Double = Date().timeIntervalSince1970) {
        lock.lock(); defer { lock.unlock() }
        _ = try? run("UPDATE proposal SET bucket = 'look', why = ?, sure = 'unsure', updated_at = ? WHERE id = ? AND state = 'open' AND bucket = 'trash'", [.text(why), .real(now), .int(id)])
    }

    /// A file sent to the Trash is not in Library any more.
    func fileTrashed(fileID: Int64) {
        _ = try? removeFile(id: fileID)
    }
}

// MARK: - the daily check

/// Lists the files that were too new for Trash once they are old enough, and takes Ready for Trash rows back to Needs a look when they no longer qualify. PURE up to the library.
/// It never moves anything and never makes a grant: the most it does is put a row in Inbox.
enum FilerTrashCheck {
    struct Report: Equatable, Sendable {
        var listed = 0
        var stillWaiting = 0
        var dropped = 0
        var returned = 0
    }

    @discardableResult
    static func run(store: FilerStore, settings: FilerTrashSettings, now: Date = Date(), signals: (String) -> FilerTrashSignals = { FilerTrashSignalReader.read(path: $0) }) -> Report {
        var report = Report()
        let stamp = now.timeIntervalSince1970
        for proposal in store.waitingTrashProposals() {
            guard settings.on, FilerDiscovery.facts(forPath: proposal.path) != nil, FilerTrashFacts.hash(of: proposal) == proposal.forHash else {
                store.closeWaiting(id: proposal.id, now: stamp)
                report.dropped += 1
                continue
            }
            let verdict = FilerTrashPolicy.verdict(doing: .noHome, said: "", problem: proposal.problem, readState: proposal.readState, path: proposal.path, settings: settings,
                                                   signals: signals(proposal.path), now: now)
            switch verdict {
            case .ready(let days):
                if store.releaseWaiting(id: proposal.id, why: FilerTrashPolicy.readyWords(days: days), now: stamp) { report.listed += 1 }
            case .waits: report.stillWaiting += 1
            case .no:
                store.closeWaiting(id: proposal.id, now: stamp)
                report.dropped += 1
            }
        }
        for proposal in store.openProposals() where proposal.bucket == .trash {
            if !settings.on {
                store.returnToLook(id: proposal.id, why: LuskoToolWords.text("Trash is off now, so this waits for you."), now: stamp)
                report.returned += 1
                continue
            }
            let verdict = FilerTrashPolicy.verdict(doing: .noHome, said: "", problem: proposal.problem, readState: proposal.readState, path: proposal.path, settings: settings,
                                                   signals: signals(proposal.path), now: now)
            if case .ready = verdict { continue }
            store.returnToLook(id: proposal.id, why: LuskoToolWords.text("This was touched since Filer listed it, so it is not ready for the Trash."), now: stamp)
            report.returned += 1
        }
        return report
    }
}

enum FilerTrashFacts {
    /// The proposal's file as it is now, in the form `forHash` was made in.
    static func hash(of proposal: FilerProposal) -> String? {
        guard let facts = FilerDiscovery.facts(forPath: proposal.path) else { return nil }
        return FilerExtractor.hash(size: facts.size, modified: facts.modified)
    }
}

// MARK: - from a listed proposal to the request the mover is given

enum FilerTrashBuilder {
    static var notListed: String { LuskoToolWords.text("This one is not listed for the Trash, so there is nothing to move.") }
    static var trashOff: String { LuskoToolWords.text("Trash is off now, so nothing was moved to it.") }
    static var touched: String { LuskoToolWords.text("This file was opened or changed since Filer listed it, so it was not moved to the Trash.") }

    /// The request for one Ready for Trash proposal a person clicked. The age is checked AGAIN here, from the file as it is now: a file used since it was listed is refused.
    static func item(proposal: FilerProposal, file: FilerFileRow, settings: FilerTrashSettings, store: FilerStore, now: Date = Date(), shaLimit: Int64 = 2_147_483_648,
                     signals: (String) -> FilerTrashSignals = { FilerTrashSignalReader.read(path: $0) }) -> Result<FilerApplyItem, FilerRefusal> {
        guard proposal.bucket == .trash, proposal.state == "open", proposal.problem == nil else { return .failure(.words(notListed)) }
        guard settings.on else { return .failure(.words(trashOff)) }
        guard case .ready = FilerTrashPolicy.verdict(doing: .noHome, said: "", problem: nil, readState: file.readState, path: file.path, settings: settings, signals: signals(file.path), now: now) else {
            return .failure(.words(touched))
        }
        var sha: String?
        if let record = store.latestRecord(fileKey: file.fileKey), record.forHash == proposal.forHash { sha = record.contentSHA }
        let request = FilerMoveRequest(fileID: file.id, fromPath: file.path, fileKey: file.fileKey, forHash: proposal.forHash, contentSHA: sha, placePath: (file.path as NSString).deletingLastPathComponent,
                                       folder: "", name: file.name, op: .move, shaLimit: shaLimit)
        return .success(FilerApplyItem(request: request, name: file.name, description: proposal.description, proposalID: proposal.id, placeName: LuskoToolWords.text("Trash"), folderID: file.folderID))
    }
}
