// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What Workbench and Preview show of a run (docs/lusko/WPN-FILER-REBUILD.md §0.5, §0.8): the rows of the table, the tree of the proposed result, and the comparison
// with another run. PURE and TEST-LINKED: Foundation only. These are words and counts over stored plan rows; nothing here reaches a file.

import Foundation

/// How a file differs from the run it is compared with.
enum FilerRunChange: String, Hashable, Sendable {
    case moved, renamed, reason, added

    var tag: String {
        switch self {
        case .moved: return LuskoToolWords.text("MOVED")
        case .renamed: return LuskoToolWords.text("RENAMED")
        case .reason: return LuskoToolWords.text("NEW REASON")
        case .added: return LuskoToolWords.text("NEW FILE")
        }
    }
}

/// One line of the results table.
struct FilerBenchRow: Equatable, Identifiable, Sendable {
    enum Read: Equatable, Sendable {
        case queued, read, reused
        case nameOnly(String), unreadable(String), failed(String)
    }

    var id: Int64
    var fileKey = ""
    var name: String
    /// Where it is now, inside the source. Empty is the source's top level.
    var fromFolder = ""
    var read: Read = .queued
    /// The organize pass has answered for this file.
    var planned = false
    var doing: FilerPlanRow.Doing = .hold
    var folder = ""
    var newName = ""
    var why = ""
    var problem: String?
    var changes: Set<FilerRunChange> = []
    /// Actions beyond the move itself, as their kinds word them. The registry makes these, so a new kind needs nothing here.
    var extras: [FilerPlannedAction] = []
    /// The place it would land in, by key.
    var place = ""
    var newFolder = false
    var ticked = false
    var handEdited = false
    /// What Filer read, and the best date it found.
    var summary = ""
    var date = ""
    /// Applied: the file was moved or copied to where this row says. It is not offered again.
    var moved = false

    var isPlaced: Bool { planned && doing == .place && problem == nil }
    var waits: Bool { planned && !isPlaced }
    var isRenamed: Bool { isPlaced && newName != name }

    /// What a waiting row says on its own line.
    var waitWords: String {
        if let problem { return problem }
        return doing == .noHome ? LuskoToolWords.text("Filer found no home for this file.") : LuskoToolWords.text("Left for you to decide.")
    }

    /// Before the organize pass has answered, what is happening to this file.
    var readWords: String {
        switch read {
        case .queued: return LuskoToolWords.text("Waiting to be read")
        case .read: return LuskoToolWords.sense("Read", "done")
        case .reused: return LuskoToolWords.text("Read in an earlier run")
        case .nameOnly(let note): return note.isEmpty ? LuskoToolWords.text("Name only") : LuskoToolWords.stored(note)
        case .unreadable(let note): return note.isEmpty ? LuskoToolWords.text("Could not be read") : LuskoToolWords.stored(note)
        case .failed(let note): return note.isEmpty ? LuskoToolWords.text("Not read") : String(format: LuskoToolWords.text("Not read: %@"), LuskoToolWords.stored(note))
        }
    }

    /// The file's folder inside a source: `root` is the real path of the source folder, nil for files chosen one by one.
    static func folder(of path: String, root: String?) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        guard let root else { return (parent as NSString).lastPathComponent }
        return parent.hasPrefix(root + "/") ? String(parent.dropFirst(root.count + 1)) : ""
    }

    static func make(_ row: FilerPlanRow, root: String?, read: Read = .read, moved: Bool = false) -> FilerBenchRow {
        FilerBenchRow(id: row.fileID, fileKey: row.fileKey, name: row.originalName, fromFolder: folder(of: row.fromPath, root: root), read: read, planned: true, doing: row.doing,
                      folder: row.folder, newName: row.name, why: row.why, problem: row.problem, extras: row.planned.filter { !$0.tag.isEmpty }, place: row.placeKey, newFolder: row.newFolder,
                      ticked: row.ticked && !moved, handEdited: row.handEdited, summary: row.summary, date: row.date, moved: moved)
    }
}

