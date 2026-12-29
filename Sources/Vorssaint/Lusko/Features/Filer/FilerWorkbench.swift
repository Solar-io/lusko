// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Workbench's engine (docs/lusko/WPN-FILER-REBUILD.md §0.8). TEST-LINKED: Foundation and the AI client.
//
// It MOVES NOTHING, by construction: this type holds no mover, no planner and no executor, and a text scan over it fails by name if one appears
// (`LuskoFilerWorkbenchTests.testWorkbenchHoldsNoMover`). What it writes is the library's own rows: file rows with `origin = 'bench'` for files Library
// does not list, records, a stored run and its rows. From a source folder it reads what deep read reads. From an output place it reads folder names.
//
// One run is one `FilerDeepReader` pass and one `FilerPlanRunner` pass, the same code a folder run will use, so a request looks the same apart from
// its nonce. Both passes hang off one `preview_run`, made first, so every call the recorder keeps belongs to the run. A change to the organizing prompt
// alone reuses every record and makes one request.
//
// Stop keeps what is done: finished records stay and the next run reuses them. Only the last `keptRuns` runs are kept, with their exact requests and
// replies (decision 33), and Clear Test Runs empties them.
//
// A folder's Run Now (Slice M6) is this same run with another `purpose`, set up from the folder's template: the same reader, the same runner, the same request.

import Foundation

/// Everything a run is set up with. A plain value: stored with the run, and what a template saves and loads.
struct FilerWorkbenchSetup: Codable, Equatable, Sendable {
    /// The folder to read, `~/…` or absolute. Empty when `files` is used.
    var folder = ""
    /// Sample files, absolute paths. Used when `folder` is empty.
    var files: [String] = []
    /// The output place, `~/…` or absolute. Only its folder tree is read.
    var output = ""
    var templateID = ""
    var promptID = FilerDefaultPrompt.id
    /// The saved version the texts below began from.
    var promptVersion: Int?
    var organizing = ""
    var reading = ""
    /// The watched folder a run is for. Empty in Workbench.
    var folderID = ""
    /// The key of the first place, and the places after it, as a template holds them.
    var outputKey = "o1"
    var morePlaces: [FilerTemplate.Place] = []
    /// The kinds the AI may use.
    var actions = FilerTemplate.defaultActions
    /// `copy` or `move` (decision 27), and whether the apply step writes mapping.txt.
    var apply = "copy"
    var mapping = true
    var providerID = ""
    /// Model names. Filled from the provider when it is chosen, so what a run stores is what it used.
    var readModel = ""
    var pictureModel = ""
    var organizeModel = ""
    /// Pictures still need the provider's consent. This can only take them away for a run.
    var sendPictures = true
    /// The rules to send, by id. nil is every rule that is on; empty is none.
    var ruleIDs: [String]?
    var read = FilerDeepReadSettings()
    var organize = FilerOrganizeSettings()

    init() {}

    var sourceName: String { folder.isEmpty ? FilerWorkbenchCopy.chosenFiles : FilerFolderPolicy.displayName(for: folder) }
    var outputName: String { FilerFolderPolicy.displayName(for: output) }
    var hasSource: Bool { !folder.isEmpty || !files.isEmpty }

    /// The rules this setup sends.
    func rules(from all: [FilerRule]) -> [FilerRule] {
        let on = all.filter(\.on)
        guard let ruleIDs else { return on }
        return on.filter { ruleIDs.contains($0.id) }
    }

    /// The two model names deep read uses, as one word: a record made by another pair of models is another record.
    var readModelKey: String { readModel + "/" + pictureModel }

    func readHash(picturesAllowed: Bool) -> String {
        read.readHash(readingPrompt: reading, provider: providerID, model: readModelKey, picturesAllowed: picturesAllowed)
    }

    func place(home: String = NSHomeDirectory()) -> FilerPlace { FilerPlace(key: outputKey, path: FilerDiscovery.realPath(LuskoRulePaths.expand(output, home: home))) }

