// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Preview's logic (docs/lusko/WPN-FILER-REBUILD.md §0.5). PURE and TEST-LINKED: Foundation only.
//
// Sample then all: a sample is spread by type and age, and All is a fresh organize pass over every file that reuses the records, because the organize pass designs for the
// set it sees. The rows are a stored run's. A person may tick them and edit a name or a folder, and what is typed goes through the very check a reply goes through. Whether
// a stored plan still stands is one comparison of hashes. NOTHING HERE MOVES A FILE: Apply is disabled until Slice 5, and this file holds no reference to anything that can.

import Foundation

/// How much of a folder a run covers. The raw value is what `preview_run.scope` holds.
enum FilerRunScope: String, CaseIterable, Sendable {
    case sample, all
}

enum FilerSampler {
    /// `count` files, spread by type and age: every type takes a turn, and within a type the turns run oldest, newest, then the gaps between. The same files give the
    /// same sample, in path order.
    static func pick(_ files: [FilerFileFacts], count: Int) -> [FilerFileFacts] {
        guard count > 0 else { return [] }
        guard files.count > count else { return files }
        var groups = Dictionary(grouping: files, by: \.ext).values.map { spread($0.sorted { ($0.modified, $0.path) < ($1.modified, $1.path) }) }
        groups.sort { ($0.count, $1[0].ext) > ($1.count, $0[0].ext) }
        var picked: [FilerFileFacts] = []
        var turn = 0
        while picked.count < count {
            for group in groups where turn < group.count && picked.count < count { picked.append(group[turn]) }
            turn += 1
        }
        return picked.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The oldest, the newest, then the middle of what is left, again and again.
    private static func spread(_ sorted: [FilerFileFacts]) -> [FilerFileFacts] {
        guard sorted.count > 2 else { return sorted }
        var out = [sorted[0], sorted[sorted.count - 1]]
        var gaps = [(low: 1, high: sorted.count - 2)]
        var next = 0
        while next < gaps.count {
            let gap = gaps[next]
            next += 1
            guard gap.low <= gap.high else { continue }
            let middle = (gap.low + gap.high) / 2
            out.append(sorted[middle])
            gaps.append((gap.low, middle - 1))
            gaps.append((middle + 1, gap.high))
        }
        return out
    }
}

/// Which rows Preview shows: by the folder they would land in, and by what they do.
struct FilerPreviewFilter: Equatable, Sendable {
    /// A choice of what rows do. A kind beyond the move adds its own, by its tag, so a new kind needs nothing here.
    struct Choice: Equatable, Identifiable, Sendable {
        var id: String
        var label: String
        var count: Int
    }

    static let everything = "all"
    static let renamed = "renamed"
    static let newFolder = "newFolder"
    static let waiting = "waiting"
    static let edited = "edited"

    /// A folder of the plan, or nil for every folder.
    var folder: String?
    var action = FilerPreviewFilter.everything

    func matches(_ row: FilerBenchRow) -> Bool {
        if let folder, !(row.isPlaced && (row.folder == folder || row.folder.hasPrefix(folder + "/"))) { return false }
        switch action {
        case Self.everything: return true
        case Self.renamed: return row.isRenamed
        case Self.newFolder: return row.isPlaced && row.newFolder
        case Self.waiting: return row.waits
        case Self.edited: return row.handEdited
        default: return row.extras.contains { $0.kind == action }
        }
    }

    /// The choices that have rows behind them, with their counts. All is always one.
    static func choices(_ rows: [FilerBenchRow]) -> [Choice] {
        func count(_ action: String) -> Int { rows.filter(FilerPreviewFilter(action: action).matches).count }
        var out = [Choice(id: everything, label: LuskoToolWords.text("All"), count: rows.count)]
        for (id, label) in [(renamed, LuskoToolWords.text("Renamed")), (newFolder, LuskoToolWords.text("New folder")), (waiting, LuskoToolWords.text("Waiting")), (edited, LuskoToolWords.text("Edited"))] where count(id) > 0 {
            out.append(Choice(id: id, label: label, count: count(id)))
        }
        var seen = Set<String>()
        for extra in rows.flatMap(\.extras) where seen.insert(extra.kind).inserted {
            out.append(Choice(id: extra.kind, label: String(extra.tag.prefix(1)) + extra.tag.dropFirst().lowercased(), count: count(extra.kind)))
        }
        return out
    }