enum FilerBenchFilter: String, CaseIterable, Sendable {
    case all, changed, waiting

    var label: String {
        switch self {
        case .all: return LuskoToolWords.text("All")
        case .changed: return LuskoToolWords.text("Changed")
        case .waiting: return LuskoToolWords.text("Waiting")
        }
    }

    func matches(_ row: FilerBenchRow) -> Bool {
        switch self {
        case .all: return true
        case .changed: return !row.changes.isEmpty
        case .waiting: return row.waits
        }
    }
}

// MARK: - compare

struct FilerRunCompare: Equatable, Sendable {
    struct Item: Equatable, Identifiable, Sendable {
        var id: String
        var fileID: Int64
        var name: String
        var changes: Set<FilerRunChange>
        /// Folder and name, or a word for a row with no destination. Empty for a file the other run did not have.
        var before: String
        var after: String
        var whyBefore: String
        var whyAfter: String
    }

    var before: Int64
    var after: Int64
    /// In another folder or now waiting: the file would land somewhere else.
    var moved = 0
    var renamed = 0
    /// Same folder and name, a different reason.
    var reasonChanged = 0
    var unchanged = 0
    var added = 0
    /// Files the earlier run had and this one does not.
    var removed = 0
    var newFolders: [String] = []
    var missingFolders: [String] = []
    /// Every file that differs, in the later run's order.
    var items: [Item] = []
    var tokensIn: (before: Int, after: Int) = (0, 0)
    var tokensOut: (before: Int, after: Int) = (0, 0)
    var seconds: (before: Double, after: Double) = (0, 0)

    var changedFiles: Int { items.count }

    static func == (a: FilerRunCompare, b: FilerRunCompare) -> Bool {
        a.before == b.before && a.after == b.after && a.moved == b.moved && a.renamed == b.renamed && a.reasonChanged == b.reasonChanged && a.unchanged == b.unchanged && a.added == b.added
            && a.removed == b.removed && a.newFolders == b.newFolders && a.missingFolders == b.missingFolders && a.items == b.items
    }

    private static func key(_ row: FilerPlanRow) -> String { row.fileKey.isEmpty ? row.fromPath : row.fileKey }
    private static func spot(_ row: FilerPlanRow) -> String? { row.doing == .place && row.problem == nil ? row.placeKey + "/" + row.folder : nil }
    private static func shown(_ row: FilerPlanRow) -> String {
        guard spot(row) != nil else { return row.problem == nil && row.doing == .noHome ? LuskoToolWords.text("No home") : LuskoToolWords.text("Waits for you") }
        return row.folder.isEmpty ? row.name : row.folder + "/" + row.name
    }
    private static func folders(_ rows: [FilerPlanRow]) -> Set<String> {
        var out = Set<String>()
        for row in rows where spot(row) != nil && !row.folder.isEmpty {
            // Every level of a path is a folder that would exist.
            var parts = row.folder.split(separator: "/").map(String.init)
            while !parts.isEmpty { out.insert(parts.joined(separator: "/")); parts.removeLast() }
        }
        return out
    }

