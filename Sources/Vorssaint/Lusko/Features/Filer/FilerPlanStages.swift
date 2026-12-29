// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Large sets (docs/lusko/WPN-FILER-REBUILD.md §0.9 "Large sets"). TEST-LINKED: Foundation and the AI client.
//
// A set whose records fit `FilerOrganizeSettings.inputTokens` is one request. A larger one goes in three stages, and each request is sized to the setting:
//
//   design   a short digest of every file, in requests that fit, asking only for the folders the tree needs
//   assign   full records in chunks that fit, with the tree so far; a chunk's rows are saved when it ends, so a stopped run resumes without repeating it
//   tidy     every folder with its count, asking which are the same thing; Swift applies a merge to the rows
//
// Nothing here moves anything. The merge is applied to plan ROWS, through the same relative-path check a reply goes through, and a merge that would put two
// files on one name is skipped, never forced.

import Foundation

/// Tokens and requests a staged run used, added up for the run's row.
struct FilerStageTally: Equatable, Sendable {
    var input = 0
    var output = 0
    var cached = 0
    var requests = 0

    mutating func add(_ response: LuskoAIResponse) {
        requests += 1
        input += response.usage?.inputTokens ?? 0
        output += response.usage?.outputTokens ?? 0
        cached += response.usage?.cachedInputTokens ?? 0
    }
}

extension FilerPlanNotes {
    /// A later reply's notes join the earlier ones: its summary after theirs, and each new item worth attention once.
    mutating func merge(_ other: FilerPlanNotes) {
        for line in other.attention where !attention.contains(line) { attention.append(line) }
        if summary.isEmpty { summary = other.summary } else if !other.summary.isEmpty, other.summary != summary { summary += " " + other.summary }
    }
}

/// A folder the design stage asked for.
struct FilerDesignedFolder: Codable, Equatable, Sendable {
    var place: String
    var folder: String
    var about: String
}

/// Two folders the tidy stage says are one.
struct FilerFolderMerge: Equatable, Sendable {
    var place: String
    var from: String
    var to: String
}

enum FilerStageParse {
    static func designSchema() -> LuskoJSONValue {
        let text = LuskoAISchema.string()
        let item: LuskoJSONValue = .object(["type": "object", "properties": .object(["place": text, "folder": text, "about": text]), "required": .array([.string("place"), .string("folder")])])
        return .object(["type": "object", "properties": .object(["folders": LuskoAISchema.array(of: item)]), "required": .array([.string("folders")])])
    }

    static func tidySchema() -> LuskoJSONValue {
        let text = LuskoAISchema.string()
        let item: LuskoJSONValue = .object(["type": "object", "properties": .object(["place": text, "from": text, "to": text]), "required": .array([.string("place"), .string("from"), .string("to")])])
        return .object(["type": "object", "properties": .object(["merge": LuskoAISchema.array(of: item)]), "required": .array([.string("merge")])])
    }

    /// The folders a design reply names. A folder that is not in a known place, or whose path fails the relative-path check, is dropped; the others stay.
    static func design(_ json: LuskoJSONValue?, places: [FilerPlace]) -> [FilerDesignedFolder] {
        guard let entries = json?.objectValue?["folders"]?.arrayValue else { return [] }
        var out: [FilerDesignedFolder] = []
        var seen = Set<String>()
        for entry in entries {
            guard let object = entry.objectValue, let named = object["place"]?.stringValue, let place = FilerPlace.key(for: named, in: places), let folder = object["folder"]?.stringValue else { continue }
            guard case .success(let parts) = FilerRelativePath.components(of: folder), !parts.isEmpty else { continue }
            let joined = parts.joined(separator: "/")
            guard seen.insert(place + "\u{1}" + joined.lowercased()).inserted else { continue }
            out.append(FilerDesignedFolder(place: place, folder: joined, about: FilerDeepReadPrompt.cleanText(object["about"]?.stringValue ?? "", limit: 400)))
        }
        return out
    }

