// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// The scheduler and describer (docs/lusko/WPN-FILER-REBUILD.md §5.1, §7 steps 2 to 4). Foundation and the AI client, TEST-LINKED: the tests run it
// against a real store, real files and a provider that is a fake in memory, and the kit runs it against a fake over HTTP.
//
// ONE worker reads files one chunk at a time, in this order: a file the person dropped, then new arrivals in watched folders, then Library
// backlog (newest first). The order is re-decided before EVERY chunk, so a drop arriving during a 1,000-file backlog waits for at most the
// chunk in flight. Per file: the dataless guard, then the crash guard (the file is recorded before it is extracted; if the app dies in
// the extractor the next start marks that file not read and does not try it again), then local extraction, then a verdict:
//
//   described     the provider's words, kept as text (read state `content` or `listing`)
//   not read      password protected, gone, or the model said it could not tell (`unreadable`); nothing is guessed
//   name only     a disk image, a movie with no tags, an iCloud-only file (`name_only`); nothing is sent for it
//   waiting       the provider could not be reached or gave nothing for it: it is asked again, nothing is lost
//
// Reading is paced (`FilerReadBudget`: 500 files an hour, much more for a provider on this Mac), waits on battery for backlog, and stops
// for Pause. Nothing here moves, renames or deletes a file; it writes descriptions.

import Foundation

/// The providers and settings a read round uses, resolved fresh for each chunk (the person can change them at any time).
struct FilerProviders: Sendable {
    var text: (any LuskoAIProvider)?
    var vision: (any LuskoAIProvider)?
    /// Why there is no usable text provider (AI off, none chosen, no consent, no key). Shown as the one status line.
    var problem: String?
    var name = ""
    var isLocal = false
    /// Whether pictures may be attached for the VISION provider (decision 9).
    var visionConfig: LuskoAIProviderConfig?
    var chunk = 10
    /// Strike's model is the text provider: the chunk and the text are already cut to its window (`FilerOnDevice`).
    var onDevice = false
    var perHour = 500
    var pauseOnBattery = true
    var privacy = LuskoAIPrivacy()

    init(text: (any LuskoAIProvider)? = nil, vision: (any LuskoAIProvider)? = nil, problem: String? = nil) {
        self.text = text
        self.vision = vision
        self.problem = problem
    }
}

final class FilerReader: @unchecked Sendable {
    typealias Extraction = @Sendable (FilerFileRow, LuskoExtractionOptions) -> FilerExtraction

    let store: FilerStore
    private let providers: @Sendable () -> FilerProviders
    private let extract: Extraction
    private let embedder: (any LuskoEmbedding)?
    private let onBattery: @Sendable () -> Bool
    private let now: @Sendable () -> Date
    private let pausedFolders: @Sendable () -> [String]
    private let retryDelays: [TimeInterval]
    /// Whether this worker also describes arrivals and drops. In the app the organizer reads those (deep read), so this worker keeps to Library's backlog.
    private let readsArrivals: Bool
    private let extractionQueue = DispatchQueue(label: "cloud.noet.lusko.filer.extract", qos: .utility)

    var onStatus: (@Sendable (FilerReadStatus) -> Void)?
    /// Called with the file ids described (or finalised) by a chunk, so a page can refresh.
    var onProgress: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var wakeContinuation: AsyncStream<Void>.Continuation?
    private var paused = false
    private var stopped = false
    private var running = false
    /// A wake that was asked for and that no pass has picked up yet.
    private var woken = false
    private var budget = FilerReadBudget(perHour: 500)
    private var failures = 0
    private var retryAt: Date?
    private var wakeTimer: Task<Void, Never>?
    private var attempts: [Int64: Int] = [:]
    private(set) var status = FilerReadStatus.idle
    /// How many provider requests were made and how many files they carried (for tests and the activity page).
    private(set) var requestCount = 0
    private(set) var chunkLog: [[Int64]] = []

    init(store: FilerStore, providers: @escaping @Sendable () -> FilerProviders,
         extract: @escaping Extraction = FilerReader.defaultExtraction,
         embedder: (any LuskoEmbedding)? = nil, onBattery: @escaping @Sendable () -> Bool = { false },
         now: @escaping @Sendable () -> Date = { Date() }, pausedFolders: @escaping @Sendable () -> [String] = { [] },
         retryDelays: [TimeInterval] = [30, 60, 120, 300], readsArrivals: Bool = true) {
        self.readsArrivals = readsArrivals
        self.store = store
        self.providers = providers
        self.extract = extract
        self.embedder = embedder
        self.onBattery = onBattery
        self.now = now
        self.pausedFolders = pausedFolders
        self.retryDelays = retryDelays
    }