    static func make(before: [FilerPlanRow], after: [FilerPlanRow], beforeRun: FilerPlanRunInfo, afterRun: FilerPlanRunInfo) -> FilerRunCompare {
        var out = FilerRunCompare(before: beforeRun.id, after: afterRun.id)
        out.tokensIn = (beforeRun.tokensIn, afterRun.tokensIn)
        out.tokensOut = (beforeRun.tokensOut, afterRun.tokensOut)
        out.seconds = (beforeRun.elapsed, afterRun.elapsed)
        let earlier = Dictionary(before.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for row in after {
            seen.insert(key(row))
            guard let old = earlier[key(row)] else {
                out.added += 1
                out.items.append(Item(id: key(row), fileID: row.fileID, name: row.originalName, changes: [.added], before: "", after: shown(row), whyBefore: "", whyAfter: row.why))
                continue
            }
            var changes = Set<FilerRunChange>()
            if spot(old) != spot(row) { changes.insert(.moved) }
            if spot(old) != nil, spot(row) != nil, old.name != row.name { changes.insert(.renamed) }
            if changes.isEmpty, old.why != row.why { changes.insert(.reason) }
            if changes.contains(.moved) { out.moved += 1 }
            if changes.contains(.renamed) { out.renamed += 1 }
            if changes.contains(.reason) { out.reasonChanged += 1 }
            if changes.isEmpty { out.unchanged += 1; continue }
            out.items.append(Item(id: key(row), fileID: row.fileID, name: row.originalName, changes: changes, before: shown(old), after: shown(row), whyBefore: old.why, whyAfter: row.why))
        }
        out.removed = earlier.keys.filter { !seen.contains($0) }.count
        let was = folders(before), now = folders(after)
        out.newFolders = now.subtracting(was).sorted()
        out.missingFolders = was.subtracting(now).sorted()
        return out
    }
}

// MARK: - tree

/// The proposed result as a tree, every level with its count: his FOLDER LAYOUT, in a form that folds.
enum FilerRunTree {
    enum Line: Equatable, Identifiable, Sendable {
        case folder(path: String, name: String, depth: Int, files: Int, folded: Bool)
        case file(row: FilerBenchRow, depth: Int)

        var id: String {
            switch self {
            case .folder(let path, _, _, _, _): return "d:" + path
            case .file(let row, _): return "f:\(row.id)"
            }
        }
    }

    private final class Node {
        var name: String
        var path: String
        var children: [String: Node] = [:]
        var rows: [FilerBenchRow] = []
        var total = 0
        init(name: String, path: String) { self.name = name; self.path = path }
    }

    /// Lines to draw, depth first, folders before files, by name. `folded` paths keep their line and hide what is under them. Rows with no destination
    /// are not in the tree: the table says they wait. With rows in more than one place, each place is a first level, named from `placeNames`.
    static func lines(_ rows: [FilerBenchRow], folded: Set<String> = [], placeNames: [String: String] = [:]) -> [Line] {
        let root = Node(name: "", path: "")
        let places = Set(rows.filter(\.isPlaced).map(\.place))
        for row in rows where row.isPlaced {
            var node = root
            root.total += 1
            var path = ""
            let first = places.count > 1 ? [placeNames[row.place] ?? row.place] : []
            for part in first + row.folder.split(separator: "/").map(String.init) {
                path = path.isEmpty ? part : path + "/" + part
                let next = node.children[part] ?? Node(name: part, path: path)
                node.children[part] = next
                next.total += 1
                node = next
            }
            node.rows.append(row)
        }
        var out: [Line] = []
        func walk(_ node: Node, depth: Int) {
            for child in node.children.values.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                let isFolded = folded.contains(child.path)
                out.append(.folder(path: child.path, name: child.name, depth: depth, files: child.total, folded: isFolded))
                if !isFolded { walk(child, depth: depth + 1) }
            }
            for row in node.rows.sorted(by: { $0.newName.localizedStandardCompare($1.newName) == .orderedAscending }) { out.append(.file(row: row, depth: depth)) }
        }
        walk(root, depth: 0)
        return out
    }

    static func allFolders(_ rows: [FilerBenchRow], placeNames: [String: String] = [:]) -> Set<String> {
        Set(lines(rows, placeNames: placeNames).compactMap { line in if case .folder(let path, _, _, _, _) = line { return path }; return nil })
    }
}

// MARK: - words

enum FilerBenchLook {
    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(LuskoToolWords.text(n == 1 ? one : (many ?? one + "s")))" }