    /// The merges a tidy reply names, for folders the plan really uses. Anything else is dropped unread.
    static func merges(_ json: LuskoJSONValue?, places: [FilerPlace], known: Set<String>) -> [FilerFolderMerge] {
        guard let entries = json?.objectValue?["merge"]?.arrayValue else { return [] }
        var out: [FilerFolderMerge] = []
        for entry in entries {
            guard let object = entry.objectValue, let named = object["place"]?.stringValue, let place = FilerPlace.key(for: named, in: places),
                  let from = object["from"]?.stringValue, let to = object["to"]?.stringValue,
                  case .success(let fromParts) = FilerRelativePath.components(of: from), case .success(let toParts) = FilerRelativePath.components(of: to),
                  !fromParts.isEmpty, fromParts != toParts, known.contains(place + "\u{1}" + fromParts.joined(separator: "/").lowercased()) else { continue }
            out.append(FilerFolderMerge(place: place, from: fromParts.joined(separator: "/"), to: toParts.joined(separator: "/")))
        }
        return out
    }
}

enum FilerTidy {
    /// Applies merges to plan rows. A row moves into `to` (and a folder under `from` keeps its own tail). A merge that would put a file on a name another row
    /// already has, or whose result fails the path check, is skipped whole.
    static func apply(_ merges: [FilerFolderMerge], to input: [FilerPlanRow], places: [FilerPlace]) -> (rows: [FilerPlanRow], applied: [FilerFolderMerge]) {
        var rows = input
        var applied: [FilerFolderMerge] = []
        for merge in merges {
            guard let place = places.first(where: { $0.key == merge.place }) else { continue }
            let from = merge.from.lowercased()
            let moving = rows.indices.filter { index in
                let row = rows[index]
                guard row.doing == .place, row.problem == nil, row.placeKey == merge.place else { return false }
                let folder = row.folder.lowercased()
                return folder == from || folder.hasPrefix(from + "/")
            }
            guard !moving.isEmpty else { continue }
            let movingSet = Set(moving)
            var occupied = Set(rows.indices.filter { !movingSet.contains($0) }.compactMap { rows[$0].destination?.lowercased() })
            var updates: [(index: Int, folder: String, directory: String, destination: String)] = []
            var ok = true
            for index in moving {
                let row = rows[index]
                let tail = String(row.folder.dropFirst(merge.from.count))
                let folder = merge.to + tail
                guard case .success(let parts) = FilerRelativePath.components(of: folder),
                      case .success(let found) = FilerRelativePath.destination(place: place, folder: parts, name: row.name),
                      occupied.insert(found.path.lowercased()).inserted else { ok = false; break }
                updates.append((index, parts.joined(separator: "/"), found.directory, found.path))
            }
            guard ok else { continue }
            for update in updates {
                rows[update.index].folder = update.folder
                rows[update.index].directory = update.directory
                rows[update.index].destination = update.destination
                if let at = rows[update.index].planned.firstIndex(where: { $0.kind == FilerFileAction.id }) { rows[update.index].planned[at].values["folder"] = update.folder }
            }
            applied.append(merge)
        }
        return (rows, applied)
    }
}

/// Why an organize pass stopped on a provider error, in plain words that name the reply that failed. A reply that could not be used says what was
/// wrong with it: cut off at the output limit, no JSON at all, or a shape the schema does not allow (the path and the property names only, never
/// the text of the reply). Any other error keeps the shared wording.
enum FilerPlanReason {
    static func words(for error: LuskoAIError, stage: String) -> String {
        let reply = stage == "design" ? LuskoToolWords.text("the folder design reply") : LuskoToolWords.text("the organize reply")
        // The server refused a request as too long for its window: the request, not the reply, is what ran over.
        if case .http(_, let body) = error, Self.refusedForLength(body) {
            return LuskoToolWords.text("the request was larger than the model's context window, so the server refused it. Lower the batch size or set the provider's context window to the one the server runs")
        }
        guard case .badOutput(let detail) = error else { return FilerReadStatus.plainReason(for: error) }
        if detail.contains("filled the model's context window") {
            return String(format: LuskoToolWords.text("%@ ran into the model's context window before it finished, so it could not be used. Set the provider's context window to the one the server runs"), "\(reply)")
        }
        if detail.contains("was cut off at its output limit") { return String(format: LuskoToolWords.text("%@ was cut off at its output limit, so it could not be used"), "\(reply)") }
        if detail.contains("the reply contained no JSON object") { return String(format: LuskoToolWords.text("%@ had no JSON in it, so it could not be used"), "\(reply)") }
        if detail.contains(" must be ") || detail.contains(" is missing \"") || detail.contains(" has an unexpected \"") {
            return String(format: LuskoToolWords.text("%@ did not match the expected shape: %@"), "\(reply)", "\(detail)")
        }
        return String(format: LuskoToolWords.text("%@ could not be used"), "\(reply)")
    }
}

