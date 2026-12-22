// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q5 (docs/lusko/WPQ-CLIPBOARD.md §8.2, §8.5). One run: ask for the provider, choose what may be sent, send it in chunks,
// validate what comes back, and leave proposals (or, if the person turned that second switch on, file the confident ones). TEST-LINKED.
//
// THE PROVIDER COMES FROM THE GATE AND NOWHERE ELSE. `provider` is a closure that returns the gate's own `Result`; this file never checks whether AI
// is on, never reads consent and never builds a transport, because a second check here would be a second place that can disagree with the gate. A
// `.failure` ends the run before any item is read from the store, so with the switch off nothing is even selected, let alone sent.
//
// The default is a PROPOSAL. Filing without asking needs `autoFile`, a confidence at or above `minConfidence` and a collection that already exists;
// a new collection is never created here. An automatic filing is `added_by = 'ai'`, `confirmed = 0`, which protects nothing: retention and Clear
// treat the row as unprotected until the person accepts it (§6.1, S3).
//
// The daily cap counts items SENT; three failed requests in a row pause the background run until a manual one succeeds.

import Foundation

struct LuskoClipAIRunSettings: Equatable, Sendable {
    var autoFile: Bool
    var minConfidence: Double
    var maxCharsPerItem: Int
    var dailyItemCap: Int
    var excludedApps: [String]
    /// `filer.ai.batch.filesPerRequest`.
    var batchSize: Int

    /// Strike's model has a 4096-token window for prompt and reply together (the prompt carries up to 60 collections), so a request to it is small:
    /// at most this many items of at most this many characters each, whatever the person chose for the cloud providers.
    static let strikeMaxBatch = 3
    static let strikeMaxChars = 600

    init(_ ai: LuskoClipAIConfig, batchSize: Int = 10) {
        let onDevice = ai.provider == LuskoAIProviderConfig.strikeID
        autoFile = ai.autoFile
        minConfidence = ai.minConfidence
        maxCharsPerItem = onDevice ? min(ai.maxCharsPerItem, Self.strikeMaxChars) : ai.maxCharsPerItem
        dailyItemCap = ai.dailyItemCap
        excludedApps = ai.excludedApps
        self.batchSize = max(1, onDevice ? min(batchSize, Self.strikeMaxBatch) : batchSize)
    }
}

/// Counts and a plain-language reason, never content.
struct LuskoClipAIOutcome: Equatable, Sendable {
    var sent = 0
    var proposed = 0
    var filed = 0
    var noSuggestion = 0
    /// Exclusion code -> how many items.
    var excluded: [String: Int] = [:]
    /// The gate refused: nothing was read or sent. The words are `LuskoAIStrings.message(for:)`.
    var blocked: String?
    var paused = false
    var capReached = false
    var failure: String?

    var requests = 0
}

/// How a run gets the copied pictures it may send. A run without one sends text only, as it always did.
struct LuskoClipAIPictures: Sendable {
    /// Whether the provider can look at a picture right now. Asked when a run starts and again before every picture's request: the person can change
    /// the model while a run is going.
    var accepted: @Sendable () async -> Bool
    /// The small copy of a stored picture that may be sent (its file name in the store's images folder), or nil if it cannot be read.
    var load: @Sendable (String) -> LuskoAIImage?

    /// The pictures kept in `store`, cut down to the size Strike's model is given, offered while `engine`'s model can look at one. Copied pictures go to one place
    /// only, Strike's model on this Mac: for any other chosen provider there is nothing to offer and the run sends text only, as before.
    static func stored(in store: LuskoClipStore, engine: LuskoAIStrikeEngine, provider: String?) -> LuskoClipAIPictures? {
        guard provider == LuskoAIProviderConfig.strikeID else { return nil }
        return LuskoClipAIPictures(accepted: { await engine.acceptsImages() }, load: { name in
            store.imageURL(name).flatMap { LuskoImageExtractor.imageForModel($0, maxSide: LuskoAIStrikeProvider.pictureSide, quality: LuskoAIStrikeProvider.pictureQuality) }
        })
    }
}

