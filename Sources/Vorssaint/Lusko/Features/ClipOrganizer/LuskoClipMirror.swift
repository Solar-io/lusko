// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §1, §2.1, §2.2). How the store follows upstream's list. TEST-LINKED.
//
//   * NEW ROWS come only from `capturedEntry`, which upstream sends after every privacy filter has passed. The store is never fed by a diff and
//     never filters on its own: a second filter here would hide a hole in the first one from the tests that prove it.
//   * EVERYTHING ELSE (an edit, a pin, a re-use, a removal) is learned by diffing upstream's `entries`, ONE diff per run-loop turn. `@Published`
//     fires before the value changes and `promote` removes an entry and reinserts the SAME id inside one call, so reading per event would turn
//     every repeated copy into a delete. The sink only marks the list dirty; the turn's single flush reads `entries` once.
//   * A removal that upstream's cap made is told apart from a removal the person made by line 3 (`LuskoClipBridge.noteTrim`). An id that
//     vanished with no such note is a delete, so a removal path upstream adds one day fails closed: the row leaves History.
//   * The sink does no store work. It hands a value to the store queue and returns.
//
// Rows are keyed by `upstream_id`, the entry's UUID.

import Combine
import Foundation
import SQLite3

/// One thing to carry out on the store queue.
enum LuskoClipChange {
    /// `capturedEntry` fired for this entry.
    case capture(ClipboardHistoryEntry)
    /// Same id, new text.
    case edited(ClipboardHistoryEntry)
    /// Same id, an image whose text has now been read.
    case imageText(id: UUID, text: String)
    case pinChanged(id: UUID, pinnedAt: Date?)
    case touched(id: UUID, at: Date)
    /// Upstream's cap dropped these from ITS list. The rows stay here.
    case leftUpstream([UUID])
    /// The person removed these from upstream's list. They leave History here too.
    case removed([UUID])
    /// A confirmed Clear.
    case clear(Date)
}

enum LuskoClipDiff {
    /// The changes between two snapshots of upstream's list. `trimmed` is what line 3 said the cap dropped.
    static func changes(old: [ClipboardHistoryEntry], new: [ClipboardHistoryEntry], trimmed: Set<UUID>) -> [LuskoClipChange] {
        var out: [LuskoClipChange] = []
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let gone = old.map(\.id).filter { after[$0] == nil }
        let capped = gone.filter { trimmed.contains($0) }
        let deleted = gone.filter { !trimmed.contains($0) }
        if !capped.isEmpty { out.append(.leftUpstream(capped)) }
        if !deleted.isEmpty { out.append(.removed(deleted)) }
        for entry in new {
            guard let was = before[entry.id] else { continue }
            if entry.kind == .text, entry.text != was.text { out.append(.edited(entry)) }
            if entry.kind == .image, entry.imageText != was.imageText, let text = entry.imageText, !text.isEmpty {
                out.append(.imageText(id: entry.id, text: text))
            }
            if entry.pinnedAt != was.pinnedAt { out.append(.pinChanged(id: entry.id, pinnedAt: entry.pinnedAt)) }
            if entry.copiedAt > was.copiedAt { out.append(.touched(id: entry.id, at: entry.copiedAt)) }
        }
        return out
    }
}

/// Main-thread owner of the diff state. The store work it queues runs on `queue`.
final class LuskoClipMirror {
    private let queue: DispatchQueue
    private let snapshot: () -> [ClipboardHistoryEntry]
    private let apply: ([LuskoClipChange]) -> Void
    private var lastSeen: [ClipboardHistoryEntry]
    private var trimmed = Set<UUID>()
    private var scheduled = false
    private var cancelled = false
    private var subscriptions = Set<AnyCancellable>()
    /// QR: runs on the main thread right AFTER the row job is queued, so a rich read can only follow a capture that passed every filter (§2.6).
    var afterCapture: ((ClipboardHistoryEntry) -> Void)?