    /// Every place a run may use, the first being the output.
    func allPlaces(home: String = NSHomeDirectory()) -> [FilerPlace] {
        [place(home: home)] + morePlaces.map { FilerPlace(key: $0.id, path: FilerDiscovery.realPath(LuskoRulePaths.expand($0.path, home: home))) }
    }

    func planHash(allRules: [FilerRule], picturesAllowed: Bool, home: String = NSHomeDirectory(), catchAll: String = "") -> String {
        FilerPlanHash.make(promptText: organizing, rules: rules(from: allRules), actions: actions, places: allPlaces(home: home), provider: providerID, model: organizeModel,
                           settings: organize, readHash: readHash(picturesAllowed: picturesAllowed), apply: apply, catchAll: catchAll)
    }

    /// A model field left empty takes the provider's own model, so what a run stores is what it used.
    func fillingModels(from ai: LuskoAIConfig) -> FilerWorkbenchSetup {
        var next = self
        guard let provider = ai.providers.first(where: { $0.id == next.providerID }) else { return next }
        let text = provider.models["text"] ?? ""
        if next.readModel.isEmpty { next.readModel = text }
        if next.pictureModel.isEmpty { next.pictureModel = provider.models["vision"] ?? text }
        if next.organizeModel.isEmpty { next.organizeModel = text }
        return next
    }

    /// `fillingModels` again after the provider's own models changed. A model taken from the provider follows it, because a name typed in settings arrives a letter at a time;
    /// a model the person chose here stays.
    func followingModels(from old: [String: String], in ai: LuskoAIConfig) -> FilerWorkbenchSetup {
        var next = self
        let text = old["text"] ?? "", vision = old["vision"] ?? text
        if !text.isEmpty, next.readModel == text { next.readModel = "" }
        if !vision.isEmpty, next.pictureModel == vision { next.pictureModel = "" }
        if !text.isEmpty, next.organizeModel == text { next.organizeModel = "" }
        return next.fillingModels(from: ai)
    }

    /// The JSON stored with a run.
    var snapshot: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func from(snapshot: String) -> FilerWorkbenchSetup? { try? JSONDecoder().decode(FilerWorkbenchSetup.self, from: Data(snapshot.utf8)) }

