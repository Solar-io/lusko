// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Filer Slice 8: re-check, corrected records and Make This a Rule (docs/lusko/WPN-FILER-REBUILD.md Slice 8, §0.13, decision 16). Real scratch folders, a real database and a
// provider that is a fake in memory; replies are scripted, so a passing test says nothing about the model. Expected values are HARDCODED. Nothing here moves a file.
//
// Acceptance, as the replan reads it: (1) a rule edit updates only untouched open proposals, hand-edited rows are byte-identical and nothing moves; (2) skipped files stay
// skipped; (3) editing a description decides that file only, and search finds the new words; (4) a suggestion is decision 38's, deferred, so what is proved instead is that
// "Make this a rule" saves nothing until it is added; (5) the live sample is gone (Rule Sheet's sample is Workbench), so what is proved is that a re-check asks once per
// folder, not once per edit.

import CoreGraphics
import Foundation
import SQLite3

private final class RecheckProvider: LuskoAIProvider, @unchecked Sendable {
    var info = LuskoAIProviderInfo(id: "fake", kind: .openAICompatible, displayName: "Fake", isLocal: true, capabilities: [.text], models: [.text: "fake-model"])
    private let lock = NSLock()
    private var seen: [LuskoAIRequest] = []
    private var folderWord = "Finance/Invoices"
    /// Runs inside every fit request, with the ids it asks about: what a person could do while the provider is thinking.
    var whileAnswering: (@Sendable ([String]) -> Void)?
    /// File ids whose row in the reply is unusable.
    var unusable: Set<String> = []

    var folder: String {
        get { lock.lock(); defer { lock.unlock() }; return folderWord }
        set { lock.lock(); folderWord = newValue; lock.unlock() }
    }
    var requests: [LuskoAIRequest] { lock.lock(); defer { lock.unlock() }; return seen }
    func requests(stage: String) -> [LuskoAIRequest] { requests.filter { $0.trace.stage == stage } }

    func complete(_ request: LuskoAIRequest) async throws -> LuskoAIResponse {
        lock.lock(); seen.append(request); lock.unlock()
        let ids = Self.ids(in: request)
        let json: LuskoJSONValue
        if request.trace.stage == "read" {
            json = .object(["records": .array(ids.map { .object(["id": .string($0), "record": .string("A document called \($0). It is about taxes."), "date": "2026-07-22", "dateFrom": "test"]) })])
        } else {
            whileAnswering?(ids)
            let where_ = folder
            json = .object(["files": .array(ids.map { id in
                .object(["id": .string(id), "do": "place", "place": "o1", "folder": .string(unusable.contains(id) ? "../escape" : where_), "name": .string("filed-\(id).txt"), "why": "scripted"])
            })])
        }
        return LuskoAIResponse(text: "", json: json, modelUsed: "fake-model", usage: LuskoAIUsage(inputTokens: 100, outputTokens: 10), elapsed: 0.1)
    }
    func test() async -> Result<String, LuskoAIError> { .success("ok") }
    func listModels() async throws -> [String] { [] }