    static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        if whole < 60 { return "\(max(whole, 0)) s" }
        return String(format: LuskoToolWords.text("%@ min %@ s"), "\(whole / 60)", "\(whole % 60)")
    }

    /// The line at the top of a finished run: what happened to the files.
    static func headline(_ rows: [FilerBenchRow]) -> String {
        let placed = rows.filter(\.isPlaced).count, waiting = rows.filter(\.waits).count
        let folders = Set(rows.filter(\.isPlaced).map(\.folder)).count
        if rows.isEmpty { return LuskoToolWords.text("No files in this run.") }
        if placed == 0, waiting == 0 { return String(format: LuskoToolWords.text("%@ read. Nothing was organized."), "\(plural(rows.count, "file"))") }
        var line = String(format: LuskoToolWords.text("%@: %@ placed in %@"), "\(plural(rows.count, "file"))", "\(placed.formatted())", "\(plural(folders, "folder"))")
        if waiting > 0 { line += String(format: waiting == 1 ? LuskoToolWords.text(", %@ waits for you") : LuskoToolWords.text(", %@ wait for you"), "\(waiting.formatted())") }
        return line + "."
    }

    /// The line under it: what the run changed. Nil when there is no run to compare with.
    static func changes(_ compare: FilerRunCompare?) -> String? {
        guard let compare else { return nil }
        if compare.changedFiles == 0 { return String(format: LuskoToolWords.text("Same plan as run %@."), "\(compare.before)") }
        var parts: [String] = []
        if compare.moved > 0 { parts.append(String(format: LuskoToolWords.text("%@ moved"), "\(compare.moved.formatted())")) }
        if compare.renamed > 0 { parts.append(String(format: LuskoToolWords.text("%@ renamed"), "\(compare.renamed.formatted())")) }
        if compare.reasonChanged > 0 { parts.append(String(format: LuskoToolWords.text("%@ with a new reason"), "\(compare.reasonChanged.formatted())")) }
        if compare.added > 0 { parts.append(String(format: LuskoToolWords.text("%@ new"), "\(compare.added.formatted())")) }
        return String(format: LuskoToolWords.text("Since run %@: "), "\(compare.before)") + parts.joined(separator: ", ") + "."
    }

    /// A number with its change, for Compare: `47,210 (+1,204)`.
    static func delta(_ before: Int, _ after: Int) -> String {
        let change = after - before
        return change == 0 ? after.formatted() : "\(after.formatted()) (\(change > 0 ? "+" : "")\(change.formatted()))"
    }
}

// MARK: - the estimate before a run

/// What the Confirm says and the setup pane keeps in view. Estimates, and named as estimates: nothing limits a run by them.
struct FilerWorkbenchEstimate: Equatable, Sendable {
    /// How long reading one request and organizing one file took, as a past run of this provider measured it. Organizing is timed per
    /// file because a request's length follows its files, and a run may split them into more requests than counted here. nil until a run has timed it: the estimate then says so
    /// rather than guess (a guessed per-file figure gave "about 52 minutes" for a run that took 45 seconds, 2026-11-25).
    struct Pace: Equatable, Sendable {
        var secondsPerRead: Double?
        var secondsPerOrganizeFile: Double?

        init(secondsPerRead: Double? = nil, secondsPerOrganizeFile: Double? = nil) {
            self.secondsPerRead = secondsPerRead
            self.secondsPerOrganizeFile = secondsPerOrganizeFile
        }

        init(calls: [FilerCallRow]) {
            let reads = calls.filter { $0.stage == "read" }
            if !reads.isEmpty { secondsPerRead = max(0.1, reads.reduce(0) { $0 + $1.elapsed } / Double(reads.count)) }
            let organize = calls.filter { ["organize", "design", "assign", "tidy"].contains($0.stage) }
            let sent = Set(organize.flatMap(\.fileIDs)).count
            if sent > 0 { secondsPerOrganizeFile = organize.reduce(0) { $0 + $1.elapsed } / Double(sent) }
        }
    }

    var files = 0
    var reused = 0
    var readRequests = 0
    /// Requests the organize pass makes: one for a set that fits the input setting, otherwise the staged passes (§0.9).
    var organizeRequests = 1
    var tokensIn = 0
    /// Seconds for the whole run, or nil when a pass it makes has never been timed.
    var seconds: Double?
    /// A names-and-dates run: nothing is read, so there is nothing to read first and nothing to confirm on that account.
    var namesOnly = false

