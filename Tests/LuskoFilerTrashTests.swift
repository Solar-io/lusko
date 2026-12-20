// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 9, Trash by opt-in (docs/lusko/WPN-FILER-REBUILD.md §0.2 "Trash needs approval", decisions 4, 5 and 8, Slice 9's acceptance). Real scratch folders and a real database; the
// provider is a fake whose replies are scripted. The Trash cases use the real Trash of the account running the tests, with made-up files only, and take their own files out again.
// Expected values are HARDCODED. Tests/LuskoFilerMutations.sh breaks each protection that stops a file being lost and requires the named case to fail.

import CoreGraphics
import Darwin
import Foundation

private final class TrashProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    var fit: @Sendable (LuskoAIRequest, [String]) -> LuskoJSONValue

    init(fit: @escaping @Sendable (LuskoAIRequest, [String]) -> LuskoJSONValue) { self.fit = fit }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        let ids = Self.ids(in: request)
        let json: LuskoJSONValue
        if request.trace.stage == "read" {
            json = .object(["records": .array(ids.map { .object(["id": .string($0), "record": .string("A made-up document called \($0)."), "date": "2026-07-22", "dateFrom": "test"]) })])
        } else { json = fit(request, ids) }
        return LuskoAIResponse(text: "", json: json, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }

    static func ids(in request: LuskoAIRequest) -> [String] {
        let text = request.messages.last?.text ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"<<<FILE [0-9a-f]+ id="([^"]+)">>>"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    static func reply(_ doing: String, sure: String? = nil) -> @Sendable (LuskoAIRequest, [String]) -> LuskoJSONValue {
        { _, ids in
            .object(["files": .array(ids.map { id in
                var row: [String: LuskoJSONValue] = ["id": .string(id), "do": .string(doing), "why": "scripted: nothing fits"]
                if let sure { row["sure"] = .string(sure) }
                return .object(row)
            })])
        }
    }
}

private struct NoRender: FilerRendering {
    func frames(path: String, count: Int, side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
    func pages(path: String, pages: [Int], side: Int, quality: Double, timeout: TimeInterval) -> [FilerShot] { [] }
}

private struct NoVision: LuskoVisionPerforming {
    func recognizeText(in image: CGImage) -> String { "" }
    func classify(_ image: CGImage, limit: Int) -> [String] { [] }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum LuskoFilerTrashTests {
    static let caseNames = ["testTrashIsOffUntilSetUpAndAgreed", "testOnlyAFileWithNoHomeIsEverListed", "testAgeIsTheLatestSignalAndAMissingOneNeverAgesAFile",
                            "testATooNewFileGetsNoInboxRowUntilTheDailyCheck", "testTrashLandsInTheTrashByteIdenticalAndRestoresFromHistory", "testTrashRefusesAChangedOrTouchedFile",
                            "testRemovedFromTheTrashCannotBePutBack", "testNothingReachesTrashWithoutAClick", "testTheFinderSettingIsAHint", "testInboxTakesATrashClickOnlyForTrashRows",
                            "testANoteAndItsFileInOneRunUndoTogether", "testUndoAsksFinderOnlyWhenMacOSGuardsTheTrash"]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerTrashTests"
        suite.run("\(t).testTrashIsOffUntilSetUpAndAgreed") { setUp(suite) }
        suite.run("\(t).testOnlyAFileWithNoHomeIsEverListed") { whoIsListed(suite) }
        suite.run("\(t).testAgeIsTheLatestSignalAndAMissingOneNeverAgesAFile") { age(suite) }
        suite.run("\(t).testATooNewFileGetsNoInboxRowUntilTheDailyCheck") { tooNew(suite) }
        suite.run("\(t).testTrashLandsInTheTrashByteIdenticalAndRestoresFromHistory") { landsAndRestores(suite) }
        suite.run("\(t).testTrashRefusesAChangedOrTouchedFile") { refuses(suite) }
        suite.run("\(t).testRemovedFromTheTrashCannotBePutBack") { removedFromTrash(suite) }
        suite.run("\(t).testNothingReachesTrashWithoutAClick") { needsAClick(suite) }
        suite.run("\(t).testTheFinderSettingIsAHint") { finder(suite) }
        suite.run("\(t).testInboxTakesATrashClickOnlyForTrashRows") { inboxClick(suite) }
        suite.run("\(t).testANoteAndItsFileInOneRunUndoTogether") { sharedRun(suite) }
        suite.run("\(t).testUndoAsksFinderOnlyWhenMacOSGuardsTheTrash") { guardedTrash(suite) }
        return caseNames.count
    }

    // MARK: 12. macOS guards ~/.Trash: Undo asks Finder only for a permission refusal, and a file that cannot come out stays put

    /// Sends the file into a scratch `.Trash` folder, as the real mover sends it into ~/.Trash, so the test can lock that folder the way macOS guards the real one.
    private struct ScratchTrashMover: FilerMoving {
        var trashFolder: String
        func apply(_ request: FilerMoveRequest, grant: FilerGrant) -> FilerMoveOutcome { .refused("not used") }
        func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
            let to = trashFolder + "/" + (request.fromPath as NSString).lastPathComponent
            do { try FileManager.default.moveItem(atPath: request.fromPath, toPath: to) } catch { return .failed("scratch trash failed: \(error)") }
            return .moved(FilerMoved(op: LuskoRuleJournalOp(kind: .trash, from: request.fromPath, to: to, fileKey: LuskoRuleLiveProbe().fileKey(to)), createdFolders: [], destination: to, sha: nil))
        }
    }

    private static func guardedTrash(_ suite: TestSuite) {
        let name = "guarded"
        // the refusals that mean "macOS said no", and the ones that do not
        suite.expect(FilerTrashRestore.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: 1)), "\(name): EPERM is a refusal")
        suite.expect(FilerTrashRestore.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: 13)), "\(name): EACCES is a refusal")
        suite.expect(FilerTrashRestore.isPermissionRefusal(NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 1)])), "\(name): a Cocoa 513 over EPERM is a refusal")
        suite.expect(!FilerTrashRestore.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: 2)), "\(name): ENOENT is not")
        suite.expect(!FilerTrashRestore.isPermissionRefusal(NSError(domain: NSPOSIXErrorDomain, code: 28)), "\(name): ENOSPC is not")
        suite.expect(FilerTrashRestore.stayedWords(name: "old-quote.pdf", detail: "").hasPrefix("Can't put this back: macOS will not let Lusko move old-quote.pdf out of the Trash."), "\(name): the words name the file")
        suite.expect(FilerTrashRestore.stayedWords(name: "old-quote.pdf", detail: "").contains("It is still in the Trash, untouched."), "\(name): and say it is safe")

        for refused in [false, true] {
            let label = refused ? "Finder refuses" : "Finder obliges"
            guard let e = env("guarded\(refused)"), let a = readFile(e, "old-quote.pdf", "Made-up bytes for a guarded Trash, \(label).") else { suite.expect(false, "\(name): env"); continue }
            defer { cleanup(e) }
            let scratch = e.watched.deletingLastPathComponent().appendingPathComponent(".Trash").path
            try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
            defer { _ = chmod(scratch, 0o700); try? FileManager.default.removeItem(atPath: scratch) }
            let before = sha(a.path)
            guard let p = listed(e, a), case .success(let item) = FilerTrashBuilder.item(proposal: p, file: a, settings: trashOn, store: e.store, now: now, signals: old) else { suite.expect(false, "\(name): item"); continue }
            let asked = Box<[String]>([])
            let applier = FilerApplier(store: e.store, mover: ScratchTrashMover(trashFolder: scratch), restoreViaFinder: { from, to in
                asked.value.append(from)
                if refused { return .failure(FilerTrashRestore.stayedWords(name: "old-quote.pdf", detail: FilerTrashRestore.notAllowedDetail)) }
                _ = chmod(scratch, 0o700)          // Finder is allowed where the app is not
                do { try FileManager.default.moveItem(atPath: from, toPath: to); return .restored } catch { return .failure("Finder could not: \(error)") }
            })
            let result = applier.trash([item], approval: approval(), title: "t", source: "inbox")
            let inTrash = scratch + "/old-quote.pdf"
            suite.expect(result.moved == [a.id] && exists(inTrash) && !exists(a.path), "\(name)/\(label): the file is in the guarded Trash: \(result)")
            _ = chmod(scratch, 0o500)             // macOS's guard: nothing can be taken out of it
            let report = applier.undo(runID: result.runID)
            suite.expect(asked.value == [inTrash], "\(name)/\(label): Finder was asked once, for the file in the Trash: \(asked.value)")
            if refused {
                suite.expect(report.restored == 0 && report.blocked.count == 1 && report.blocked[0].words.contains("It is still in the Trash, untouched.") && report.blocked[0].words.contains("Automation"), "\(name)/\(label): Undo says why: \(report)")
                _ = chmod(scratch, 0o700)
                suite.expect(exists(inTrash) && !exists(a.path) && sha(inTrash) == before, "\(name)/\(label): the file is untouched in the Trash")
                suite.expect(e.store.runFiles(runID: result.runID).first?.state == "done", "\(name)/\(label): and its row stays done, so Undo can be tried again")
            } else {
                suite.expect(report.restored == 1 && report.blocked.isEmpty, "\(name)/\(label): Undo restored it: \(report)")
                suite.expect(exists(a.path) && sha(a.path) == before && !exists(inTrash), "\(name)/\(label): back at the same path with the same SHA-256")
                suite.expect(e.store.runFiles(runID: result.runID).first?.state == "undone", "\(name)/\(label): row undone")
            }
        }
        // A refusal that is not about permission, or a file that is not in a Trash, never reaches Finder.
        guard let e = env("guardedplain"), let a = readFile(e, "plain.txt", "Made-up bytes, moved by the plain path.") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        let asked = Box<Int>(0)
        let applier = FilerApplier(store: e.store, restoreViaFinder: { _, _ in asked.value += 1; return .restored })
        guard let p = listed(e, a), case .success(let item) = FilerTrashBuilder.item(proposal: p, file: a, settings: trashOn, store: e.store, now: now, signals: old) else { suite.expect(false, "\(name): item"); return }
        let result = applier.trash([item], approval: approval(), title: "t", source: "inbox")
        let trashed = e.store.runFiles(runID: result.runID).first?.decoded?.journal?.ops.first?.to ?? ""
        defer { try? FileManager.default.removeItem(atPath: trashed) }
        let report = applier.undo(runID: result.runID)
        suite.expect(report.restored == 1 && asked.value == 0 && exists(a.path), "\(name): when the plain move works Finder is never asked: \(report), asked \(asked.value)")
    }

    // MARK: 11. the applier's shared run (a note and its file, Slice 5A) still works after the Trash refactor

    private static func sharedRun(_ suite: TestSuite) {
        let name = "sharedrun"
        guard let e = env("sharedrun"), let a = readFile(e, "pic.txt", "Made-up picture stand-in.") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        let before = sha(a.path)
        // The note is already in the run, as the note applier leaves it.
        guard let run = try? e.store.createRun(kind: "approved", title: "Made 1 note and filed 1 file", source: "inbox") else { suite.expect(false, "\(name): run"); return }
        let noteRequest = FilerMoveRequest(fileID: 0, fromPath: "", fileKey: "", forHash: "", contentSHA: nil, placePath: e.out.path, folder: "", name: "note", op: .copy)
        _ = try? e.store.addRunFile(runID: run, fileID: 0, name: "A note", description: "", fromPath: "", toPath: "", op: "note", tx: FilerRunFileTx(request: noteRequest), state: "done")
        let facts = FilerDiscovery.facts(forPath: a.path)
        let request = FilerMoveRequest(fileID: a.id, fromPath: a.path, fileKey: facts?.fileKey ?? "", forHash: facts.map { FilerExtractor.hash(size: $0.size, modified: $0.modified) } ?? "", contentSHA: before,
                                       placePath: e.out.path, folder: "Gear", name: "pic.txt", op: .move)
        let item = FilerApplyItem(request: request, name: "pic.txt", description: "", placeName: "Filer-root", folderID: "f1")
        let result = FilerApplier(store: e.store).applyEach([(item, .person(approval()))], title: "t", source: "inbox", kind: "approved", existingRun: run)
        suite.expect(result.runID == run && result.moved == [a.id], "\(name): the file goes into the run that already holds the note: \(result)")
        suite.expect(e.store.runFiles(runID: run).map(\.op) == ["note", "move"] && e.store.runs().count == 1, "\(name): one run with both rows, and no second run")
        suite.expect(exists(e.out.path + "/Gear/pic.txt") && !exists(a.path), "\(name): the file moved")
        let report = FilerApplier(store: e.store).undo(runID: run)
        suite.expect(report.restored == 1 && exists(a.path) && sha(a.path) == before && !exists(e.out.path + "/Gear/pic.txt"), "\(name): Undo Run puts the file back from the same run: \(report)")
        suite.expect(e.store.runFiles(runID: run).first { $0.op == "move" }?.state == "undone", "\(name): and marks its row undone")
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var watched: URL
        var out: URL
        var setup: FilerWorkbenchSetup
    }

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-trash-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let watched = dir.appendingPathComponent("Downloads", isDirectory: true), out = dir.appendingPathComponent("Filer-root", isDirectory: true)
        try? FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let store = try? FilerStore(directory: dir.appendingPathComponent("filer", isDirectory: true)) else { return nil }
        var setup = FilerWorkbenchSetup()
        setup.folder = watched.path
        setup.folderID = "f1"
        setup.output = out.path
        setup.outputKey = "o1"
        setup.providerID = "fake"
        setup.organizing = "File these."
        setup.reading = "Read each file."
        setup.readModel = "fake-model"; setup.pictureModel = "fake-model"; setup.organizeModel = "fake-model"
        setup.apply = "move"
        setup.organize.fitSettleSeconds = 0
        return Env(dir: dir, store: store, watched: watched, out: out, setup: setup)
    }

    private static func cleanup(_ env: Env) { try? FileManager.default.removeItem(at: env.dir) }

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static func ago(_ days: Int) -> Date { now.addingTimeInterval(-Double(days) * 86_400) }
    private static let old: @Sendable (String) -> FilerTrashSignals = { _ in FilerTrashSignals(modified: now.addingTimeInterval(-200 * 86_400), added: now.addingTimeInterval(-200 * 86_400)) }
    private static let fresh: @Sendable (String) -> FilerTrashSignals = { _ in FilerTrashSignals(modified: now.addingTimeInterval(-3 * 86_400), added: now.addingTimeInterval(-3 * 86_400)) }
    private static let trashOn = FilerTrashSettings(on: true, afterDays: 30)

    private static func sha(_ path: String) -> String? { FilerDeepExtractor.sha256(path: path, size: Int64.max / 2, limit: Int64.max) }
    private static func exists(_ path: String) -> Bool { FilerDiscovery.exists(path) }
    private static func approval(_ what: String = "a test") -> PersonApproval { FilerPersonCommands.approval(what: what) }

    @discardableResult
    private static func arrival(_ e: Env, _ name: String, _ content: String = "A made-up tax return for 2026.") -> FilerFileRow? {
        let url = e.watched.appendingPathComponent(name)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f1", origin: "watched", arrival: true, generation: e.store.beginScan())
        return e.store.row(path: url.path)
    }

    /// An arrival that has already been read (its text is content), for the cases that start from a listed proposal.
    private static func readFile(_ e: Env, _ name: String, _ content: String = "A made-up tax return for 2026.") -> FilerFileRow? {
        guard let row = arrival(e, name, content) else { return nil }
        e.store.markRead(id: row.id, state: FilerReadState.content)
        return e.store.row(id: row.id)
    }

    private static func config(_ e: Env, mode: FilerFolderMode, trash: Bool) -> FilerConfig {
        var c = FilerConfig()
        c.folders = [FilerFolder(id: "f1", path: e.watched.path, mode: mode)]
        c.folders[0].autoVersion = 1
        if trash {
            c.whenNothingFits.noRule = .trash
            c.whenNothingFits.trashAfterDays = 30
        }
        return c
    }

    /// One fit pass over the arrivals.
    private static func fitPass(_ e: Env, _ provider: TrashProvider, mode: FilerFolderMode = .ask, trash: Bool, signals: @escaping @Sendable (String) -> FilerTrashSignals) -> FilerFitResult? {
        let cfg = config(e, mode: mode, trash: trash)
        let setup = e.setup
        let result = Box<FilerFitResult?>(nil)
        let organizer = FilerOrganizer(store: e.store, config: { cfg }, folderPaths: { ["f1": e.watched.path] }, setup: { _ in .success(setup) },
                                       providers: { _ in .success(FilerWorkbenchProviders(read: provider, organize: provider, picturesAllowed: false)) },
                                       pacing: { (1_000_000, true, false) }, now: { now }, renderer: NoRender(), vision: NoVision(), home: e.dir.path, account: "samtest", trashSignals: signals)
        organizer.onFit = { result.value = $0 }
        organizer.start()
        let done = DispatchSemaphore(value: 0)
        Task { organizer.kick(); _ = await organizer.drain(timeout: 20); done.signal() }
        done.wait()
        organizer.stop()
        return result.value
    }

    /// A listed proposal for `file`, as the fit pass would have saved it.
    private static func listed(_ e: Env, _ file: FilerFileRow) -> FilerProposal? {
        let forHash = FilerExtractor.hash(size: file.size, modified: file.modified)
        guard let id = try? e.store.saveProposal(FilerProposalInput(fileID: file.id, bucket: .trash, outcome: "no_home", certainty: .proposed, ruleID: nil, ruleText: nil, newName: nil, destKey: nil,
                                                                    destDir: nil, newFolder: false, why: "scripted", rulesetHash: "", forHash: forHash, problem: nil)) else { return nil }
        return e.store.proposal(id: id)
    }

    // MARK: 1. off by default, and on only from the sheet with the box ticked

    private static func setUp(_ suite: TestSuite) {
        let name = "setup"
        let base = FilerConfig()
        suite.expect(base.whenNothingFits.noRule == .archive && FilerTrashSettings(base.whenNothingFits).on == false, "\(name): Trash is off by default")
        suite.expect(FilerRulesState(config: base).trashOn == false, "\(name): and the Rules page says so")
        // A plain setting cannot turn it on.
        if case .failure(let why) = FilerRuleEditing.setNoRule(.trash, in: base) { suite.expect(why == .trashNeedsSetup, "\(name): a plain setting is refused") } else { suite.expect(false, "\(name): a plain setting is refused") }
        // The sheet's rule: no tick, no Trash.
        if case .failure(let why) = FilerRuleEditing.settingUpTrash(afterDays: 30, agreed: false, in: base) { suite.expect(why == .trashNeedsAgreement, "\(name): without the box ticked it is refused") } else { suite.expect(false, "\(name): without the box ticked it is refused") }
        if case .failure(let why) = FilerRuleEditing.settingUpTrash(afterDays: 45, agreed: true, in: base) { suite.expect(why == .badTrashDays, "\(name): a wait that is not in the list is refused") } else { suite.expect(false, "\(name): a wait that is not in the list is refused") }
        if case .success(let on) = FilerRuleEditing.settingUpTrash(afterDays: 90, agreed: true, in: base) {
            suite.expect(on.whenNothingFits.noRule == .trash && on.whenNothingFits.trashAfterDays == 90 && FilerRulesState(config: on).trashOn && FilerRulesState(config: on).trashAfterDays == 90, "\(name): ticked and from the list, it turns on")
            suite.expect(FilerRuleEditing.turningOffTrash(in: on).whenNothingFits.noRule == .archive, "\(name): and turning it off is always allowed")
        } else { suite.expect(false, "\(name): ticked and from the list, it turns on") }
        // The model does not trust its view.
        let applied = Box<[Int]>([])
        let model = FilerTrashModel(days: 60, finder: false, count: { $0 * 2 }, apply: { applied.value.append($0); return true })
        suite.expect(model.canSetUp == false && model.days == 60, "\(name): the button is off until the box is ticked")
        suite.expect(model.setUp() == false && applied.value.isEmpty, "\(name): and pressing it anyway does nothing")
        model.agreed = true
        suite.expect(model.canSetUp && model.setUp() && applied.value == [60], "\(name): ticked, it sets up with the chosen wait: \(applied.value)")
        suite.expect(model.countLabel(30) == "60 files in watched folders last changed over 30 days ago", "\(name): each wait shows its count: \(model.countLabel(30))")
        suite.expect(FilerTrashModel.safety.count == 5 && FilerTrashModel.safety[3] == "Nothing goes to the Trash until you click Move to Trash. Automatic folders ask you too.", "\(name): the safety list is sentence for sentence")
    }

    // MARK: 2. who is ever listed

    private static func whoIsListed(_ suite: TestSuite) {
        let name = "listed"
        func verdict(_ doing: FilerPlanRow.Doing = .noHome, said: String = "", problem: String? = nil, read: String = FilerReadState.content, path: String = "/Users/x/Downloads/a.pdf",
                     settings: FilerTrashSettings = trashOn, signals: FilerTrashSignals = old("")) -> FilerTrashVerdict {
            FilerTrashPolicy.verdict(doing: doing, said: said, problem: problem, readState: read, path: path, settings: settings, signals: signals, now: now)
        }
        suite.expect(verdict() == .ready(days: 200), "\(name): no home, read, old enough: ready (\(verdict()))")
        suite.expect(verdict(read: FilerReadState.listing) == .ready(days: 200), "\(name): an archive listing counts as read")
        suite.expect(verdict(said: "sure") == .ready(days: 200) && verdict(said: "fair") == .ready(days: 200), "\(name): how sure Filer says it is drives nothing, except unsure")
        if case .no = verdict(said: "unsure") {} else { suite.expect(false, "\(name): an unsure file is never listed") }
        if case .no = verdict(said: "Unsure") {} else { suite.expect(false, "\(name): in any case") }
        if case .no = verdict(.hold) {} else { suite.expect(false, "\(name): a file Filer left for the person is never listed") }
        if case .no = verdict(.place) {} else { suite.expect(false, "\(name): a file with a place is not a Trash file") }
        if case .no = verdict(problem: "bad answer") {} else { suite.expect(false, "\(name): a row with a problem is never listed") }
        for state in [FilerReadState.nameOnly, FilerReadState.unreadable, FilerReadState.waiting, FilerReadState.new] {
            if case .no = verdict(read: state) {} else { suite.expect(false, "\(name): a file whose read state is \(state) is never listed") }
        }
        if case .no = verdict(settings: FilerTrashSettings(on: false, afterDays: 30)) {} else { suite.expect(false, "\(name): with Trash off nothing is listed") }
        if case .no = verdict(path: "/Users/x/.Trash/a.pdf") {} else { suite.expect(false, "\(name): a file already in the Trash is not listed") }
        suite.expect(verdict(signals: fresh("")) == .waits(days: 3), "\(name): a file used 3 days ago waits: \(verdict(signals: fresh("")))")
        suite.expect(verdict(signals: FilerTrashSignals(modified: ago(30), added: ago(30))) == .ready(days: 30) && verdict(signals: FilerTrashSignals(modified: ago(29), added: ago(29))) == .waits(days: 29),
                     "\(name): the wait is inclusive: 30 days is ready and 29 is not")
        suite.expect(FilerTrashPolicy.readyWords(days: 94) == "No place fits, and it has not been opened or changed for 94 days, as far as macOS can tell.", "\(name): the row's words")
    }

    // MARK: 3. how old (decision 4)

    private static func age(_ suite: TestSuite) {
        let name = "age"
        func days(_ s: FilerTrashSignals) -> Int? { FilerTrashAge.days(s, now: now) }
        suite.expect(days(FilerTrashSignals(modified: ago(100), added: ago(100))) == 100, "\(name): modified and added agree")
        suite.expect(days(FilerTrashSignals(modified: ago(100), added: ago(10))) == 10, "\(name): a file added 10 days ago is 10 days old, whatever its content time says")
        suite.expect(days(FilerTrashSignals(modified: ago(100), added: ago(100), spotlightLastUsed: ago(5))) == 5, "\(name): Spotlight's last-used date counts")
        suite.expect(days(FilerTrashSignals(modified: ago(100), added: ago(100), spotlightLastUsed: ago(5), lastUsedAttribute: ago(2))) == 2, "\(name): so does the app's last-used attribute")
        suite.expect(days(FilerTrashSignals(modified: ago(100))) == 100, "\(name): a signal macOS does not have is left out")
        suite.expect(days(FilerTrashSignals(modified: nil, added: ago(100), spotlightLastUsed: ago(100))) == nil, "\(name): with no modification time nothing can be said, so the file is never old enough")
        suite.expect(days(FilerTrashSignals(modified: now.addingTimeInterval(86_400 * 3))) == 0, "\(name): a date in the future is zero days")
        // The real reader, on a real file.
        guard let e = env("age") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let f = arrival(e, "old.txt") else { suite.expect(false, "\(name): file"); return }
        let backdated = Date().addingTimeInterval(-200 * 86_400)
        var times = [timespec(tv_sec: Int(backdated.timeIntervalSince1970), tv_nsec: 0), timespec(tv_sec: Int(backdated.timeIntervalSince1970), tv_nsec: 0)]
        _ = utimensat(AT_FDCWD, f.path, &times, 0)
        let read = FilerTrashSignalReader.read(path: f.path)
        suite.expect(read.modified.map { abs($0.timeIntervalSince(backdated)) < 2 } == true, "\(name): the real modification time is read")
        suite.expect(read.added.map { abs($0.timeIntervalSinceNow) < 120 } == true, "\(name): and so is the date it was added, which is now: a file that only just arrived is not old")
        suite.expect(FilerTrashAge.days(read, now: Date()) == 0, "\(name): so a backdated file that arrived today is 0 days old")
        suite.expect(read.lastUsedAttribute == nil, "\(name): no last-used attribute until an app sets one")
        suite.expect(FilerTrashSignalReader.writeAttribute(path: f.path, date: Date(timeIntervalSince1970: 1_700_000_000)), "\(name): the attribute can be written")
        suite.expect(FilerTrashSignalReader.read(path: f.path).lastUsedAttribute == Date(timeIntervalSince1970: 1_700_000_000), "\(name): and is read back as the date it holds")
        // Anything that is not a 16-byte timespec is ignored.
        _ = setxattr(f.path, FilerTrashSignalReader.lastUsedAttributeName, "junk", 4, 0, XATTR_NOFOLLOW)
        suite.expect(FilerTrashSignalReader.attributeDate(path: f.path) == nil, "\(name): a malformed attribute is ignored")
    }

    // MARK: 4. a file too new, and the daily check

    private static func tooNew(_ suite: TestSuite) {
        let name = "toonew"
        guard let e = env("toonew") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let young = arrival(e, "young.txt"), let ancient = arrival(e, "ancient.txt", "A different made-up page.") else { suite.expect(false, "\(name): files"); return }
        let signals: @Sendable (String) -> FilerTrashSignals = { $0.hasSuffix("young.txt") ? fresh($0) : old($0) }
        guard fitPass(e, TrashProvider(fit: TrashProvider.reply("no_home")), trash: true, signals: signals) != nil else { suite.expect(false, "\(name): a fit pass"); return }
        let open = e.store.openProposals()
        suite.expect(open.count == 1 && open[0].fileID == ancient.id && open[0].bucket == .trash && open[0].certainty == .proposed, "\(name): the old file is listed, the new one is not: \(open.map(\.fileName))")
        suite.expect(open.first?.why.contains("No place fits, and it has not been opened or changed for 200 days, as far as macOS can tell.") == true, "\(name): and says how long: \(open.first?.why ?? "")")
        let waiting = e.store.waitingTrashProposals()
        suite.expect(waiting.count == 1 && waiting[0].fileID == young.id && waiting[0].state == "waiting", "\(name): the new one is kept, not shown")
        suite.expect(e.store.openProposal(fileID: young.id) == nil && e.store.arrivalCandidates(limit: 10).isEmpty, "\(name): no Inbox row, and it is not asked about again")
        suite.expect(exists(young.path) && exists(ancient.path), "\(name): nothing moved")
        // The daily check, a week early: still waiting.
        let early = FilerTrashCheck.run(store: e.store, settings: trashOn, now: now, signals: signals)
        suite.expect(early == FilerTrashCheck.Report(listed: 0, stillWaiting: 1, dropped: 0, returned: 0) && e.store.openProposal(fileID: young.id) == nil, "\(name): a check while it is still new lists nothing: \(early)")
        // Once old enough it is listed.
        let later = FilerTrashCheck.run(store: e.store, settings: trashOn, now: now, signals: old)
        suite.expect(later.listed == 1, "\(name): a check once it is old enough lists it: \(later)")
        let listedNow = e.store.openProposal(fileID: young.id)
        suite.expect(listedNow?.bucket == .trash && listedNow?.why == "No place fits, and it has not been opened or changed for 200 days, as far as macOS can tell." && e.store.waitingTrashProposals().isEmpty, "\(name): as Ready for Trash: \(listedNow?.why ?? "nil")")
        // A listed file that was touched since goes back to Needs a look.
        let touched = FilerTrashCheck.run(store: e.store, settings: trashOn, now: now, signals: fresh)
        suite.expect(touched.returned == 2 && e.store.openProposals().allSatisfy { $0.bucket == .look }, "\(name): touched since it was listed, it is not ready: \(touched)")
        // Turning Trash off takes the rest of the list back too.
        guard let again = readFile(e, "again.txt","Yet another made-up page."), let proposal = listed(e, again) else { suite.expect(false, "\(name): third file"); return }
        let off = FilerTrashCheck.run(store: e.store, settings: FilerTrashSettings(on: false, afterDays: 30), now: now, signals: old)
        suite.expect(off.returned == 1 && e.store.proposal(id: proposal.id)?.bucket == .look && e.store.proposal(id: proposal.id)?.why == "Trash is off now, so this waits for you.", "\(name): with Trash off, nothing stays listed: \(off)")
    }

    // MARK: 5. a file in the real Trash, byte for byte, and back from History

    private static func landsAndRestores(_ suite: TestSuite) {
        let name = "lands"
        guard let e = env("lands") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let a = readFile(e, "never-opened.txt","Made-up bytes that nobody opened, line one.\nLine two.\n"), let p = listed(e, a) else { suite.expect(false, "\(name): file"); return }
        let before = sha(a.path)
        guard case .success(let item) = FilerTrashBuilder.item(proposal: p, file: a, settings: trashOn, store: e.store, now: now, signals: old) else { suite.expect(false, "\(name): a request is built"); return }
        suite.expect(item.request.fromPath == a.path && item.request.name == "never-opened.txt" && item.placeName == "Trash", "\(name): the request names this file and the Trash")
        let result = FilerApplier(store: e.store).trash([item], approval: approval("Moved 1 file to the Trash"), title: "Moved 1 file to the Trash", source: "inbox")
        suite.expect(result.moved == [a.id] && result.refused.isEmpty && result.failed.isEmpty, "\(name): it went: \(result)")
        let rows = e.store.runFiles(runID: result.runID)
        let journal = rows.first?.decoded?.journal?.ops.first
        let trashed = journal?.to ?? ""
        defer { try? FileManager.default.removeItem(atPath: trashed) }     // the test's own file
        suite.expect(!exists(a.path), "\(name): it is gone from where it was")
        suite.expect(trashed.hasPrefix(NSHomeDirectory() + "/.Trash/") && exists(trashed), "\(name): it is in ~/.Trash: \(trashed)")
        suite.expect(before != nil && sha(trashed) == before, "\(name): and byte identical (SHA-256)")
        suite.expect(journal?.kind == .trash && journal?.from == a.path, "\(name): the journal says trash, from where it was")
        suite.expect(rows.first?.op == "trash" && rows.first?.state == "done" && e.store.runInfo(id: result.runID)?.kind == "approved", "\(name): History files it as an approved run of op trash")
        suite.expect(e.store.row(id: a.id) == nil, "\(name): and Library forgets it")
        // Undo puts it back from the Trash.
        let applier = FilerApplier(store: e.store)
        suite.expect(applier.undoStatus(of: rows[0]) == nil, "\(name): History offers Undo while it is there")
        let report = applier.undo(runID: result.runID)
        suite.expect(report.restored == 1 && report.blocked.isEmpty, "\(name): Undo puts it back: \(report)")
        suite.expect(exists(a.path) && sha(a.path) == before && !exists(trashed), "\(name): at the same path, byte identical, and no longer in the Trash")
        // A trash is not redone: the Trash needs a fresh click on a fresh listing.
        suite.expect(applier.redoItems(runID: result.runID).isEmpty, "\(name): Redo does not send it back to the Trash")
    }

    // MARK: 6. a file that changed, or was touched, or is not a plain file, is left alone

    private static func refuses(_ suite: TestSuite) {
        let name = "refuses"
        guard let e = env("refuses") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let a = readFile(e, "changed.txt","Made-up original text."), let pa = listed(e, a) else { suite.expect(false, "\(name): file"); return }
        // Touched since it was listed: refused when the request is built.
        if case .failure(let why) = FilerTrashBuilder.item(proposal: pa, file: a, settings: trashOn, store: e.store, now: now, signals: fresh) {
            suite.expect(why.text == FilerTrashBuilder.touched, "\(name): a file used since it was listed is not sent: \(why.text)")
        } else { suite.expect(false, "\(name): a file used since it was listed is not sent") }
        if case .failure(let why) = FilerTrashBuilder.item(proposal: pa, file: a, settings: FilerTrashSettings(on: false, afterDays: 30), store: e.store, now: now, signals: old) {
            suite.expect(why.text == FilerTrashBuilder.trashOff, "\(name): with Trash off nothing is sent")
        } else { suite.expect(false, "\(name): with Trash off nothing is sent") }
        guard case .success(var item) = FilerTrashBuilder.item(proposal: pa, file: a, settings: trashOn, store: e.store, now: now, signals: old) else { suite.expect(false, "\(name): request"); return }
        // The real mover; if a broken one ever does send a file to the real Trash, the test takes its own made-up file out again.
        struct CleaningMover {
            let real = FilerMover()
            func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome {
                let outcome = real.trash(request, approval: approval)
                if case .moved(let landed) = outcome { try? FileManager.default.removeItem(atPath: landed.destination) }
                return outcome
            }
        }
        let mover = CleaningMover()
        // The bytes changed in place, with the same size and time.
        item.request.contentSHA = sha(a.path)
        let before = FilerDiscovery.facts(forPath: a.path)
        if let handle = FileHandle(forWritingAtPath: a.path) { try? handle.truncate(atOffset: 0); try? handle.write(contentsOf: Data("Made-up replaced text!".utf8)); try? handle.close() }
        var times = [timespec(tv_sec: Int(before?.modified ?? 0), tv_nsec: 0), timespec(tv_sec: Int(before?.modified ?? 0), tv_nsec: 0)]
        _ = utimensat(AT_FDCWD, a.path, &times, 0)
        item.request.forHash = FilerDiscovery.facts(forPath: a.path).map { FilerExtractor.hash(size: $0.size, modified: $0.modified) } ?? ""
        let changed = mover.trash(item.request, approval: approval())
        suite.expect(changed == .refused(FilerMover.contentWords) && exists(a.path), "\(name): bytes that changed since Filer read the file wait: \(changed)")
        // A different file at the same path (another inode).
        item.request.fileKey = "0:0"
        suite.expect(mover.trash(item.request, approval: approval()) == .refused(FilerMover.changedWords) && exists(a.path), "\(name): a different file at the path waits")
        // The file's size changed.
        item.request.fileKey = FilerDiscovery.facts(forPath: a.path)?.fileKey ?? ""
        item.request.forHash = "1:1"
        suite.expect(mover.trash(item.request, approval: approval()) == .refused(FilerMover.changedWords) && exists(a.path), "\(name): a file that is no longer as it was listed waits")
        // A link is not a plain file, and what it points at is not touched.
        let target = e.watched.appendingPathComponent("target.txt")
        try? "Made-up target".write(to: target, atomically: true, encoding: .utf8)
        let link = e.watched.appendingPathComponent("link.txt")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        var linked = item.request
        linked.fromPath = link.path
        suite.expect(mover.trash(linked, approval: approval()) == .refused(FilerPlanner.sourceGone) && exists(target.path) && exists(link.path), "\(name): a link is refused and its target untouched")
        // A file already in a Trash.
        let bin = e.dir.appendingPathComponent(".Trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let inBin = bin.appendingPathComponent("already.txt")
        try? "Made-up, already in a Trash".write(to: inBin, atomically: true, encoding: .utf8)
        var request = item.request
        request.fromPath = inBin.path
        suite.expect(mover.trash(request, approval: approval()) == .refused(FilerMover.inATrashWords) && exists(inBin.path), "\(name): a file already in a Trash is left alone")
        // A file that is gone.
        var gone = item.request
        gone.fromPath = e.watched.appendingPathComponent("nothing-here.txt").path
        suite.expect(mover.trash(gone, approval: approval()) == .refused(FilerPlanner.sourceGone), "\(name): a file that is gone is a refusal")
    }

    // MARK: 7. items removed from the Trash show as can't be put back

    private static func removedFromTrash(_ suite: TestSuite) {
        let name = "removed"
        guard let e = env("removed") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let a = readFile(e, "emptied.txt", "Made-up bytes, emptied away."), let b = readFile(e, "swapped.txt","Made-up bytes, swapped for a stranger."),
              let pa = listed(e, a), let pb = listed(e, b),
              case .success(let ia) = FilerTrashBuilder.item(proposal: pa, file: a, settings: trashOn, store: e.store, now: now, signals: old),
              case .success(let ib) = FilerTrashBuilder.item(proposal: pb, file: b, settings: trashOn, store: e.store, now: now, signals: old) else { suite.expect(false, "\(name): files"); return }
        let applier = FilerApplier(store: e.store)
        let run1 = applier.trash([ia], approval: approval(), title: "t", source: "inbox")
        let run2 = applier.trash([ib], approval: approval(), title: "t", source: "inbox")
        guard let rowA = e.store.runFiles(runID: run1.runID).first, let rowB = e.store.runFiles(runID: run2.runID).first,
              let trashedA = rowA.decoded?.journal?.ops.first?.to, let trashedB = rowB.decoded?.journal?.ops.first?.to else { suite.expect(false, "\(name): both went"); return }
        defer { try? FileManager.default.removeItem(atPath: trashedA); try? FileManager.default.removeItem(atPath: trashedB) }
        suite.expect(exists(trashedA) && exists(trashedB) && !exists(a.path) && !exists(b.path), "\(name): both are in the Trash")
        // Emptied: the test removes its own file from the Trash, as emptying the Trash would.
        try? FileManager.default.removeItem(atPath: trashedA)
        suite.expect(applier.undoStatus(of: rowA) == FilerApplier.notInTheTrash, "\(name): History shows it can't be put back: \(applier.undoStatus(of: rowA) ?? "nil")")
        let report = applier.undo(runID: run1.runID)
        suite.expect(report.restored == 0 && report.blocked.count == 1 && report.blocked[0].words == "Can't put this back: it is no longer in the Trash." && !exists(a.path), "\(name): and Undo says the same, and brings nothing back: \(report)")
        suite.expect(FilerApplier.notInTheTrash == "Can't put this back: it is no longer in the Trash.", "\(name): the words")
        // A stranger now sits where it was: it is not the file the run put there, so it is not put back.
        try? FileManager.default.removeItem(atPath: trashedB)
        try? "A stranger's made-up bytes".write(toFile: trashedB, atomically: true, encoding: .utf8)
        let swapped = applier.undo(runID: run2.runID)
        suite.expect(swapped.restored == 0 && swapped.blocked.count == 1 && !exists(b.path) && exists(trashedB), "\(name): a different file at the Trash path is not taken back: \(swapped)")
    }

    // MARK: 8. nothing reaches the Trash without a click

    private static func needsAClick(_ suite: TestSuite) {
        let name = "click"
        guard let e = env("click") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let a = arrival(e, "ready.txt", "Made-up page that nothing fits.") else { suite.expect(false, "\(name): file"); return }
        let before = sha(a.path)
        // An automatic folder, Trash on, an old file with no home. The row is listed, and the gate and the pass leave it for a click.
        guard let fit = fitPass(e, TrashProvider(fit: TrashProvider.reply("no_home")), mode: .auto, trash: true, signals: old) else { suite.expect(false, "\(name): a fit pass"); return }
        let proposal = e.store.openProposals().first
        suite.expect(proposal?.bucket == .trash && fit.rows.first?.doing == .noHome, "\(name): the file is listed as Ready for Trash in an automatic folder")
        var folder = FilerFolder(id: "f1", path: e.watched.path, mode: .auto)
        folder.autoVersion = 1
        let plan = FilerAutoPass.plan(fit: fit, folder: folder, folderPlanHash: fit.planHash, filerPaused: false, stopped: false, movesInLastHour: 0, store: e.store)
        suite.expect(plan.pairs.isEmpty && plan.waits.count == 1 && plan.waits.values.first == FilerAutoPass.trashWaits, "\(name): Auto makes no move for it and says why: \(plan.waits)")
        suite.expect(exists(a.path) && sha(a.path) == before && e.store.runs().isEmpty, "\(name): the file is where it was, byte for byte, and no run was made")
        // Even handed to the mover with an Auto grant, a Trash row can go nowhere: the mover's move call has no Trash in it.
        suite.expect(e.store.openProposals().first?.bucket == .trash, "\(name): and it still waits in Inbox")
        // Compile-level: the Trash call takes a PersonApproval, which only a screen's command can make.
        let root = "Sources/Vorssaint/Lusko/Features/Filer"
        var all: [String] = []
        for sub in ["", "/Live", "/Surface"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root + sub)) ?? []
            all += names.filter { $0.hasSuffix(".swift") }.map { "\(sub.isEmpty ? "" : String(sub.dropFirst()) + "/")\($0)" }
        }
        suite.expect(all.count > 60, "\(name): the scan sees the Filer sources (\(all.count))")
        func code(_ file: String) -> String {
            let raw = (try? String(contentsOfFile: root + "/" + file, encoding: .utf8)) ?? ""
            return raw.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        }
        func users(_ word: String) -> [String] { all.filter { code($0).contains(word) }.sorted() }
        for file in ["FilerMover.swift", "FilerApplier.swift"] {
            let signatures = code(file).split(separator: "\n").filter { $0.contains("func trash(") }
            suite.expect(!signatures.isEmpty && signatures.allSatisfy { $0.contains("approval: PersonApproval") && !$0.contains("FilerGrant") && !$0.contains("FolderAutoGrant") },
                         "\(name): \(file)'s trash call takes a PersonApproval and no grant: \(signatures)")
        }
        suite.expect(code("FilerMover.swift").contains("func trash(_ request: FilerMoveRequest, approval: PersonApproval) -> FilerMoveOutcome"), "\(name): and so does the protocol's")
        suite.expect(users("FilerApplier(store: store).trash(") == ["Live/FilerTrashCommands.swift"], "\(name): only the Trash command calls the applier's trash: \(users("FilerApplier(store: store).trash("))")
        suite.expect(users("mover.trash(") == ["FilerApplier.swift"], "\(name): and only the applier calls the mover's: \(users("mover.trash("))")
        for file in ["FilerAutoPass.swift", "FilerAutoGate.swift", "FilerOrganizer.swift", "FilerTrash.swift", "FilerRules.swift", "FilerRulesModel.swift"] {
            let text = code(file)
            suite.expect(!text.isEmpty, "\(name): \(file) was read")
            for word in ["FilerMover", "FilerApplier", "FilerMoving", "PersonApproval", "trashItem", ".trash(approval"] where file != "FilerAutoPass.swift" || word != "FilerApplier" {
                suite.expect(!text.contains(word), "\(name): \(file) holds no \(word)")
            }
        }
        suite.expect(!code("FilerAutoPass.swift").contains("PersonApproval") && !code("FilerAutoPass.swift").contains("trashItem"), "\(name): Auto's pass has no way to a Trash call")
        suite.expect(users("FilerPersonCommands.approval(") == ["Live/FilerApplyCommands.swift", "Live/FilerTrashCommands.swift"], "\(name): an approval is made by screen commands only: \(users("FilerPersonCommands.approval("))")
        // No erasing call in the executor, the undo path or the Trash code.
        for file in ["FilerMover.swift", "FilerApplier.swift", "FilerTrash.swift", "Live/FilerTrashCommands.swift"] {
            for word in [".removeItem(", "unlink(", "rmdir(", "remove(", "NSWorkspace", "Process(", ".replaceItem("] { suite.expect(!code(file).contains(word), "\(name): \(file) has no \(word)") }
        }
        suite.expect(code("FilerMover.swift").contains("fm.trashItem(at: URL(fileURLWithPath: request.fromPath), resultingItemURL: &landed)"), "\(name): the Trash is reached with the system's trash call, which moves and never erases")
    }

    // MARK: 9. the Finder setting is a hint

    private static func finder(_ suite: TestSuite) {
        let name = "finder"
        suite.expect(FilerFinderTrash.key == "FXRemoveOldTrashItems", "\(name): the key")
        suite.expect(FilerFinderTrash.emptiesItself(read: { key, domain in key == "FXRemoveOldTrashItems" && domain == "com.apple.finder" ? true : nil }) == true, "\(name): on")
        suite.expect(FilerFinderTrash.emptiesItself(read: { _, _ in NSNumber(value: 0) }) == false, "\(name): off")
        suite.expect(FilerFinderTrash.emptiesItself(read: { _, _ in nil }) == false, "\(name): never set means Finder does not empty the Trash")
        suite.expect(FilerFinderTrash.emptiesItself(read: { _, _ in "maybe" }) == nil, "\(name): a value that is not a yes or no is not trusted")
        suite.expect(FilerFinderTrash.footer(true).hasPrefix("Finder is set to empty the Trash after 30 days, so a file Filer puts there is erased for good after that."), "\(name): the footer when it does")
        suite.expect(FilerFinderTrash.footer(false).hasPrefix("Finder does not empty the Trash by itself, as far as macOS reports."), "\(name): and when it does not")
        suite.expect(FilerFinderTrash.footer(nil).hasPrefix("Filer could not tell whether Finder empties the Trash by itself."), "\(name): and when it cannot tell")
        suite.expect(FilerTrashModel(finder: true, apply: { _ in true }).finderNote == FilerFinderTrash.footer(true), "\(name): the sheet shows it")
    }

    // MARK: 10. Inbox

    private static func inboxClick(_ suite: TestSuite) {
        let name = "inbox"
        guard let e = env("inbox") else { suite.expect(false, "\(name): env"); return }
        defer { cleanup(e) }
        guard let a = readFile(e, "to-trash.txt", "Made-up page one."), let b = readFile(e, "to-file.txt","Made-up page two."), let pa = listed(e, a) else { suite.expect(false, "\(name): files"); return }
        guard let pbID = try? e.store.saveProposal(FilerProposalInput(fileID: b.id, bucket: .file, outcome: "place", certainty: .sure, ruleID: nil, ruleText: nil, newName: nil, destKey: nil, destDir: e.out.path,
                                                                      newFolder: false, why: "scripted", rulesetHash: "", forHash: FilerExtractor.hash(size: b.size, modified: b.modified), problem: nil)) else { suite.expect(false, "\(name): second proposal"); return }
        let model = FilerInboxModel(store: e.store)
        model.onApprove = { _ in }
        model.reload()
        let row = model.row(id: pa.id)
        suite.expect(row?.bucket == .trash && row?.destination == "Trash" && row?.canCheck == false, "\(name): the Trash row says Trash and cannot be ticked")
        suite.expect(model.canTrash(row!) == false, "\(name): with no Trash command wired it cannot be sent")
        let sent = Box<[Int64]>([])
        model.onTrash = { sent.value += $0 }
        suite.expect(model.canTrash(row!) && model.trashableIDs == [pa.id], "\(name): wired, it can")
        model.toggleChecked(pa.id)
        suite.expect(model.checked.isEmpty && model.approvableIDs == [pbID], "\(name): Select all and Approve All never take it: \(model.approvableIDs)")
        model.approve([pa.id])
        suite.expect(sent.value.isEmpty, "\(name): Approve on it does nothing")
        model.trash([pbID, 9999])
        suite.expect(sent.value.isEmpty, "\(name): and Move to Trash on a row that is not Trash, or is not there, does nothing")
        model.trash([pa.id])
        suite.expect(sent.value == [pa.id], "\(name): Move to Trash on the Trash row sends exactly it: \(sent.value)")
        let section = model.sections.first { $0.id == "trash" }
        suite.expect(section?.leaf == "Ready for Trash" && section?.canApprove == false && section?.rowIDs == [pa.id] && section?.summary.contains("Nothing moves until you approve") == true, "\(name): the section is Ready for Trash, with no group Approve")
        suite.expect(exists(a.path) && exists(b.path), "\(name): nothing moved")
    }
}