    // Strict is config.json's rule; a stored run is the app's own, so a field added later must not make an old run unreadable.
    private enum CodingKeys: String, CodingKey {
        case folder, files, output, templateID, promptID, promptVersion, organizing, reading, providerID, readModel, pictureModel, organizeModel, sendPictures, ruleIDs, read, organize,
             folderID, outputKey, morePlaces, actions, apply, mapping
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? ""
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID) ?? ""
        promptID = try c.decodeIfPresent(String.self, forKey: .promptID) ?? FilerDefaultPrompt.id
        promptVersion = try c.decodeIfPresent(Int.self, forKey: .promptVersion)
        organizing = try c.decodeIfPresent(String.self, forKey: .organizing) ?? ""
        reading = try c.decodeIfPresent(String.self, forKey: .reading) ?? ""
        providerID = try c.decodeIfPresent(String.self, forKey: .providerID) ?? ""
        readModel = try c.decodeIfPresent(String.self, forKey: .readModel) ?? ""
        pictureModel = try c.decodeIfPresent(String.self, forKey: .pictureModel) ?? ""
        organizeModel = try c.decodeIfPresent(String.self, forKey: .organizeModel) ?? ""
        sendPictures = try c.decodeIfPresent(Bool.self, forKey: .sendPictures) ?? true
        ruleIDs = try c.decodeIfPresent([String].self, forKey: .ruleIDs)
        read = try c.decodeIfPresent(FilerDeepReadSettings.self, forKey: .read) ?? FilerDeepReadSettings()
        organize = try c.decodeIfPresent(FilerOrganizeSettings.self, forKey: .organize) ?? FilerOrganizeSettings()
        folderID = try c.decodeIfPresent(String.self, forKey: .folderID) ?? ""
        outputKey = try c.decodeIfPresent(String.self, forKey: .outputKey) ?? "o1"
        morePlaces = try c.decodeIfPresent([FilerTemplate.Place].self, forKey: .morePlaces) ?? []
        actions = try c.decodeIfPresent([String].self, forKey: .actions) ?? FilerTemplate.defaultActions
        apply = try c.decodeIfPresent(String.self, forKey: .apply) ?? "copy"
        mapping = try c.decodeIfPresent(Bool.self, forKey: .mapping) ?? true
    }

    // MARK: templates

    /// This setup as a template. The source is not part of a template: it is what you point one at.
    func template(id: String, name: String) -> FilerTemplate {
        var made = FilerTemplate(id: id, name: name, prompt: FilerTemplate.PromptRef(id: promptID, version: promptVersion), rules: ruleIDs)
        made.places = (output.isEmpty ? [] : [FilerTemplate.Place(id: outputKey, path: output)]) + morePlaces
        made.actions = actions
        made.apply = apply
        made.mapping = mapping
        made.models = FilerTemplate.Models(provider: providerID, read: readModel, readPictures: pictureModel, organize: organizeModel)
        made.read = read
        made.organize = organize
        return made
    }

    /// This setup with `template` loaded over it: the source stays, everything a template holds comes from it. `organizing` and `reading` are the
    /// texts of the prompt version the template names; the caller reads them from the prompt store.
    func loading(_ template: FilerTemplate, organizing: String, reading: String, version: Int?) -> FilerWorkbenchSetup {
        var next = self
        next.templateID = template.id
        next.promptID = template.prompt.id
        next.promptVersion = version
        next.organizing = organizing
        next.reading = reading
        if let place = template.places.first {
            next.output = place.path
            next.outputKey = place.id
        }
        next.morePlaces = Array(template.places.dropFirst())
        next.actions = template.actions
        next.apply = template.apply
        next.mapping = template.mapping
        if !template.models.provider.isEmpty { next.providerID = template.models.provider }
        next.readModel = template.models.read
        next.pictureModel = template.models.readPictures
        next.organizeModel = template.models.organize
        next.ruleIDs = template.rules
        next.read = template.read
        next.organize = template.organize
        return next
    }
}

/// The providers a run uses, through the AI gate, with the recorder attached.
struct FilerWorkbenchProviders: Sendable {
    var read: any LuskoAIProvider
    var organize: any LuskoAIProvider
    /// Consent to pictures, already combined with the setup's own switch.
    var picturesAllowed: Bool
    /// Strike's model is the provider (a 4096-token window): a run is fitted to it (`FilerOnDevice.fit`).
    var onDevice = false
    /// The model Strike has chosen reads pictures (asked when these providers were made, for each run).
    var onDevicePictures = false
    /// Asked before each request that would carry a picture, because Strike's model can be changed in the middle of a run. nil off Strike.
    var picturesNow: (@Sendable () -> Bool)?

    /// The setup a run actually uses with these providers.
    func fitting(_ setup: FilerWorkbenchSetup) -> FilerWorkbenchSetup { onDevice ? FilerOnDevice.fit(setup, readsPictures: onDevicePictures) : setup }
}

/// Why a run has no provider, and where that is fixed.
struct FilerWorkbenchProviderProblem: Error, Equatable, Sendable {
    var words: String
}

enum FilerWorkbenchEvent: Sendable {
    /// The run exists and these are its files, in order.
    case started(runID: Int64, rows: [FilerFileRow])
    case read(FilerDeepReader.Outcome)
    case organizing
}

struct FilerWorkbenchResult: Sendable {
    enum State: String, Sendable { case done, stopped, failed }
    var runID: Int64
    var state: State
    /// Why it ended early, in plain words.
    var reason = ""
    var readRequests = 0
    var rows: [FilerPlanRow] = []
    var notes = FilerPlanNotes()
}

