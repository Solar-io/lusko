// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Re-check (docs/lusko/WPN-FILER-REBUILD.md Slice 8, §0.13, decision 16). TEST-LINKED: Foundation and the AI client.
//
// The proposals in Inbox were made under some rules, prompt and template. When those change, the open proposals a person has not touched are asked about again, FROM THE
// RECORDS ALREADY MADE: nothing is read again, and the same fit pass new arrivals get (`FilerPlanRunner` in its `fit` stage) is run over them, one request for each folder's
// set. Two scopes:
//
//   stale   every open proposal whose run's plan hash is not today's hash for its folder, and whose name and folder the person has not changed
//   file    one file, on purpose (its description was corrected): hand edits to its name and folder are kept, everything else about the row is decided again
//
// What this file does NOT do: move, rename, trash or open anything (it holds no mover, applier or grant, and a test scan fails by name if that changes); run an Auto folder (a
// re-check never reports to the Auto gate); touch a row the person changed by hand, a skipped file or a row that is no longer open (the write is `replaceOpenProposal`, which
// checks all three under the store's lock); or replace a good proposal with a failure (an answer it could not use leaves the row exactly as it was).

import Foundation

/// What one re-check did, in numbers and in words.
struct FilerRecheckReport: Equatable, Sendable {
    /// Proposals that were asked about again, and what each came to.
    var asked = 0
    var changed = 0
    var same = 0
    /// Proposals left exactly as they were: the answer could not be used, the row changed while the provider was answering, or the file has no record to go on.
    var left = 0
    /// Why it stopped early (no provider, the provider failed, the request would be too large), or nil.
    var stopped: String?

    var words: String {
        if let stopped { return String(format: LuskoToolWords.text("Re-check stopped: %@. Nothing was changed by the part that did not finish. Press Re-check to try again."), "\(stopped)") }
        if asked == 0 && left == 0 { return LuskoToolWords.text("Nothing needed a re-check.") }
        var parts = [String(format: LuskoToolWords.text("Re-checked %@: %@ changed, %@ the same."), "\(FilerBenchLook.plural(asked, "file"))", "\(changed.formatted())", "\(same.formatted())")]
        if left > 0 { parts.append(String(format: LuskoToolWords.text("%@ left as they were."), "\(left.formatted())")) }
        return parts.joined(separator: " ")
    }
}

enum FilerRecheckScope: Equatable, Sendable {
    case stale
    case file(Int64)
}

final class FilerRechecker: @unchecked Sendable {
    /// How long after the last rule edit a re-check starts, so typing a sentence or flicking a switch twice makes one pass and not several. The service reads it.
    static let settleSeconds: TimeInterval = 4
    /// The purpose its runs are stored under.
    static let purpose = "recheck"

