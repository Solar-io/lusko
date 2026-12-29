// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// What the screens' buttons do (docs/lusko/WPN-FILER-REBUILD.md Slice 5 and Slice 6). APP-ONLY.
//
// This is where a person's click becomes a grant: Approve in Inbox, Apply in Preview and Redo in History each make a `PersonApproval` here, and nowhere else. A folder's Auto switch
// makes its grants one file at a time through `FilerAutoGate`, which looks at what Swift worked out and never at what a reply says of itself. The work runs off the main thread; what
// comes back is words for the status line and a refreshed page. Nothing here decides where a file goes: the rows and proposals were checked when they were made, and the mover
// checks them again.

import AppKit
import Foundation

/// What the Auto sheet shows before a folder's switch goes on.
struct FilerAutoSummary: Equatable {
    var folderName: String
    var templateName: String
    var promptVersion: Int?
    var placeNames: [String]
    var perHour: Int
    var mode: String
    /// Whether this template may make synced notes, and whether it makes them without asking (`organize.autoNotes`).
    var makesNotes = false
    var autoNotes = false
    /// Why the switch cannot go on, in words, or nil.
    var refusal: String?
}

@MainActor
extension FilerService {
    // MARK: places and settings

    private struct Target {
        var places: [FilerPlace]
        var op: FilerOp
        var mapping: Bool
        var shaLimit: Int64
        var sourceName: String
    }

    /// The places, mode, mapping and hash limit of the template a folder runs (a drop takes the first template there is).
    private func target(folderID: String?) -> Target {
        let folder = folderID.flatMap { id in config.folders.first { $0.id == id } }
        let stand = folder ?? FilerFolder(id: "", path: "")
        let template = FilerTemplatePolicy.template(for: stand, in: config)
        let places = (template?.places ?? []).map { FilerPlace(key: $0.id, path: FilerDiscovery.realPath(LuskoRulePaths.expand($0.path))) }
        return Target(places: places, op: template?.apply == "move" ? .move : .copy, mapping: template?.mapping ?? true, shaLimit: template?.read.hashLimitBytes ?? 2_147_483_648,
                      sourceName: folder.map { FilerFolderPolicy.displayName(for: $0.path) } ?? FilerWorkbenchCopy.droppedOnFiler)
    }

    private static func plural(_ count: Int, _ word: String) -> String { FilerBenchLook.plural(count, word) }

    // MARK: running a batch