final class LuskoClipAIBatch: @unchecked Sendable {
    static let pauseAfterFailures = 3

    typealias ProviderSource = @Sendable () -> Result<any LuskoAIProvider, LuskoAIError>

    private let store: LuskoClipStore
    private let settings: LuskoClipAIRunSettings
    private let provider: ProviderSource
    private let now: @Sendable () -> Date
    private let pictures: LuskoClipAIPictures?

    init(store: LuskoClipStore, settings: LuskoClipAIRunSettings, provider: @escaping ProviderSource, pictures: LuskoClipAIPictures? = nil,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.pictures = pictures
        self.store = store
        self.settings = settings
        self.provider = provider
        self.now = now
    }

    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// `ids` is the person's selection ("Suggest for selection"); nil is "Organize recent". `manual: false` is the background run, which stays
    /// paused after repeated failures; a manual run tries again and clears the pause when it succeeds.
    func run(ids: [String]? = nil, limit: Int = 200, manual: Bool = true) async -> LuskoClipAIOutcome {
        var outcome = LuskoClipAIOutcome()
        if !manual, store.aiConsecutiveFailures() >= Self.pauseAfterFailures {
            outcome.paused = true
            return outcome
        }
        switch provider() {
        case .failure(let error):
            outcome.blocked = LuskoAIStrings.message(for: error)
            return outcome
        case .success:
            break
        }

        let picturesOn = await pictures?.accepted() ?? false
        guard let rows = try? store.aiRows(ids: ids, limit: limit, pictures: picturesOn) else {
            outcome.failure = "The database could not be read."
            return outcome
        }
        // Eligibility is decided now, at send time, and the reason is stored.
        var eligible: [(row: LuskoClipAIRow, text: String)] = []
        for row in rows {
            if let reason = LuskoClipPrivacy.exclusion(for: row.candidate, excludedApps: settings.excludedApps) {
                outcome.excluded[reason.rawValue, default: 0] += 1
                _ = try? store.recordProposal(itemID: row.id, collectionID: nil, newName: nil, confidence: 0, reason: reason.rawValue, model: "", status: .excluded, now: now())
                continue
            }
            if row.isPicture {
                eligible.append((row, row.imageWidth.flatMap { w in row.imageHeight.map { "A copied picture, \(w) by \($0) pixels." } } ?? "A copied picture."))
                continue
            }
            guard let text = LuskoClipAIPrompt.sendable(row.candidate, maxChars: settings.maxCharsPerItem) else {
                outcome.excluded[LuskoClipPrivacy.Exclusion.tooShort.rawValue, default: 0] += 1
                continue
            }
            eligible.append((row, text))
        }

        let day = Self.dayString(now())
        let remaining = settings.dailyItemCap - store.aiItemsSent(day: day)
        guard remaining > 0 else { outcome.capReached = true; return outcome }
        if eligible.count > remaining { eligible = Array(eligible.prefix(remaining)); outcome.capReached = true }
        guard !eligible.isEmpty else { return outcome }

        let collections = ((try? store.collections()) ?? []).filter { !$0.aiExcluded }.prefix(LuskoClipAIPrompt.maxCollections)
        let offered = collections.enumerated().map { LuskoClipAIPromptCollection(key: "c\($0.offset + 1)", name: $0.element.name, hint: $0.element.aiHint) }
        let collectionIDs = Dictionary(uniqueKeysWithValues: zip(offered.map(\.key), collections.map(\.id)))

        // Text goes in batches. A picture goes alone: with several pictures in one request the model is not told which is which, and each costs a few hundred
        // tokens of a small window.
        let texts = eligible.filter { !$0.row.isPicture }
        var chunks: [[(row: LuskoClipAIRow, text: String)]] = stride(from: 0, to: texts.count, by: settings.batchSize).map { Array(texts[$0..<min($0 + settings.batchSize, texts.count)]) }
        chunks += eligible.filter { $0.row.isPicture }.map { [$0] }

        for chunk in chunks {
            var attached: [LuskoAIImage] = []
            if let only = chunk.first, only.row.isPicture, let name = only.row.imageName {
                // The model may have been changed since the run began: ask again, and leave the picture for a later run if it can no longer be shown.
                guard await pictures?.accepted() ?? false else { continue }
                guard let image = pictures?.load(name) else {
                    _ = try? store.recordProposal(itemID: only.row.id, collectionID: nil, newName: nil, confidence: 0, reason: nil, model: "", status: .none, now: now())
                    outcome.noSuggestion += 1
                    continue
                }
                attached = [image]
            }
            let items = chunk.enumerated().map { LuskoClipAIPromptItem(key: "i\($0.offset + 1)", column: $0.element.row.column, text: $0.element.text, isPicture: $0.element.row.isPicture) }
            let itemIDs = Dictionary(uniqueKeysWithValues: zip(items.map(\.key), chunk.map(\.row.id)))
            let request = LuskoClipAIPrompt.request(items: items, collections: offered, pictures: attached)
            // The person can revoke an agreement or change the model on AI Models while a run is going: the gate is asked again before EVERY request,
            // and a refusal stops the run before anything more is counted or sent.
            let live: any LuskoAIProvider
            switch provider() {
            case .failure(let error):
                outcome.blocked = LuskoAIStrings.message(for: error)
                return outcome
            case .success(let chosen):
                live = chosen
            }
            try? store.addAIItemsSent(chunk.count, day: day)
            outcome.requests += 1
            let response: LuskoAIResponse
            do {
                response = try await live.complete(request)
            } catch {
                let failures = store.aiConsecutiveFailures() + 1
                try? store.setAIConsecutiveFailures(failures)
                outcome.failure = (error as? LuskoAIError).map { LuskoAIStrings.message(for: $0) } ?? "The request failed."
                outcome.paused = failures >= Self.pauseAfterFailures
                return outcome
            }
            try? store.setAIConsecutiveFailures(0)
            outcome.sent += chunk.count
            let verdicts = response.json.map {
                LuskoClipAIValidator.validate($0, itemKeys: Set(itemIDs.keys), collectionKeys: Set(collectionIDs.keys))
            } ?? []
            var answered = Set<String>()
            for verdict in verdicts {
                guard let itemID = itemIDs[verdict.key] else { continue }
                answered.insert(verdict.key)
                let collectionID = verdict.collectionKey.flatMap { collectionIDs[$0] }
                guard verdict.hasSuggestion else {
                    _ = try? store.recordProposal(itemID: itemID, collectionID: nil, newName: nil, confidence: verdict.confidence, reason: verdict.reason,
                                                  model: response.modelUsed, status: .none, now: now())
                    outcome.noSuggestion += 1
                    continue
                }
                // The second switch, a confident answer and a collection that already exists. Anything else stays a proposal.
                if settings.autoFile, verdict.confidence >= settings.minConfidence, let collectionID,
                   let _ = try? store.addToCollection(itemID: itemID, collectionID: collectionID, addedBy: "ai", confirmed: false, now: now()) {
                    _ = try? store.recordProposal(itemID: itemID, collectionID: collectionID, newName: nil, confidence: verdict.confidence, reason: verdict.reason,
                                                  model: response.modelUsed, status: .filed, now: now())
                    outcome.filed += 1
                } else {
                    _ = try? store.recordProposal(itemID: itemID, collectionID: collectionID, newName: verdict.newName, confidence: verdict.confidence,
                                                  reason: verdict.reason, model: response.modelUsed, status: .pending, now: now())
                    outcome.proposed += 1
                }
            }
            // Items the model left out are recorded as "no suggestion" so the next run does not pay for them again.
            for (key, itemID) in itemIDs where !answered.contains(key) {
                _ = try? store.recordProposal(itemID: itemID, collectionID: nil, newName: nil, confidence: 0, reason: nil, model: response.modelUsed, status: .none, now: now())
                outcome.noSuggestion += 1
            }
        }
        return outcome
    }
}
