// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §2.5, §5). Reconcile: the first import and every later start are the same code path. It
// reads upstream's ALREADY-DECODED `entries` (so upstream's tolerant decoder, legacy migration, ordering and trim have all applied) and never
// the JSON, never writes a source file, and never reads a pasteboard. TEST-LINKED.
//
// Also here: reseating an image upstream no longer holds, for a paste (§11), because it is the same hard-link move in the other direction.

import Foundation
import SQLite3

enum LuskoClipImport {
    /// Today's capture preferences, the rule upstream itself applies to a restored entry: the sensitive-text filter when it is on, and the ignored
    /// apps list.
    struct Filters: Equatable {
        var skipSensitive: Bool
        var ignoredApps: Set<String>
        /// The person's "never learn from" apps, lower-cased. Password managers are refused whatever this holds.
        var neverLearn: Set<String> = []

        static func current(_ defaults: UserDefaults = .standard) -> Filters {
            Filters(skipSensitive: defaults.bool(forKey: DefaultsKey.clipboardHistoryFilterSensitiveText),
                    ignoredApps: Set(Defaults.sanitizedBundleIdentifierList(defaults.stringArray(forKey: DefaultsKey.clipboardHistoryIgnoredApps) ?? [])),
                    neverLearn: Set(LuskoNeverLearn.apps(in: defaults).map { $0.lowercased() }))
        }

        func skips(_ entry: ClipboardHistoryEntry) -> Bool {
            if entry.kind == .text, skipSensitive, ClipboardHistorySensitiveText.looksSensitive(entry.text) { return true }
            if let source = entry.sourceBundleID,
               ignoredApps.contains(source) || neverLearn.contains(source.lowercased()) || LuskoNeverLearn.isPasswordManager(source) { return true }
            return false
        }
    }

    /// Counts only.
    struct Report: Equatable {
        var inserted = 0
        var updated = 0
        /// Left out by today's filters; they stay in upstream's JSON, untouched.
        var filtered = 0
        var missingImage = 0
        var failed = 0
        /// The first reason an entry could not be stored, for the problem record.
        var firstFailure: String?
        var removedFromHistory = 0
        /// Rows upstream no longer lists that stay because they may have been a cap trim.
        var keptAmbiguous = 0
        var pendingClearApplied = false
        /// Why a stored Clear could not be carried out (a SQLite message, never a row's content). The Clear then stays pending.
        var pendingClearError: String?
    }

    static let batch = 500

    @discardableResult
    static func reconcile(store: LuskoClipStore, entries: [ClipboardHistoryEntry], upstreamImages: URL?, filters: Filters, pendingClear: Date? = nil) throws -> Report {
        var report = Report()
        // 1. A Clear pressed while this feature was away.
        // A Clear that fails is reported and kept pending; the import goes on, because one does not depend on the other.
        if let pendingClear {
            do {
                try store.clear(throughCopiedAt: pendingClear)
                report.pendingClearApplied = true
            } catch {
                report.pendingClearError = LuskoClipProblem.describe(error)
            }
        }
        // 2. and 3. Every entry, in transactions of 500.
        for chunk in LuskoClipStore.chunks(entries, size: batch) {
            try store.transaction {
                for entry in chunk { reconcile(entry, store: store, upstreamImages: upstreamImages, filters: filters, report: &report) }
            }
        }
        // 5. The removal rule. An empty list is never read as "everything was deleted": the JSON may simply have been unreadable.
        if !entries.isEmpty {
            try removeVanished(store: store, entries: entries, report: &report)
        }
        return report
    }

    private static func reconcile(_ entry: ClipboardHistoryEntry, store: LuskoClipStore, upstreamImages: URL?, filters: Filters, report: inout Report) {
        do {
            let upstreamID = entry.id.uuidString
            if let rowID = store.itemID(upstreamID: upstreamID) {
                let stored = try store.text("SELECT content_hash FROM items WHERE id = ?", [.text(rowID)])
                if entry.kind == .text, let stored, stored != LuskoClipStore.contentHash(text: entry.text) {
                    // Edited while the feature was away.
                    if let item = LuskoClipIngest.newItem(entry, origin: .import, store: store, upstreamImages: upstreamImages) {
                        try store.replaceBody(upstreamID: upstreamID, with: item)
                    }
                }
                if let read = entry.imageText, !read.isEmpty { try store.setImageText(upstreamID: upstreamID, text: read) }
                try store.adopt(rowID: rowID, entry: entry)
                report.updated += 1
                return
            }
            if filters.skips(entry) {
                report.filtered += 1
                return
            }
            guard let item = LuskoClipIngest.newItem(entry, origin: .import, store: store, upstreamImages: upstreamImages) else {
                report.missingImage += 1
                return
            }
            if try store.upsert(item).inserted { report.inserted += 1 } else { report.updated += 1 }
        } catch {
            report.failed += 1
            if report.firstFailure == nil { report.firstFailure = LuskoClipProblem.describe(error) }
        }
    }