enum FilerWorkbenchCopy {
    /// What the run confirmation says about the web: on only when the setup asks for it and the provider has the tools.
    static func web(_ setup: FilerWorkbenchSetup?, provider: LuskoAIProviderKind?) -> String {
        let on = provider?.hasWebTools == true && (setup?.read.webTools == true || setup?.organize.webTools == true)
        return on ? LuskoToolWords.text("Web search and fetch are on.") : LuskoToolWords.text("Web search and fetch are off.")
    }
    static var chosenFiles: String { LuskoToolWords.text("Chosen files") }
    static var droppedOnFiler: String { LuskoToolWords.text("Dropped on Filer") }
    static var noSource: String { LuskoToolWords.text("Choose a folder or some files first.") }
    static var noOutput: String { LuskoToolWords.text("Choose an output folder first. Only its folder names are read.") }
    static var noFiles: String { LuskoToolWords.text("There are no files here that Filer can read.") }
    static func notAFolder(_ name: String) -> String { String(format: LuskoToolWords.text("%@ is not a folder this Mac can see."), "\(name)") }
    static func refused(_ name: String, _ why: String) -> String { String(format: LuskoToolWords.text("Filer will not use %@: %@."), "\(name)", "\(why)") }
    static var tooManyFiles: String { LuskoToolWords.text("This set is too large for one request.") }
    static func stoppedReading(done: Int, total: Int) -> String { String(format: LuskoToolWords.text("Stopped after reading %@ of %@ files. Nothing was organized. Run again and the files already read cost nothing."), "\(done)", "\(total)") }
    static var stoppedOrganizing: String { LuskoToolWords.text("Stopped while organizing. Every file is read, so running again costs only the organize pass.") }
    static func tooLarge(estimate: Int, limit: Int) -> String {
        String(format: LuskoToolWords.text("The prompt, rules and places alone are about %@ tokens and the input setting is %@, so not even one file fits. Nothing was sent. Raise Input tokens under Organizing, or shorten the prompt."), "\(estimate.formatted())", "\(limit.formatted())")
    }
    static func providerStopped(_ why: String) -> String { String(format: LuskoToolWords.text("The provider stopped the run: %@."), "\(why)") }
    static func planFailed(_ why: String) -> String { String(format: LuskoToolWords.text("The organize pass did not finish: %@."), "\(why)") }
}

/// What a source lists as, and why it could not be listed.
struct FilerFileListing: Equatable, Sendable {
    var files: [FilerFileFacts] = []
    /// A folder stopped answering, in words that name it. The list is then not to be trusted.
    var problem: String?
}

final class FilerWorkbench: @unchecked Sendable {
    /// Decision 33: the last 20 runs keep their exact requests and replies.
    static let keptRuns = 20
    static let purpose = "workbench"
    /// The file rows Library does not list.
    static let origin = "bench"

    let store: FilerStore
    let recorder: FilerCallRecorder?
    private let home: String
    private let account: String
    private let appSupport: String?
    private let renderer: FilerRendering?
    private let vision: LuskoVisionPerforming?
    private let now: @Sendable () -> Date
    /// The person's setting, asked each time. A folder silent for this long is given up.
    private let folderTimeout: @Sendable () -> TimeInterval
    /// Where synced notes are written from (Slice 5A): the settings and the connection. nil writes no drafts, and a row that asks for a note then says so.
    var sync: (@Sendable () -> (settings: FilerSyncSettings, connector: (any FilerSyncConnecting)?))?

    init(store: FilerStore, recorder: FilerCallRecorder?, home: String = NSHomeDirectory(), account: String = NSUserName(), appSupport: String? = nil,
         renderer: FilerRendering? = nil, vision: LuskoVisionPerforming? = nil, now: @escaping @Sendable () -> Date = { Date() },
         folderTimeout: @escaping @Sendable () -> TimeInterval = { FilerReadSettings.defaultFolderTimeout }) {
        self.store = store
        self.recorder = recorder
        self.home = home
        self.account = account
        self.appSupport = appSupport
        self.renderer = renderer
        self.vision = vision
        self.now = now
        self.folderTimeout = folderTimeout
    }