    /// The folders of a plan with how many rows land directly in them, in path order.
    static func folders(_ rows: [FilerBenchRow]) -> [(folder: String, files: Int)] {
        var counts: [String: Int] = [:]
        for row in rows where row.isPlaced { counts[row.folder, default: 0] += 1 }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, counts[$0] ?? 0) }
    }
}

enum FilerPlanEdit {
    /// A row after a person typed a name or a folder. What was typed is sent through `FilerOrganizeParse.check`, the very code a reply goes through, so a bad folder gets
    /// the same refusal a bad reply does, and through the collision check `FilerPlanRunner` runs. A person is not held to the kinds a template turned on for the AI.
    static func applying(place: String, folder: String, name: String, to row: FilerPlanRow, places: [FilerPlace], others: [FilerPlanRow],
                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Result<FilerPlanRow, FilerActionProblem> {
        let item = FilerOrganizeItem(fileID: row.fileID, name: row.originalName, path: row.fromPath, fileKey: row.fileKey, forHash: row.forHash, source: "", record: nil)
        let reply: [String: LuskoJSONValue] = ["do": "place", "place": .string(place), "folder": .string(folder), "name": .string(name)]
        let checked = FilerOrganizeParse.check(reply, item: item, places: places, ruleIDs: [], enabledActions: Set(FilerActionRegistry.standard.kinds.map { $0.id }), settings: FilerOrganizeSettings())
        // A refusal of a reply is worded about Filer's suggestion. This one is the person's own text.
        if let problem = checked.problem { return .failure(FilerActionProblem(words: FilerPathProblem.handWords(forReplyWords: problem) ?? problem)) }
        guard let destination = checked.destination, let directory = checked.directory else { return .failure(FilerActionProblem(words: FilerPathProblem.noPlace.handWords)) }
        if others.contains(where: { $0.fileID != row.fileID && $0.destination?.lowercased() == destination.lowercased() }) { return .failure(FilerActionProblem(words: FilerPlanRunner.sameNameWords)) }
        if destination != row.fromPath, exists(destination) { return .failure(FilerActionProblem(words: FilerPlanRunner.takenWords)) }
        var next = row
        next.doing = .place
        next.placeKey = checked.placeKey
        next.folder = checked.folder
        next.name = checked.name
        next.directory = directory
        next.destination = destination
        next.newFolder = !exists(directory)
        next.planned = checked.planned
        next.problem = nil
        next.ticked = true
        next.handEdited = true
        return .success(next)
    }
}

enum FilerPreviewLook {
    static var applyNote: String { LuskoToolWords.text("Apply moves or copies only the ticked files, to exactly the folders shown. Nothing is replaced, and History can undo it.") }
    static var applyStale: String { LuskoToolWords.text("This plan is out of date, so Apply is off. Run again to see the new plan.") }
    static func applyDone(_ count: Int) -> String { String(format: LuskoToolWords.text("%@ applied"), count.formatted()) }
    static var empty: String { LuskoToolWords.text("Choose Run Now on a watched folder, or Open in Preview from Workbench.") }
    static var stale: String { LuskoToolWords.text("Your rules, prompt or template changed after this plan was made, so Apply would not match. Run again to see the new plan.") }
    static var staleBench: String { LuskoToolWords.text("Your rules changed after this run. Run it again in Workbench to see the new plan.") }
    static var noFolder: String { LuskoToolWords.text("This folder is not watched any more.") }

    static func apply(_ ticked: Int) -> String { ticked == 0 ? LuskoToolWords.text("Apply") : String(format: LuskoToolWords.text("Apply %@"), "\(FilerBenchLook.plural(ticked, "File"))") }
    static func allLabel(_ count: Int) -> String { String(format: LuskoToolWords.text("All %@"), "\(count.formatted())") }
    static func sampleLabel(_ count: Int) -> String { String(format: LuskoToolWords.text("Sample of %@"), "\(count.formatted())") }
    static func previewAll(_ count: Int) -> String { String(format: LuskoToolWords.text("Preview All %@"), "\(count.formatted())") }

    /// Under a plan: how much of the folder it covers.
    static func coverage(run: FilerPlanRunInfo, listed: Int) -> String? {
        guard run.scope == FilerRunScope.sample.rawValue, listed > (Int(run.fileCount) ?? 0) else { return nil }
        return String(format: LuskoToolWords.text("A sample of %@ of %@. All designs its own tree, so its folders may differ."), "\(run.fileCount)", "\(FilerBenchLook.plural(listed, "file"))")
    }
}