    static let defaultExtraction: Extraction = { row, options in
        // Pictures are read by the child process, so what Vision holds on to goes back to the system when the reading is over.
        FilerExtractor.extract(row, options: options, extractor: LuskoExtractor(options: options, vision: FilerOCRClient.shared))
    }

    // MARK: lifecycle

    /// Starts the worker. First it settles a crash: a file that was being extracted when the app died is marked not read, not retried.
    func start() {
        lock.lock()
        guard task == nil else { lock.unlock(); return }
        stopped = false
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wakeContinuation = continuation
        lock.unlock()
        recoverFromCrash()
        task = Task.detached { [self] in
            for await _ in stream {
                if isStopped { break }
                await pump()
            }
        }
        kick()
    }

    func stop() {
        lock.lock()
        stopped = true
        woken = false
        wakeTimer?.cancel()
        let continuation = wakeContinuation
        wakeContinuation = nil
        lock.unlock()
        continuation?.finish()
        task?.cancel()
        task = nil
    }

    /// Something changed (a scan finished, a drop, a setting): look for work. `now` also forgets a provider backoff, because the change
    /// may have fixed it.
    func kick(resetBackoff: Bool = false) {
        lock.lock()
        if resetBackoff { failures = 0; retryAt = nil }
        let continuation = wakeContinuation
        if continuation != nil { woken = true }
        lock.unlock()
        continuation?.yield()
    }

    func setPaused(_ value: Bool) {
        lock.lock(); paused = value; lock.unlock()
        if value { publish(.paused(left: store.unreadCount(excludingFolders: pausedFolders()))) } else { kick() }
    }

