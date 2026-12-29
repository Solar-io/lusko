// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The organize pass over a whole set (docs/lusko/WPN-FILER-REBUILD.md §0.9). TEST-LINKED: Foundation and the AI client.
//
// Records in, plan rows out. The runner reads the stored records of the files it is given, makes ONE request for all of them, parses the reply
// into rows (`FilerOrganizeParse`), asks again for any file the reply left out, settles name collisions, and stores the run and its rows. It
// returns a result. It holds no mover, no executor and no planner: the only things it reads from disk are a place's folder names and whether a
// destination name is already taken, and it writes nothing but the library's own rows. A set too large for one request is reported, not cut
// (Slice M8 sends it in stages).

import CryptoKit
import Foundation

enum FilerPlanResult: Sendable {
    case planned(runID: Int64, rows: [FilerPlanRow], notes: FilerPlanNotes)
    /// The estimated request is larger than the input setting. Nothing was sent.
    case tooLarge(estimatedTokens: Int, limit: Int)
    case failed(String)
}

enum FilerPlanHash {
    /// What a plan depends on (§0.5): prompt, rules, actions, places, models, read settings and apply mode. A stored run whose hash differs from today's is stale. Settings
    /// that change nothing about the plan (how long to wait, how large a sample is, what is kept afterwards) are left out.
    static func make(promptText: String, rules: [FilerRule], actions: [String], places: [FilerPlace], provider: String, model: String, settings: FilerOrganizeSettings, readHash: String = "",
                     apply: String = "copy", catchAll: String = "") -> String {
        var plan = settings
        plan.timeout = 0
        plan.sampleFiles = 0
        plan.keepCalls = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let budget = (try? encoder.encode(plan)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var parts = ["prompt=\(promptText)", "provider=\(provider)", "model=\(model)", "actions=\(actions.sorted().joined(separator: ","))", "settings=\(budget)", "apply=\(apply)"]
        parts += rules.filter(\.on).map { rule in
            let actions = rule.actions.map { action in "\(action.kind):" + action.values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }
            return "rule=\(rule.id)|\(rule.text)|\(actions.joined(separator: ";"))"
        }
        parts += places.map { "place=\($0.key)|\($0.path)" }
        if !readHash.isEmpty { parts.append("read=\(readHash)") }
        if !catchAll.isEmpty { parts.append("catchall=\(catchAll)") }
        return SHA256.hash(data: Data(parts.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum FilerPlaceTree {
    /// The folders inside a place, given up after `stallAfter` seconds of silence (nil is then the answer).
    static func folders(in place: FilerPlace, limit: Int, stallAfter: TimeInterval) -> [FilerPlaceFolder]? {
        FilerStallGuard.run(stallAfter: stallAfter) { sign in folders(in: place, limit: limit, alive: { sign.beat(); return !sign.abandoned }) }.value
    }

    /// The folders inside a place and how many files sit directly in each. Reads names only; never follows a link, skips hidden items and
    /// packages. At most `limit` folders, in path order. `alive` is asked at every item; false ends the walk.
    static func folders(in place: FilerPlace, limit: Int, alive: () -> Bool = { true }) -> [FilerPlaceFolder] {
        let root = URL(fileURLWithPath: place.path, isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var counts: [String: Int] = [:]
        for case let url as URL in walker {
            guard alive() else { break }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]), values.isSymbolicLink != true else { continue }
            let relative = String(url.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if values.isDirectory == true, values.isPackage != true {
                if counts.count >= limit { walker.skipDescendants(); continue }
                counts[relative, default: 0] += 0
            } else if values.isDirectory != true {
                let parent = (relative as NSString).deletingLastPathComponent
                if !parent.isEmpty { counts[parent, default: 0] += 1 }
            }
        }
        return counts.keys.sorted().map { FilerPlaceFolder(relative: $0, files: counts[$0] ?? 0) }
    }
}

final class FilerPlanRunner: @unchecked Sendable {
    let store: FilerStore
    let provider: any LuskoAIProvider
    let providerID: String
    let model: String
    let settings: FilerOrganizeSettings
    /// The settings a request is built with: web tools are offered only to a provider that has them.
    var sentSettings: FilerOrganizeSettings {
        var sent = settings
        sent.webTools = settings.webTools && provider.info.kind.hasWebTools
        return sent
    }
    let places: [FilerPlace]
    let promptText: String
    let promptID: String
    let promptN: Int?
    let rules: [FilerRule]
    let enabledActions: [String]
    let registry: FilerActionRegistry
    /// The read settings the records must have been made with (Workbench). nil takes each file's newest record, whatever made it.
    let readHash: String?
    /// nil when the place stopped answering.
    let tree: @Sendable (FilerPlace) -> [FilerPlaceFolder]?
    let folderTimeout: TimeInterval
    let exists: @Sendable (String) -> Bool
    let account: String
    let home: String
    let now: @Sendable () -> Date
    /// A new arrival's fit pass (§0.9) asks as `fit`, with the files already filed that are alike shown beside each arrival. Any other run is an `organize`.
    let stage: String
    let frame: FilerRequestFrame.Stage
    let neighbours: (@Sendable (FilerFileRow, FilerRecord?) -> [String])?
    /// Names and dates only: no record is looked for, and each file goes in with its dates and size instead.
    let namesOnly: Bool
    let createdAt: @Sendable (FilerFileRow) -> Date?

    init(store: FilerStore, provider: any LuskoAIProvider, providerID: String, model: String, settings: FilerOrganizeSettings = FilerOrganizeSettings(), places: [FilerPlace],
         promptText: String, promptID: String = "", promptN: Int? = nil, rules: [FilerRule] = [], enabledActions: [String] = FilerTemplate.defaultActions, registry: FilerActionRegistry = .standard, readHash: String? = nil,
         tree: (@Sendable (FilerPlace) -> [FilerPlaceFolder]?)? = nil, folderTimeout: TimeInterval = FilerReadSettings.defaultFolderTimeout, exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
         account: String = NSUserName(), home: String = NSHomeDirectory(), now: @escaping @Sendable () -> Date = { Date() },
         namesOnly: Bool = false, createdAt: @escaping @Sendable (FilerFileRow) -> Date? = { FilerFileDates.created(at: $0.path) },
         fit neighbours: (@Sendable (FilerFileRow, FilerRecord?) -> [String])? = nil) {
        self.namesOnly = namesOnly
        self.createdAt = createdAt
        self.stage = neighbours == nil ? "organize" : "fit"
        self.frame = neighbours == nil ? .organize : .fit
        self.neighbours = neighbours
        self.store = store
        self.provider = provider
        self.providerID = providerID
        self.model = model
        self.settings = settings
        self.places = places
        self.promptText = promptText
        self.promptID = promptID
        self.promptN = promptN
        self.rules = rules
        self.enabledActions = enabledActions
        self.registry = registry
        self.readHash = readHash
        self.tree = tree ?? { FilerPlaceTree.folders(in: $0, limit: settings.treeFolders, stallAfter: folderTimeout) }
        self.folderTimeout = folderTimeout
        self.exists = exists
        self.account = account
        self.home = home
        self.now = now
    }

    var planHash: String {
        FilerPlanHash.make(promptText: promptText, rules: rules, actions: enabledActions, places: places, provider: providerID, model: model, settings: settings, readHash: readHash ?? "")
    }

    /// Plans `rows` from their stored records. `purpose` is `workbench`, `folder` or `arrival`; `sourceName` and `outputName` are the folder
    /// names that fill `{source}` and `{output}` in the prompt. `existingRun` is a run the caller already made (Workbench makes one before deep
    /// read, so both passes' calls belong to it); nil makes one here. A set whose request would not fit `settings.inputTokens` goes in stages
    /// (design, assign, tidy; §0.9) and saves its rows chunk by chunk, so `resume` on the same `existingRun` carries on where it stopped.
    func run(rows: [FilerFileRow], purpose: String, sourceName: String, outputName: String, sourceLabel: @Sendable (FilerFileRow) -> String = { _ in "the folder being organized" },
             existingRun: Int64? = nil, resume: Bool = false, isCancelled: @Sendable () -> Bool = { false }) async -> FilerPlanResult {
        guard !places.isEmpty else { return .failed(LuskoToolWords.text("No place is set to put files in. Choose an output folder first.")) }
        let started = Date()
        let rendered = FilerRequestFrame.render(promptText, source: sourceName, output: outputName, account: account, home: home)
        var items: [FilerOrganizeItem] = []
        var settled: [Int64: FilerPlanRow] = [:]
        for row in rows {
            let forHash = FilerExtractor.hash(size: row.size, modified: row.modified)
            let record = namesOnly ? nil : readHash.map { store.record(fileKey: row.fileKey, forHash: forHash, readHash: $0) } ?? store.latestRecord(fileKey: row.fileKey)
            var item = FilerOrganizeItem(fileID: row.id, name: row.name, path: row.path, fileKey: row.fileKey, forHash: forHash, source: sourceLabel(row), record: record)
            item.neighbours = neighbours?(row, record) ?? []
            if namesOnly { item.dates = FilerFileDates(created: createdAt(row), modified: Date(timeIntervalSince1970: row.modified), size: row.size) }
            // A file that has not been read has nothing to organize it by: it waits, and is not sent. A names-and-dates run never reads, so it goes in with its dates instead.
            if item.record == nil && !namesOnly { settled[row.id] = FilerOrganizeParse.problemRow(item, LuskoToolWords.text("This file has not been read yet."), settings: settings) } else { items.append(item) }
        }
        var trees: [(place: FilerPlace, folders: [FilerPlaceFolder])] = []
        for place in places {
            guard let folders = tree(place) else { return .failed(FilerDiscovery.stallWords(path: place.path, seconds: folderTimeout)) }
            trees.append((place, folders))
        }
        // A resumed run keeps what its finished chunks already decided.
        if resume, let existingRun {
            let wanted = Set(rows.map(\.id))
            for row in store.planRows(runID: existingRun) where wanted.contains(row.fileID) { settled[row.fileID] = row }
            items = items.filter { settled[$0.fileID] == nil }
        }
        // The size check comes before any request or any stored run. Two sizes: the request with no files (the prompt, rules and places alone), and with all of them.
        let kinds = registry.enabled(enabledActions)
        let overhead = FilerOrganizePrompt.estimatedTokens(settings: settings, FilerRequestFrame.system(for: .organize, nonce: String(repeating: "0", count: 32), webTools: settings.webTools, kinds: kinds))
            + FilerOrganizePrompt.estimatedTokens(settings: settings, FilerCallRecorder.text(FilerOrganizePrompt.schema(kinds: kinds)))
        let zero = String(repeating: "0", count: 32)
        let bare = FilerOrganizePrompt.estimatedTokens(settings: settings, FilerOrganizePrompt.user(items: [], promptText: rendered, rules: rules.filter(\.on), places: trees, chosenSoFar: [], nonce: zero, today: now(), account: account, home: home, registry: registry))
        // The window is the provider's (its `contextTokens`, or the default for its kind): a request must hold its input and its reply inside it.
        let window = FilerRequestBudget.window(of: provider.info)
        let room = FilerRequestBudget.inputLimit(files: 1, window: window, settings: settings)
        if bare + overhead >= room { return .tooLarge(estimatedTokens: bare + overhead, limit: room) }
        let probe = FilerOrganizePrompt.user(items: items, promptText: rendered, rules: rules.filter(\.on), places: trees, chosenSoFar: [], nonce: zero, today: now(), account: account, home: home, registry: registry)
        let staged = FilerOrganizePrompt.estimatedTokens(settings: settings, probe) + overhead > FilerRequestBudget.inputLimit(files: items.count, window: window, settings: settings)

        let runID: Int64
        do {
            if let existingRun {
                runID = existingRun
                if resume { store.reopenPlanRun(id: runID) }
            } else {
                runID = try store.createPlanRun(purpose: purpose, promptID: promptID, promptN: promptN, planHash: planHash, snapshot: snapshotJSON(), fileCount: rows.count,
                                                provider: providerID, model: model, now: now().timeIntervalSince1970)
            }
        } catch { return .failed(LuskoToolWords.text("The plan could not be stored.")) }

        var tally = FilerStageTally()
        var notes = FilerPlanNotes()
        var failure: String?
        var cancelled = false
        let ruleIDs = Set(rules.filter(\.on).map(\.id))
        if staged {
            let outcome = await stagedPass(items: items, settled: &settled, trees: trees, rendered: rendered, runID: runID, overhead: overhead, window: window, tally: &tally, isCancelled: isCancelled)
            notes = outcome.notes
            failure = outcome.failure
            cancelled = outcome.cancelled
        } else {
            var waiting = items
            var attempt = 0
            while !waiting.isEmpty, attempt < max(1, settings.asks), failure == nil {
                if isCancelled() { cancelled = true; failure = LuskoToolWords.text("Stopped."); break }
                attempt += 1
                let chosen = Self.chosenFolders(settled)
                let request = FilerOrganizePrompt.request(items: waiting, promptText: rendered, rules: rules.filter(\.on), places: trees, chosenSoFar: attempt > 1 ? chosen : [],
                                                          settings: sentSettings, runID: runID, today: now(), account: account, home: home, registry: registry, enabledActions: enabledActions,
                                                          stage: stage, frame: frame, maxOutputTokens: FilerRequestBudget.outputTokens(files: waiting.count, settings: settings), contextTokens: window)
                let response: LuskoAIResponse
                do { response = try await provider.complete(request) } catch let error as LuskoAIError {
                    failure = FilerPlanReason.words(for: error, stage: "organize"); break
                } catch { failure = LuskoToolWords.text("The provider did not answer."); break }
                tally.add(response)
                let parsed = FilerOrganizeParse.rows(response.json, asked: waiting, places: places, ruleIDs: ruleIDs, enabledActions: Set(enabledActions), settings: settings, registry: registry)
                let found = FilerOrganizeParse.notes(response.json, settings: settings)
                if attempt == 1 { notes = found } else { notes.merge(found) }
                for item in waiting { if let row = parsed[item.id] { settled[item.fileID] = row } }
                waiting = waiting.filter { parsed[$0.id] == nil }
            }
            if failure == nil { for item in waiting { settled[item.fileID] = FilerOrganizeParse.problemRow(item, LuskoToolWords.text("Filer's answer left this file out."), settings: settings) } }
        }
        if let failure {
            // Rows a staged run already saved stay saved: running it again with `resume` continues from them.
            store.finishPlanRun(id: runID, state: cancelled ? "stopped" : "failed", notes: notes, tree: [], tokensIn: tally.input, tokensOut: tally.output, tokensCached: tally.cached,
                                elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            return .failed(failure)
        }
        // A file still missing after every ask gets a row that says so. It is never guessed. (The staged pass has done this already.)
        var ordered = rows.compactMap { settled[$0.id] }
        if staged, settings.tidyFolders, !isCancelled() {
            let tidied = await tidyPass(rows: ordered, trees: trees, rendered: rendered, runID: runID, window: window, tally: &tally)
            ordered = tidied
        }
        settle(&ordered)
        do { try store.savePlanRows(runID: runID, ordered) } catch {
            store.finishPlanRun(id: runID, state: "failed", notes: notes, tree: [], tokensIn: tally.input, tokensOut: tally.output, tokensCached: tally.cached, elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            return .failed(LuskoToolWords.text("The plan could not be stored."))
        }
        store.setMeta("plandesign:\(runID)", nil)
        store.finishPlanRun(id: runID, state: "done", notes: notes, tree: Self.tree(of: ordered), tokensIn: tally.input, tokensOut: tally.output, tokensCached: tally.cached,
                            elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
        return .planned(runID: runID, rows: ordered, notes: notes)
    }

    /// The folders already chosen for rows that can go, as `place/folder`, sorted.
    static func chosenFolders(_ settled: [Int64: FilerPlanRow]) -> [String] {
        Array(Set(settled.values.compactMap { $0.problem == nil && $0.doing == .place ? "\($0.placeKey)/\($0.folder)" : nil })).sorted()
    }

    static var sameNameWords: String { LuskoToolWords.text("Another file in this plan has this name in this folder.") }
    static var takenWords: String { LuskoToolWords.text("A file with this name is already in that folder.") }

    /// Nothing overwrites: a destination already taken by an earlier row in this plan, or by something on disk, makes that row a problem row.
    /// Names compare without regard to case, as on a default macOS volume. Also marks the rows whose folder does not exist yet, and ticks every row that can go.
    func settle(_ rows: inout [FilerPlanRow]) {
        var taken = Set<String>()
        for index in rows.indices {
            // A note alone files nothing, so it has no name to collide: it can go.
            if rows[index].noteOnly { rows[index].ticked = true; continue }
            guard rows[index].doing == .place, rows[index].problem == nil, let destination = rows[index].destination, let directory = rows[index].directory else { continue }
            let key = destination.lowercased()
            if taken.contains(key) {
                rows[index].doing = .hold
                rows[index].problem = Self.sameNameWords
                rows[index].directory = nil; rows[index].destination = nil
                continue
            }
            if destination != rows[index].fromPath, exists(destination) {
                rows[index].doing = .hold
                rows[index].problem = Self.takenWords
                rows[index].directory = nil; rows[index].destination = nil
                continue
            }
            taken.insert(key)
            rows[index].newFolder = !exists(directory)
            rows[index].ticked = true
        }
    }

    static func tree(of rows: [FilerPlanRow]) -> [FilerPlanTreeEntry] {
        var counts: [String: FilerPlanTreeEntry] = [:]
        for row in rows where row.doing == .place && row.problem == nil && row.destination != nil {
            let key = row.placeKey + "\u{1}" + row.folder
            counts[key, default: FilerPlanTreeEntry(place: row.placeKey, folder: row.folder, files: 0)].files += 1
        }
        return counts.values.sorted { ($0.place, $0.folder) < ($1.place, $1.folder) }
    }

    func snapshotJSON() -> String {
        let value: LuskoJSONValue = .object(["prompt": .string(promptText), "provider": .string(providerID), "model": .string(model), "actions": .array(enabledActions.map { .string($0) }),
                                             "places": .array(places.map { .string($0.key + "=" + $0.label) }), "rules": .array(rules.filter(\.on).map { .string($0.id) }),
                                             "inputTokens": .int(settings.inputTokens), "outputTokens": .int(settings.outputTokens), "webTools": .bool(settings.webTools)])
        return FilerCallRecorder.text(value)
    }
}

/// `mapping.txt`, written by Swift from the rows of a run (docs/lusko/WPN-FILER-REBUILD.md §0.4): the summary, the items worth attention, the
/// layout and the details. It is text for the person to read; the AI never writes a file.
enum FilerMappingText {
    static func render(rows: [FilerPlanRow], notes: FilerPlanNotes, placeNames: [String: String]) -> String {
        var out: [String] = ["SUMMARY", notes.summary.isEmpty ? "(no summary)" : notes.summary, ""]
        out += ["ITEMS WORTH ATTENTION"]
        out += notes.attention.isEmpty ? ["(none)"] : notes.attention.map { "- \($0)" }
        out += ["", "FOLDER LAYOUT"]
        let tree = FilerPlanRunner.tree(of: rows)
        out += tree.isEmpty ? ["(nothing placed)"] : tree.map { "\(placeNames[$0.place] ?? $0.place)/\($0.folder.isEmpty ? "" : $0.folder + "/") (\($0.files) files)" }
        out += ["", "DETAILS"]
        for row in rows.sorted(by: { $0.originalName.localizedStandardCompare($1.originalName) == .orderedAscending }) {
            if let problem = row.problem { out.append("\(row.originalName) -> WAITS: \(problem)"); continue }
            switch row.doing {
            case .place where row.destination == nil && row.noteAction != nil:
                out.append("\(row.originalName) -> stays; a note in the sync server" + (row.why.isEmpty ? "" : ": \(row.why)"))
            case .place:
                out.append("\(row.originalName) -> \(placeNames[row.placeKey] ?? row.placeKey)/\(row.folder.isEmpty ? "" : row.folder + "/")\(row.name)")
                if !row.summary.isEmpty { out.append("    is: \(row.summary.replacingOccurrences(of: "\n", with: " "))") }
                if !row.why.isEmpty { out.append("    why: \(row.why)") }
            case .hold: out.append("\(row.originalName) -> WAITS for you" + (row.why.isEmpty ? "" : ": \(row.why)"))
            case .noHome: out.append("\(row.originalName) -> has no home" + (row.why.isEmpty ? "" : ": \(row.why)"))
            }
        }
        return out.joined(separator: "\n") + "\n"
    }
}