    // MARK: before a run

    /// Why a setup cannot run, or nil. The same refusal checks as a watched folder: any readable folder works, watched or not.
    func refusal(_ setup: FilerWorkbenchSetup) -> String? {
        guard setup.hasSource else { return FilerWorkbenchCopy.noSource }
        if !setup.folder.isEmpty {
            if let why = FilerFolderPolicy.refusal(path: setup.folder, home: home, appSupport: appSupport) { return FilerWorkbenchCopy.refused(setup.sourceName, why) }
            guard FilerDiscovery.isDirectory(FilerDiscovery.realPath(LuskoRulePaths.expand(setup.folder, home: home))) else { return FilerWorkbenchCopy.notAFolder(setup.sourceName) }
        }
        guard !setup.output.isEmpty else { return FilerWorkbenchCopy.noOutput }
        if let why = FilerFolderPolicy.refusal(path: setup.output, home: home, appSupport: appSupport) { return FilerWorkbenchCopy.refused(setup.outputName, why) }
        guard FilerDiscovery.isDirectory(setup.place(home: home).path) else { return FilerWorkbenchCopy.notAFolder(setup.outputName) }
        return nil
    }

    /// The files of a setup: names, sizes and times, nothing read.
    func files(of setup: FilerWorkbenchSetup, isCancelled: () -> Bool = { false }) -> [FilerFileFacts] { listing(of: setup, isCancelled: isCancelled).files }

    /// The files of a setup, or the plain reason a folder could not be listed. `gate` runs before the folder is looked at: a test's stuck folder.
    func listing(of setup: FilerWorkbenchSetup, isCancelled: () -> Bool = { false }, gate: (@Sendable () -> Void)? = nil) -> FilerFileListing {
        var out = FilerFileListing()
        let timeout = folderTimeout()
        if setup.folder.isEmpty {
            let paths = setup.files
            let found = FilerStallGuard.run(stallAfter: timeout) { sign -> [FilerFileFacts] in
                paths.compactMap { path in
                    sign.beat()
                    return sign.abandoned ? nil : FilerDiscovery.facts(forPath: FilerDiscovery.realPath(path))
                }
            }
            if found.stalled, let first = paths.first { out.problem = FilerDiscovery.stallWords(path: (first as NSString).deletingLastPathComponent, seconds: timeout) }
            out.files = found.value ?? []
        } else {
            let root = FilerDiscovery.realPath(LuskoRulePaths.expand(setup.folder, home: home))
            var facts: [FilerFileFacts] = []
            let result = FilerDiscovery.scan(root: root, stallAfter: timeout, gate: gate, cancelled: isCancelled) { facts += $0 }
            if result.stalled { out.problem = result.reason }
            // Decision 36: a run covers every level unless the setup says otherwise.
            out.files = setup.organize.scope == FilerOrganizeSettings.topLevel ? facts.filter { ($0.path as NSString).deletingLastPathComponent == root } : facts
        }
        out.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return out
    }

    /// A file's place in its source, as a folder name: the name that goes to the model, never a path.
    static func sourceLabel(path: String, root: String?, rootName: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        guard let root else { return (parent as NSString).lastPathComponent }
        guard parent.hasPrefix(root + "/") else { return rootName }
        return rootName + parent.dropFirst(root.count)
    }

    // MARK: a run