    /// A pass is running, or one has been asked for. The worker task may not have been scheduled yet on a busy Mac.
    private var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return running || woken }
    private func noteRequest() { lock.lock(); requestCount += 1; lock.unlock() }
    private func noteSuccess() { lock.lock(); failures = 0; retryAt = nil; lock.unlock() }
    private func noteMissing(_ id: Int64) -> Int { lock.lock(); defer { lock.unlock() }; attempts[id, default: 0] += 1; return attempts[id] ?? 1 }
    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    private var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return paused }

    /// For tests: returns when the worker has nothing left it may do right now.
    func drain(timeout: TimeInterval = 20) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        try? await Task.sleep(for: .milliseconds(30))
        while Date() < end {
            if !isBusy { try? await Task.sleep(for: .milliseconds(30)); if !isBusy { return true } }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    // MARK: drops

    /// Adds files the person dropped on Filer (origin `dropped`, a decision is wanted) and wakes the worker. They are read AHEAD of everything else.
    @discardableResult
    func drop(paths: [String]) -> Int {
        var facts: [FilerFileFacts] = []
        for path in paths { if let one = FilerDiscovery.facts(forPath: path) { facts.append(one) } }
        guard !facts.isEmpty else { return 0 }
        let added = (try? store.upsert(facts, folderID: nil, origin: "dropped", arrival: true, generation: store.currentGeneration)) ?? 0
        // Dropping a file is asking again: a skip on it ends.
        for one in facts { store.reopenDropped(path: one.path) }
        kick()
        return added
    }

    // MARK: the crash guard

    static let readingKey = "reading"

    /// What is written down before a file is extracted: its id AND its path. An id alone is not an identity: ids are reused after rows are
    /// deleted (a folder stopped being watched), so after a restart a bare id could name a different, innocent file.
    static func readingRecord(id: Int64, path: String) -> String { "\(id)\t\(path)" }

    private func recoverFromCrash() {
        defer { store.setMeta(Self.readingKey, nil) }
        guard let raw = store.meta(Self.readingKey), let tab = raw.firstIndex(of: "\t"), let id = Int64(raw[..<tab]) else { return }
        let path = String(raw[raw.index(after: tab)...])
        // Only the very file that was being read: if the row is gone, or the id now belongs to another path, nothing is marked.
        guard let row = store.row(id: id), row.path == path else { return }
        store.markRead(id: id, state: FilerReadState.unreadable, note: "Lusko stopped while reading this file, so it was left unread.")
    }

    // MARK: the loop

    private func publish(_ next: FilerReadStatus) {
        lock.lock(); status = next; lock.unlock()
        onStatus?(next)
    }

    private func setRunning(_ value: Bool) { lock.lock(); running = value; if value { woken = false }; lock.unlock() }

    private func pump() async {
        setRunning(true)
        defer { setRunning(false) }
        while !isStopped, !Task.isCancelled {
            let p = providers()
            let excluded = pausedFolders()
            let left = store.unreadCount(excludingFolders: excluded)
            if left == 0 { publish(.idle); return }
            if isPaused { publish(.paused(left: left)); return }
            guard p.text != nil else {
                publish(.needsProvider(reason: p.problem ?? LuskoToolWords.text("Choose an AI provider and Filer will read these files."), left: left))
                return
            }
            if let at = retryAt, at > now() {
                publish(.waitingForProvider(reason: lastReason, retryAt: at, left: left))
                scheduleWake(at.timeIntervalSince(now()))
                return
            }
            let onBatteryNow = p.pauseOnBattery && onBattery()
            var rows = store.readCandidates(limit: p.chunk, excludingFolders: excluded, backlog: !onBatteryNow, arrivals: readsArrivals)
            if rows.isEmpty {
                publish(onBatteryNow ? .onBattery(left: left) : .idle)
                return
            }
            // One class per chunk, so a drop is never queued behind backlog files that happened to share its chunk.
            let first = rows[0]
            let isDrop = first.origin == "dropped"
            rows = rows.filter { ($0.origin == "dropped") == isDrop }
            if !isDrop {
                var fresh = budget
                fresh.perHour = FilerReadBudget.limit(setting: p.perHour, local: p.isLocal)
                budget = fresh
                let allowed = budget.allowance(at: now())
                if allowed == 0 {
                    let until = budget.nextAvailable(at: now()) ?? now().addingTimeInterval(60)
                    publish(.limited(until: until, left: left))
                    scheduleWake(max(1, until.timeIntervalSince(now())))
                    return
                }
                rows = Array(rows.prefix(allowed))
                budget.record(rows.count, at: now())
            }
            publish(.reading(left: left))
            let stop = await process(rows, providers: p)
            onProgress?()
            if stop { return }
        }
    }

    private var lastReason = ""

    private func scheduleWake(_ seconds: TimeInterval) {
        lock.lock()
        wakeTimer?.cancel()
        wakeTimer = Task.detached { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, seconds)))
            if !Task.isCancelled { self?.kick() }
        }
        lock.unlock()
    }

    /// Reads one chunk. Returns true when the loop should stop (the provider is down or unusable).
    private func process(_ rows: [FilerFileRow], providers p: FilerProviders) async -> Bool {
        var options = LuskoExtractionOptions(privacy: p.privacy)
        options.maxTextBytes = p.privacy.maxTextBytesPerFile
        options.skipLabelsWhenTextAtLeast = 40
        var textItems: [(row: FilerFileRow, item: FilerDescribeItem, extraction: FilerExtraction)] = []
        var pictureItems: [(row: FilerFileRow, item: FilerDescribeItem, extraction: FilerExtraction)] = []
        for row in rows {
            // The crash guard: recorded before the extractor runs, cleared after. A crash inside it leaves the id here.
            store.setMeta(Self.readingKey, Self.readingRecord(id: row.id, path: row.path))
            let extraction: FilerExtraction = await withCheckedContinuation { continuation in
                extractionQueue.async { [extract] in continuation.resume(returning: autoreleasepool { extract(row, options) }) }
            }
            store.setMeta(Self.readingKey, nil)
            switch extraction.verdict {
            case .final(let state, let note):
                store.markRead(id: row.id, state: state, note: note.isEmpty ? nil : note)
            case .describe:
                var item = FilerDescribeItem(id: String(row.id), name: row.name, type: extraction.type, size: extraction.size, modified: extraction.modified,
                                             blocks: extraction.blocks)
                // A picture is attached only to a vision provider that may receive it; the gate is Filer's, the provider's own gate checks again.
                if extraction.kind == .image, p.vision != nil, FilerPictureGate.mayAttach(p.visionConfig),
                   let image = LuskoImageExtractor.imageForModel(URL(fileURLWithPath: row.path), maxSide: p.privacy.imageMaxSide, quality: p.privacy.imageJPEGQuality) {
                    item.images = [image]
                    pictureItems.append((row, item, extraction))
                } else {
                    textItems.append((row, item, extraction))
                }
            }
        }
        var stop = false
        if !textItems.isEmpty, let provider = p.text { stop = await describe(textItems, with: provider) }
        // One picture per vision request: with several pictures in one request the model is never told which picture belongs to which file
        // (the Claude CLI puts all the images ahead of the text), and it described photos from the local tags alone. A provider failure ends
        // the run at that picture, as it does for a text chunk: the rest stay unread and are asked for again with the retry.
        if !stop, let provider = p.vision {
            for picture in pictureItems where !stop { stop = await describe([picture], with: provider) }
        }
        return stop
    }

    private func describe(_ items: [(row: FilerFileRow, item: FilerDescribeItem, extraction: FilerExtraction)], with provider: any LuskoAIProvider) async -> Bool {
        let ids = items.map(\.item.id)
        chunkLog.append(items.map(\.row.id))
        let request = FilerDescribePrompt.request(items.map(\.item), batchID: UUID().uuidString)
        noteRequest()
        let response: LuskoAIResponse
        do {
            response = try await provider.complete(request)
        } catch let error as LuskoAIError {
            return providerFailed(error, rows: items.map(\.row))
        } catch {
            return providerFailed(.badOutput("\(error)"), rows: items.map(\.row))
        }
        noteSuccess()
        let parsed = FilerDescribePrompt.parse(response.json, ids: ids)
        // A reply that names none of the files (a file whose text made the model break the schema, say) must not take its neighbours down
        // with it: ask about each half on its own, until the file that does it is alone. That one is then asked up to three times and left
        // unread; the others are described.
        if parsed.isEmpty, items.count > 1 {
            let middle = items.count / 2
            if await describe(Array(items[..<middle]), with: provider) { return true }
            return await describe(Array(items[middle...]), with: provider)
        }
        for entry in items {
            guard let result = parsed[entry.item.id] else {
                // The provider left this file out. Ask again, up to three times; after that it is not read, not guessed.
                let n = noteMissing(entry.row.id)
                store.markRead(id: entry.row.id, state: n >= 3 ? FilerReadState.unreadable : FilerReadState.waiting,
                               note: n >= 3 ? "The provider gave no description for this file." : "The provider gave no description yet.")
                continue
            }
            if result.unreadable || result.description.isEmpty {
                store.markRead(id: entry.row.id, state: FilerReadState.unreadable, note: result.description.isEmpty ? "There was too little to describe." : result.description)
                continue
            }
            var fields = entry.extraction.localFields
            fields.merge(result.fields) { local, model in local.isEmpty ? model : local }
            let state: String
            if case .describe(let verdictState) = entry.extraction.verdict { state = verdictState } else { state = FilerReadState.content }
            let vector = embedder?.vector(for: entry.row.name + ". " + result.description)
            do {
                try store.saveDescription(id: entry.row.id, FilerDescription(text: result.description, source: "ai", fields: fields, model: response.modelUsed),
                                          vector: vector, state: state, forHash: entry.extraction.forHash)
            } catch {
                store.markRead(id: entry.row.id, state: FilerReadState.waiting, note: "The description could not be saved.")
            }
        }
        return false
    }

    /// The provider did not answer usefully. Transient errors put the files back to wait and set ONE retry time; policy errors (AI off, no
    /// consent, no key) leave them waiting for the person to fix it.
    private func providerFailed(_ error: LuskoAIError, rows: [FilerFileRow]) -> Bool {
        for row in rows { store.markRead(id: row.id, state: FilerReadState.waiting, note: nil) }
        switch error {
        case .notEnabled, .missingKey, .policyBlocked, .unsupported:
            lastReason = FilerReadStatus.plainReason(for: error)
            publish(.needsProvider(reason: lastReason, left: store.unreadCount(excludingFolders: pausedFolders())))
        default:
            lock.lock()
            let index = min(failures, retryDelays.count - 1)
            failures += 1
            let at = now().addingTimeInterval(retryDelays[max(0, index)])
            retryAt = at
            lastReason = FilerReadStatus.plainReason(for: error)
            lock.unlock()
            publish(.waitingForProvider(reason: lastReason, retryAt: at, left: store.unreadCount(excludingFolders: pausedFolders())))
            scheduleWake(at.timeIntervalSince(now()))
        }
        return true
    }
}