    static func ids(in request: LuskoAIRequest) -> [String] {
        let text = request.messages.last?.text ?? ""
        guard let regex = try? NSRegularExpression(pattern: #"<<<FILE [0-9a-f]+ id="([^"]+)">>>"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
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

enum LuskoFilerRecheckTests {
    static let caseNames = ["testARuleRechecksOnlyUntouchedOpenProposals", "testSkipsAndEditsDuringTheAnswerAreNeverUndone", "testAnAnswerThatCannotBeUsedChangesNothing",
                            "testNoProviderChangesNothing", "testACorrectedDescriptionDecidesThatFileOnly", "testACorrectionSurvivesReadingAgain", "testMakeThisARuleSavesNothingUntilAdded",
                            "testTheRecheckHoldsNoMover"]

    @discardableResult
    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoFilerRecheckTests"
        suite.run("\(t).testARuleRechecksOnlyUntouchedOpenProposals") { ruleRecheck(suite) }
        suite.run("\(t).testSkipsAndEditsDuringTheAnswerAreNeverUndone") { duringTheAnswer(suite) }
        suite.run("\(t).testAnAnswerThatCannotBeUsedChangesNothing") { unusableAnswer(suite) }
        suite.run("\(t).testNoProviderChangesNothing") { noProvider(suite) }
        suite.run("\(t).testACorrectedDescriptionDecidesThatFileOnly") { correction(suite) }
        suite.run("\(t).testACorrectionSurvivesReadingAgain") { correctionSurvivesReading(suite) }
        suite.run("\(t).testMakeThisARuleSavesNothingUntilAdded") { makeARule(suite) }
        suite.run("\(t).testTheRecheckHoldsNoMover") { noMover(suite) }
        return caseNames.count
    }

    // MARK: fixtures

    private struct Env {
        var dir: URL
        var store: FilerStore
        var watched: URL
        var out: URL
        var setup: FilerWorkbenchSetup
    }

    private static let account = "samtest"

    private static func env(_ label: String) -> Env? {
        let dir = URL(fileURLWithPath: FilerDiscovery.realPath("/tmp")).appendingPathComponent("lusko-filer-recheck-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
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
        setup.organizing = "File these from {source} into {output}."
        setup.reading = "Read each file."
        setup.readModel = "fake-model"
        setup.pictureModel = "fake-model"
        setup.organizeModel = "fake-model"
        setup.apply = "copy"
        setup.organize.fitSettleSeconds = 0
        return Env(dir: dir, store: store, watched: watched, out: out, setup: setup)
    }

    private static func cleanup(_ env: Env) { try? FileManager.default.removeItem(at: env.dir) }

    private static func config(_ e: Env, rules: [FilerRule] = []) -> FilerConfig {
        var c = FilerConfig()
        var folder = FilerFolder(id: "f1", path: e.watched.path, mode: .ask, paused: false)
        folder.templateID = "t1"
        c.folders = [folder]
        var template = FilerTemplate(id: "t1", name: "Mine", prompt: FilerTemplate.PromptRef(id: "p_main"), rules: nil)
        template.places = [FilerTemplate.Place(id: "o1", path: e.out.path)]
        c.templates = [template]
        c.rules = rules
        return c
    }

    private static let taxRule = FilerRule(id: "r_tax", text: "Invoices belong with the taxes.", actions: [])

    @discardableResult
    private static func arrival(_ e: Env, _ name: String) -> FilerFileRow? {
        let url = e.watched.appendingPathComponent(name)
        try? "Tax return for 2026 in \(name). Total due: 1,240 dollars.".write(to: url, atomically: true, encoding: .utf8)
        guard let facts = FilerDiscovery.facts(forPath: url.path) else { return nil }
        _ = try? e.store.upsert([facts], folderID: "f1", origin: "watched", arrival: true, generation: e.store.beginScan(), now: Date().timeIntervalSince1970)
        return e.store.row(path: url.path)
    }

    private static func organizer(_ e: Env, _ provider: RecheckProvider, config cfg: FilerConfig) -> FilerOrganizer {
        let setup = e.setup
        let paths = ["f1": e.watched.path]
        let o = FilerOrganizer(store: e.store, config: { cfg }, folderPaths: { paths }, setup: { _ in .success(setup) },
                               providers: { _ in .success(FilerWorkbenchProviders(read: provider, organize: provider, picturesAllowed: false)) },
                               pacing: { (1_000_000, true, false) }, retryDelays: [0.3], renderer: NoRender(), vision: NoVision(), home: e.dir.path, account: account,
                               tree: { place in FilerPlaceTree.folders(in: place, limit: 100) })
        o.start()
        return o
    }

    private static func rechecker(_ e: Env, _ provider: RecheckProvider, config: Box<FilerConfig>, providersOK: Bool = true, setup override: FilerWorkbenchSetup? = nil) -> FilerRechecker {
        let setup = override ?? e.setup
        let paths = ["f1": e.watched.path]
        return FilerRechecker(store: e.store, config: { config.value }, folderPaths: { paths }, setup: { _ in .success(setup) },
                              providers: { _ in
                                  providersOK ? .success(FilerWorkbenchProviders(read: provider, organize: provider, picturesAllowed: false))
                                              : .failure(FilerWorkbenchProviderProblem(words: "Choose a provider in Filer settings first."))
                              },
                              home: e.dir.path, account: account, tree: { place in FilerPlaceTree.folders(in: place, limit: 100) })
    }

    private static func settle(_ organizer: FilerOrganizer) {
        let done = DispatchSemaphore(value: 0)
        Task { organizer.kick(); _ = await organizer.drain(timeout: 20); done.signal() }
        done.wait()
    }

    private static func recheck(_ r: FilerRechecker, _ scope: FilerRecheckScope) -> FilerRecheckReport {
        let out = Box(FilerRecheckReport())
        let done = DispatchSemaphore(value: 0)
        Task { out.value = await r.run(scope); done.signal() }
        done.wait()
        return out.value
    }

    /// Every column of a file's proposal rows, as one string: two equal strings are the same bytes in the database.
    private static func dump(_ store: FilerStore, fileID: Int64) -> String {
        var out = ""
        try? store.query("SELECT * FROM proposal WHERE file_id = ? ORDER BY id", [.int(fileID)]) { s in
            for i in 0..<sqlite3_column_count(s) { out += (sqlite3_column_text(s, i).map { String(cString: $0) } ?? "NULL") + "|" }
            out += "\n"
            return true
        }
        return out
    }

    private static func listing(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }

    /// Five arrivals, all proposed for Finance/Invoices under `cfg`. Returns their rows.
    private static func fitted(_ e: Env, _ provider: RecheckProvider, names: [String], config cfg: FilerConfig) -> [FilerFileRow] {
        let rows = names.compactMap { arrival(e, $0) }
        let o = organizer(e, provider, config: cfg)
        settle(o)
        o.stop()
        return rows
    }

    // MARK: acceptance 1 and 2: a rule re-checks the untouched, and nothing else

    private static func ruleRecheck(_ suite: TestSuite) {
        let name = "rule"
        guard let e = env("rule") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"], config: config(e))
        guard rows.count == 5 else { suite.expect(false, "\(name): five arrivals"); return }
        let (a, b, c, d, skipped) = (rows[0], rows[1], rows[2], rows[3], rows[4])
        suite.expect(e.store.openProposals().count == 5 && provider.requests(stage: "fit").count == 1, "\(name): five proposals from one fit request")
        // The person edits A's name and B's folder by hand, and skips E.
        guard let pa = e.store.openProposal(fileID: a.id), let pb = e.store.openProposal(fileID: b.id) else { suite.expect(false, "\(name): proposals"); return }
        try? e.store.setName(proposalID: pa.id, name: "mine-a.txt")
        try? e.store.setDestination(proposalID: pb.id, key: nil, dir: e.out.path + "/Mine", newFolder: true)
        e.store.skipFile(id: skipped.id)
        let touchedBefore = [dump(e.store, fileID: a.id), dump(e.store, fileID: b.id)]
        let skippedBefore = dump(e.store, fileID: skipped.id)
        let tree = listing(e.watched.path) + listing(e.out.path)
        let readsBefore = provider.requests(stage: "read").count

        // A rule is added, and the answer changes for every file asked.
        provider.folder = "Finance/Taxes"
        let cfg = Box(config(e, rules: [taxRule]))
        let r = rechecker(e, provider, config: cfg)
        let report = recheck(r, .stale)
        let fits = provider.requests(stage: "fit")
        suite.expect(fits.count == 2, "\(name): the re-check made exactly one more fit request (\(fits.count))")
        suite.expect(Set(RecheckProvider.ids(in: fits[fits.count - 1])) == Set([String(c.id), String(d.id)]) && RecheckProvider.ids(in: fits[fits.count - 1]).count == 2,
                     "\(name): and it asked about C and D only: \(RecheckProvider.ids(in: fits[fits.count - 1])) (a \(a.id), b \(b.id), skipped \(skipped.id))")
        suite.expect((fits[fits.count - 1].messages.last?.text ?? "").contains("Invoices belong with the taxes."), "\(name): under the new rule")
        suite.expect(provider.requests(stage: "read").count == readsBefore, "\(name): nothing was read again (\(provider.requests(stage: "read").count))")
        suite.expect(report == FilerRecheckReport(asked: 2, changed: 2, same: 0, left: 0, stopped: nil), "\(name): the report says two asked, two changed: \(report)")
        let pc = e.store.openProposal(fileID: c.id), pd = e.store.openProposal(fileID: d.id)
        suite.expect(pc?.destRel == "Finance/Taxes" && pd?.destRel == "Finance/Taxes" && pc?.destPlace == "o1", "\(name): the two untouched rows now say Finance/Taxes")
        suite.expect(pc?.runID != nil && pc?.runID == pd?.runID && pc.flatMap { e.store.planRun(id: $0.runID ?? 0)?.purpose } == "recheck", "\(name): they came from one stored recheck run")
        suite.expect(dump(e.store, fileID: a.id) == touchedBefore[0] && dump(e.store, fileID: b.id) == touchedBefore[1], "\(name): the rows edited by hand are byte-identical in the database")
        suite.expect(e.store.openProposal(fileID: a.id)?.newName == "mine-a.txt" && e.store.openProposal(fileID: b.id)?.destDir == e.out.path + "/Mine", "\(name): and still say what the person chose")
        suite.expect(e.store.openProposal(fileID: skipped.id) == nil && dump(e.store, fileID: skipped.id) == skippedBefore, "\(name): the skipped file has no open proposal and its row is as it was")
        suite.expect(((try? e.store.scalar("SELECT COUNT(*) FROM file WHERE id = ? AND skipped_at IS NOT NULL", [.int(skipped.id)])) ?? 0) == 1, "\(name): and is still skipped")
        suite.expect(listing(e.watched.path) + listing(e.out.path) == tree, "\(name): no file moved and no folder was made")
        // Asking again changes nothing: the proposals now carry today's hash.
        let again = recheck(r, .stale)
        suite.expect(provider.requests(stage: "fit").count == 2 && again.asked == 0 && again.words == "Nothing needed a re-check.", "\(name): a second re-check finds nothing stale and makes no request (\(again.words))")
        // Turning the rule off again is a different plan again, so the same two rows are asked about once more.
        cfg.value = config(e)
        let off = recheck(r, .stale)
        suite.expect(provider.requests(stage: "fit").count == 3 && off.asked == 2, "\(name): taking the rule away is one more request for the rows made under it (\(off.asked))")
    }

    // MARK: the window while the provider answers

    private static func duringTheAnswer(_ suite: TestSuite) {
        let name = "during"
        guard let e = env("during") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt", "c.txt"], config: config(e))
        guard rows.count == 3, let pb = e.store.openProposal(fileID: rows[1].id) else { suite.expect(false, "\(name): arrivals"); return }
        let (a, b, c) = (rows[0], rows[1], rows[2])
        // While the provider thinks, the person skips A and renames B.
        let store = e.store
        provider.whileAnswering = { _ in
            store.skipFile(id: a.id)
            try? store.setName(proposalID: pb.id, name: "typed.txt")
        }
        provider.folder = "Finance/Taxes"
        let report = recheck(rechecker(e, provider, config: Box(config(e, rules: [taxRule]))), .stale)
        suite.expect(e.store.openProposal(fileID: a.id) == nil && ((try? e.store.scalar("SELECT COUNT(*) FROM proposal WHERE file_id = ? AND state = 'skipped'", [.int(a.id)])) ?? 0) == 1,
                     "\(name): the file skipped meanwhile stays skipped, with no new open row")
        suite.expect(((try? e.store.scalar("SELECT COUNT(*) FROM proposal WHERE file_id = ? AND state = 'open'", [.int(a.id)])) ?? -1) == 0, "\(name): and no proposal was made for it")
        let after = e.store.openProposal(fileID: b.id)
        suite.expect(after?.nameEdited == true && after?.newName == "typed.txt" && after?.destRel == "Finance/Invoices", "\(name): the name typed meanwhile is kept and the row was not replaced under it")
        suite.expect(e.store.openProposal(fileID: c.id)?.destRel == "Finance/Taxes", "\(name): the file nobody touched took the new answer")
        suite.expect(report.asked == 1 && report.changed == 1 && report.left == 2, "\(name): the report: one changed, two left as they were (\(report))")
        // Even a row that is still open is not written to once its file is marked skipped (the guard does not lean on skip closing the row).
        if let open = e.store.openProposal(fileID: c.id) {
            _ = try? e.store.run("UPDATE file SET skipped_at = 1 WHERE id = ?", [.int(c.id)])
            let kept = dump(e.store, fileID: c.id)
            let input = FilerProposalInput(fileID: c.id, bucket: .file, outcome: "place", certainty: .proposed, ruleID: nil, ruleText: nil, newName: nil, destKey: nil, destDir: e.out.path + "/Elsewhere", newFolder: true,
                                           why: "late", rulesetHash: "", forHash: open.forHash, problem: nil)
            suite.expect(!e.store.replaceOpenProposal(input, expecting: open.id, leavingHandEdits: false) && dump(e.store, fileID: c.id) == kept, "\(name): a file marked skipped is not written to even if its row is open")
        } else { suite.expect(false, "\(name): C has an open proposal") }
    }

    // MARK: an answer that cannot be used

    private static func unusableAnswer(_ suite: TestSuite) {
        let name = "unusable"
        guard let e = env("unusable") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt"], config: config(e))
        guard rows.count == 2 else { suite.expect(false, "\(name): arrivals"); return }
        let before = dump(e.store, fileID: rows[0].id)
        provider.folder = "Finance/Taxes"
        provider.unusable = [String(rows[0].id)]
        let report = recheck(rechecker(e, provider, config: Box(config(e, rules: [taxRule]))), .stale)
        suite.expect(dump(e.store, fileID: rows[0].id) == before, "\(name): a row whose answer was a folder outside the place is byte-identical, not a failure row")
        suite.expect(e.store.openProposal(fileID: rows[0].id)?.problem == nil && e.store.openProposal(fileID: rows[0].id)?.destRel == "Finance/Invoices", "\(name): and still proposes what it proposed")
        suite.expect(e.store.openProposal(fileID: rows[1].id)?.destRel == "Finance/Taxes", "\(name): the other row took its new answer")
        suite.expect(report.asked == 1 && report.left == 1, "\(name): the report: one done, one left (\(report))")
    }

    private static func noProvider(_ suite: TestSuite) {
        let name = "noprovider"
        guard let e = env("noprovider") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt"], config: config(e))
        guard rows.count == 2 else { suite.expect(false, "\(name): arrivals"); return }
        let before = rows.map { dump(e.store, fileID: $0.id) }
        let requests = provider.requests.count
        let report = recheck(rechecker(e, provider, config: Box(config(e, rules: [taxRule])), providersOK: false), .stale)
        suite.expect(provider.requests.count == requests && rows.map({ dump(e.store, fileID: $0.id) }) == before, "\(name): no provider means no request and no row changed")
        suite.expect(report.stopped == "Choose a provider in Filer settings first." && report.words.hasPrefix("Re-check stopped: Choose a provider in Filer settings first."), "\(name): and it says why in the person's words: \(report.words)")
    }

    // MARK: acceptance 3: a corrected description

    private static func correction(_ suite: TestSuite) {
        let name = "correction"
        guard let e = env("correction") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt", "c.txt"], config: config(e))
        guard rows.count == 3 else { suite.expect(false, "\(name): arrivals"); return }
        let (a, b, c) = (rows[0], rows[1], rows[2])
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: e.dir.path)
        model.reload()
        guard let pb = e.store.openProposal(fileID: b.id) else { suite.expect(false, "\(name): proposal"); return }
        suite.expect(model.rename(pb.id, to: "mine-b.txt"), "\(name): B is renamed by hand first")
        suite.expect(e.store.list(query: "zebra", limit: 10).isEmpty, "\(name): search finds no zebra before the correction")
        let beforeA = dump(e.store, fileID: a.id), beforeC = dump(e.store, fileID: c.id)
        let readsBefore = provider.requests(stage: "read").count
        provider.folder = "Pets/Zebras"
        // Saving a correction decides that file again, the way the service does.
        let r = rechecker(e, provider, config: Box(config(e)))
        let report = Box(FilerRecheckReport())
        model.onCorrected = { fileID in
            let done = DispatchSemaphore(value: 0)
            Task { report.value = await r.run(.file(fileID)); done.signal() }
            done.wait()
        }
        suite.expect(model.correctDescription(pb.id, to: "Photo of a zebra at the safari park"), "\(name): the correction is saved")
        let fits = provider.requests(stage: "fit")
        suite.expect(fits.count == 2 && RecheckProvider.ids(in: fits[1]) == [String(b.id)], "\(name): ONE more fit request, and it names B alone: \(fits.count > 1 ? RecheckProvider.ids(in: fits[1]) : [])")
        let text = fits.last?.messages.last?.text ?? ""
        suite.expect(text.contains("Photo of a zebra at the safari park") && !text.contains("It is about taxes"), "\(name): the request carries the person's words and not Filer's")
        suite.expect(provider.requests(stage: "read").count == readsBefore, "\(name): the file was not read again")
        let after = e.store.openProposal(fileID: b.id)
        suite.expect(after?.destRel == "Pets/Zebras" && after?.newName == "mine-b.txt" && after?.nameEdited == true, "\(name): B is decided again from them, keeping the name the person typed (\(String(describing: after?.destRel)), \(String(describing: after?.newName)))")
        suite.expect(dump(e.store, fileID: a.id) == beforeA && dump(e.store, fileID: c.id) == beforeC, "\(name): the other two rows are byte-identical")
        suite.expect(report.value.asked == 1 && report.value.changed == 1, "\(name): the report: one file, changed (\(report.value))")
        suite.expect(e.store.list(query: "zebra", limit: 10).map(\.id) == [b.id], "\(name): search finds the new words, in B only")
        suite.expect(e.store.description(id: b.id)?.text == "Photo of a zebra at the safari park" && e.store.description(id: b.id)?.source == "edited", "\(name): the stored description is the person's, marked as theirs")
        suite.expect(model.row(id: pb.id)?.description == "Photo of a zebra at the safari park" && model.row(id: pb.id)?.descriptionIsCorrected == true && model.row(id: e.store.openProposal(fileID: a.id)?.id ?? 0)?.descriptionIsCorrected == false,
                     "\(name): the Inbox row shows it, and says it is theirs")
        // Refusals say why and write nothing.
        model.onCorrected = { _ in report.value = FilerRecheckReport(asked: 99) }
        suite.expect(!model.correctDescription(pb.id, to: "   \n  ") && model.notice == "Write what this file is, or leave it as it is.", "\(name): nothing written is refused in words")
        suite.expect(!model.correctDescription(pb.id, to: String(repeating: "x", count: 1_001)) && model.notice == "That is 1,001 characters. Keep it to 1,000 or fewer.", "\(name): too long is refused with the count")
        suite.expect(report.value.asked == 1 && e.store.description(id: b.id)?.text == "Photo of a zebra at the safari park", "\(name): and neither decided anything or changed the description")
        // A file that was never read has nothing to correct.
        guard let unread = arrival(e, "unread.txt") else { suite.expect(false, "\(name): file"); return }
        if case .refused(let why) = e.store.correctRecord(fileID: unread.id, text: "Anything") { suite.expect(why == "Filer has not read this version of the file yet, so it has nothing to correct.", "\(name): an unread file is refused: \(why)") }
        else { suite.expect(false, "\(name): an unread file must be refused") }
    }

    private static func correctionSurvivesReading(_ suite: TestSuite) {
        let name = "reread"
        guard let e = env("reread") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt"], config: config(e))
        guard let a = rows.first else { suite.expect(false, "\(name): arrival"); return }
        guard case .saved = e.store.correctRecord(fileID: a.id, text: "My own words for this file", embedder: IndexFakeEmbedder()) else { suite.expect(false, "\(name): correction saved"); return }
        suite.expect(e.store.vectors().contains { $0.id == a.id }, "\(name): the person's words keep a vector, so search by meaning still finds the file")
        // The reading prompt changes, so the file is read again under another hash.
        var setup = e.setup
        setup.reading = "Read each file, differently."
        let reader = FilerDeepReader(store: e.store, provider: provider, providerID: "fake", model: setup.readModelKey, picturesAllowed: false, settings: setup.read, readingPrompt: setup.reading,
                                     renderer: NoRender(), vision: NoVision(), account: account, home: e.dir.path)
        let readsBefore = provider.requests(stage: "read").count
        let done = DispatchSemaphore(value: 0)
        Task { _ = await reader.read([a]); done.signal() }
        done.wait()
        suite.expect(provider.requests(stage: "read").count == readsBefore + 1, "\(name): the file really was read again (\(provider.requests(stage: "read").count - readsBefore) request)")
        let forHash = FilerExtractor.hash(size: a.size, modified: a.modified)
        let fresh = e.store.record(fileKey: a.fileKey, forHash: forHash, readHash: reader.readHash)
        suite.expect(fresh?.text == "My own words for this file", "\(name): the new record says what the person said, not what the model said (\(String(describing: fresh?.text)))")
        suite.expect(e.store.description(id: a.id)?.text == "My own words for this file" && e.store.description(id: a.id)?.source == "edited", "\(name): and so does the description Library searches")
        // A changed file is another file: the words were about the old one.
        try? "Different bytes, different size, much longer than before so the size changes too.".write(toFile: a.path, atomically: true, encoding: .utf8)
        if let facts = FilerDiscovery.facts(forPath: a.path) {
            _ = try? e.store.upsert([facts], folderID: "f1", origin: "watched", arrival: true, generation: e.store.beginScan(), now: Date().timeIntervalSince1970)
        }
        if let changed = e.store.row(path: a.path) {
            let newHash = FilerExtractor.hash(size: changed.size, modified: changed.modified)
            suite.expect(newHash != forHash && e.store.correctedText(fileID: changed.id, forHash: newHash) == nil && e.store.correctedText(fileID: changed.id, forHash: forHash) == "My own words for this file",
                         "\(name): the words stay with the version of the file they were written for, and do not follow a file that changed on disk")
        } else { suite.expect(false, "\(name): the changed file is listed") }
    }

    // MARK: Make this a rule

    private static func makeARule(_ suite: TestSuite) {
        let name = "makerule"
        guard let e = env("makerule") else { suite.expect(false, "\(name): the store opens"); return }
        defer { cleanup(e) }
        let provider = RecheckProvider()
        let rows = fitted(e, provider, names: ["a.txt", "b.txt"], config: config(e))
        guard rows.count == 2 else { suite.expect(false, "\(name): arrivals"); return }
        let model = FilerInboxModel(store: e.store, folderNames: { ["f1": "Downloads"] }, home: e.dir.path)
        model.reload()
        guard let pa = e.store.openProposal(fileID: rows[0].id) else { suite.expect(false, "\(name): proposals"); return }
        // A row Filer proposed a folder for: the draft quotes the first sentence and names the folder inside the place.
        let draft = model.ruleDraft(for: pa.id)
        suite.expect(draft?.text == "Files like \u{201C}A document called \(rows[0].id)\u{201D} go in Finance/Invoices.", "\(name): the sentence: \(String(describing: draft?.text))")
        suite.expect(draft?.actions == [FilerRuleAction(kind: "file", values: ["place": "o1", "folder": "Finance/Invoices"])], "\(name): and one file action naming the place and the folder")
        // A folder the person chose by hand becomes a folder of their own, with the home written as ~.
        let hand = FilerRuleDraft.make(from: FilerInboxRow(id: 1, fileID: 1, file: "scan.pdf", ext: "PDF", description: "Receipt \u{201C}for\u{201D} the \"countertops\". Paid in cash. More words.", newName: nil, nameLabel: "", keepsName: true,
                                                            destination: "Documents/Home", destinationIsNew: false, rule: "", certainty: .fair, word: "", bucket: .file, why: "", problem: nil, from: "", when: "",
                                                            sizeText: "", nameEdited: false, destEdited: true, canCheck: true, destPlace: "o1", destRel: "Stale/Rel", destDir: "/Users/test/Documents/Home"),
                                       home: "/Users/test")
        suite.expect(hand?.text == "Files like \u{201C}Receipt for the countertops\u{201D} go in Documents/Home." && hand?.actions == [FilerRuleAction(kind: "file", values: ["folder": "~/Documents/Home"])],
                     "\(name): a hand-chosen folder is a ~ path and ignores the stale place: \(String(describing: hand?.text)) \(String(describing: hand?.actions))")
        // No folder, no draft.
        let waiting = FilerInboxRow(id: 2, fileID: 2, file: "x.bin", ext: "BIN", description: "", newName: nil, nameLabel: "", keepsName: true, destination: "", destinationIsNew: false, rule: "", certainty: .unsure,
                                    word: "", bucket: .look, why: "", problem: nil, from: "", when: "", sizeText: "", nameEdited: false, destEdited: false, canCheck: false)
        suite.expect(FilerRuleDraft.make(from: waiting) == nil && FilerRuleDraft.noFolderWords == "This file has no folder yet. Choose one with Change, then make it a rule.", "\(name): a row with no folder has no draft, and the button says why")
        // A long first sentence is cut at a word; an empty description quotes the file's name.
        let long = FilerRuleDraft.quoted(FilerInboxRow(id: 3, fileID: 3, file: "n.txt", ext: "TXT", description: String(repeating: "alpha ", count: 40), newName: nil, nameLabel: "", keepsName: true, destination: "X",
                                                       destinationIsNew: false, rule: "", certainty: .fair, word: "", bucket: .file, why: "", problem: nil, from: "", when: "", sizeText: "", nameEdited: false,
                                                       destEdited: false, canCheck: true))
        suite.expect(long.hasSuffix("alpha\u{2026}") && long.count <= FilerRuleDraft.quotedCharacters + 1, "\(name): a long sentence is cut at a word (\(long.count))")
        suite.expect(FilerRuleDraft.quoted(FilerInboxRow(id: 4, fileID: 4, file: "deed.pdf", ext: "PDF", description: "", newName: nil, nameLabel: "", keepsName: true, destination: "X", destinationIsNew: false, rule: "",
                                                         certainty: .fair, word: "", bucket: .file, why: "", problem: nil, from: "", when: "", sizeText: "", nameEdited: false, destEdited: false, canCheck: true)) == "deed.pdf",
                     "\(name): no description quotes the file's name")
        // Drafting saves nothing. Only the Rules model's save does, once, with exactly the draft.
        let saves = Box(0)
        let rulesModel = FilerRulesModel(config: config(e), save: { _ in saves.value += 1 })
        let before = rulesModel.config.rules
        _ = model.ruleDraft(for: pa.id)
        suite.expect(saves.value == 0 && rulesModel.config.rules == before, "\(name): drafting changed no rule and saved nothing")
        guard let draft else { suite.expect(false, "\(name): draft"); return }
        let id = rulesModel.saveRule(id: nil, text: draft.text + " Keep the originals.", actions: draft.actions)
        suite.expect(id != nil && saves.value == 1 && rulesModel.config.rules.count == 1 && rulesModel.config.rules[0].actions == draft.actions && rulesModel.config.rules[0].text.hasSuffix("Keep the originals."),
                     "\(name): adding it, after the person edited the sentence, saves one rule with the draft's action")
        suite.expect(rulesModel.config.rulesetHash != config(e).rulesetHash, "\(name): and that makes today's rules different, so the open rows are stale")
    }

    // MARK: nothing here can move a file

    private static func noMover(_ suite: TestSuite) {
        let name = "nomover"
        let files = ["FilerRechecker", "FilerRecheckStore", "FilerRuleDraft"]
        let forbidden = ["moveItem", "trashItem", "removeItem", "replaceItem", "copyItem", "createSymbolicLink", "createDirectory", "NSWorkspace", "Darwin.rename", "renamex_np", "unlink(", "FileHandle(forWriting",
                         "FilerMover", "FilerApplier", "FilerGrant", "PersonApproval", "FolderAutoGrant", "FilerAutoGate", "FilerAutoPass", "onFit"]
        var offences: [String] = []
        var read = 0
        for file in files {
            guard let text = try? String(contentsOfFile: "Sources/Vorssaint/Lusko/Features/Filer/\(file).swift", encoding: .utf8) else { offences.append("\(file): unreadable"); continue }
            read += 1
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for word in forbidden where line.contains(word) { offences.append("\(file): \(word)") }
            }
        }
        suite.expect(read == 3 && offences.isEmpty, "\(name): the re-check, its store half and the rule draft name no file operation, mover, applier, grant or Auto gate (\(offences))")
    }
}
