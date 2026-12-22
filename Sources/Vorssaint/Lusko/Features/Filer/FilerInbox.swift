// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Inbox's state: open proposals as rows, grouped in three ways, with selection and hand edits (docs/lusko/WPN-FILER-REBUILD.md §8, and the
// boards Main.dc.html and Inbox-Min.dc.html). TEST-LINKED: Foundation and Combine only. A screen binds to `FilerInboxModel` and draws what it
// publishes; none of the grouping, counting or wording is left for the view to decide.
//
// WHAT THIS CANNOT DO: move anything. Approve and Skip are two closures the service sets (`onApprove`, `onSkip`); this model holds no mover and no grant, it only hands over
// the ids of rows a person chose. The service turns them into requests, and the mover refuses anything that is not as it was planned. The only things a person can change
// here are the NAME and the FOLDER shown on a row (a hand edit, which re-checks never overwrite), and neither touches a file.

import Combine
import Foundation

enum FilerInboxMode: String, CaseIterable, Sendable {
    case folder, certainty, all

    var label: String {
        switch self {
        case .folder: return LuskoToolWords.text("By folder")
        case .certainty: return LuskoToolWords.text("By how sure")
        case .all: return LuskoToolWords.text("All files")
        }
    }
}

/// Copy that is the same on every screen.
enum FilerInboxCopy {
    static var disabledNote: String { LuskoToolWords.text("Filer only proposes for now. Approve and Skip turn on in the next update, and nothing moves until you approve.") }
    static var enabledNote: String { LuskoToolWords.text("Nothing moves until you approve it. Approved files go to exactly the folder shown, nothing is replaced, and History can undo it.") }
    static var keepsName: String { LuskoToolWords.text("Keeps its name") }
    static var empty: String { LuskoToolWords.text("Inbox is clear") }
    static var emptyDetail: String { LuskoToolWords.text("New files land here once Filer has read them.") }
    static var lookNote: String { LuskoToolWords.text("Filer has a guess but won’t act on it alone") }
    static var archiveNote: String { LuskoToolWords.text("No rule fits. From Ask me folders, so these wait for you") }
    static func trashNote(days: Int) -> String { String(format: LuskoToolWords.text("No rule fits and untouched for %@ days. Nothing moves until you approve"), "\(days)") }
}

struct FilerInboxRow: Identifiable, Equatable, Sendable {
    /// The proposal's id.
    var id: Int64
    var fileID: Int64
    /// The file's own name.
    var file: String
    /// "PDF", uppercase; empty when the file has none.
    var ext: String
    /// What Filer read the file to be ("What's in it").
    var description: String
    /// The new name, or nil when the file keeps its name.
    var newName: String?
    /// "Keeps its name" or the new name, as the row shows it.
    var nameLabel: String
    var keepsName: Bool
    /// "Documents/Finance/Invoices" (the home folder left off), "Trash", or empty when nothing is proposed.
    var destination: String
    var destinationIsNew: Bool
    /// The person's own sentence that decided it, or the catch-all line ("When nothing fits: archive to a dated folder.").
    var rule: String
    var certainty: FilerCertainty
    var word: String
    var bucket: FilerBucket
    /// Why, in Filer's words (checked: it is text and nothing else).
    var why: String
    /// What was wrong with Filer's answer, or nil. A row with a problem is always in Needs a look.
    var problem: String?
    /// "Downloads", or "Dropped on Filer".
    var from: String
    /// "today", "yesterday", "3 days ago".
    var when: String
    var sizeText: String
    var nameEdited: Bool
    var destEdited: Bool
    /// False for Needs a look and Trash: they are never selected by Select all and never approved in bulk.
    var canCheck: Bool
    /// Only the file's name and type could be used (a disk image, a movie): there is no description, and the row says why.
    var onlyName = false
    /// Where the file is, for the inspector's picture. Local only: it stays on this Mac and no request carries it.
    var path = ""
    /// The place's key and the folder inside it that the engine proposed, and the folder as a full path. "Make this a rule" reads them. Local only.
    var destPlace = ""
    var destRel = ""
    var destDir = ""
    /// The description is the person's own words (Slice 8), not Filer's.
    var descriptionIsCorrected = false
}