    init(initial: [ClipboardHistoryEntry], queue: DispatchQueue, snapshot: @escaping () -> [ClipboardHistoryEntry], apply: @escaping ([LuskoClipChange]) -> Void) {
        self.lastSeen = initial
        self.queue = queue
        self.snapshot = snapshot
        self.apply = apply
    }

    /// Wires the two upstream subjects. Generic, so a test can hand it the generated fixture's publishers and exercise exactly this wiring.
    func subscribe<Entries: Publisher, Captured: Publisher>(entries: Entries, captured: Captured)
        where Entries.Output == [ClipboardHistoryEntry], Entries.Failure == Never, Captured.Output == ClipboardHistoryEntry, Captured.Failure == Never {
        entries.sink { [weak self] _ in self?.entriesWillChange() }.store(in: &subscriptions)
        captured.sink { [weak self] entry in self?.captured(entry) }.store(in: &subscriptions)
    }

    func cancel() {
        cancelled = true
        subscriptions.removeAll()
    }

    // MARK: Sinks (main thread; each returns at once)

    /// `@Published` fires BEFORE the change, so this only notes that a flush is due and lets the turn finish.
    func entriesWillChange() {
        guard !cancelled, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.flush() }
    }

    /// Line 3: these ids left upstream's list because of the cap.
    func noteTrim(_ ids: [UUID]) {
        trimmed.formUnion(ids)
    }

    func captured(_ entry: ClipboardHistoryEntry) {
        guard !cancelled else { return }
        submit([.capture(entry)])
        afterCapture?(entry)
    }

    /// Reads upstream's list ONCE and queues what changed since the last flush.
    func flush(using list: [ClipboardHistoryEntry]? = nil) {
        scheduled = false
        guard !cancelled else { return }
        let new = list ?? snapshot()
        let changes = LuskoClipDiff.changes(old: lastSeen, new: new, trimmed: trimmed)
        lastSeen = new
        trimmed.removeAll()
        if !changes.isEmpty { submit(changes) }
    }

    func submit(_ changes: [LuskoClipChange]) {
        queue.async { [apply] in apply(changes) }
    }
}

// MARK: - Turning an entry into a row

enum LuskoClipIngest {
    /// The store's row for an upstream entry, or nil when it cannot be made (an image whose file is gone). Classification is Q3's.
    ///
    /// An image is linked into `images/<sha256>.png` here, BEFORE any SQL, so a row can never point at a file that was not kept. The link costs no
    /// space, and upstream's sweep removes only its own name (§5).
    static func newItem(_ entry: ClipboardHistoryEntry, origin: LuskoClipOrigin, store: LuskoClipStore, upstreamImages: URL?) -> LuskoClipNewItem? {
        let result = LuskoClipClassifier.classify(LuskoClipClassifyInput(kind: entry.kind, text: entry.text, filePaths: entry.filePaths), rules: LuskoClipLinkPaste.currentRules())
        var item = LuskoClipNewItem(origin: origin, kind: .text, column: result.column.rawValue, classifierVersion: LuskoClipClassifier.version, contentHash: "",
                                    body: nil, preview: "", cleanURL: result.cleanURL, sourceBundleID: entry.sourceBundleID, copiedAt: entry.copiedAt,
                                    pinnedAt: entry.pinnedAt, upstreamID: entry.id.uuidString, inUpstream: true)
        switch entry.kind {
        case .text:
            item.kind = .text
            item.body = entry.text
            item.contentHash = LuskoClipStore.contentHash(text: entry.text)
            item.preview = previewText(entry.text)
            if result.column == .color, let color = LuskoClipColorParser.swatch(entry.text) {
                item.colorRGBA = String(format: "%.4f,%.4f,%.4f,%.4f", locale: Locale(identifier: "en_US_POSIX"), color.red, color.green, color.blue, color.alpha)
            }
        case .files:
            item.kind = .files
            item.filePaths = entry.filePaths
            item.contentHash = LuskoClipStore.contentHash(paths: entry.filePaths)
            item.preview = entry.filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        case .image:
            guard let name = entry.imageFile, LuskoClipStore.isSafeImageName(name), let directory = upstreamImages,
                  let kept = keepImage(named: name, in: directory, store: store) else { return nil }
            item.kind = .image
            item.imageName = kept.name
            item.contentHash = kept.hash
            item.imageWidth = entry.imageWidth
            item.imageHeight = entry.imageHeight
            item.imageText = entry.imageText
            item.preview = entry.imageWidth.flatMap { width in entry.imageHeight.map { "Image \(width) x \($0)" } } ?? "Image"
        }
        return item
    }

