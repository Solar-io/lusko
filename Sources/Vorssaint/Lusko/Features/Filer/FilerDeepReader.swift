// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Deep read (docs/lusko/WPN-FILER-REBUILD.md §0.9): each file into a full record, one request per file (a setting), a few at a time (a setting).
// TEST-LINKED: Foundation and the AI client.
//
//   reuse       a file already read the same way (same file state, same settings, same reading prompt and model) makes NO request
//   local       `FilerDeepExtractor`: text, pages, pictures, frames, properties, header strings, SHA-256, then the one secrets check
//   held        a file the check caught, a name-only file and an unreadable one get a record saying so and are not sent
//   read        the model's record, cleaned and capped, saved with its tokens and time
//
// This is a function over rows, not a scheduler: Workbench and folder runs call it. It writes records and read states. It never moves,
// renames or deletes anything and holds no reference to the mover.

import Foundation

final class FilerDeepReader: @unchecked Sendable {
    enum Kind: Equatable, Sendable {
        case read, reused
        case nameOnly(String)
        case unreadable(String)
        case failed(String)
    }

    struct Outcome: Equatable, Sendable {
        var fileID: Int64
        var kind: Kind
    }

    struct Result: Sendable {
        var outcomes: [Outcome] = []
        var requests = 0
        var tokensIn = 0
        var tokensOut = 0
        /// Why the run stopped early (the provider is unusable, or too many failures in a row), or nil.
        var stopped: String?
    }

    let store: FilerStore
    private let provider: any LuskoAIProvider
    private let providerID: String
    private let model: String
    private let picturesAllowed: Bool
    /// Asked before each request that would carry pictures (Strike's model can be swapped mid-run). nil: nothing more to ask.
    private let picturesNow: (@Sendable () -> Bool)?
    private let settings: FilerDeepReadSettings
    private let readingPrompt: String
    private let renderer: FilerRendering
    private let vision: LuskoVisionPerforming
    private let speech: FilerTranscribing
    private let account: String
    private let home: String
    private let now: @Sendable () -> Date
    private let sourceLabel: @Sendable (FilerFileRow) -> String
    private let lock = NSLock()
    private var inFlight: [Int64: String] = [:]
    private var consecutiveFailures = 0
    private var tally = Result()
    private let queue = DispatchQueue(label: "cloud.noet.lusko.filer.deepread", qos: .utility, attributes: .concurrent)

    static let readingKey = "deepreading"
    private static let pdfRecordsKey = "records.pdf-forms"
    /// Computed on this Mac. Library's search by meaning reads the vector, so a description saved without one drops its file out of that search.
    private let embedder: (any LuskoEmbedding)?

    init(store: FilerStore, provider: any LuskoAIProvider, providerID: String, model: String, picturesAllowed: Bool, picturesNow: (@Sendable () -> Bool)? = nil, settings: FilerDeepReadSettings, readingPrompt: String,
         renderer: FilerRendering = FilerOCRClient.shared, vision: LuskoVisionPerforming = FilerOCRClient.shared, speech: FilerTranscribing = FilerOCRClient.speech, account: String = NSUserName(), home: String = NSHomeDirectory(),
         now: @escaping @Sendable () -> Date = { Date() }, sourceLabel: @escaping @Sendable (FilerFileRow) -> String = { _ in "the folder being organized" },
         embedder: (any LuskoEmbedding)? = LuskoLocalEmbedding()) {
        self.store = store
        self.embedder = embedder
        self.provider = provider
        self.providerID = providerID
        self.model = model
        self.picturesAllowed = picturesAllowed
        self.picturesNow = picturesNow
        self.settings = settings
        self.readingPrompt = readingPrompt
        self.renderer = renderer
        self.vision = vision
        self.speech = speech
        self.account = account
        self.home = home
        self.now = now
        self.sourceLabel = sourceLabel
    }