    /// Deep read, then the organize pass, as one stored run. `isCancelled` is Stop. Nothing here can fail silently: the result says how it ended, and a
    /// run that ends early is stored saying why.
    func run(_ given: FilerWorkbenchSetup, files: [FilerFileFacts], providers: FilerWorkbenchProviders, rules allRules: [FilerRule], purpose: String = FilerWorkbench.purpose, scope: String = "all", catchAll: String = "",
             isCancelled: @escaping @Sendable () -> Bool = { false }, event: @escaping @Sendable (FilerWorkbenchEvent) -> Void = { _ in }) async -> FilerWorkbenchResult {
        let setup = providers.fitting(given)
        let started = Date()
        // A folder's files are Library's already. Files Workbench was pointed at stay out of it.
        let origin = purpose == Self.purpose ? Self.origin : "watched"
        do { _ = try store.upsert(files, folderID: setup.folderID.isEmpty ? nil : setup.folderID, origin: origin, arrival: false, generation: store.currentGeneration, now: now().timeIntervalSince1970) } catch {
            return FilerWorkbenchResult(runID: 0, state: .failed, reason: LuskoToolWords.text("Filer could not list these files."))
        }
        let rows = files.compactMap { store.row(path: $0.path) }
        let rules = setup.rules(from: allRules)
        let readHash = setup.readHash(picturesAllowed: providers.picturesAllowed)
        let hash = setup.planHash(allRules: allRules, picturesAllowed: providers.picturesAllowed, home: home, catchAll: catchAll)
        let runID: Int64
        do {
            runID = try store.createPlanRun(purpose: purpose, scope: scope, templateID: setup.templateID, promptID: setup.promptID, promptN: setup.promptVersion, planHash: hash, snapshot: setup.snapshot,
                                            fileCount: rows.count, provider: setup.providerID, model: setup.organizeModel, now: now().timeIntervalSince1970)
        } catch { return FilerWorkbenchResult(runID: 0, state: .failed, reason: LuskoToolWords.text("The run could not be stored.")) }
        // Written down until it finishes, so a run that stops knows its files, a sample included.
        store.setMeta(FilerRunContinue.filesKey(runID), FilerRunContinue.encode(rows.map(\.id)))
        event(.started(runID: runID, rows: rows))
        return await carry(runID: runID, setup: setup, rows: rows, providers: providers, rules: rules, readHash: readHash, purpose: purpose, resume: false, started: started, earlier: 0, isCancelled: isCancelled, event: event)
    }

    /// Carries on a run that ended early, as the same run, set up as it was. What was read is reused, finished chunks are not asked for again, and its totals keep adding up.
    func resume(runID: Int64, setup given: FilerWorkbenchSetup, providers: FilerWorkbenchProviders, rules allRules: [FilerRule], isCancelled: @escaping @Sendable () -> Bool = { false },
                event: @escaping @Sendable (FilerWorkbenchEvent) -> Void = { _ in }) async -> FilerWorkbenchResult {
        let setup = providers.fitting(given)
        let rows = runRows(runID)
        guard let info = store.planRun(id: runID), !rows.isEmpty else { return FilerWorkbenchResult(runID: runID, state: .failed, reason: FilerStoppedRun.cannotContinue) }
        store.reopenPlanRun(id: runID)
        event(.started(runID: runID, rows: rows))
        return await carry(runID: runID, setup: setup, rows: rows, providers: providers, rules: setup.rules(from: allRules), readHash: setup.readHash(picturesAllowed: providers.picturesAllowed), purpose: info.purpose,
                           resume: true, started: Date(), earlier: info.elapsed, isCancelled: isCancelled, event: event)
    }