struct FilerInboxSection: Identifiable, Equatable, Sendable {
    var id: String
    /// "Documents/Finance/" and "Invoices": the board draws the first part dim and the second bold.
    var prefix: String
    var leaf: String
    var isFolder: Bool
    var count: Int
    /// "12 files".
    var countLabel: String
    /// The note, or "9 Sure, 3 Fairly sure", or "Review and approve".
    var summary: String
    /// Needs a look and its kind have no group Approve.
    var canApprove: Bool
    var approveLabel: String
    var isOpen: Bool
    /// Every row's id in the section (for Select all), and the rows to draw now (the peek, or what Show more has uncovered).
    var rowIDs: [Int64]
    var visible: [FilerInboxRow]
    /// "Show 40 more", or nil when everything is showing.
    var moreLabel: String?
    var sureCount: Int
    var fairCount: Int
    /// The rows Select all may tick here: every row of a section whose rows all can be, and in All files everything but Needs a look and Trash.
    var eligibleIDs: [Int64] = []
    /// This group's folder does not exist yet, so its title says "New folder".
    var destinationIsNew = false
}

enum FilerInboxLayout {
    static let showMoreStep = 40

    static func plural(_ n: Int) -> String { FilerBenchLook.plural(n, "file") }

    /// "/Users/tester/Documents/Finance" as "Documents/Finance". Anything outside the home folder keeps its whole path.
    static func displayPath(_ path: String, home: String) -> String {
        if path == home { return LuskoToolWords.text("Home") }
        if path.hasPrefix(home + "/") { return String(path.dropFirst(home.count + 1)) }
        return path
    }

    static func split(_ display: String) -> (prefix: String, leaf: String) {
        guard let slash = display.lastIndex(of: "/") else { return ("", display) }
        return (String(display[...slash]), String(display[display.index(after: slash)...]))
    }

    private struct Definition { var id: String; var prefix: String; var leaf: String; var isFolder: Bool; var note: String?; var peek: Int; var canApprove: Bool; var openByDefault: Bool }

