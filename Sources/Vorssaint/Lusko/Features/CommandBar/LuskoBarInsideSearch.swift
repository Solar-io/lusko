// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Command Bar search inside things: the text deep in a clip, the Clipboard Organizer's longer history and the Scratchpad notes,
// the order those rows take next to rows found by name, and the cancelling of work for text no longer typed. TEST-LINKED.
//
// Nothing is indexed or written here: the clipboard history and the notes are read from memory, the Organizer through the
// full-text index it already keeps.

import Foundation

enum LuskoBarInsideSearch {
    /// Inside search starts here; a row found by its name answers from the first letter.
    static let minimumCharacters = 3
    static let listLimit = 12
    static let insideLimit = 5
    /// Name rows give up places so this many inside rows always show.
    static let insideReserved = 4
    static let debounce: TimeInterval = 0.12
    static let clipNameLimit = 4
    static let storeLimit = 10
    static let captureLimit = 12
    /// A history and pads this small are searched as the key lands; larger ones go to a background queue.
    static let immediateBytes = 250_000

    static func isSmall(entries: [ClipboardHistoryEntry], notes: [Note]) -> Bool {
        var total = notes.reduce(0) { $0 + $1.text.utf8.count }
        for entry in entries {
            total += entry.text.utf8.count + (entry.imageText?.utf8.count ?? 0) + 64
            if total > immediateBytes { return false }
        }
        return total <= immediateBytes
    }

    enum Kind: Equatable, Sendable {
        case clip, note, screenshot

        var limit: Int { self == .note ? 2 : 3 }
    }

    static func searchesInside(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimumCharacters
    }

    /// The history's own copy of each wanted item still there. One pass, on the main thread.
    static func current(_ entries: [ClipboardHistoryEntry], ids: Set<UUID>) -> [UUID: ClipboardHistoryEntry] {
        var found: [UUID: ClipboardHistoryEntry] = [:]
        guard !ids.isEmpty else { return found }
        for entry in entries where ids.contains(entry.id) { found[entry.id] = entry }
        return found
    }

    // MARK: - Matching

    /// Folded once, then searched byte by byte.
    static func folded(_ text: String) -> [UInt8] {
        Array(ClipboardHistorySearch.normalized(text).utf8)
    }

    /// What was typed: every word must appear, ignoring case and accents.
    struct Needle: Sendable {
        let phrase: [UInt8]
        let tokens: [[UInt8]]
        let words: [String]

        init(_ query: String) {
            let normalized = ClipboardHistorySearch.normalized(query)
            phrase = Array(normalized.utf8)
            words = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
            tokens = words.map { Array($0.utf8) }
        }

        var isEmpty: Bool { tokens.isEmpty }

        func matches(_ text: [UInt8]) -> Bool {
            !isEmpty && tokens.allSatisfy { LuskoBarInsideSearch.find($0, in: text) != nil }
        }

        /// Every word in one text or the other.
        func matches(_ first: [UInt8], or second: [UInt8]) -> Bool {
            !isEmpty && tokens.allSatisfy {
                LuskoBarInsideSearch.find($0, in: first) != nil || LuskoBarInsideSearch.find($0, in: second) != nil
            }
        }

        func hasPhrase(_ text: [UInt8]) -> Bool {
            LuskoBarInsideSearch.find(phrase, in: text) != nil
        }
    }

    static func find(_ needle: [UInt8], in text: [UInt8]) -> Int? {
        guard !needle.isEmpty, needle.count <= text.count else { return nil }
        return text.withUnsafeBytes { hay in
            needle.withUnsafeBytes { wanted -> Int? in
                guard let found = memmem(hay.baseAddress, hay.count, wanted.baseAddress, wanted.count) else { return nil }
                return hay.baseAddress!.distance(to: UnsafeRawPointer(found))
            }
        }
    }