    var toRead: Int { files - reused }

    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp", "bmp"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "avi", "mkv", "webm"]

    /// `hasRecord` says whether a file would be reused. `recordCharacters` is the length of a record that already exists, or nil.
    static func make(files: [FilerFileFacts], setup: FilerWorkbenchSetup, picturesAllowed: Bool, pace: Pace = Pace(), hasRecord: (FilerFileFacts) -> Bool,
                     recordCharacters: (FilerFileFacts) -> Int? = { _ in nil }) -> FilerWorkbenchEstimate {
        var out = FilerWorkbenchEstimate(files: files.count)
        guard !files.isEmpty else { out.organizeRequests = 0; return out }
        let read = setup.read
        let frame = 300
        if read.namesOnly {
            // A block is a name, a source label and three short facts: about 90 tokens.
            out.namesOnly = true
            out.reused = files.count
            out.tokensIn = frame + FilerPromptText.estimatedTokens(setup.organizing) + files.count * 90
            out.seconds = pace.secondsPerOrganizeFile.map { Double(files.count) * $0 }
            return out
        }
        let pictureTokens = read.imageSide * read.imageSide / 1_000
        var readTokens = 0, organizeTokens = frame + FilerPromptText.estimatedTokens(setup.organizing)
        var fresh = 0
        for file in files {
            let reuse = hasRecord(file)
            if reuse { out.reused += 1 } else {
                fresh += 1
                var tokens = frame + FilerPromptText.estimatedTokens(setup.reading)
                if pictureExtensions.contains(file.ext) { tokens += picturesAllowed ? pictureTokens : 0 }
                else if videoExtensions.contains(file.ext) { tokens += picturesAllowed ? pictureTokens * read.videoFrames : 0 }
                else { tokens += Int(min(file.size, Int64(read.textBytes))) / 4 }
                readTokens += tokens
            }
            // A record is about a quarter as many tokens as it has characters; one not made yet is taken at the setting.
            organizeTokens += (recordCharacters(file) ?? read.recordCharacters) / 4 + 60
        }
        let batch = max(1, read.filesPerRequest)
        out.readRequests = Int((Double(fresh) / Double(batch)).rounded(.up))
        out.tokensIn = readTokens + organizeTokens
        // One request when the whole set fits the input setting. Otherwise the staged passes: a design pass over short digests, one assign request per
        // full chunk, and a tidy request (§0.9). Each is counted, so the line does not say "1 request" for a set that is not sent in one.
        let input = max(1, setup.organize.inputTokens)
        if organizeTokens > input {
            let digests = files.count * (setup.organize.digestCharacters / 4 + 30)
            let design = max(1, Int((Double(digests) / Double(input)).rounded(.up)))
            let assign = Int((Double(organizeTokens) / Double(input)).rounded(.up))
            out.organizeRequests = design + assign + (setup.organize.tidyFolders ? 1 : 0)
        }
        // Time is shown only when every pass the run makes has been timed before; a partial sum would be a guess too.
        let readPart: Double? = out.readRequests == 0 ? 0 : pace.secondsPerRead.map { Double(out.readRequests) * $0 / Double(max(1, read.concurrent)) }
        let organizePart = pace.secondsPerOrganizeFile.map { Double(files.count) * $0 }
        if let readPart, let organizePart { out.seconds = readPart + organizePart }
        return out
    }

    private static func roundedTokens(_ n: Int) -> String {
        guard n >= 1_000 else { return n.formatted() }
        let step = n >= 100_000 ? 10_000 : 1_000
        return ((n + step / 2) / step * step).formatted()
    }

    static func time(_ seconds: Double) -> String {
        if seconds < 45 { return LuskoToolWords.text("under a minute") }
        let minutes = Int((seconds / 60).rounded())
        return minutes == 1 ? LuskoToolWords.text("about a minute") : String(format: LuskoToolWords.text("about %@ minutes"), "\(minutes)")
    }

