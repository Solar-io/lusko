// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko noticed: what is being counted and what has been offered, and the files that hold it. TEST-LINKED.
//
// While something is only being counted the ledger holds a keyed hash of it (HMAC-SHA256, a random key made on this
// Mac) and the times it was seen. The readable text exists only inside a suggestion and goes when it is answered.

import CryptoKit
import Foundation

enum LuskoNoticedSource: String, Codable, CaseIterable {
    case typed, copied, moved
}

/// What a suggestion offers to do.
enum LuskoNoticedOffer: Codable, Equatable {
    case snippet(text: String)
    case moveRule(LuskoNoticedMove)
}

struct LuskoNoticedSuggestion: Codable, Equatable, Identifiable {
    /// The keyed hash of what was seen.
    let id: String
    let source: LuskoNoticedSource
    var offer: LuskoNoticedOffer
    var count: Int
    /// When it was first offered; an unanswered one goes after 30 days, its text with it.
    let at: Date
    /// Not yet named in a notification.
    var unannounced = true
}

struct LuskoNoticedLedger: Codable, Equatable {
    /// One moved file: which, when, and the keyed hashes of the words in its name.
    struct Sighting: Codable, Equatable {
        var at: Date
        var file: UInt64
        var words: [String]
    }

    struct Counting: Codable, Equatable {
        var source: LuskoNoticedSource
        var seen: [Date] = []
        /// Set by Not now: nothing is offered before this, and the first sighting after it offers again.
        var snoozedUntil: Date?
        /// Moved files only.
        var files: [Sighting]?
    }

    static let maxCounting = 5000

    /// Keyed by "source:hash".
    var counting: [String: Counting] = [:]
    var suggestions: [LuskoNoticedSuggestion] = []
    /// Hashes answered with Never.
    var never: Set<String> = []
    /// Never answers in a row, by source.
    var neverStreak: [String: Int] = [:]
    var lastNotified: Date?

    /// One sighting. Returns the suggestion this sighting created.
    @discardableResult
    mutating func see(hash: String, source: LuskoNoticedSource, offer: LuskoNoticedOffer, now: Date,
                      calendar: Calendar) -> LuskoNoticedSuggestion? {
        prune(now: now)
        guard !never.contains(hash) else { return nil }
        if let index = suggestions.firstIndex(where: { $0.id == hash }) {
            suggestions[index].count += 1
            return nil
        }
        let key = "\(source.rawValue):\(hash)"
        var entry = counting[key] ?? Counting(source: source)
        entry.seen = Array((entry.seen + [now]).suffix(50))
        let due: Bool
        if let until = entry.snoozedUntil {
            due = now >= until
        } else {
            due = entry.seen.count >= LuskoNoticedRules.timesNeeded
                && Set(entry.seen.map { calendar.startOfDay(for: $0) }).count >= LuskoNoticedRules.daysNeeded
        }
        guard due else {
            counting[key] = entry
            return nil
        }
        counting = counting.filter { !$0.key.hasSuffix(":" + hash) }
        let suggestion = LuskoNoticedSuggestion(id: hash, source: source, offer: offer,
                                                count: max(entry.seen.count, LuskoNoticedRules.timesNeeded), at: now)
        suggestions.append(suggestion)
        return suggestion
    }

    /// One moved file. `hash` names the from-folder, to-folder and file type; a file counts once. The offer is made
    /// from the hashes of the words every counted name has.
    @discardableResult
    mutating func seeMove(hash: String, file: UInt64, words: [String], now: Date,
                          offer: (Set<String>) -> LuskoNoticedOffer) -> LuskoNoticedSuggestion? {
        prune(now: now)
        guard !never.contains(hash) else { return nil }
        if let index = suggestions.firstIndex(where: { $0.id == hash }) {
            suggestions[index].count += 1
            // A word this file does not have is not one they all share.
            if case .moveRule(var move) = suggestions[index].offer, case .moveRule(let this) = offer(Set(words)),
               move.word != this.word {
                move.word = nil
                suggestions[index].offer = .moveRule(move)
            }
            return nil
        }
        let key = "\(LuskoNoticedSource.moved.rawValue):\(hash)"
        var entry = counting[key] ?? Counting(source: .moved)
        var files = entry.files ?? []
        guard !files.contains(where: { $0.file == file }) else { return nil }
        files = Array((files + [Sighting(at: now, file: file, words: words)]).suffix(50))
        entry.files = files
        entry.seen = Array((entry.seen + [now]).suffix(50))
        guard entry.snoozedUntil.map({ now >= $0 }) ?? (files.count >= LuskoNoticedRules.movesNeeded) else {
            counting[key] = entry
            return nil
        }
        counting[key] = nil
        let common = files.dropFirst().reduce(Set(files[0].words)) { $0.intersection($1.words) }
        let suggestion = LuskoNoticedSuggestion(id: hash, source: .moved, offer: offer(common),
                                                count: max(files.count, LuskoNoticedRules.movesNeeded), at: now)
        suggestions.append(suggestion)
        return suggestion
    }