/// What one organize request may hold, given the model's context window (prompt and reply together). The reply a request may make grows with its files
/// (`outputBase` plus `outputPerFile` each, never over `outputTokens`), so a big batch cannot run on into a window it has no room in. The input is what is
/// left of the window after that reply and a reserve, never over `inputTokens`.
enum FilerRequestBudget {
    /// The window a provider is assumed to have when it does not say (no declared window, a test fake): a private server's default.
    static func window(of info: LuskoAIProviderInfo) -> Int { info.contextTokens ?? (info.isLocal ? LuskoAIContextDefaults.privateServer : LuskoAIContextDefaults.hosted) }

    /// The reply limit of a request for `files` files.
    static func outputTokens(files: Int, settings: FilerOrganizeSettings) -> Int {
        min(settings.outputTokens, settings.outputBase + settings.outputPerFile * max(0, files))
    }

    /// The reply limit of a design request: it lists folders, so it does not grow with the files in the chunk.
    static func designOutputTokens(settings: FilerOrganizeSettings) -> Int { min(settings.outputTokens, settings.designOutputTokens) }

    /// The most input tokens a request for `files` files may hold in a window of `window` tokens.
    static func inputLimit(files: Int, window: Int, settings: FilerOrganizeSettings) -> Int {
        let room = Int(Double(window) * (1 - max(0, min(settings.contextReserve, 0.9)))) - outputTokens(files: files, settings: settings)
        return max(0, min(settings.inputTokens, room))
    }
}

extension FilerPlanReason {
    /// A server's refusal that a request is too long for its window. The body is read for these words only and never shown.
    static func refusedForLength(_ body: String) -> Bool {
        let words = body.lowercased()
        guard words.contains("context") || words.contains("too long") || words.contains("n_ctx") else { return false }
        return ["length", "too long", "exceed", "window", "maximum", "n_ctx", "too many tokens"].contains { words.contains($0) }
    }
}

/// How many of `costs[start...]` one request takes, at most `cap` (0 is no cap). `limit(n)` is the most input tokens a request of `n` files may hold, and the
/// packing asks it for the count it would reach. Zero when even the first does not fit.
enum FilerStagePack {
    static func count(costs: [Int], from start: Int, base: Int, cap: Int, limit: (Int) -> Int) -> Int {
        var used = base
        var n = 0
        var index = start
        while index < costs.count {
            if cap > 0, n >= cap { break }
            if used + costs[index] > limit(n + 1) { break }
            used += costs[index]
            n += 1
            index += 1
        }
        return n
    }

    /// The same, with one budget for every count.
    static func count(costs: [Int], from start: Int, base: Int, budget: Int, cap: Int) -> Int {
        count(costs: costs, from: start, base: base, cap: cap, limit: { _ in budget })
    }
}

extension FilerPlanRunner {
    struct StageOutcome {
        var notes = FilerPlanNotes()
        var failure: String?
        var cancelled = false
    }

    private static var zeroNonce: String { String(repeating: "0", count: 32) }

    /// The most input tokens a request of `files` files may hold in this window (`FilerRequestBudget`).
    private func inputLimit(_ files: Int, window: Int) -> Int { FilerRequestBudget.inputLimit(files: files, window: window, settings: settings) }

    private func cost(_ item: FilerOrganizeItem) -> Int {
        FilerOrganizePrompt.estimatedTokens(settings: settings, FilerOrganizePrompt.itemLines(item, nonce: Self.zeroNonce, account: account, home: home).joined(separator: "\n")) + 2
    }

    private func baseCost(rendered: String, trees: [(place: FilerPlace, folders: [FilerPlaceFolder])], chosen: [String], overhead: Int) -> Int {
        FilerOrganizePrompt.estimatedTokens(settings: settings, FilerOrganizePrompt.user(items: [], promptText: rendered, rules: rules.filter(\.on), places: trees, chosenSoFar: chosen, nonce: Self.zeroNonce,
                                                                     today: now(), account: account, home: home, registry: registry)) + overhead
    }