    /// The time part of the line: the measured figure, or a plain statement that there is none yet.
    static func timeWords(_ seconds: Double?) -> String { seconds.map { time($0) } ?? LuskoToolWords.text("time not measured yet") }

    /// `47 files. 12 to read, 35 already read. 13 requests, about 58,000 tokens in, about 3 minutes.`
    var line: String {
        guard files > 0 else { return LuskoToolWords.text("No files yet.") }
        if namesOnly {
            return String(format: LuskoToolWords.text("%@. Names and dates only: nothing is read. %@, about %@ tokens in, %@."), "\(FilerBenchLook.plural(files, "file"))", "\(FilerBenchLook.plural(organizeRequests, "request"))", "\(Self.roundedTokens(tokensIn))", "\(Self.timeWords(seconds))")
        }
        var parts = [FilerBenchLook.plural(files, "file") + "."]
        parts.append(reused == 0 ? LuskoToolWords.text("All to read.") : (toRead == 0 ? LuskoToolWords.text("All read already.") : String(format: LuskoToolWords.text("%@ to read, %@ read already."), "\(toRead.formatted())", "\(reused.formatted())")))
        parts.append(String(format: LuskoToolWords.text("%@, about %@ tokens in, %@."), "\(FilerBenchLook.plural(readRequests + organizeRequests, "request"))", "\(Self.roundedTokens(tokensIn))", "\(Self.timeWords(seconds))"))
        return parts.joined(separator: " ")
    }

    /// What the rest of the confirm is compared with: a run that reads nothing new, on the same files and to the same provider, needs no second confirm.
    struct Scope: Equatable, Sendable {
        var paths: [String]
        var providerID: String
        var picturesAllowed: Bool
    }

    /// "Count and provider first": the first run of a set confirms, and so does any run that reads files. Editing the organizing prompt and running
    /// again does not stop to ask.
    func needsConfirm(scope: Scope, confirmed: Scope?) -> Bool { confirmed != scope || toRead > 0 }
}

// MARK: - the numbers a person can change

/// One number in the setup pane. Every budget is here, with its real ceiling (§0.12), and clamping happens in one place.
struct FilerBenchNumber: Identifiable {
    enum Section: Sendable { case reading, readingMore, organizing, organizingMore }

    var id: String
    var label: String
    var help: String
    var section: Section
    var range: ClosedRange<Int>
    var step: Int
    var get: (FilerWorkbenchSetup) -> Int
    var set: (inout FilerWorkbenchSetup, Int) -> Void

    func apply(_ value: Int, to setup: inout FilerWorkbenchSetup) { set(&setup, min(max(value, range.lowerBound), range.upperBound)) }

    private static func int(_ id: String, _ label: String, _ help: String, _ section: Section, _ range: ClosedRange<Int>, step: Int, _ path: WritableKeyPath<FilerWorkbenchSetup, Int>) -> FilerBenchNumber {
        FilerBenchNumber(id: id, label: label, help: help, section: section, range: range, step: step, get: { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 })
    }

    private static func seconds(_ id: String, _ label: String, _ help: String, _ section: Section, _ range: ClosedRange<Int>, step: Int, _ path: WritableKeyPath<FilerWorkbenchSetup, TimeInterval>) -> FilerBenchNumber {
        FilerBenchNumber(id: id, label: label, help: help, section: section, range: range, step: step, get: { Int($0[keyPath: path]) }, set: { $0[keyPath: path] = TimeInterval($1) })
    }

