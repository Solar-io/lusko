// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §3). The plain values the store takes and returns. Foundation only, TEST-LINKED.
//
// The column and the classifier version are a plain String and Int here, exactly as the schema holds them: the classifier (a later
// package) owns the set of columns, and the store never decides what a clip IS, only where it was filed.

import Foundation

enum LuskoClipKind: String, Equatable, Sendable { case text, image, files }

/// Where a row came from. `capture` and `import` are upstream entries; `snippet` is typed in; `added` is dropped or picked by the person.
enum LuskoClipOrigin: String, Equatable, Sendable { case capture, `import`, snippet, added }

enum LuskoClipError: Error, Equatable {
    case cannotOpen(String)
    case refused(String)
    /// `user_version` is newer than this build understands. The file is left exactly as it was.
    case newerSchema(found: Int, supported: Int)
    case sql(String)
    case timedOut
    case tooLarge
    case unsupportedSQLite(String)
    /// The version 2 upgrade did not run, and the file is exactly as it was (R2, §3.6). The reason is a few words, never a row's content.
    case upgradeFailed(String)
}

/// What the store is given to keep. It is built from an upstream `ClipboardHistoryEntry`, a typed snippet or an added item, and from nothing
/// else: the store never reads a pasteboard (§1.2).
struct LuskoClipNewItem: Equatable, Sendable {
    var origin: LuskoClipOrigin
    var kind: LuskoClipKind
    var column: String
    var classifierVersion: Int
    var contentHash: String
    var body: String?
    var preview: String
    var filePaths: [String] = []
    var imageName: String?
    var imageWidth: Int?
    var imageHeight: Int?
    var colorRGBA: String?
    var cleanURL: String?
    var sourceBundleID: String?
    /// The text read in an image (LuskoImageText). Kept in the search index only.
    var imageText: String?
    var copiedAt: Date
    var pinnedAt: Date?
    var upstreamID: String?
    var inUpstream = false
    /// false: the row lives only through a collection (a snippet, or a drop on a collection).
    var inHistory = true
}

/// A row of a list or a search: never the full text, at most a 160-character preview (§9.3).
struct LuskoClipRow: Equatable, Sendable {
    var id: String
    var kind: LuskoClipKind
    var column: String
    var preview: String
    var imageName: String?
    var imageWidth: Int?
    var imageHeight: Int?
    var sourceBundleID: String?
    var lastCopiedAt: Date
    var pinnedAt: Date?
    var inHistory: Bool
    var inUpstream: Bool
    var hasRich: Bool
    var copyCount: Int
    var cleanURL: String?
    var colorRGBA: String?
    /// Up to three head and two tail lines of a text row (`LuskoClipExcerpt`), never the body. nil for images and files.
    var excerpt: String?
    /// What the person typed on a pin, gone with the pin (§3.6).
    var pinLabel: String?
    /// A `LuskoClipCodeLanguages` id: the stored guess, or this read's guess for a row stored before R11. Code rows only.
    var codeLanguage: String?
    /// Per line of the excerpt, the syntax runs of a Code row (R11), made on the store queue as the row is read. nil for any other row.
    var codeTokens: [[LuskoClipCodeToken]]?
}

/// A whole row, for one selected item.
struct LuskoClipItem: Equatable, Sendable {
    var row: LuskoClipRow
    var origin: LuskoClipOrigin
    var contentHash: String
    var body: String?
    var filePaths: [String]
    var upstreamID: String?
    var columnAuto: String
    var columnUser: String?
    var classifierVersion: Int
    var firstCopiedAt: Date
    var lastPastedAt: Date?
    var aiNever: Bool
}

/// The keyset position of a page: the last row seen, never an offset.
struct LuskoClipCursor: Equatable, Sendable {
    var lastCopiedAt: Double
    var id: String
    /// Whether the last row seen was pinned. History lists its pinned rows first (§7.1), so the position is only meaningful with it.
    var pinned = false

    init(lastCopiedAt: Double, id: String, pinned: Bool = false) {
        self.lastCopiedAt = lastCopiedAt
        self.id = id
        self.pinned = pinned
    }

    init(row: LuskoClipRow) {
        self.init(lastCopiedAt: row.lastCopiedAt.timeIntervalSince1970, id: row.id, pinned: row.pinnedAt != nil)
    }
}

/// A search answered for every list at once (R2): History's own best rows, and each named column's.
struct LuskoClipGroupedSearch: Equatable, Sendable {
    var history: [LuskoClipRow] = []
    var columns: [String: [LuskoClipRow]] = [:]
}

struct LuskoClipUpsert: Equatable, Sendable {
    var id: String
    var inserted: Bool
}

struct LuskoClipCollection: Equatable, Sendable {
    var id: String
    var name: String
    var sortKey: Double
    var aiHint: String?
    var aiExcluded: Bool
    var itemCount: Int
}

struct LuskoClipMembership: Equatable, Sendable {
    var id: String
    var collectionID: String
    var itemID: String
    var title: String?
    var sortKey: Double
    var addedBy: String
    var confirmed: Bool
}

/// What a clear, a retention pass or a bulk delete did, as counts only.
struct LuskoClipRemoval: Equatable, Sendable {
    var deleted = 0
    /// Rows that left History but stay because a collection holds them.
    var keptInCollections = 0
    var richDropped = 0
}