    /// Both passes of a run that exists. `earlier` is the time a resumed run already spent.
    private func carry(runID: Int64, setup: FilerWorkbenchSetup, rows: [FilerFileRow], providers: FilerWorkbenchProviders, rules: [FilerRule], readHash: String, purpose: String, resume: Bool, started: Date, earlier: Double,
                       isCancelled: @escaping @Sendable () -> Bool, event: @escaping @Sendable (FilerWorkbenchEvent) -> Void) async -> FilerWorkbenchResult {
        let root = setup.folder.isEmpty ? nil : FilerDiscovery.realPath(LuskoRulePaths.expand(setup.folder, home: home))
        let sourceName = setup.sourceName, outputName = setup.outputName
        let label: @Sendable (FilerFileRow) -> String = { Self.sourceLabel(path: $0.path, root: root, rootName: sourceName) }

        // Names and dates only: the files are never opened, so there is no reader and no read request.
        var read = FilerDeepReader.Result()
        if !setup.read.namesOnly {
            let reader = FilerDeepReader(store: store, provider: providers.read, providerID: setup.providerID, model: setup.readModelKey, picturesAllowed: providers.picturesAllowed, picturesNow: providers.picturesNow, settings: setup.read,
                                         readingPrompt: setup.reading, renderer: renderer ?? FilerOCRClient.shared, vision: vision ?? FilerOCRClient.shared, account: account, home: home, now: now, sourceLabel: label)
            read = await reader.read(rows, runID: runID, isCancelled: isCancelled, progress: { event(.read($0)) })
        }

        func finish(_ state: FilerWorkbenchResult.State, reason: String = "", rows planned: [FilerPlanRow] = [], notes: FilerPlanNotes = FilerPlanNotes()) -> FilerWorkbenchResult {
            var kept = notes
            kept.stopped = reason
            let totals = FilerPassTotals.all(store.calls(runID: runID, texts: false))
            let tree = FilerPlanRunner.tree(of: planned)
            store.finishPlanRun(id: runID, state: state.rawValue, notes: kept, tree: tree, tokensIn: totals.reduce(0) { $0 + $1.tokensIn }, tokensOut: totals.reduce(0) { $0 + $1.tokensOut },
                                tokensCached: totals.reduce(0) { $0 + $1.tokensCached }, elapsed: earlier + Date().timeIntervalSince(started), now: now().timeIntervalSince1970)
            if state == .done { store.setMeta(FilerRunContinue.filesKey(runID), nil) }
            prune(purpose: purpose)
            return FilerWorkbenchResult(runID: runID, state: state, reason: reason, readRequests: read.requests, rows: planned, notes: kept)
        }

        if isCancelled() {
            let done = read.outcomes.filter { outcome in if case .failed = outcome.kind { return false }; return true }.count
            return finish(.stopped, reason: FilerWorkbenchCopy.stoppedReading(done: done, total: rows.count))
        }
        if let stopped = read.stopped { return finish(.failed, reason: FilerWorkbenchCopy.providerStopped(stopped)) }

        event(.organizing)
        let runner = FilerPlanRunner(store: store, provider: providers.organize, providerID: setup.providerID, model: setup.organizeModel, settings: setup.organize, places: setup.allPlaces(home: home),
                                     promptText: setup.organizing, promptID: setup.promptID, promptN: setup.promptVersion, rules: rules, enabledActions: setup.actions, readHash: readHash,
                                     folderTimeout: folderTimeout(), account: account, home: home, now: now, namesOnly: setup.read.namesOnly)
        switch await runner.run(rows: rows, purpose: purpose, sourceName: sourceName, outputName: outputName, sourceLabel: label, existingRun: runID, resume: resume, isCancelled: isCancelled) {
        case .planned(_, let planned, let notes):
            guard let sync, planned.contains(where: { $0.noteAction != nil }) else { return finish(.done, rows: planned, notes: notes) }
            // The Write step runs before approval, so what is approved is what is made (Slice 5A).
            let wanted = sync()
            let writer = FilerNoteWriter(provider: providers.organize, settings: wanted.settings, picturesAllowed: providers.picturesAllowed && !providers.onDevice, account: account, home: home)
            let drafted = await FilerNoteDrafting.draft(rows: planned, runID: runID, store: store, writer: writer, connector: wanted.connector)
            for (before, after) in zip(planned, drafted) where before != after { try? store.updatePlanRow(runID: runID, after) }
            return finish(.done, rows: drafted, notes: notes)
        case .tooLarge(let estimate, let limit):
            // The same run would refuse the same way, so it is not offered again.
            store.setMeta(FilerRunContinue.filesKey(runID), nil)
            return finish(.failed, reason: FilerWorkbenchCopy.tooLarge(estimate: estimate, limit: limit))
        case .failed(let why):
            if isCancelled() { return finish(.stopped, reason: FilerWorkbenchCopy.stoppedOrganizing) }
            return finish(.failed, reason: FilerWorkbenchCopy.planFailed(why))
        }
    }