    /// Rows into sections, in the order of the boards. `trashDays` words the Trash note.
    static func sections(rows: [FilerInboxRow], destinations: [Int64: String], mode: FilerInboxMode, openOverride: [String: Bool], limits: [String: Int], home: String,
                         trashDays: Int = 30) -> [FilerInboxSection] {
        var definitions: [Definition] = []
        var membership: [String: [FilerInboxRow]] = [:]
        func add(_ definition: Definition, _ row: FilerInboxRow) {
            if membership[definition.id] == nil { definitions.append(definition) }
            membership[definition.id, default: []].append(row)
        }
        switch mode {
        case .all:
            for row in rows { add(Definition(id: "all", prefix: "", leaf: LuskoToolWords.text("All files"), isFolder: false, note: nil, peek: 40, canApprove: true, openByDefault: true), row) }
        case .certainty:
            let order: [(FilerCertainty, String, Bool, Bool)] = [(.unsure, LuskoToolWords.text("Unsure"), false, true), (.none, LuskoToolWords.text("No rule fits"), true, true),
                                                                (.unread, LuskoToolWords.text("Not read"), false, true), (.proposed, LuskoToolWords.text("Proposed"), true, true), (.fair, LuskoToolWords.text("Fairly sure"), true, true), (.sure, LuskoToolWords.text("Sure"), true, false)]
            for row in rows {
                guard let entry = order.first(where: { $0.0 == row.certainty }) else { continue }
                add(Definition(id: "c-\(entry.0.rawValue)", prefix: "", leaf: entry.1, isFolder: false, note: nil, peek: 4, canApprove: entry.2, openByDefault: entry.3), row)
            }
            definitions.sort { a, b in (order.firstIndex { "c-\($0.0.rawValue)" == a.id } ?? 99) < (order.firstIndex { "c-\($0.0.rawValue)" == b.id } ?? 99) }
        case .folder:
            for row in rows {
                switch row.bucket {
                case .look, .notRead:
                    add(Definition(id: "look", prefix: "", leaf: LuskoToolWords.text("Needs a look"), isFolder: false, note: FilerInboxCopy.lookNote, peek: 2, canApprove: false, openByDefault: true), row)
                case .trash:
                    add(Definition(id: "trash", prefix: "", leaf: LuskoToolWords.text("Ready for Trash"), isFolder: false, note: FilerInboxCopy.trashNote(days: trashDays), peek: 2, canApprove: false, openByDefault: true), row)
                case .archive:
                    let shown = displayPath(destinations[row.id] ?? LuskoToolWords.text("Archive"), home: home)
                    let parts = split(shown)
                    add(Definition(id: "archive:\(shown)", prefix: parts.prefix, leaf: parts.leaf, isFolder: true, note: FilerInboxCopy.archiveNote, peek: 3, canApprove: true, openByDefault: true), row)
                case .file:
                    let shown = displayPath(destinations[row.id] ?? "", home: home)
                    let parts = split(shown)
                    add(Definition(id: "dest:\(shown)", prefix: parts.prefix, leaf: parts.leaf.isEmpty ? LuskoToolWords.text("Here") : parts.leaf, isFolder: true, note: nil, peek: 4, canApprove: true,
                                   openByDefault: true), row)
                }
            }
            func rank(_ id: String) -> Int { id == "look" ? 0 : id.hasPrefix("archive:") ? 1 : id == "trash" ? 2 : 3 }
            definitions.sort { a, b in rank(a.id) != rank(b.id) ? rank(a.id) < rank(b.id) : a.id < b.id }
        }
        return definitions.map { definition in
            let members = membership[definition.id] ?? []
            let sure = members.filter { $0.certainty == .sure }.count
            let fair = members.filter { $0.certainty == .fair }.count
            let open = openOverride[definition.id] ?? definition.openByDefault
            let limit = limits[definition.id] ?? definition.peek
            let more = members.count - limit
            let summary = definition.note ?? ([sure > 0 ? String(format: LuskoToolWords.text("%@ Sure"), sure.formatted()) : "", fair > 0 ? String(format: LuskoToolWords.text("%@ Fairly sure"), "\(fair.formatted())") : ""].filter { !$0.isEmpty }.joined(separator: ", ").nonEmpty ?? LuskoToolWords.text("Review and approve"))
            // Group Approve counts only what can be approved in bulk: a Needs a look or Trash row inside "All files" is not in it.
            let eligible = members.filter(\.canCheck).map(\.id)
            return FilerInboxSection(id: definition.id, prefix: definition.prefix, leaf: definition.leaf, isFolder: definition.isFolder, count: members.count,
                                     countLabel: plural(members.count), summary: summary, canApprove: definition.canApprove && !eligible.isEmpty, approveLabel: String(format: LuskoToolWords.text("Approve %@"), "\(eligible.count.formatted())"), isOpen: open,
                                     rowIDs: members.map(\.id), visible: open ? Array(members.prefix(max(0, limit))) : [],
                                     moreLabel: open && more > 0 ? String(format: LuskoToolWords.text("Show %@ more"), "\(min(more, showMoreStep))") : nil, sureCount: sure, fairCount: fair, eligibleIDs: eligible,
                                     destinationIsNew: definition.isFolder && !members.isEmpty && members.allSatisfy(\.destinationIsNew))
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Turns stored proposals into rows. Pure.
enum FilerInboxRows {
    static func row(_ p: FilerProposal, folderNames: [String: String], now: Date, home: String) -> (row: FilerInboxRow, destination: String?) {
        let keeps = p.newName == nil
        let dest = p.destDir.map { FilerInboxLayout.displayPath($0, home: home) }
        let destination: String
        switch p.bucket {
        case .trash: destination = LuskoToolWords.text("Trash")
        case .look, .file, .archive: destination = dest ?? ""
        case .notRead: destination = ""
        }
        let row = FilerInboxRow(id: p.id, fileID: p.fileID, file: p.fileName, ext: p.ext.uppercased(), description: p.description,
                                newName: p.newName, nameLabel: keeps ? FilerInboxCopy.keepsName : (p.newName ?? ""), keepsName: keeps,
                                destination: destination, destinationIsNew: p.newFolder, rule: p.ruleText ?? "", certainty: p.certainty, word: p.certainty.word, bucket: p.bucket,
                                why: p.why, problem: p.problem, from: p.folderID.flatMap { folderNames[$0] } ?? (p.origin == "dropped" ? LuskoToolWords.text("Dropped on Filer") : LuskoToolWords.text("Library")),
                                when: when(p.added, now: now), sizeText: ByteCountFormatter.string(fromByteCount: p.size, countStyle: .file),
                                nameEdited: p.nameEdited, destEdited: p.destEdited, canCheck: p.bucket == .file || p.bucket == .archive,
                                onlyName: p.readState == FilerReadState.nameOnly, path: p.path, destPlace: p.destPlace, destRel: p.destRel, destDir: p.destDir ?? "")
        return (row, p.destDir)
    }

    static func when(_ added: Double, now: Date) -> String {
        let days = Int(max(0, now.timeIntervalSince1970 - added) / 86_400)
        if days < 1 { return LuskoToolWords.text("today") }
        if days == 1 { return LuskoToolWords.text("yesterday") }
        return String(format: LuskoToolWords.text("%@ days ago"), "\(days)")
    }
}

// MARK: the model

final class FilerInboxModel: ObservableObject {
    /// Approve and Skip work once the service has set what they do. A model with no service (a test, or Filer before its library opens) has them off.
    var onApprove: (([Int64]) -> Void)?
    var onSkip: (([Int64]) -> Void)?
    /// Move to Trash (Slice 9). A click on a Ready for Trash row; Approve never takes these rows.
    var onTrash: (([Int64]) -> Void)?
    var trashEnabled: Bool { onTrash != nil }
    /// A description was corrected: the service decides that file again (and only that file) from the new words. Nothing is decided here.
    var onCorrected: ((Int64) -> Void)?
    var approveEnabled: Bool { onApprove != nil }
    var skipEnabled: Bool { onSkip != nil }
    var disabledNote: String { approveEnabled ? FilerInboxCopy.enabledNote : FilerInboxCopy.disabledNote }

    @Published private(set) var mode: FilerInboxMode = .folder
    @Published private(set) var sections: [FilerInboxSection] = []
    @Published private(set) var total = 0
    @Published private(set) var needLook = 0
    @Published private(set) var sureCount = 0
    @Published private(set) var selectedID: Int64?
    @Published private(set) var checked: Set<Int64> = []
    /// The reason the last hand edit was refused, in plain words, or nil.
    @Published private(set) var notice: String?

    private let store: FilerStore
    private let folderNames: () -> [String: String]
    private let destinationList: () -> [FilerDestination]
    private let now: () -> Date
    private let home: String
    private let trashDays: () -> Int
    private let exists: (String) -> Bool
    private var allRows: [FilerInboxRow] = []
    private var destinations: [Int64: String] = [:]
    private var openOverride: [String: Bool] = [:]
    private var limits: [String: Int] = [:]

    init(store: FilerStore, folderNames: @escaping () -> [String: String] = { [:] }, destinationList: @escaping () -> [FilerDestination] = { [] },
         trashDays: @escaping () -> Int = { 30 }, now: @escaping () -> Date = { Date() }, home: String = NSHomeDirectory(),
         exists: @escaping (String) -> Bool = { FilerFolderPolicy.isRealDirectory($0) }) {
        self.store = store
        self.folderNames = folderNames
        self.destinationList = destinationList
        self.trashDays = trashDays
        self.now = now
        self.home = home
        self.exists = exists
    }

    // MARK: reading

    /// Reads every open proposal and regroups. Selection and ticks of rows that are gone are dropped; the rest stay.
    func reload() {
        let names = folderNames()
        let stamp = now()
        var rows: [FilerInboxRow] = []
        var dests: [Int64: String] = [:]
        let corrected = store.correctedDescriptionFileIDs()
        for proposal in store.openProposals() {
            var made = FilerInboxRows.row(proposal, folderNames: names, now: stamp, home: home)
            made.row.descriptionIsCorrected = corrected.contains(proposal.fileID)
            rows.append(made.row)
            if let dest = made.destination { dests[proposal.id] = dest }
        }
        allRows = rows
        destinations = dests
        let ids = Set(rows.map(\.id))
        checked = checked.intersection(ids)
        if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
        regroup()
    }

    private func regroup() {
        sections = FilerInboxLayout.sections(rows: allRows, destinations: destinations, mode: mode, openOverride: openOverride, limits: limits, home: home, trashDays: trashDays())
        total = allRows.count
        needLook = allRows.filter { $0.bucket == .look || $0.bucket == .notRead }.count
        sureCount = allRows.filter { $0.certainty == .sure && $0.bucket == .file }.count
    }

    /// "237 files, 7 need a look".
    var subtitle: String { FilerInboxLayout.plural(total) + (needLook > 0 ? String(format: LuskoToolWords.text(", %@ need a look"), "\(needLook.formatted())") : "") }
    /// "Approve 207 Sure" (disabled in this slice).
    var sureLabel: String { String(format: LuskoToolWords.text("Approve %@ Sure"), "\(sureCount.formatted())") }
    var noSure: Bool { sureCount == 0 }
    var checkedCount: Int { checked.count }
    var approveCheckedLabel: String { String(format: LuskoToolWords.text("Approve %@"), "\(checked.count.formatted())") }
    var skipCheckedLabel: String { String(format: LuskoToolWords.text("Skip %@"), "\(checked.count.formatted())") }
    /// "12 selected", and when Select all took everything it could, what it left out: "230 selected, not the 7 that need a look".
    var selectionLabel: String {
        let base = String(format: LuskoToolWords.text("%@ selected"), checked.count.formatted())
        return allChecked && needLook > 0 ? base + String(format: LuskoToolWords.text(", not the %@ that need a look"), "\(needLook.formatted())") : base
    }

    /// Every row that can be ticked is ticked (the Select all box).
    var allChecked: Bool {
        let eligible = allRows.filter(\.canCheck)
        return !eligible.isEmpty && eligible.allSatisfy { checked.contains($0.id) }
    }

    /// Every row that can be ticked in this section is ticked (the section's box).
    func isAllChecked(sectionID: String) -> Bool {
        guard let section = sections.first(where: { $0.id == sectionID }), !section.eligibleIDs.isEmpty else { return false }
        return section.eligibleIDs.allSatisfy { checked.contains($0) }
    }

    /// The row the inspector shows: the selected one, or the first row of the first open section.
    var current: FilerInboxRow? {
        if let selectedID, let row = allRows.first(where: { $0.id == selectedID }) { return row }
        return sections.first(where: { !$0.visible.isEmpty })?.visible.first
    }

    func row(id: Int64) -> FilerInboxRow? { allRows.first { $0.id == id } }

    /// "Approve Guess" for a row Filer is unsure about, "Approve" otherwise (still disabled).
    func approveLabel(for row: FilerInboxRow) -> String { row.certainty == .unsure ? LuskoToolWords.text("Approve Guess") : LuskoToolWords.text("Approve") }

    // MARK: view state

    func setMode(_ next: FilerInboxMode) {
        guard next != mode else { return }
        mode = next
        regroup()
    }

    func select(_ id: Int64?) { selectedID = id }

    /// The arrow keys: the next or previous row on screen, across sections.
    func moveSelection(_ step: Int) {
        let shown = sections.filter(\.isOpen).flatMap(\.visible)
        guard let current, let index = shown.firstIndex(where: { $0.id == current.id }) else { selectedID = shown.first?.id; return }
        let next = index + step
        if shown.indices.contains(next) { selectedID = shown[next].id }
    }

    func toggleChecked(_ id: Int64) {
        guard let row = allRows.first(where: { $0.id == id }), row.canCheck else { return }
        if checked.contains(id) { checked.remove(id) } else { checked.insert(id) }
    }

    /// Select all in one section: ticks every row that can be ticked, or clears them when all already are. Needs a look and Trash rows never tick.
    func toggleAll(in sectionID: String) {
        guard let section = sections.first(where: { $0.id == sectionID }), section.canApprove else { return }
        let eligible = Set(section.eligibleIDs)
        if eligible.isSubset(of: checked) { checked.subtract(eligible) } else { checked.formUnion(eligible) }
    }

    /// Select all: ticks every row that can be ticked, in every section, or clears them when all already are.
    func toggleEverything() {
        if allChecked { checked = [] } else { checked = Set(allRows.filter(\.canCheck).map(\.id)) }
    }

    func clearChecked() { checked = [] }

    // MARK: approve and skip

    /// A row Approve may take: one that proposes a place, with nothing wrong with it.
    func canApprove(_ row: FilerInboxRow) -> Bool { approveEnabled && row.canCheck && row.problem == nil }

    /// Hands the ids of the rows a person chose to the service. A row that cannot be approved (it waits, or has a problem) is left out.
    func approve(_ ids: [Int64]) {
        let ok = ids.filter { id in allRows.first { $0.id == id }.map(canApprove) ?? false }
        guard !ok.isEmpty else { return }
        checked.subtract(ok)
        onApprove?(ok)
    }

    /// A Ready for Trash row with nothing wrong with it.
    func canTrash(_ row: FilerInboxRow) -> Bool { trashEnabled && row.bucket == .trash && row.problem == nil }

    /// Every Ready for Trash row that can be sent now: what "Move to Trash" in the section takes.
    var trashableIDs: [Int64] { allRows.filter { canTrash($0) }.map(\.id) }

    /// Hands the ids of the rows a person clicked to the service. Only Ready for Trash rows pass, and each is judged again there.
    func trash(_ ids: [Int64]) {
        let ok = ids.filter { id in allRows.first { $0.id == id }.map(canTrash) ?? false }
        guard !ok.isEmpty else { return }
        checked.subtract(ok)
        onTrash?(ok)
    }

    func skip(_ ids: [Int64]) {
        let present = ids.filter { id in allRows.contains { $0.id == id } }
        guard skipEnabled, !present.isEmpty else { return }
        checked.subtract(present)
        onSkip?(present)
    }

    /// Every row Select all would tick.
    var approvableIDs: [Int64] { allRows.filter { canApprove($0) }.map(\.id) }
    var approveAllLabel: String { String(format: LuskoToolWords.text("Approve All %@"), "\(approvableIDs.count.formatted())") }

    func toggleOpen(_ sectionID: String) {
        guard let section = sections.first(where: { $0.id == sectionID }) else { return }
        openOverride[sectionID] = !section.isOpen
        regroup()
    }

    func showMore(_ sectionID: String) {
        guard let section = sections.first(where: { $0.id == sectionID }) else { return }
        limits[sectionID] = max(section.visible.count, limits[sectionID] ?? 0) + FilerInboxLayout.showMoreStep
        regroup()
    }

    /// The person walked away from a refused edit: its reason goes with it.
    func clearNotice() { notice = nil }

    // MARK: hand edits (the only things a person can change on a row)

    /// Renames what the row proposes. An empty name, or the file's own, means "keeps its name". Refused names leave `notice` in words.
    @discardableResult
    func rename(_ id: Int64, to text: String) -> Bool {
        guard let row = allRows.first(where: { $0.id == id }) else { return false }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var stored: String?
        if !name.isEmpty, name != row.file {
            // The check's words are about Filer's answer; here the person typed the name, so the reason is about what they typed.
            if let why = FilerNameCheck.problem(forFileName: name, original: row.file) { notice = LuskoLocale.language == .de ? (FilerPathProblem.handWords(forReplyWords: why) ?? why) : why.replacingOccurrences(of: "Filer suggested a name that", with: "That name"); return false }
            stored = FilerNameCheck.normalised(name, original: row.file)
        }
        do { try store.setName(proposalID: id, name: stored) } catch { notice = LuskoToolWords.text("That change could not be saved."); return false }
        notice = nil
        reload()
        return true
    }

    /// The folders a row can be moved to by hand, from the templates' places (the "Change" popover). "Choose…" is a sheet that ends in `changeDestination`.
    func destinationChoices() -> [FilerDestination] { destinationList() }

    /// Points the row at another folder. `path` may be `~/…` or absolute; the list's key goes with it when it has one. A folder that does not
    /// exist yet is allowed and the row says "New folder".
    @discardableResult
    func changeDestination(_ id: Int64, to path: String) -> Bool {
        guard allRows.contains(where: { $0.id == id }) else { return false }
        if let why = FilerRuleEditing.folderProblem(path, home: home) { notice = String(format: LuskoToolWords.text("Filer can't use that folder: %@."), "\(why)"); return false }
        let expanded = LuskoRulePaths.expand(path, home: home)
        let key = destinationList().first { $0.path == expanded }?.key
        do { try store.setDestination(proposalID: id, key: key, dir: expanded, newFolder: !exists(expanded)) } catch { notice = LuskoToolWords.text("That change could not be saved."); return false }
        notice = nil
        reload()
        return true
    }

    /// The person's own words for what a row's file is (Slice 8). They replace Filer's in the record, the description and the search, and the service decides that file again.
    /// A refused change (nothing written, a record that does not exist) leaves its reason in `notice`.
    @discardableResult
    func correctDescription(_ id: Int64, to text: String) -> Bool {
        guard let row = allRows.first(where: { $0.id == id }) else { return false }
        switch store.correctRecord(fileID: row.fileID, text: text) {
        case .refused(let why):
            notice = why
            return false
        case .saved:
            notice = nil
            reload()
            onCorrected?(row.fileID)
            return true
        }
    }

    /// The rule a row would make, or nil when it has no folder to make one about.
    func ruleDraft(for id: Int64) -> FilerRuleDraft? { allRows.first { $0.id == id }.flatMap { FilerRuleDraft.make(from: $0, home: home) } }

    /// Hand edits apply to a row that Filer was unsure of too. (They do not make it approvable here: Approve is disabled in this slice.)
}