    mutating func notNow(_ id: String, now: Date, word: String? = nil) {
        guard let suggestion = remove(id) else { return }
        var entry = Counting(source: suggestion.source, snoozedUntil: now.addingTimeInterval(LuskoNoticedRules.snooze))
        // Keeps the shared word, as a hash, for when it is asked again.
        if let word { entry.files = [Sighting(at: now, file: 0, words: [word])] }
        counting["\(suggestion.source.rawValue):\(id)"] = entry
        neverStreak[suggestion.source.rawValue] = nil
    }

    mutating func neverAgain(_ id: String) {
        guard let suggestion = remove(id) else { return }
        never.insert(id)
        neverStreak[suggestion.source.rawValue, default: 0] += 1
    }

    /// The person made it.
    mutating func made(_ id: String) {
        guard let suggestion = remove(id) else { return }
        neverStreak[suggestion.source.rawValue] = nil
    }

    @discardableResult
    private mutating func remove(_ id: String) -> LuskoNoticedSuggestion? {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return nil }
        return suggestions.remove(at: index)
    }

    /// Sources to ask about switching off.
    var sourcesToAskAbout: [LuskoNoticedSource] {
        LuskoNoticedSource.allCases.filter { neverStreak[$0.rawValue, default: 0] >= LuskoNoticedRules.nevers }
    }

    mutating func prune(now: Date) {
        let oldest = now.addingTimeInterval(-LuskoNoticedRules.window)
        suggestions.removeAll { $0.at < oldest }
        counting = counting.compactMapValues { entry in
            var entry = entry
            entry.seen.removeAll { $0 < oldest }
            if entry.snoozedUntil == nil { entry.files?.removeAll { $0.at < oldest } }
            // A Not now is remembered for a month after it runs out.
            if let until = entry.snoozedUntil { return until >= oldest ? entry : nil }
            return entry.seen.isEmpty ? nil : entry
        }
        if counting.count > Self.maxCounting {
            let newest = counting.sorted { ($0.value.seen.last ?? .distantPast) > ($1.value.seen.last ?? .distantPast) }
            counting = Dictionary(uniqueKeysWithValues: newest.prefix(Self.maxCounting).map { ($0.key, $0.value) })
        }
    }
}

/// `ledger.json` and `key` in one folder only this account can read.
struct LuskoNoticedStore {
    let folder: URL

    static func defaultFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Lusko/Noticed", isDirectory: true)
    }

    var rulesURL: URL { folder.appendingPathComponent("rules.json") }
    var ledgerURL: URL { folder.appendingPathComponent("ledger.json") }
    var keyURL: URL { folder.appendingPathComponent("key") }

    func load() -> LuskoNoticedLedger {
        guard let data = try? Data(contentsOf: ledgerURL),
              let ledger = try? JSONDecoder().decode(LuskoNoticedLedger.self, from: data) else { return LuskoNoticedLedger() }
        return ledger
    }

    func save(_ ledger: LuskoNoticedLedger) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        write(data, to: ledgerURL)
    }

    func loadBook() -> LuskoNoticedRuleBook {
        guard let data = try? Data(contentsOf: rulesURL),
              let book = try? JSONDecoder().decode(LuskoNoticedRuleBook.self, from: data) else { return LuskoNoticedRuleBook() }
        return book
    }

    func save(_ book: LuskoNoticedRuleBook) {
        guard let data = try? JSONEncoder().encode(book) else { return }
        write(data, to: rulesURL)
    }

    /// The key hashes are made with, created on first use. Nil when it cannot be kept, and then nothing is counted.
    func key() -> SymmetricKey? {
        if let data = try? Data(contentsOf: keyURL), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        return write(key.withUnsafeBytes { Data($0) }, to: keyURL) ? key : nil
    }

    static func hash(_ text: String, key: SymmetricKey) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key).map { String(format: "%02x", $0) }.joined()
    }

    func erase() {
        try? FileManager.default.removeItem(at: ledgerURL)
        try? FileManager.default.removeItem(at: keyURL)
    }

    @discardableResult
    private func write(_ data: Data, to url: URL) -> Bool {
        let files = FileManager.default
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try data.write(to: url, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}