    // MARK: what is kept

    /// Runs past the last `keep` leave, with their calls and pictures.
    func prune(keep: Int = FilerWorkbench.keptRuns, purpose: String = FilerWorkbench.purpose) {
        let runs = store.planRuns(purpose: purpose)
        for run in runs.dropFirst(keep) { delete(run.id) }
        if runs.count > keep { store.forgetUnusedBenchFiles() }
    }

    /// Clear Test Runs: every Workbench run, its requests, replies and pictures, and what was read from files Library does not list.
    func clearRuns() {
        for run in store.planRuns(purpose: Self.purpose) { delete(run.id) }
        store.forgetUnusedBenchFiles()
    }

    private func delete(_ id: Int64) {
        if let recorder { recorder.deleteCalls(runID: id) } else { _ = store.deleteCalls(runID: id) }
        store.deletePlanRun(id: id)
        store.setMeta(FilerRunContinue.filesKey(id), nil)
    }
}

/// Tokens and time for one pass of a run. A repair retry stands as its own pass, so what it cost can be seen.
struct FilerPassTotals: Equatable, Identifiable, Sendable {
    var stage: String
    var requests = 0
    var tokensIn = 0
    var tokensOut = 0
    var tokensCached = 0
    var seconds = 0.0

    var id: String { stage }

    var title: String {
        switch stage {
        case "read": return LuskoToolWords.text("Reading")
        case "organize": return LuskoToolWords.text("Organizing")
        case "design": return LuskoToolWords.text("Designing folders")
        case "assign": return LuskoToolWords.text("Placing files")
        case "tidy": return LuskoToolWords.text("Tidying folders")
        case "fit": return LuskoToolWords.text("Fitting arrivals")
        case "repair": return LuskoToolWords.text("Repairs")
        default: return stage.prefix(1).uppercased() + stage.dropFirst()
        }
    }

    static func all(_ calls: [FilerCallRow]) -> [FilerPassTotals] {
        var byStage: [String: FilerPassTotals] = [:]
        for call in calls {
            var total = byStage[call.stage] ?? FilerPassTotals(stage: call.stage)
            total.requests += 1
            total.tokensIn += call.tokensIn ?? 0
            total.tokensOut += call.tokensOut ?? 0
            total.tokensCached += call.tokensCached ?? 0
            total.seconds += call.elapsed
            byStage[call.stage] = total
        }
        let order = ["read", "design", "organize", "assign", "tidy", "fit", "repair"]
        return byStage.values.sorted { (order.firstIndex(of: $0.stage) ?? 9, $0.stage) < (order.firstIndex(of: $1.stage) ?? 9, $1.stage) }
    }
}

/// A recorded request, read back into what a person looks at. The text is the message text exactly as it was sent.
struct FilerCallView: Equatable, Sendable {
    struct Message: Equatable, Sendable {
        var role: String
        var text: String
        var pictures: [String]
    }

    var messages: [Message] = []
    var schema = ""
    var maxOutputTokens = 0
    var webTools = false

    init(request: String) {
        guard let value = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(request.utf8)) else { return }
        messages = (value["messages"]?.arrayValue ?? []).map { message in
            Message(role: message["role"]?.stringValue ?? "", text: message["text"]?.stringValue ?? "", pictures: (message["pictures"]?.arrayValue ?? []).compactMap { $0.stringValue })
        }
        maxOutputTokens = value["maxOutputTokens"]?.intValue ?? 0
        webTools = value["webTools"]?.boolValue ?? false
        if let schemaValue = value["schema"] { schema = FilerCallRecorder.text(schemaValue) }
    }

    /// The messages one after the other, each under its role, then the reply shape asked for. Message text is untouched.
    var shown: String {
        var parts = messages.map { "\($0.role.uppercased())\n\n\($0.text)" }
        if !schema.isEmpty { parts.append("REPLY SHAPE\n\n\(schema)") }
        return parts.joined(separator: "\n\n")
    }
}