    /// A short piece of `text` around the match, on one line. The match sits near the front: the row cuts a long subtitle in
    /// the middle.
    static func snippet(_ text: String, needle: Needle, before: Int = 16, after: Int = 40) -> String {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let phrase = needle.words.joined(separator: " ")
        let found = text.range(of: phrase, options: options)
            ?? needle.words.lazy.compactMap { text.range(of: $0, options: options) }.first
        let match = found ?? text.startIndex..<text.startIndex
        let start = text.index(match.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: after, limitedBy: text.endIndex) ?? text.endIndex
        let piece = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start == text.startIndex ? "" : "…") + piece + (end == text.endIndex ? "" : "…")
    }

    // MARK: - Main history and notes

    struct Note: Equatable, Sendable {
        let id: UUID
        let name: String
        let text: String
        let modifiedAt: Date
    }

    struct Found: Equatable, Sendable {
        let id: UUID
        let date: Date
        /// The whole typed text appears, not only its words.
        let phrase: Bool
        /// Empty for a row found by its name.
        let snippet: String
    }

    struct LocalResult: Equatable, Sendable {
        var clipNames: [Found] = []
        var clipInside: [Found] = []
        var noteNames: [Found] = []
        var noteInside: [Found] = []
    }

    /// The folded text of the history and the pads, kept between keystrokes. Locked, because a large history is read on a
    /// background queue and a small one on the main thread.
    final class Corpus: @unchecked Sendable {
        private struct Clip {
            let source: String
            let text: [UInt8]
            let title: [UInt8]
        }

        private struct Pad {
            let note: Note
            let name: [UInt8]
            let text: [UInt8]
        }

        private let lock = NSLock()
        private var clips: [UUID: Clip] = [:]
        private var order: [(entry: ClipboardHistoryEntry, clip: Clip)] = []
        private var stamp: String?
        private var pads: [UUID: Pad] = [:]

        /// `revision` changes whenever `entries` does. `nameMatches` is the bar's own rule for a row's title.
        func search(_ query: String, entries: [ClipboardHistoryEntry], revision: Int, imageLabel: String, notes: [Note],
                    nameLimit: Int = LuskoBarInsideSearch.clipNameLimit, clipLimit: Int = Kind.clip.limit,
                    cancelled: () -> Bool = { false }) -> LocalResult {
            lock.lock(); defer { lock.unlock() }
            let needle = Needle(query)
            var result = LocalResult()
            guard !needle.isEmpty, fold(entries, revision: revision, imageLabel: imageLabel, cancelled: cancelled) else { return result }
            let inside = LuskoBarInsideSearch.searchesInside(query)
            var names: [(tier: Int, pinned: Bool, order: Int)] = []
            var deep: [(phrase: Bool, date: Date, order: Int)] = []
            for (index, item) in order.enumerated() {
                if index % 256 == 0, cancelled() { return LocalResult() }
                guard needle.matches(item.clip.text) else { continue }
                if needle.matches(item.clip.title) {
                    let position = LuskoBarInsideSearch.find(needle.phrase, in: item.clip.title)
                    let tier = position == nil ? 0 : position != 0 ? 1 : item.clip.title.count == needle.phrase.count ? 3 : 2
                    names.append((tier, item.entry.isPinned, index))
                } else if inside {
                    deep.append((needle.hasPhrase(item.clip.text), item.entry.copiedAt, index))
                }
            }
            names.sort {
                if $0.tier != $1.tier { return $0.tier > $1.tier }
                if $0.pinned != $1.pinned { return $0.pinned }
                return $0.order < $1.order
            }
            result.clipNames = names.prefix(nameLimit).map {
                let entry = order[$0.order].entry
                return Found(id: entry.id, date: entry.copiedAt, phrase: $0.tier > 0, snippet: "")
            }
            deep.sort { $0.phrase != $1.phrase ? $0.phrase : $0.date != $1.date ? $0.date > $1.date : $0.order < $1.order }
            result.clipInside = deep.prefix(clipLimit).map {
                let entry = order[$0.order].entry
                return Found(id: entry.id, date: entry.copiedAt, phrase: $0.phrase,
                             snippet: LuskoBarInsideSearch.snippet(order[$0.order].clip.source, needle: needle))
            }
            search(notes: notes, needle: needle, inside: inside, into: &result)
            return result
        }

        /// Reads a large history ahead of the first keystroke.
        func warm(entries: [ClipboardHistoryEntry], revision: Int, imageLabel: String, cancelled: () -> Bool = { false }) {
            lock.lock(); defer { lock.unlock() }
            _ = fold(entries, revision: revision, imageLabel: imageLabel, cancelled: cancelled)
        }

        private func search(notes: [Note], needle: Needle, inside: Bool, into result: inout LocalResult) {
            var kept: [UUID: Pad] = [:]
            var deep: [(found: Found, pad: Pad)] = []
            for note in notes {
                let pad = pads[note.id].flatMap { $0.note == note ? $0 : nil }
                    ?? Pad(note: note, name: LuskoBarInsideSearch.folded(note.name), text: LuskoBarInsideSearch.folded(note.text))
                kept[note.id] = pad
                if needle.matches(pad.name) {
                    result.noteNames.append(Found(id: note.id, date: note.modifiedAt, phrase: needle.hasPhrase(pad.name), snippet: ""))
                } else if inside, needle.matches(pad.name, or: pad.text) {
                    deep.append((Found(id: note.id, date: note.modifiedAt, phrase: needle.hasPhrase(pad.text), snippet: ""), pad))
                }
            }
            pads = kept
            deep.sort { $0.found.phrase != $1.found.phrase ? $0.found.phrase : $0.found.date > $1.found.date }
            result.noteInside = deep.prefix(Kind.note.limit).map {
                Found(id: $0.found.id, date: $0.found.date, phrase: $0.found.phrase,
                      snippet: LuskoBarInsideSearch.snippet($0.pad.note.text, needle: needle))
            }
        }

        /// False when the work was cancelled part way; what was folded is kept for the next keystroke.
        private func fold(_ entries: [ClipboardHistoryEntry], revision: Int, imageLabel: String, cancelled: () -> Bool) -> Bool {
            let next = "\(revision)/\(entries.count)/\(imageLabel)"
            guard stamp != next else { return true }
            var rebuilt: [(entry: ClipboardHistoryEntry, clip: Clip)] = []
            rebuilt.reserveCapacity(entries.count)
            for (index, entry) in entries.enumerated() {
                if index % 64 == 0, cancelled() { return false }
                let source = entry.searchableText(imageLabel: imageLabel)
                if let known = clips[entry.id], known.source == source {
                    rebuilt.append((entry, known))
                    continue
                }
                // An image's title does not carry the text read in it, so a match there is an inside row with a snippet.
                let title = entry.kind == .image ? entry.imageTitle(imageLabel: imageLabel) : entry.preview
                let clip = Clip(source: source, text: LuskoBarInsideSearch.folded(source), title: LuskoBarInsideSearch.folded(title))
                clips[entry.id] = clip
                rebuilt.append((entry, clip))
            }
            order = rebuilt
            clips = Dictionary(rebuilt.map { ($0.entry.id, $0.clip) }, uniquingKeysWith: { first, _ in first })
            stamp = next
            return true
        }
    }

    // MARK: - Recent captures

    /// The text read in Lusko's recent screenshots, newest first. There are only a few, so they are read as the key lands.
    /// Held to today's sensitive-text filter, as the Organizer's history is.
    static func captureMatches(_ query: String, captures: [RecentCaptureEntry], filterSensitive: Bool) -> [Found] {
        guard searchesInside(query) else { return [] }
        let needle = Needle(query)
        let found = captures.filter { $0.kind == .screenshot }.prefix(captureLimit).compactMap { capture -> Found? in
            let text = LuskoImageText.kept(capture.imageText?.split(separator: "\n").map(String.init) ?? [],
                                           filterSensitive: filterSensitive)
            guard !text.isEmpty else { return nil }
            let whole = folded(text)
            guard needle.matches(whole) else { return nil }
            return Found(id: capture.id, date: capture.createdAt, phrase: needle.hasPhrase(whole),
                         snippet: snippet(text, needle: needle))
        }
        return Array(found.sorted { $0.phrase != $1.phrase ? $0.phrase : $0.date > $1.date }.prefix(Kind.screenshot.limit))
    }

    // MARK: - Clipboard Organizer

    struct StoreMatch: Equatable, Sendable {
        let row: LuskoClipRow
        /// The main history's id for the same item, when it still holds it.
        let upstreamID: String?
        let body: String?
        let filePaths: [String]
        let isName: Bool
        let phrase: Bool
        let snippet: String
    }

    /// The Organizer's own search, then each row's full text for the phrase check and the snippet. Runs on the store's queue.
    /// Text the history would refuse to keep today is left out.
    static func storeMatches(_ store: LuskoClipStore, query: String, filterSensitive: Bool,
                             cancelled: @escaping () -> Bool = { false }) -> [StoreMatch] {
        guard searchesInside(query), !cancelled(),
              let rows = try? store.search(query, limit: storeLimit, cancelled: cancelled) else { return [] }
        let needle = Needle(query)
        return rows.compactMap { row in
            guard !cancelled(), let item = store.item(id: row.id) else { return nil }
            if let body = item.body, !ClipboardHistoryCapturePolicy.keepsText(body, filterSensitive: filterSensitive) { return nil }
            // An image has no body; what was read in it is in the index, held to today's filter like a body.
            let read = item.row.kind == .image
                ? LuskoImageText.kept(store.imageText(id: row.id)?.split(separator: "\n").map(String.init) ?? [],
                                      filterSensitive: filterSensitive)
                : ""
            let text = item.body ?? (read.isEmpty
                ? item.filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: " ") : read)
            let isName = needle.matches(folded(item.row.preview))
            let whole = folded(text)
            return StoreMatch(row: item.row, upstreamID: item.upstreamID, body: item.body, filePaths: item.filePaths,
                              isName: isName, phrase: needle.hasPhrase(whole),
                              snippet: isName || text.isEmpty ? "" : snippet(text, needle: needle))
        }
    }

    // MARK: - Order

    /// Where the selection sits after the list is built again: the top for new text, else still on the row the person chose,
    /// wherever rows that arrived late have moved it.
    static func selection(_ ids: [String], keeping: String?, queryChanged: Bool) -> Int {
        guard !queryChanged, let keeping else { return 0 }
        return ids.firstIndex(of: keeping) ?? 0
    }

    struct Inside<Row> {
        let row: Row
        let id: String
        let kind: Kind
        let phrase: Bool
        let date: Date
    }

    /// Whole phrase first, then newest.
    static func ordered<Row>(_ inside: [Inside<Row>]) -> [Inside<Row>] {
        inside.sorted { $0.phrase != $1.phrase ? $0.phrase : $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    /// Name rows first, then up to five inside rows: whole phrase first, then newest. The list stays at twelve, an item appears
    /// once, and the row the person is on (`keeping`) is never pushed off by rows that arrive late.
    static func arrange<Row>(names: [Row], id: (Row) -> String, inside: [Inside<Row>], keeping: String? = nil) -> [Row] {
        var seen = Set(names.map(id))
        // A screenshot file already listed by its name is not listed again for the words in it.
        seen.formUnion(names.map(id).filter { $0.hasPrefix("file.") }.map { "capture." + $0 })
        let ordered = self.ordered(inside).filter { seen.insert($0.id).inserted }
        var used: [Kind: Int] = [:]
        var picked: [Inside<Row>] = []
        for candidate in ordered where picked.count < insideLimit && used[candidate.kind, default: 0] < candidate.kind.limit {
            used[candidate.kind, default: 0] += 1
            picked.append(candidate)
        }
        if let keeping, !picked.contains(where: { $0.id == keeping }), let held = ordered.first(where: { $0.id == keeping }) {
            if let last = picked.lastIndex(where: { $0.kind == held.kind }), used[held.kind, default: 0] >= held.kind.limit {
                picked[last] = held
            } else if picked.count >= insideLimit {
                picked[picked.count - 1] = held
            } else {
                picked.append(held)
            }
        }
        var shown = Array(names.prefix(listLimit - min(picked.count, insideReserved)))
        if let keeping, !shown.isEmpty, !shown.contains(where: { id($0) == keeping }),
           let held = names.prefix(listLimit).first(where: { id($0) == keeping }) {
            shown[shown.count - 1] = held
        }
        return shown + picked.prefix(listLimit - shown.count).map(\.row)
    }
}

/// One slow source of rows. A new query cancels the work for the old one, and an answer that arrives for an old one is
/// dropped. Main thread only; `work` runs on the queue it is given.
final class LuskoBarDeferredSearch<Value> {
    /// Called on the main thread when an answer for the current query is ready.
    var onResult: (() -> Void)?

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); defer { lock.unlock() }; value = true }
    }

    private let delay: TimeInterval
    private var key: String?
    private var answer: (key: String, value: Value)?
    private var pending: DispatchWorkItem?
    private var flag: Flag?

    init(delay: TimeInterval = LuskoBarInsideSearch.debounce) {
        self.delay = delay
    }

    var isAwaiting: Bool { key != nil && answer?.key != key }

    func value(for wanted: String) -> Value? {
        answer?.key == wanted ? answer?.value : nil
    }

    func schedule(_ wanted: String, on queue: DispatchQueue, work: @escaping (_ cancelled: @escaping () -> Bool) -> Value) {
        guard wanted != key else { return }
        cancel()
        key = wanted
        let flag = Flag()
        self.flag = flag
        let item = DispatchWorkItem { [weak self] in
            queue.async {
                guard !flag.isSet else { return }
                let value = work { flag.isSet }
                DispatchQueue.main.async {
                    // The flag is set the moment the text moves on, so nothing older gets through.
                    guard let self, !flag.isSet else { return }
                    self.answer = (wanted, value)
                    self.onResult?()
                }
            }
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Stops the work in hand. An answer already in is kept for the same query.
    func cancel() {
        pending?.cancel()
        pending = nil
        flag?.set()
        flag = nil
        if answer?.key != key { key = nil }
    }

    /// The bar opened or closed: nothing carries over.
    func reset() {
        cancel()
        key = nil
        answer = nil
    }
}