    static func previewText(_ text: String) -> String {
        let flat = text.prefix(400).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return String(flat.prefix(LuskoClipSchema.previewCharacters))
    }

    /// Hard-links upstream's PNG as `images/<sha256>.png`, falling back to a copy. nil when the source is missing or unreadable.
    private static func keepImage(named name: String, in directory: URL, store: LuskoClipStore) -> (name: String, hash: String)? {
        let source = directory.appendingPathComponent(name)
        var info = stat()
        guard lstat(source.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, let data = try? Data(contentsOf: source) else { return nil }
        let hash = LuskoClipStore.contentHash(bytes: data)
        let kept = hash + ".png"
        guard let target = store.imageURL(kept) else { return nil }
        if lstat(target.path, &info) == 0 { return (kept, hash) }
        if link(source.path, target.path) == 0 { return (kept, hash) }
        return (try? store.storeImage(pngData: data)).map { ($0.name, $0.hash) }
    }
}

// MARK: - The store's verbs for following upstream

extension LuskoClipStore {
    /// An edit: the same entry with new text. The row keeps its identity (its collections, pin and history), takes the new body, preview, column and
    /// index entry, and LOSES its formatting, because that belonged to the old text (Q58).
    func replaceBody(upstreamID: String, with item: LuskoClipNewItem) throws {
        lock.lock(); defer { lock.unlock() }
        guard let rowID = itemID(upstreamID: upstreamID), let body = item.body else { return }
        if body.count > LuskoClipSchema.maxBodyCharacters { throw LuskoClipError.tooLarge }
        let clash = try text("SELECT id FROM items WHERE kind = ? AND content_hash = ? AND id != ?", [.text(item.kind.rawValue), .text(item.contentHash), .text(rowID)])
        if clash != nil {
            // The edited text now equals a row that already exists: this one leaves History, and the existing row takes over the upstream id.
            try deleteFromHistory([rowID])
            try upsert(item)
            return
        }
        // The old words leave the saved copies.
        if try text("SELECT content_hash FROM items WHERE id = ?", [.text(rowID)]) != item.contentHash {
            LuskoRecovery.forget(.init(rowIDs: [rowID]), paths: recoveryPaths)
            LuskoBackupScrub.record(.init(ids: [upstreamID], texts: try bodies([rowID]), collections: true), paths: recoveryPaths)
        }
        try transaction {
            guard let rowid = try scalar("SELECT rowid_alias FROM items WHERE id = ?", [.text(rowID)]) else { return }
            try run("""
                UPDATE items SET body = ?, preview = ?, content_hash = ?, column_auto = ?, classifier_version = ?, clean_url = ?, color_rgba = ?, has_rich = 0,
                  excerpt = ?
                WHERE id = ?
                """, [.text(body), .text(String(item.preview.prefix(LuskoClipSchema.previewCharacters))), .text(item.contentHash), .text(item.column),
                      .int(Int64(item.classifierVersion)), item.cleanURL.map { .text($0) } ?? .null, item.colorRGBA.map { .text($0) } ?? .null,
                      LuskoClipExcerpt.make(kind: item.kind, body: body).map { .text($0) } ?? .null, .text(rowID)])
            try run("DELETE FROM item_rich WHERE item_id = ?", [.text(rowID)])
            try run("DELETE FROM items_fts WHERE rowid = ?", [.int(rowid)])
            let indexed = LuskoClipSearch.indexText(kind: item.kind, body: body, filePaths: [], imageWidth: nil, imageHeight: nil)
            try run("INSERT INTO items_fts(rowid, body) VALUES(?,?)", [.int(rowid), .text(indexed)])
        }
    }