    /// §2.5: a row upstream no longer lists, and which is NEWER than the oldest surviving unpinned entry, cannot have been a cap trim (the cap
    /// drops the oldest first), so the person deleted it. An older one is ambiguous and stays until retention or a clear.
    private static func removeVanished(store: LuskoClipStore, entries: [ClipboardHistoryEntry], report: inout Report) throws {
        let listed = Set(entries.map { $0.id.uuidString })
        let oldestUnpinned = entries.filter { !$0.isPinned }.map { $0.copiedAt.timeIntervalSince1970 }.min()
        var delete: [String] = []
        var ambiguous: [String] = []
        for row in try store.upstreamRows() where !listed.contains(row.upstreamID) {
            if let oldestUnpinned, row.lastCopiedAt > oldestUnpinned { delete.append(row.id) } else { ambiguous.append(row.id) }
        }
        if !delete.isEmpty {
            let removal = try store.deleteFromHistory(delete)
            report.removedFromHistory = removal.deleted + removal.keptInCollections
        }
        if !ambiguous.isEmpty {
            try store.setNotUpstream(ambiguous)
            report.keptAmbiguous = ambiguous.count
        }
    }
}

extension LuskoClipStore {
    /// A row upstream still lists: take the newer time, mirror the pin, and mark it upstream's again.
    func adopt(rowID: String, entry: ClipboardHistoryEntry) throws {
        lock.lock(); defer { lock.unlock() }
        try run("""
            UPDATE items SET pin_sort = CASE WHEN ?2 IS NULL THEN NULL ELSE COALESCE(pin_sort, -max(last_copied_at, ?1)) END,
              pin_label = CASE WHEN ?2 IS NULL THEN NULL ELSE pin_label END,
              last_copied_at = max(last_copied_at, ?1), pinned_at = ?2, in_upstream = 1, in_history = 1 WHERE id = ?3
            """, [.real(entry.copiedAt.timeIntervalSince1970), entry.pinnedAt.map { .real($0.timeIntervalSince1970) } ?? .null, .text(rowID)])
    }
}

/// The entry handed to upstream's paste methods for a row (§11).
enum LuskoClipReseat {
    /// nil when there is nothing to paste: an image whose file is gone, or files and text with no content.
    ///
    /// An image upstream has forgotten is linked into ITS folder under a fresh name, so upstream's `plannedWrite` finds it. That read is
    /// synchronous inside `copyQuickEntry`, which is the one thing this leans on (Q46); the extra name is removed by `release` straight after the copy.
    /// It must not wait for upstream's next sweep: the name is a hard link to the store's bytes, so a Clear that removed the store's name would leave the
    /// image in upstream's folder until some unrelated save swept it.
    ///
    /// `text` replaces a text row's stored body for this paste only (a link with its trackers stripped, `LuskoClipLinkPaste`); the store is not touched.
    /// Removes the extra names `entry(for:)` linked into upstream's folder: image entries whose id upstream's list does not hold. Called on the main thread
    /// right after the copy call, which has read the bytes by then. An entry upstream does hold is never touched.
    static func release(_ entries: [ClipboardHistoryEntry], upstreamEntries: [ClipboardHistoryEntry], upstreamImages: URL?) {
        guard let directory = upstreamImages else { return }
        let held = Set(upstreamEntries.map(\.id))
        for entry in entries where entry.kind == .image && !held.contains(entry.id) {
            guard let name = entry.imageFile, LuskoClipStore.isSafeImageName(name) else { continue }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    static func entry(for item: LuskoClipItem, store: LuskoClipStore, upstreamEntries: [ClipboardHistoryEntry], upstreamImages: URL?, text replacement: String? = nil) -> ClipboardHistoryEntry? {
        let id = item.upstreamID.flatMap { UUID(uuidString: $0) } ?? UUID()
        switch item.row.kind {
        case .text:
            guard let text = replacement ?? item.body ?? (item.row.preview.isEmpty ? nil : item.row.preview) else { return nil }
            return ClipboardHistoryEntry(id: id, text: text, copiedAt: Date())
        case .files:
            guard !item.filePaths.isEmpty else { return nil }
            return ClipboardHistoryEntry(id: id, text: "", copiedAt: Date(), kind: .files, filePaths: item.filePaths)
        case .image:
            guard let name = item.row.imageName, let source = store.imageURL(name), let directory = upstreamImages else { return nil }
            if let live = upstreamEntries.first(where: { $0.id == id }), let file = live.imageFile, LuskoClipStore.isSafeImageName(file),
               FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path) {
                return live
            }
            var info = stat()
            guard lstat(source.path, &info) == 0 else { return nil }
            guard (try? LuskoOrganizerSecureFile.makePrivateDirectory(directory)) != nil else { return nil }
            let fresh = UUID().uuidString + ".png"
            let target = directory.appendingPathComponent(fresh)
            if link(source.path, target.path) != 0 {
                guard let data = try? Data(contentsOf: source), (try? LuskoOrganizerSecureFile.write(data, to: target)) != nil else { return nil }
            }
            return ClipboardHistoryEntry(id: UUID(), text: "", copiedAt: Date(), kind: .image, imageFile: fresh, imageHash: item.contentHash,
                                         imageWidth: item.row.imageWidth, imageHeight: item.row.imageHeight)
        }
    }
}