    private static func designKey(_ runID: Int64) -> String { "plandesign:\(runID)" }

    private func loadDesign(_ runID: Int64) -> [FilerDesignedFolder] {
        store.meta(Self.designKey(runID)).flatMap { try? JSONDecoder().decode([FilerDesignedFolder].self, from: Data($0.utf8)) } ?? []
    }

    /// Design, then assign. Rows are saved as each assign chunk ends. A provider failure ends the pass with its words; a stop ends it with `cancelled`.
    func stagedPass(items: [FilerOrganizeItem], settled: inout [Int64: FilerPlanRow], trees: [(place: FilerPlace, folders: [FilerPlaceFolder])], rendered: String, runID: Int64, overhead: Int,
                    window: Int, tally: inout FilerStageTally, isCancelled: @Sendable () -> Bool) async -> StageOutcome {
        var outcome = StageOutcome()
        let ruleIDs = Set(rules.filter(\.on).map(\.id))
        let on = rules.filter(\.on)

        // --- design: a digest of every file, in requests that fit
        var designed = loadDesign(runID)
        if designed.isEmpty, !items.isEmpty {
            let digests: [FilerOrganizeItem] = items.map { item in
                var digest = item
                if var record = item.record {
                    record.text = String(record.text.prefix(max(0, settings.digestCharacters)))
                    record.facts = ""
                    record.attention = []
                    record.readNote = ""
                    digest.record = record
                }
                return digest
            }
            let designOverhead = FilerOrganizePrompt.estimatedTokens(settings: settings, FilerRequestFrame.system(for: .design, nonce: Self.zeroNonce, webTools: settings.webTools))
                + FilerOrganizePrompt.estimatedTokens(settings: settings, FilerCallRecorder.text(FilerStageParse.designSchema()))
            let costs = digests.map(cost)
            var start = 0
            while start < digests.count {
                if isCancelled() { outcome.cancelled = true; outcome.failure = LuskoToolWords.text("Stopped."); return outcome }
                let lines = designed.map { "\($0.place)/\($0.folder)" }
                let base = baseCost(rendered: rendered, trees: trees, chosen: lines, overhead: designOverhead)
                var n = FilerStagePack.count(costs: costs, from: start, base: base, cap: settings.chunkFiles, limit: { inputLimit($0, window: window) })
                if n == 0 { start += 1; continue }     // one digest alone outgrows the room: its file is still placed by the assign stage
                n = max(1, n)
                let chunk = Array(digests[start..<(start + n)])
                start += n
                var request = FilerOrganizePrompt.request(items: chunk, promptText: rendered, rules: on, places: trees, chosenSoFar: lines, settings: sentSettings, runID: runID, today: now(),
                                                          account: account, home: home, registry: registry, enabledActions: enabledActions, stage: "design", frame: .design,
                                                          maxOutputTokens: FilerRequestBudget.designOutputTokens(settings: settings), contextTokens: window)
                request.schema = FilerStageParse.designSchema()
                do {
                    let response = try await provider.complete(request)
                    tally.add(response)
                    for folder in FilerStageParse.design(response.json, places: places) where !designed.contains(where: { $0.place == folder.place && $0.folder.lowercased() == folder.folder.lowercased() }) {
                        designed.append(folder)
                    }
                } catch let error as LuskoAIError { outcome.failure = FilerPlanReason.words(for: error, stage: "design"); return outcome } catch { outcome.failure = LuskoToolWords.text("The provider did not answer."); return outcome }
            }
            if let data = try? JSONEncoder().encode(designed) { store.setMeta(Self.designKey(runID), String(decoding: data, as: UTF8.self)) }
        }

        // --- assign: full records, in chunks that fit
        var round = items
        var rounds = 0
        while !round.isEmpty, rounds < max(1, settings.asks) {
            rounds += 1
            var unanswered: [FilerOrganizeItem] = []
            let costs = round.map(cost)
            var start = 0
            while start < round.count {
                if isCancelled() { outcome.cancelled = true; outcome.failure = LuskoToolWords.text("Stopped."); return outcome }
                let chosen = Array(Set(designed.map { "\($0.place)/\($0.folder)" } + Self.chosenFolders(settled))).sorted()
                let base = baseCost(rendered: rendered, trees: trees, chosen: chosen, overhead: overhead)
                let n = FilerStagePack.count(costs: costs, from: start, base: base, cap: settings.chunkFiles, limit: { inputLimit($0, window: window) })
                if n == 0 {
                    // The record of this one file is larger than a request has room for. It gets a row that says so; nothing is cut and nothing is guessed.
                    let item = round[start]
                    start += 1
                    let row = FilerOrganizeParse.problemRow(item, String(format: LuskoToolWords.text("This file's record is larger than a request has room for (%@ tokens in a %@-token window), so it was not sent."), "\(inputLimit(1, window: window))", "\(window)"), settings: settings)
                    settled[item.fileID] = row
                    try? store.savePlanRows(runID: runID, [row])
                    continue
                }
                let chunk = Array(round[start..<(start + n)])
                start += n
                let request = FilerOrganizePrompt.request(items: chunk, promptText: rendered, rules: on, places: trees, chosenSoFar: chosen, settings: sentSettings, runID: runID, today: now(),
                                                          account: account, home: home, registry: registry, enabledActions: enabledActions, stage: "assign",
                                                          maxOutputTokens: FilerRequestBudget.outputTokens(files: chunk.count, settings: settings), contextTokens: window)
                let response: LuskoAIResponse
                do { response = try await provider.complete(request) } catch let error as LuskoAIError {
                    outcome.failure = FilerPlanReason.words(for: error, stage: "organize"); return outcome
                } catch { outcome.failure = LuskoToolWords.text("The provider did not answer."); return outcome }
                tally.add(response)
                let parsed = FilerOrganizeParse.rows(response.json, asked: chunk, places: places, ruleIDs: ruleIDs, enabledActions: Set(enabledActions), settings: settings, registry: registry)
                outcome.notes.merge(FilerOrganizeParse.notes(response.json, settings: settings))
                var saved: [FilerPlanRow] = []
                for item in chunk {
                    if let row = parsed[item.id] { settled[item.fileID] = row; saved.append(row) } else { unanswered.append(item) }
                }
                do { try store.savePlanRows(runID: runID, saved) } catch { outcome.failure = LuskoToolWords.text("The plan could not be stored."); return outcome }
            }
            round = unanswered
        }
        // A file still missing after every ask gets a row that says so.
        var last: [FilerPlanRow] = []
        for item in round {
            let row = FilerOrganizeParse.problemRow(item, LuskoToolWords.text("Filer's answer left this file out."), settings: settings)
            settled[item.fileID] = row
            last.append(row)
        }
        if !last.isEmpty { try? store.savePlanRows(runID: runID, last) }
        return outcome
    }