    static var all: [FilerBenchNumber] {
        [
            FilerBenchNumber(id: "textKB", label: LuskoToolWords.text("Text per file, KB"), help: LuskoToolWords.text("Over this, the start, spaced samples and the end go, and the model is told how much was skipped. Ceiling 1 MB."),
                             section: .reading, range: 1...1_024, step: 8, get: { $0.read.textBytes / 1_024 }, set: { $0.read.textBytes = $1 * 1_024 }),
            int("pageImages", LuskoToolWords.text("Page images"), LuskoToolWords.text("Pages of a PDF sent as pictures when they hold little text."), .reading, 0...100, step: 1, \.read.pageImages),
            int("imageSide", LuskoToolWords.text("Longest picture side"), LuskoToolWords.text("Pixels, for pictures, page images and video frames."), .reading, 256...4_096, step: 128, \.read.imageSide),
            int("videoFrames", LuskoToolWords.text("Video frames"), LuskoToolWords.text("Half where the picture changes, the rest spread evenly. Ceiling 1,000."), .reading, 0...1_000, step: 1, \.read.videoFrames),
            int("speechMinutes", LuskoToolWords.text("Speech, minutes"), LuskoToolWords.text("How much of a recording is turned into words. 0 is all of it."), .reading, 0...100_000, step: 5, \.read.speechMinutes),
            int("sceneProbes", LuskoToolWords.text("Moments compared"), LuskoToolWords.text("Moments of a video compared to find where the picture changes."), .readingMore, 2...5_000, step: 20, \.read.sceneProbes),
            seconds("speechTimeout", LuskoToolWords.text("Speech timeout, s"), LuskoToolWords.text("A recording still being read after this is left to its pictures and properties."), .readingMore, 10...86_400, step: 300, \.read.speechTimeout),
            int("recordCharacters", LuskoToolWords.text("Record length"), LuskoToolWords.text("Characters kept of what the model says about a file. Ceiling 16,000."), .reading, 200...16_000, step: 500, \.read.recordCharacters),
            int("fieldCharacters", LuskoToolWords.text("Field length"), LuskoToolWords.text("Characters kept of each other thing the model writes about a file: an item worth attention, a field, where a date came from."), .readingMore, 100...16_000, step: 500, \.read.fieldCharacters),
            int("filesPerRequest", LuskoToolWords.text("Files per request"), LuskoToolWords.text("1 keeps every file in its own request. Above 1, a hostile file can reach the others in its request."), .reading, 1...50, step: 1, \.read.filesPerRequest),
            int("concurrent", LuskoToolWords.text("Requests at once"), LuskoToolWords.text("1 to 8."), .reading, 1...8, step: 1, \.read.concurrent),
            int("picturesPerRequest", LuskoToolWords.text("Pictures per request"), LuskoToolWords.text("The provider sets the real limit."), .readingMore, 0...100, step: 1, \.read.picturesPerRequest),
            int("thinPage", LuskoToolWords.text("Thin page, characters"), LuskoToolWords.text("A PDF page with less text than this is sent as a picture."), .readingMore, 0...2_000, step: 10, \.read.thinPageCharacters),
            int("headerBytes", LuskoToolWords.text("Header bytes"), LuskoToolWords.text("Read from the front of a file nothing else can read, for its printable text."), .readingMore, 0...262_144, step: 1_024, \.read.headerBytes),
            int("readOutput", LuskoToolWords.text("Reply tokens"), LuskoToolWords.text("The most a reading reply may use."), .readingMore, 256...200_000, step: 1_000, \.read.maxOutputTokens),
            seconds("readTimeout", LuskoToolWords.text("Request timeout, s"), LuskoToolWords.text("A stuck provider must end. Ceiling 30 minutes."), .readingMore, 10...1_800, step: 30, \.read.requestTimeout),
            seconds("helperTimeout", LuskoToolWords.text("Extraction timeout, s"), LuskoToolWords.text("A stalled or hostile file must not hang the run."), .readingMore, 5...1_800, step: 15, \.read.helperTimeout),
            int("stopAfter", LuskoToolWords.text("Failures before stopping"), LuskoToolWords.text("This many failures in a row stop the run."), .readingMore, 1...1_000, step: 1, \.read.stopAfterFailures),
            int("inputTokens", LuskoToolWords.text("Input tokens"), LuskoToolWords.text("A set larger than this is not sent. Must fit the model's context."), .organizing, 1_000...10_000_000, step: 10_000, \.organize.inputTokens),
            int("outputTokens", LuskoToolWords.text("Output tokens"), LuskoToolWords.text("The most the reply may use. A cut reply loses rows."), .organizing, 256...200_000, step: 1_000, \.organize.outputTokens),
            seconds("organizeTimeout", LuskoToolWords.text("Timeout, s"), LuskoToolWords.text("A stuck provider must end. Ceiling 30 minutes."), .organizing, 10...1_800, step: 30, \.organize.timeout),
            int("asks", LuskoToolWords.text("Times to ask"), LuskoToolWords.text("How often a file the reply left out is asked about before it gets a row saying so."), .organizingMore, 1...10, step: 1, \.organize.asks),
            int("reasonCharacters", LuskoToolWords.text("Reason length"), LuskoToolWords.text("Characters kept of each reason. Ceiling 2,000."), .organizingMore, 100...2_000, step: 100, \.organize.reasonCharacters),
            int("noteCharacters", LuskoToolWords.text("Note length"), LuskoToolWords.text("Characters kept of the run's summary."), .organizingMore, 100...64_000, step: 500, \.organize.noteCharacters),
            int("groupCharacters", LuskoToolWords.text("Group length"), LuskoToolWords.text("Characters kept of the group the model gives a file."), .organizingMore, 10...16_000, step: 500, \.organize.groupCharacters),
            int("sureCharacters", LuskoToolWords.text("Sure length"), LuskoToolWords.text("Characters kept of what the model says about how sure it is."), .organizingMore, 10...16_000, step: 500, \.organize.sureCharacters),
            int("attentionCharacters", LuskoToolWords.text("Attention length"), LuskoToolWords.text("Characters kept of each item worth attention."), .organizingMore, 100...64_000, step: 500, \.organize.attentionCharacters),
            int("summaryCharacters", LuskoToolWords.text("Summary length"), LuskoToolWords.text("Characters of a file's record kept on its row, for the mapping text."), .organizingMore, 100...16_000, step: 500, \.organize.summaryCharacters),
            int("sampleFiles", LuskoToolWords.text("Sample size"), LuskoToolWords.text("Files a sample takes in Preview, spread by type and age."), .organizingMore, 1...2_000, step: 10, \.organize.sampleFiles),
            int("treeFolders", LuskoToolWords.text("Folders listed"), LuskoToolWords.text("Folders the model is told about from the output place."), .organizingMore, 1...200_000, step: 1_000, \.organize.treeFolders),
            int("chunkFiles", LuskoToolWords.text("Files per pass"), LuskoToolWords.text("Most files in one request of a large set. 0 is as many as fit the input tokens."), .organizingMore, 0...50_000, step: 50, \.organize.chunkFiles),
            int("digestCharacters", LuskoToolWords.text("Digest length"), LuskoToolWords.text("Characters of a record in the digest a large set's design request carries."), .organizingMore, 0...16_000, step: 100, \.organize.digestCharacters),
            seconds("fitSettle", LuskoToolWords.text("Arrivals wait, s"), LuskoToolWords.text("New files wait this long for company, so a trip's photos go in one request."), .organizingMore, 0...86_400, step: 30, \.organize.fitSettleSeconds),
            int("neighbours", LuskoToolWords.text("Filed files shown"), LuskoToolWords.text("Files already filed that are shown beside each new file."), .organizingMore, 0...200, step: 1, \.organize.neighbours),
            int("autoPerHour", LuskoToolWords.text("Auto moves an hour"), LuskoToolWords.text("An Auto folder stops at this many until you resume it. Ceiling 10,000."), .organizingMore, 1...10_000, step: 10, \.organize.autoPerHour),
        ]
    }

    static func numbers(_ section: Section) -> [FilerBenchNumber] { all.filter { $0.section == section } }
}