    var readHash: String { settings.readHash(readingPrompt: readingPrompt, provider: providerID, model: model, picturesAllowed: picturesAllowed) }

    // MARK: the crash guard

    /// Files being extracted are written down first. If the app dies inside a decoder, the next start finds them here and marks exactly those
    /// files not read, so a file that crashes the app is not tried again. An id alone is not an identity (ids are reused), so the path is kept too.
    private func noteInFlight(_ row: FilerFileRow, _ active: Bool) {
        lock.lock()
        if active { inFlight[row.id] = row.path } else { inFlight[row.id] = nil }
        let value = inFlight.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value)" }.joined(separator: "\n")
        lock.unlock()
        store.setMeta(Self.readingKey, value.isEmpty ? nil : value)
    }

    static func recoverFromCrash(store: FilerStore) {
        defer { store.setMeta(readingKey, nil) }
        guard let raw = store.meta(readingKey) else { return }
        for line in raw.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t"), let id = Int64(line[..<tab]) else { continue }
            let path = String(line[line.index(after: tab)...])
            guard let row = store.row(id: id), row.path == path else { continue }
            store.markRead(id: id, state: FilerReadState.unreadable, note: "Lusko stopped while reading this file, so it was left unread.")
        }
    }

    /// Records made before form pages were read say nothing of what was filled in, and a record is reused for as long as the file and settings match. So the PDFs
    /// are forgotten, once, and read again the next time a run needs them. Other files keep their records.
    static func forgetOldPDFRecords(store: FilerStore) {
        guard store.meta(pdfRecordsKey) == nil else { return }
        store.forgetRecords(ofExtension: "pdf")
        store.setMeta(pdfRecordsKey, "1")
    }

    private static let mediaRecordsKey = "records.speech"
    static let mediaExtensions = ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mp3", "m4a", "wav", "aac", "flac", "aiff", "aif", "caf", "ogg", "opus"]

    /// Records made before speech was read say nothing of what a video or recording says. They are forgotten once and read again when a run needs them.
    static func forgetOldMediaRecords(store: FilerStore) {
        guard store.meta(mediaRecordsKey) == nil else { return }
        for ext in mediaExtensions { store.forgetRecords(ofExtension: ext) }
        store.setMeta(mediaRecordsKey, "1")
    }

    // MARK: running

    func read(_ rows: [FilerFileRow], runID: Int64? = nil, isCancelled: @escaping @Sendable () -> Bool = { false },
              progress: (@Sendable (Outcome) -> Void)? = nil) async -> Result {
        lock.lock(); tally = Result(); consecutiveFailures = 0; lock.unlock()
        let batch = max(1, settings.filesPerRequest)
        let width = max(1, settings.concurrent)
        var index = 0
        while index < rows.count, !isCancelled(), stopReason == nil {
            let slice = Array(rows[index..<min(rows.count, index + batch * width)])
            index += slice.count
            // Prepare: reuse or read locally, a few at a time.
            let prepared = await concurrently(slice, limit: width * batch) { [self] row in await prepare(row, runID: runID, progress: progress) }
            let ready = prepared.compactMap { $0 }
            let groups = stride(from: 0, to: ready.count, by: batch).map { Array(ready[$0..<min(ready.count, $0 + batch)]) }
            _ = await concurrently(groups, limit: width) { [self] group in
                if isCancelled() || stopReason != nil { return }
                await ask(group, runID: runID, progress: progress)
            }
        }
        lock.lock(); defer { lock.unlock() }
        return tally
    }

    private var stopReason: String? { lock.lock(); defer { lock.unlock() }; return tally.stopped }

    private func record(_ outcome: Outcome, progress: (@Sendable (Outcome) -> Void)?) {
        lock.lock()
        tally.outcomes.append(outcome)
        switch outcome.kind {
        case .failed:
            consecutiveFailures += 1
            if consecutiveFailures >= settings.stopAfterFailures, tally.stopped == nil { tally.stopped = String(format: LuskoToolWords.text("%@ files in a row could not be read."), "\(consecutiveFailures)") }
        default: consecutiveFailures = 0
        }
        lock.unlock()
        progress?(outcome)
    }

    /// Reuses a record, or reads the file here. Returns an item only when the model is still needed.
    private func prepare(_ row: FilerFileRow, runID: Int64?, progress: (@Sendable (Outcome) -> Void)?) async -> FilerDeepItem? {
        let hash = readHash
        if store.record(fileKey: row.fileKey, forHash: FilerExtractor.hash(size: row.size, modified: row.modified), readHash: hash) != nil {
            record(Outcome(fileID: row.id, kind: .reused), progress: progress)
            return nil
        }
        noteInFlight(row, true)
        let material: FilerDeepMaterial = await withCheckedContinuation { continuation in
            queue.async { [settings, renderer, vision, speech] in
                continuation.resume(returning: autoreleasepool { FilerDeepExtractor.extract(row, settings: settings, renderer: renderer, vision: vision, speech: speech) })
            }
        }
        noteInFlight(row, false)
        if store.record(fileKey: row.fileKey, forHash: material.forHash, readHash: hash) != nil {
            record(Outcome(fileID: row.id, kind: .reused), progress: progress)
            return nil
        }
        guard material.needsModel else {
            let isUnreadable = material.state == FilerReadState.unreadable
            saveRecord(row, material: material, draft: nil, state: material.state, note: material.note, response: nil, elapsed: 0)
            store.markRead(id: row.id, state: material.state, note: material.note.isEmpty ? nil : material.note)
            record(Outcome(fileID: row.id, kind: isUnreadable ? .unreadable(material.note) : .nameOnly(material.note)), progress: progress)
            return nil
        }
        return FilerDeepItem(id: String(row.id), name: row.name, source: sourceLabel(row), material: material, pictures: [])
    }

    private func saveRecord(_ row: FilerFileRow, material: FilerDeepMaterial, draft: FilerRecordDraft?, state: String, note: String, response: LuskoAIResponse?, elapsed: Double) {
        let record = FilerRecord(fileKey: row.fileKey, forHash: material.forHash, readHash: readHash, contentSHA: material.contentSHA, state: state,
                                 text: draft?.text ?? "", date: draft?.date ?? "", dateFrom: draft?.dateFrom ?? "", attention: draft?.attention ?? [], fields: draft?.fields ?? [:],
                                 facts: FilerFact.lines(material.facts), readNote: note, model: response?.modelUsed ?? model,
                                 tokensIn: response?.usage?.inputTokens, tokensOut: response?.usage?.outputTokens, elapsed: elapsed, madeAt: now().timeIntervalSince1970)
        _ = try? store.saveRecord(record)
    }

    /// One request for a group of files, asked again for any the reply left out, up to three times.
    private func ask(_ group: [FilerDeepItem], runID: Int64?, progress: (@Sendable (Outcome) -> Void)?) async {
        var waiting = group
        var attempt = 0
        while !waiting.isEmpty, attempt < 3 {
            attempt += 1
            // Pictures ride with the request only when they may leave, and only as many as the setting allows.
            var budget = picturesAllowed && (picturesNow?() ?? true) ? settings.picturesPerRequest : 0
            let items: [FilerDeepItem] = waiting.map { item in
                var copy = item
                let take = min(budget, item.material.pictures.count)
                copy.pictures = Array(item.material.pictures.prefix(take))
                budget -= take
                return copy
            }
            var sent = settings
            sent.webTools = settings.webTools && provider.info.kind.hasWebTools
            let request = FilerDeepReadPrompt.request(items: items, readingPrompt: readingPrompt, settings: sent, runID: runID, account: account, home: home)
            let started = Date()
            lock.lock(); tally.requests += 1; lock.unlock()
            let response: LuskoAIResponse
            do {
                response = try await provider.complete(request)
            } catch let error as LuskoAIError {
                providerFailed(error, items: waiting, progress: progress)
                return
            } catch {
                providerFailed(.badOutput("\(error)"), items: waiting, progress: progress)
                return
            }
            let elapsed = Date().timeIntervalSince(started)
            lock.lock()
            tally.tokensIn += response.usage?.inputTokens ?? 0
            tally.tokensOut += response.usage?.outputTokens ?? 0
            lock.unlock()
            let drafts = FilerDeepReadPrompt.parse(response.json, ids: waiting.map(\.id), settings: settings)
            var left: [FilerDeepItem] = []
            for item in waiting {
                guard let draft = drafts[item.id], let row = store.row(id: Int64(item.id) ?? -1) else { left.append(item); continue }
                if draft.unreadable {
                    let note = draft.text.isEmpty ? "There was too little to read." : draft.text
                    saveRecord(row, material: item.material, draft: draft, state: FilerReadState.unreadable, note: note, response: response, elapsed: elapsed)
                    store.markRead(id: row.id, state: FilerReadState.unreadable, note: note)
                    record(Outcome(fileID: row.id, kind: .unreadable(note)), progress: progress)
                    continue
                }
                // Words the person wrote for this version of the file win over the model's: reading it again (new settings, a new model) keeps them.
                var kept = draft
                let corrected = store.correctedText(fileID: row.id, forHash: item.material.forHash)
                if let corrected { kept.text = corrected }
                saveRecord(row, material: item.material, draft: kept, state: item.material.state, note: "", response: response, elapsed: elapsed)
                // Library keeps searching `description`: it follows the record.
                if corrected == nil {
                    let description = String(draft.text.prefix(1_000))
                    try? store.saveDescription(id: row.id, FilerDescription(text: description, source: "ai", fields: draft.fields, model: response.modelUsed),
                                               vector: embedder?.vector(for: row.name + ". " + description), state: item.material.state, forHash: item.material.forHash)
                } else {
                    store.markRead(id: row.id, state: item.material.state)
                }
                record(Outcome(fileID: row.id, kind: .read), progress: progress)
            }
            waiting = left
        }
        for item in waiting {
            if let id = Int64(item.id) { store.markRead(id: id, state: FilerReadState.waiting, note: "The provider gave no record for this file.") }
            record(Outcome(fileID: Int64(item.id) ?? -1, kind: .failed(LuskoToolWords.text("The provider gave no record for this file."))), progress: progress)
        }
    }

    private func providerFailed(_ error: LuskoAIError, items: [FilerDeepItem], progress: (@Sendable (Outcome) -> Void)?) {
        let reason = FilerReadStatus.plainReason(for: error)
        for item in items {
            if let id = Int64(item.id) { store.markRead(id: id, state: FilerReadState.waiting, note: nil) }
            record(Outcome(fileID: Int64(item.id) ?? -1, kind: .failed(reason)), progress: progress)
        }
        switch error {
        case .notEnabled, .missingKey, .policyBlocked, .unsupported, .notLoggedIn, .usageLimit:
            lock.lock(); if tally.stopped == nil { tally.stopped = reason }; lock.unlock()
        default: break
        }
    }

    /// Runs `body` over `items`, at most `limit` at a time, and returns the results in the order of `items`.
    private func concurrently<T: Sendable, R: Sendable>(_ items: [T], limit: Int, _ body: @escaping @Sendable (T) async -> R) async -> [R] {
        var results = [R?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, R).self) { group in
            var next = 0
            func launch() {
                guard next < items.count else { return }
                let i = next, item = items[i]
                next += 1
                group.addTask { (i, await body(item)) }
            }
            for _ in 0..<min(max(1, limit), items.count) { launch() }
            while let (i, value) = await group.next() {
                results[i] = value
                launch()
            }
        }
        return results.compactMap { $0 }
    }
}