    /// The tidy stage: one request over the folders the plan uses. A reply that cannot be used, or a provider that fails, leaves the rows as they are.
    func tidyPass(rows: [FilerPlanRow], trees: [(place: FilerPlace, folders: [FilerPlaceFolder])], rendered: String, runID: Int64, window: Int, tally: inout FilerStageTally) async -> [FilerPlanRow] {
        let entries = FilerPlanRunner.tree(of: rows).filter { !$0.folder.isEmpty }
        guard entries.count >= 2 else { return rows }
        let planned: [(place: FilerPlace, folders: [FilerPlaceFolder])] = places.map { place in
            (place, entries.filter { $0.place == place.key }.map { FilerPlaceFolder(relative: $0.folder, files: $0.files) })
        }
        var request = FilerOrganizePrompt.request(items: [], promptText: rendered, rules: [], places: planned, settings: sentSettings, runID: runID, today: now(), account: account, home: home,
                                                  registry: registry, enabledActions: enabledActions, stage: "tidy", frame: .tidy, heading: "The folders above are the ones this plan uses. Merge the ones that are the same thing.",
                                                  maxOutputTokens: FilerRequestBudget.outputTokens(files: entries.count, settings: settings), contextTokens: window)
        request.schema = FilerStageParse.tidySchema()
        guard let response = try? await provider.complete(request) else { return rows }
        tally.add(response)
        let known = Set(entries.map { $0.place + "\u{1}" + $0.folder.lowercased() })
        let merges = FilerStageParse.merges(response.json, places: places, known: known)
        let result = FilerTidy.apply(merges, to: rows, places: places)
        return result.rows
    }
}