    let store: FilerStore
    private let config: @Sendable () -> FilerConfig
    private let folderPaths: @Sendable () -> [String: String]
    private let setupFor: @Sendable (FilerFolder?) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem>
    private let providersFor: @Sendable (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>
    private let pausedFolders: @Sendable () -> [String]
    private let now: @Sendable () -> Date
    private let home: String
    private let account: String
    private let tree: (@Sendable (FilerPlace) -> [FilerPlaceFolder]?)?
    private let exists: @Sendable (String) -> Bool

    init(store: FilerStore, config: @escaping @Sendable () -> FilerConfig, folderPaths: @escaping @Sendable () -> [String: String],
         setup: @escaping @Sendable (FilerFolder?) -> Result<FilerWorkbenchSetup, FilerFolderRunProblem>,
         providers: @escaping @Sendable (FilerWorkbenchSetup) -> Result<FilerWorkbenchProviders, FilerWorkbenchProviderProblem>,
         pausedFolders: @escaping @Sendable () -> [String] = { [] }, now: @escaping @Sendable () -> Date = { Date() }, home: String = NSHomeDirectory(), account: String = NSUserName(),
         tree: (@Sendable (FilerPlace) -> [FilerPlaceFolder]?)? = nil, exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.store = store
        self.config = config
        self.folderPaths = folderPaths
        self.setupFor = setup
        self.providersFor = providers
        self.pausedFolders = pausedFolders
        self.now = now
        self.home = home
        self.account = account
        self.tree = tree
        self.exists = exists
    }

    func run(_ scope: FilerRecheckScope, isCancelled: @escaping @Sendable () -> Bool = { false }) async -> FilerRecheckReport {
        var report = FilerRecheckReport()
        let current = config()
        let folders = folderPaths()
        let paused = Set(pausedFolders())
        var candidates: [FilerRecheckCandidate]
        switch scope {
        case .stale: candidates = store.openProposalsToRecheck()
        case .file(let id): candidates = store.openProposalsToRecheck(fileID: id)
        }
        // A folder that was removed or paused is not asked about; its rows stay as they are.
        var groups: [String: [FilerRecheckCandidate]] = [:]
        var order: [String] = []
        for candidate in candidates {
            let key = candidate.file.origin == "dropped" ? "" : (candidate.file.folderID ?? "")
            if !key.isEmpty, folders[key] == nil || !current.folders.contains(where: { $0.id == key }) || paused.contains(key) { report.left += 1; continue }
            if key.isEmpty, candidate.file.origin != "dropped" { report.left += 1; continue }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(candidate)
        }
        for key in order {
            guard !isCancelled(), let members = groups[key] else { break }
            let folder = key.isEmpty ? nil : current.folders.first { $0.id == key }
            let setup: FilerWorkbenchSetup
            switch setupFor(folder) {
            case .success(let found): setup = found
            case .failure(let why):
                report.left += members.count
                if report.stopped == nil { report.stopped = why.words }
                continue
            }
            let providers: FilerWorkbenchProviders
            switch providersFor(setup) {
            case .success(let found): providers = found
            case .failure(let why):
                report.left += members.count
                report.stopped = why.words
                return report
            }
            let hash = setup.planHash(allRules: current.rules, picturesAllowed: providers.picturesAllowed, home: home, catchAll: current.catchAllKey)
            var wanted = members
            if scope == .stale { wanted = members.filter { !$0.touched && $0.madeUnder != hash } }
            // A file with no record of this version has nothing to go on: it is not asked about, and its row stays.
            var ready: [FilerRecheckCandidate] = []
            for candidate in wanted {
                let forHash = FilerExtractor.hash(size: candidate.file.size, modified: candidate.file.modified)
                if store.latestRecord(fileKey: candidate.file.fileKey)?.forHash == forHash { ready.append(candidate) } else { report.left += 1 }
            }
            if ready.isEmpty { continue }
            if isCancelled() { break }
            if !(await recheck(ready, folderRoot: folder.flatMap { folders[$0.id] }, setup: setup, providers: providers, current: current, hash: hash, scope: scope,
                               report: &report, isCancelled: isCancelled)) { return report }
        }
        return report
    }

    /// One folder's set. Returns false when the whole re-check should stop (the provider cannot answer).
    private func recheck(_ members: [FilerRecheckCandidate], folderRoot: String?, setup: FilerWorkbenchSetup, providers: FilerWorkbenchProviders, current: FilerConfig,
                         hash: String, scope: FilerRecheckScope, report: inout FilerRecheckReport, isCancelled: @escaping @Sendable () -> Bool) async -> Bool {
        let started = Date()
        let rows = members.map(\.file)
        let runID: Int64
        do {
            runID = try store.createPlanRun(purpose: Self.purpose, templateID: setup.templateID, promptID: setup.promptID, promptN: setup.promptVersion, planHash: hash, snapshot: setup.snapshot,
                                            fileCount: rows.count, provider: setup.providerID, model: setup.organizeModel, now: now().timeIntervalSince1970)
        } catch { report.left += members.count; report.stopped = LuskoToolWords.text("the re-check could not be stored"); return false }
        let folders = folderPaths()
        let sourceName = folderRoot.map { FilerFolderPolicy.displayName(for: $0) } ?? FilerWorkbenchCopy.droppedOnFiler
        let label: @Sendable (FilerFileRow) -> String = { row in
            if let folderID = row.folderID, let root = folders[folderID] { return FilerWorkbench.sourceLabel(path: row.path, root: root, rootName: FilerFolderPolicy.displayName(for: root)) }
            return FilerWorkbenchCopy.droppedOnFiler
        }
        let filedUnder = setup.allPlaces(home: home).map(\.path)
        let neighbourCount = max(0, setup.organize.neighbours)
        let library = store
        let runner = FilerPlanRunner(store: library, provider: providers.organize, providerID: setup.providerID, model: setup.organizeModel, settings: setup.organize, places: setup.allPlaces(home: home),
                                     promptText: setup.organizing, promptID: setup.promptID, promptN: setup.promptVersion, rules: setup.rules(from: current.rules), enabledActions: setup.actions,
                                     readHash: nil, tree: tree, folderTimeout: current.read.folderTimeout, exists: exists, account: account, home: home, now: now,
                                     fit: { row, record in
                                         let text = row.name + " " + (record?.text.prefix(300).description ?? "")
                                         return library.filedNeighbours(text: text, underPaths: filedUnder, limit: neighbourCount).map { neighbour in
                                             let place = filedUnder.first { neighbour.path.hasPrefix($0 + "/") } ?? ""
                                             return String(neighbour.path.dropFirst(place.count + 1))
                                         }
                                     })
        let result = await runner.run(rows: rows, purpose: Self.purpose, sourceName: sourceName, outputName: setup.outputName, sourceLabel: label, existingRun: runID, isCancelled: isCancelled)
        switch result {
        case .planned(let id, let planned, _):
            let byFile = Dictionary(members.map { ($0.file.id, $0) }, uniquingKeysWith: { first, _ in first })
            for row in planned {
                guard let member = byFile[row.fileID] else { continue }
                // An answer that could not be used does not replace a proposal that could.
                if row.problem != nil { report.left += 1; continue }
                let before = store.proposal(id: member.proposalID)
                let input = FilerArrivalProposal.input(row: row, file: member.file, setup: setup, runID: id, home: home)
                guard store.replaceOpenProposal(input, expecting: member.proposalID, leavingHandEdits: scope == .stale, now: now().timeIntervalSince1970) else { report.left += 1; continue }
                report.asked += 1
                if let before, Self.sameProposal(before, input) { report.same += 1 } else { report.changed += 1 }
            }
            // Rows the reply left out are in `planned` as problem rows, so every file asked about has been counted once.
            return true
        case .tooLarge(let estimate, let limit):
            store.finishPlanRun(id: runID, state: "failed", notes: FilerPlanNotes(), tree: [], tokensIn: 0, tokensOut: 0, tokensCached: 0, elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            report.left += members.count
            report.stopped = String(format: LuskoToolWords.text("the prompt alone is about %@ tokens and the input setting is %@"), "\(estimate)", "\(limit)")
            return false
        case .failed(let why):
            store.finishPlanRun(id: runID, state: isCancelled() ? "stopped" : "failed", notes: FilerPlanNotes(), tree: [], tokensIn: 0, tokensOut: 0, tokensCached: 0, elapsed: Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            report.left += members.count
            report.stopped = why
            return false
        }
    }

    /// Whether a new answer says the same about the file as the proposal it would replace: where it goes, what it is called, and whether it waits.
    static func sameProposal(_ old: FilerProposal, _ new: FilerProposalInput) -> Bool {
        old.bucket == new.bucket && old.destPlace == (new.destPlace ?? "") && old.destRel == (new.destRel ?? "") && old.newName == new.newName
    }
}