    /// Applies the pairs off the main thread and calls back with the result. synced notes (Slice 5A) are made FIRST, into the same run: a file whose note could not be made does not
    /// move, and says why, so nothing is half done without a word. A note alone has no pair and is reported in `notes`.
    private func runApply(_ pairs: [(FilerApplyItem, FilerGrant)], notes job: FilerNoteJob? = nil, title: String, source: String, kind: String, mapping: FilerMappingJob?,
                          completion: @escaping (FilerApplyResult, [FilerNoteOutcome]) -> Void) {
        guard let store else { return }
        applyBusy = true
        let settings = config.sync ?? FilerSyncSettings()
        let connector = Self.syncConnector(config: config)
        Task.detached(priority: .userInitiated) {
            var pairs = pairs
            var outcomes: [FilerNoteOutcome] = []
            var run: Int64?
            if let job {
                let chosen = FilerNoteDrafting.selected(drafts: job.drafts, approved: job.approved)
                outcomes = chosen.waits
                if !chosen.ready.isEmpty {
                    run = try? store.createRun(kind: kind, title: title, source: source)
                    outcomes += await FilerNoteApplier(store: store, connector: connector, settings: settings).apply(chosen.ready, grant: job.grant, title: title, source: source, kind: kind, runID: run)
                }
                // A file whose note was not made waits with it. A file the note's own rules held back goes on as it was planned.
                let blocked = FilerNoteDrafting.blocked(by: outcomes)
                pairs = pairs.filter { !blocked.contains($0.0.request.fileID) }
            }
            var result = pairs.isEmpty ? FilerApplyResult(runID: run ?? 0) : FilerApplier(store: store).applyEach(pairs, title: title, source: source, kind: kind, mapping: mapping, existingRun: run)
            if let run, pairs.isEmpty { store.finishRun(id: run) }
            if let line = FilerLog.apply(result) { LuskoAppLog.shared.add("filer", "\(kind): \(line)") }
            let unmade = outcomes.filter { !$0.exists }.count
            if unmade > 0 { LuskoAppLog.shared.add("filer", "\(unmade) note(s) could not be made in the sync server.") }
            for outcome in outcomes where !outcome.exists { for id in outcome.fileIDs { result.refused[id] = outcome.words } }
            let finished = result, told = outcomes
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.applyBusy = false
                completion(finished, told)
                self.afterApply()
            }
        }
    }

    /// "Made 1 note in the sync server." and why another was not, for the status line.
    private func words(_ notes: [FilerNoteOutcome]) -> String {
        var parts: [String] = []
        let made = notes.filter(\.exists)
        if !made.isEmpty { parts.append(String(format: LuskoToolWords.text("Made %@ in the sync server."), "\(Self.plural(made.count, "note"))")) }
        for note in notes where note.kind == .madeIncomplete || !note.exists { parts.append(note.words) }
        return parts.joined(separator: " ")
    }

    private func afterApply() {
        proposalsChanged()
        history?.reload()
        if let run = preview?.run?.id { preview?.show(run) }
        revision &+= 1
    }

    /// "Moved 3 files. 1 did not move: …" for the status line.
    private func words(_ result: FilerApplyResult, verb: String) -> String {
        var parts: [String] = []
        if !result.moved.isEmpty { parts.append(String(format: LuskoToolWords.text("%@ %@."), "\(verb)", "\(Self.plural(result.moved.count, "file"))")) }
        let others = result.refused.merging(result.failed) { first, _ in first }
        if let reason = others.values.first {
            parts.append(String(format: LuskoToolWords.text("%@ did not move: %@"), "\(Self.plural(others.count, "file"))", "\(reason)") + (others.count > 1 ? LuskoToolWords.text(" (and the rest, in History)") : ""))
        }
        if result.stoppedEarly, result.notAttempted > 0 { parts.append(String(format: LuskoToolWords.text("The run stopped; %@ not tried."), "\(Self.plural(result.notAttempted, "file"))")) }
        return parts.isEmpty ? LuskoToolWords.text("Nothing moved.") : parts.joined(separator: " ")
    }

    // MARK: Inbox

    /// Approve: the rows a person chose are moved or copied to exactly the place shown. A row that cannot be carried out says why on its own row.
    func approve(proposalIDs ids: [Int64]) {
        guard let store, !applyBusy else { return }
        actionNotice = nil
        let approval = FilerGrant.person(FilerPersonCommands.approval(what: String(format: LuskoToolWords.text("Approved %@"), "\(Self.plural(ids.count, "file"))")))
        var pairs: [(FilerApplyItem, FilerGrant)] = []
        var byFile: [Int64: Int64] = [:]
        var firstTarget: Target?
        // synced notes (Slice 5A): the drafts of the runs these proposals came from, and the files a note covers.
        var drafts: [FilerNoteDraft] = []
        var noted = Set<Int64>()
        var noteOnly = Set<Int64>()
        for id in ids {
            guard let proposal = store.proposal(id: id), proposal.state == "open", let file = store.row(id: proposal.fileID) else { continue }
            let t = target(folderID: file.folderID)
            if firstTarget == nil { firstTarget = t }
            if FilerProposalActions.decode(proposal.actions).planned.contains(where: { $0.kind == FilerSyncNoteAction.id }) {
                noted.insert(file.id)
                byFile[file.id] = proposal.id
                if let run = proposal.runID { for draft in store.noteDrafts(runID: run) where draft.fileIDs.contains(file.id) && !drafts.contains(where: { $0.id == draft.id }) { drafts.append(draft) } }
                if (proposal.destDir ?? "").isEmpty { noteOnly.insert(file.id); continue }
            }
            switch FilerApplyBuilder.item(proposal: proposal, file: file, places: t.places, op: t.op, store: store, shaLimit: t.shaLimit) {
            case .success(let item): pairs.append((item, approval)); byFile[file.id] = proposal.id
            case .failure(let why): store.setProposalProblem(id: id, words: why.text)
            }
        }
        guard !pairs.isEmpty || !noteOnly.isEmpty else { proposalsChanged(); actionNotice = LuskoToolWords.text("Nothing to approve."); return }
        // A list of what was done goes with a batch, never with a single file.
        var mapping: FilerMappingJob?
        if pairs.count > 1, firstTarget?.mapping == true, let place = pairs.first?.0.request.placePath {
            mapping = FilerMappingJob(placeKey: "", placePath: place, notes: FilerPlanNotes(), reasons: [:])
        }
        let source = firstTarget?.sourceName ?? LuskoToolWords.text("Filer")
        let job = noted.isEmpty ? nil : FilerNoteJob(drafts: drafts, approved: noted, grant: approval)
        runApply(pairs, notes: job, title: String(format: LuskoToolWords.text("Approved %@ from %@"), "\(Self.plural(max(pairs.count, noted.count), "file"))", "\(source)"), source: "inbox", kind: "approved", mapping: mapping) { [weak self] result, notes in
            guard let self, let store = self.store else { return }
            if result.runID != 0, noted.isEmpty, result.moved.count != pairs.count { store.setRunTitle(id: result.runID, title: String(format: LuskoToolWords.text("Approved %@ from %@"), "\(Self.plural(result.moved.count, "file"))", "\(source)")) }
            for fileID in result.moved { try? store.closeProposal(fileID: fileID, state: "moved") }
            // A note alone is done when its note exists: the file stays where it was.
            for note in notes where note.exists { for fileID in note.fileIDs where noteOnly.contains(fileID) { try? store.closeProposal(fileID: fileID, state: "moved") } }
            for (fileID, why) in result.refused.merging(result.failed, uniquingKeysWith: { first, _ in first }) { if let proposal = byFile[fileID] { store.setProposalProblem(id: proposal, words: why) } }
            for note in notes where !note.exists { for fileID in note.fileIDs where noteOnly.contains(fileID) { if let proposal = byFile[fileID] { store.setProposalProblem(id: proposal, words: note.words) } } }
            self.actionNotice = ([result.moved.isEmpty && result.refused.isEmpty && result.failed.isEmpty ? "" : self.words(result, verb: firstTarget?.op == .move ? LuskoToolWords.text("Moved") : LuskoToolWords.text("Copied")), self.words(notes)]).filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    /// Skip: the file stays where it is and does not come back, after a rescan or a relaunch, until it is dropped on Filer again.
    func skip(proposalIDs ids: [Int64]) {
        guard let store else { return }
        var count = 0
        for id in ids { if let proposal = store.proposal(id: id), proposal.state == "open" { store.skipFile(id: proposal.fileID); count += 1 } }
        actionNotice = count == 0 ? nil : String(format: count == 1 ? LuskoToolWords.text("Skipped %@. It stays where it is.") : LuskoToolWords.text("Skipped %@. They stay where they are."), Self.plural(count, "file"))
        proposalsChanged()
    }

    // MARK: Preview

    /// Apply: the ticked rows of the plan on screen, to exactly the folders shown. The plan's own places and mode are used, with no provider in the path.
    func applyPreview(runID: Int64, fileIDs: [Int64]) {
        guard let store, !applyBusy else { preview?.applying = false; return }
        guard store.planRun(id: runID) != nil, let setup = FilerWorkbenchSetup.from(snapshot: store.planSnapshot(id: runID) ?? "") else {
            preview?.applying = false
            preview?.applyNote = LuskoToolWords.text("This plan can't be read any more, so nothing was applied.")
            return
        }
        let places = setup.allPlaces()
        let rows = store.planRows(runID: runID)
        let built = FilerApplyBuilder.items(rows: rows, fileIDs: Set(fileIDs), places: places, op: setup.apply == "move" ? .move : .copy, store: store, shaLimit: setup.read.hashLimitBytes)
        for (fileID, why) in built.refused { store.setPlanRowProblem(runID: runID, fileID: fileID, problem: why) }
        let approval = FilerGrant.person(FilerPersonCommands.approval(what: LuskoToolWords.text("Applied a Preview")))
        let pairs = built.items.map { ($0, approval) }
        // synced notes (Slice 5A): the ticked rows that ask for one, with the drafts the plan was shown with.
        let noted = Set(rows.filter { fileIDs.contains($0.fileID) && $0.noteAction != nil && $0.problem == nil }.map(\.fileID))
        let noteJob = noted.isEmpty ? nil : FilerNoteJob(drafts: store.noteDrafts(runID: runID), approved: noted, grant: approval)
        guard !pairs.isEmpty || noteJob != nil, let place = places.first else {
            preview?.applying = false
            preview?.applyNote = LuskoToolWords.text("Nothing could be applied.")
            preview?.show(runID)
            return
        }
        var mapping: FilerMappingJob?
        if setup.mapping {
            mapping = FilerMappingJob(placeKey: place.key, placePath: place.path, notes: store.planRun(id: runID)?.notes ?? FilerPlanNotes(),
                                      reasons: Dictionary(rows.map { ($0.fileID, $0.why) }, uniquingKeysWith: { first, _ in first }))
        }
        let name = setup.sourceName
        let verb = setup.apply == "move" ? LuskoToolWords.text("Moved") : LuskoToolWords.text("Copied")
        runApply(pairs, notes: noteJob, title: String(format: LuskoToolWords.text("Applied %@ from %@"), "\(Self.plural(max(pairs.count, noted.count), "file"))", "\(name)"), source: "preview:\(runID)", kind: "approved", mapping: pairs.isEmpty ? nil : mapping) { [weak self] result, notes in
            guard let self, let store = self.store else { return }
            // The run was named before anything moved; its name must say what really did, so Watched and History agree.
            if result.runID != 0, noted.isEmpty, result.moved.count != pairs.count { store.setRunTitle(id: result.runID, title: String(format: LuskoToolWords.text("Applied %@ from %@"), "\(Self.plural(result.moved.count, "file"))", "\(name)")) }
            for fileID in result.moved {
                store.markPlanRowMoved(runID: runID, fileID: fileID)
                store.setPlanTicks(runID: runID, fileIDs: [fileID], on: false)
                try? store.closeProposal(fileID: fileID, state: "moved")
            }
            // A note alone is done when its note exists.
            for note in notes where note.exists { for fileID in note.fileIDs where rows.first(where: { $0.fileID == fileID })?.noteOnly == true {
                store.markPlanRowMoved(runID: runID, fileID: fileID)
                store.setPlanTicks(runID: runID, fileIDs: [fileID], on: false)
            } }
            for (fileID, why) in result.refused.merging(result.failed, uniquingKeysWith: { first, _ in first }) { store.setPlanRowProblem(runID: runID, fileID: fileID, problem: why) }
            self.preview?.applying = false
            self.preview?.applyNote = ([result.moved.isEmpty && result.refused.isEmpty && result.failed.isEmpty ? "" : self.words(result, verb: verb) + (result.mappingPath.map { String(format: LuskoToolWords.text(" List: %@."), ($0 as NSString).lastPathComponent) } ?? ""), self.words(notes)]).filter { !$0.isEmpty }.joined(separator: " ")
            self.actionNotice = self.preview?.applyNote
        }
    }

    // MARK: History

    func undoRun(_ id: Int64) {
        guard let store, !applyBusy else { history?.finished(problem: LuskoToolWords.text("Another run is still going.")); return }
        applyBusy = true
        let settings = config.sync ?? FilerSyncSettings()
        let connector = Self.syncConnector(config: config)
        Task.detached(priority: .userInitiated) {
            let report = FilerApplier(store: store).undo(runID: id)
            // The notes of the run are archived in the sync server, never deleted.
            let notes = await FilerNoteApplier(store: store, connector: connector, settings: settings).undo(runID: id)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.applyBusy = false
                // A Preview's rows are offered again for the files that came back.
                if let info = store.runInfo(id: id), info.source.hasPrefix("preview:"), let planID = Int64(info.source.dropFirst("preview:".count)) {
                    for file in store.runFiles(runID: id) where file.state == "undone" && file.fileID != 0 { store.markPlanRowMoved(runID: planID, fileID: file.fileID, moved: false) }
                }
                // Each blocked file says why on its own row, so the line under the page only counts. A note stays in the sync server with no row to say so, so its words stand here.
                var text = report.restored == 0 ? (notes.archived == 0 ? LuskoToolWords.text("Nothing was put back.") : "") : String(format: LuskoToolWords.text("Put back %@."), "\(Self.plural(report.restored, "file"))")
                if notes.archived > 0 { text += (text.isEmpty ? "" : " ") + String(format: LuskoToolWords.text("Archived %@ in the sync server."), "\(Self.plural(notes.archived, "note"))") }
                if let first = notes.blocked.first { text += " " + first }
                if !report.blocked.isEmpty || !notes.blocked.isEmpty {
                    LuskoAppLog.shared.add("filer", "Undo: \(report.blocked.count) file(s) and \(notes.blocked.count) note(s) could not be put back.")
                }
                if !report.blocked.isEmpty { text += String(format: LuskoToolWords.text(" %@ could not go back."), "\(Self.plural(report.blocked.count, "file"))") }
                if !report.emptyFolders.isEmpty { text += String(format: LuskoToolWords.text(" %@ left in place."), "\(Self.plural(report.emptyFolders.count, "empty folder"))") }
                self.actionNotice = text
                self.history?.finished(problem: notes.blocked.first, blocked: Dictionary(report.blocked.map { ($0.runFileID, $0.words) }, uniquingKeysWith: { first, _ in first }))
                self.afterApply()
            }
        }
    }

    func redoRun(_ id: Int64) {
        guard let store, !applyBusy else { history?.finished(problem: LuskoToolWords.text("Another run is still going.")); return }
        let items = FilerApplier(store: store).redoItems(runID: id)
        guard !items.isEmpty else { history?.finished(problem: LuskoToolWords.text("There is nothing to redo: the files are not where they were.")); return }
        let approval = FilerGrant.person(FilerPersonCommands.approval(what: LuskoToolWords.text("Redid a run")))
        let source = store.runInfo(id: id)?.source ?? "history"
        runApply(items.map { ($0, approval) }, title: String(format: LuskoToolWords.text("Redid %@"), "\(Self.plural(items.count, "file"))"), source: source, kind: "redo", mapping: nil) { [weak self] result, _ in
            guard let self else { return }
            let text = self.words(result, verb: LuskoToolWords.text("Moved"))
            self.actionNotice = text
            // The redo is a run of its own, so History goes to it.
            self.history?.finished(show: result.runID == 0 ? nil : result.runID)
        }
    }

    // MARK: Auto (Slice 6)

    func autoSummary(folderID: String) -> FilerAutoSummary? {
        guard let folder = config.folders.first(where: { $0.id == folderID }) else { return nil }
        let template = FilerTemplatePolicy.template(for: folder, in: config)
        let prompts = FilerPromptStore(directory: Self.promptsDirectory)
        let version = template.flatMap { t in t.prompt.version ?? ((try? prompts.latest(id: t.prompt.id)) ?? nil)?.n }
        var refusal: String?
        if let template {
            if template.places.isEmpty { refusal = String(format: LuskoToolWords.text("%@ has no place to put files. Add one on Templates first."), LuskoToolWords.shownName(template.name)) } else { refusal = FilerTemplatePolicy.autoRefusal(folder: folder, template: template) }
        } else { refusal = LuskoToolWords.text("There is no template yet.") }
        return FilerAutoSummary(folderName: FilerFolderPolicy.displayName(for: folder.path), templateName: template?.name ?? "", promptVersion: version,
                                placeNames: (template?.places ?? []).map { FilerFolderPolicy.displayName(for: $0.path) }, perHour: template?.organize.autoPerHour ?? 100,
                                mode: template?.apply == "move" ? "moves" : "copies", makesNotes: template?.actions.contains(FilerSyncNoteAction.id) ?? false,
                                autoNotes: template?.organize.autoNotes ?? false, refusal: refusal)
    }

    /// Turns a folder's Auto switch on or off. On pins the prompt version the folder runs from now on (§0.7), until the folder is updated.
    func setAuto(folderID: String, on: Bool, existing: Bool = false) {
        guard let summary = autoSummary(folderID: folderID) else { return }
        if on, summary.refusal != nil { return }
        store?.setMeta("autostop:\(folderID)", nil)
        mutateConfig { config in
            guard let index = config.folders.firstIndex(where: { $0.id == folderID }) else { return }
            config.folders[index].mode = on ? .auto : .ask
            config.folders[index].autoVersion = on ? summary.promptVersion : nil
            config.folders[index].autoExisting = on && existing
        }
        organizer?.kick(resetBackoff: true)
    }

    /// Update the folder: Auto follows the template's prompt as it is now.
    func updateAutoVersion(folderID: String) {
        guard let summary = autoSummary(folderID: folderID), summary.refusal == nil else { return }
        mutateConfig { config in
            if let index = config.folders.firstIndex(where: { $0.id == folderID }) { config.folders[index].autoVersion = summary.promptVersion }
        }
    }

    /// The template's prompt has moved on since the switch was turned on: Auto still runs the old one, and the page says so.
    func autoIsBehind(folderID: String) -> Bool {
        guard let folder = config.folders.first(where: { $0.id == folderID }), folder.mode == .auto, let pinned = folder.autoVersion, let latest = autoSummary(folderID: folderID)?.promptVersion else { return false }
        return latest > pinned
    }

    func autoIsStopped(folderID: String) -> Bool { store?.meta("autostop:\(folderID)") == "1" }

    func resumeAuto(folderID: String) {
        store?.setMeta("autostop:\(folderID)", nil)
        actionNotice = nil
        revision &+= 1
        organizer?.kick(resetBackoff: true)
    }

    /// A fit pass finished: the Inbox shows its proposals, and an Auto folder files what the gate lets through. Every other row waits for a person, with the reason on it.
    func handleFit(_ fit: FilerFitResult) {
        // A row that asks for a synced note gets its draft first (Slice 5A), so the Inbox shows what the note will say and the gate judges the row after the draft exists.
        guard fit.rows.contains(where: { $0.noteAction != nil }), let store, let provider = providerBox.value.text else { continueFit(fit); return }
        let settings = config.sync ?? FilerSyncSettings()
        let connector = Self.syncConnector(config: config)
        Task { [weak self] in
            let writer = FilerNoteWriter(provider: provider, settings: settings, picturesAllowed: fit.picturesAllowed)
            let rows = await FilerNoteDrafting.draft(rows: fit.rows, runID: fit.runID, store: store, writer: writer, connector: connector)
            for (before, after) in zip(fit.rows, rows) where before != after {
                if let line = after.noteAction?.line { store.appendProposalNote(fileID: after.fileID, words: line) }
                if let problem = after.problem, before.problem == nil, let proposal = fit.proposals[after.fileID] { store.setProposalProblem(id: proposal, words: problem) }
            }
            var next = fit
            next.rows = rows
            await MainActor.run { self?.continueFit(next) }
        }
    }

    private func continueFit(_ fit: FilerFitResult) {
        proposalsChanged()
        guard let store, let fitFolder = fit.folder, let folder = config.folders.first(where: { $0.id == fitFolder.id }), folder.mode == .auto else {
            FilerNotices.shared.note(waiting: fit.proposals.count)
            return
        }
        // The folder's plan as it stands now, at the prompt version the switch was turned on with: a change to the template since this pass began makes the hashes differ.
        let prompts = FilerPromptStore(directory: Self.promptsDirectory)
        var folderHash = ""
        if case .success(let current) = FilerFolderRun.setup(folder: folder, config: config, prompts: prompts, appSupport: LuskoConfigPaths.containerURL.path, version: folder.autoVersion) {
            folderHash = current.planHash(allRules: config.rules, picturesAllowed: fit.picturesAllowed, catchAll: config.catchAllKey)
        }
        let plan = FilerAutoPass.plan(fit: fit, folder: folder, folderPlanHash: folderHash, filerPaused: snapshot.paused, stopped: autoIsStopped(folderID: folder.id),
                                      movesInLastHour: store.automaticMoves(folderID: folder.id, since: Date().timeIntervalSince1970 - 3_600), store: store)
        if plan.stopFolder { store.setMeta("autostop:\(folder.id)", "1") }
        for (proposalID, words) in plan.waits { store.noteProposalWait(id: proposalID, words: words) }
        FilerNotices.shared.note(waiting: plan.waits.count, stopped: plan.stopFolder ? 1 : 0)
        let pairs = plan.pairs.map { ($0.item, $0.grant) }
        let byFile = plan.proposals
        proposalsChanged()
        // The notes the gate let through, with the grant it gave each (the template's `autoNotes` is what let them through).
        let noted = Set(plan.notes.map(\.row.fileID))
        let noteOnly = Set(plan.notes.filter { $0.row.noteOnly }.map(\.row.fileID))
        let noteJob = plan.notes.first.map { FilerNoteJob(drafts: store.noteDrafts(runID: fit.runID), approved: noted, grant: $0.grant) }
        guard !pairs.isEmpty || noteJob != nil else { return }
        let name = FilerFolderPolicy.displayName(for: folder.path)
        runApply(pairs, notes: noteJob, title: String(format: LuskoToolWords.text("Filed %@ from %@ on its own"), "\(Self.plural(max(pairs.count, noted.count), "file"))", "\(name)"), source: folder.id, kind: "automatic", mapping: nil) { [weak self] result, notes in
            guard let self, let store = self.store else { return }
            for fileID in result.moved { try? store.closeProposal(fileID: fileID, state: "moved") }
            for note in notes where note.exists { for fileID in note.fileIDs where noteOnly.contains(fileID) { try? store.closeProposal(fileID: fileID, state: "moved") } }
            for (fileID, why) in result.refused.merging(result.failed, uniquingKeysWith: { first, _ in first }) { if let proposal = byFile[fileID] { store.noteProposalWait(id: proposal, words: why) } }
            var told: [String] = []
            if !result.moved.isEmpty { told.append(String(format: LuskoToolWords.text("%@: filed %@ on its own."), "\(name)", "\(Self.plural(result.moved.count, "file"))")) }
            let noteWords = self.words(notes)
            if !noteWords.isEmpty { told.append(noteWords) }
            if !told.isEmpty { self.actionNotice = told.joined(separator: " ") }
            FilerNotices.shared.note(filed: result.moved.count, waiting: result.refused.count + result.failed.count, notes: notes.filter(\.exists).count)
        }
    }
}