    /// Upstream's cap dropped these: the rows stay, and are no longer upstream's.
    func markLeftUpstream(_ upstreamIDs: [String]) throws {
        lock.lock(); defer { lock.unlock() }
        try transaction {
            for chunk in Self.chunks(upstreamIDs) {
                try run("UPDATE items SET in_upstream = 0 WHERE upstream_id IN (\(Self.marks(chunk.count)))", chunk.map { .text($0) })
            }
        }
    }

    func touch(upstreamID: String, at date: Date) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET last_copied_at = max(last_copied_at, ?) WHERE upstream_id = ?", [.real(date.timeIntervalSince1970), .text(upstreamID)])
    }

    func setPinned(upstreamID: String, at date: Date?) throws {
        lock.lock(); defer { lock.unlock() }
        guard let id = itemID(upstreamID: upstreamID) else { return }
        try setPinned(id, at: date)
    }

    /// The rows upstream's list is supposed to hold, for the reconcile rule of §2.5.
    func upstreamRows() throws -> [(id: String, upstreamID: String, lastCopiedAt: Double)] {
        lock.lock(); defer { lock.unlock() }
        var out: [(String, String, Double)] = []
        try query("SELECT id, upstream_id, last_copied_at FROM items WHERE in_upstream = 1 AND in_history = 1 AND upstream_id IS NOT NULL", [], deadline: nil) {
            out.append((Self.text($0, 0) ?? "", Self.text($0, 1) ?? "", sqlite3_column_double($0, 2)))
            return true
        }
        return out
    }

    func setNotUpstream(_ ids: [String]) throws {
        lock.lock(); defer { lock.unlock() }
        try transaction {
            for chunk in Self.chunks(ids) {
                try run("UPDATE items SET in_upstream = 0 WHERE id IN (\(Self.marks(chunk.count)))", chunk.map { .text($0) })
            }
        }
    }
}

// MARK: - Carrying changes out (store queue)

struct LuskoClipApplier {
    let store: LuskoClipStore
    let upstreamImages: URL?
    /// Called for a change the store could not make (disk full, a write error). Counts only: upstream is unaffected and the next reconcile picks
    /// up what was missed (§4.2).
    var failed: (Error) -> Void = { _ in }

    func apply(_ changes: [LuskoClipChange]) {
        for change in changes {
            do { try apply(change) } catch { failed(error) }
        }
    }

    private func apply(_ change: LuskoClipChange) throws {
        switch change {
        case .capture(let entry):
            // No filter here, on purpose: `capturedEntry` is already the filtered stream.
            guard let item = LuskoClipIngest.newItem(entry, origin: .capture, store: store, upstreamImages: upstreamImages) else { return }
            try store.upsert(item)
        case .edited(let entry):
            guard let item = LuskoClipIngest.newItem(entry, origin: .capture, store: store, upstreamImages: upstreamImages) else { return }
            try store.replaceBody(upstreamID: entry.id.uuidString, with: item)
        case .imageText(let id, let text):
            try store.setImageText(upstreamID: id.uuidString, text: text)
        case .pinChanged(let id, let pinnedAt):
            try store.setPinned(upstreamID: id.uuidString, at: pinnedAt)
        case .touched(let id, let date):
            try store.touch(upstreamID: id.uuidString, at: date)
        case .leftUpstream(let ids):
            try store.markLeftUpstream(ids.map(\.uuidString))
        case .removed(let ids):
            let rows = ids.compactMap { store.itemID(upstreamID: $0.uuidString) }
            if !rows.isEmpty { try store.deleteFromHistory(rows) }
        case .clear(let cutoff):
            try store.clear(throughCopiedAt: cutoff)
        }
    }
}
