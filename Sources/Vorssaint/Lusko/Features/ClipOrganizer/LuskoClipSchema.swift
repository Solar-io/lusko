// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q1 (docs/lusko/WPQ-CLIPBOARD.md §3.2). The DDL and the schema version. Foundation only, TEST-LINKED.
//
// Version 2 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.6) adds four columns and swaps one index. A NEW file is created straight at version 2 from `ddl`;
// a version 1 file reaches the same shape by `upgradeFromV1`, in one transaction, after `LuskoClipStore` has made its private backup (§4.2). The
// two must give the same schema, and `ClipStore.upgradedSchemaEqualsFresh` holds them to it.

import Foundation

enum LuskoClipSchema {
    static let version: Int32 = 2

    /// The text sizes the store promises (§3.2, §9.2).
    static let previewCharacters = 160
    static let indexedBytes = 32 * 1_024
    static let maxBodyCharacters = 1_000_000
    /// A pin's typed label (§3.6), short by design.
    static let maxPinLabelCharacters = 100
    /// The upgrade backup is a full copy of every row, so it is not kept longer than this (S15), and goes sooner on any removal.
    static let backupMaxAge: TimeInterval = 7 * 24 * 60 * 60

    /// The two version 2 indexes, written once so a new file and an upgraded one cannot differ. `items_list` serves one column's unpinned run in
    /// order (`COALESCE` is what every real query filters on, which the version 1 `items_column` could not serve), `items_pins` serves the pins.
    static let listIndex = "CREATE INDEX items_list ON items(in_history, COALESCE(column_user, column_auto), last_copied_at DESC, id) WHERE pinned_at IS NULL;"
    static let pinsIndex = "CREATE INDEX items_pins ON items(in_history, pin_sort, id) WHERE pinned_at IS NOT NULL;"

    /// Version 1 to version 2, the statements that need no code. `UPDATE ... pin_sort` keeps today's visible pin order, which is
    /// `last_copied_at DESC, id` (§1.2, G38). The excerpt backfill is code (`LuskoClipExcerpt`) and runs between this and `upgradeIndexes`.
    static let upgradeColumns = [
        "ALTER TABLE items ADD COLUMN excerpt TEXT",
        "ALTER TABLE items ADD COLUMN pin_label TEXT",
        "ALTER TABLE items ADD COLUMN pin_sort REAL",
        "ALTER TABLE items ADD COLUMN code_language TEXT",
    ]
    static let upgradePinOrder = "UPDATE items SET pin_sort = -last_copied_at WHERE pinned_at IS NOT NULL"
    static let upgradeIndexes = ["DROP INDEX items_column", listIndex, pinsIndex]

    /// Created in one transaction, with `PRAGMA user_version` last so a half-made file is never taken for a finished one.
    static let ddl = """
    CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);

    CREATE TABLE items(
      rowid_alias INTEGER PRIMARY KEY,
      id TEXT NOT NULL UNIQUE,
      upstream_id TEXT,
      in_upstream INTEGER NOT NULL DEFAULT 0,
      in_history INTEGER NOT NULL DEFAULT 1,
      origin TEXT NOT NULL,
      kind TEXT NOT NULL,
      column_auto TEXT NOT NULL,
      column_user TEXT,
      classifier_version INTEGER NOT NULL,
      content_hash TEXT NOT NULL,
      body TEXT,
      preview TEXT NOT NULL,
      file_paths TEXT,
      image_name TEXT,
      image_width INTEGER, image_height INTEGER,
      color_rgba TEXT, clean_url TEXT,
      source_bundle_id TEXT,
      first_copied_at REAL NOT NULL, last_copied_at REAL NOT NULL, last_pasted_at REAL,
      copy_count INTEGER NOT NULL DEFAULT 1,
      pinned_at REAL,
      has_rich INTEGER NOT NULL DEFAULT 0,
      ai_never INTEGER NOT NULL DEFAULT 0,
      excerpt TEXT,
      pin_label TEXT,
      pin_sort REAL,
      code_language TEXT,
      UNIQUE(kind, content_hash)
    );
    CREATE INDEX items_history ON items(in_history, last_copied_at DESC, id);
    \(listIndex)
    \(pinsIndex)
    CREATE INDEX items_upstream ON items(upstream_id);

    CREATE VIRTUAL TABLE items_fts USING fts5(body, tokenize = 'trigram');

    CREATE TABLE item_rich(
      item_id TEXT PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
      rtf BLOB, html BLOB,
      bytes INTEGER NOT NULL,
      content_hash TEXT NOT NULL,
      captured_at REAL NOT NULL,
      CHECK (rtf IS NOT NULL OR html IS NOT NULL)
    );
    CREATE INDEX item_rich_age ON item_rich(captured_at);

    CREATE TABLE collections(
      id TEXT PRIMARY KEY, name TEXT NOT NULL, sort_key REAL NOT NULL,
      ai_hint TEXT, ai_excluded INTEGER NOT NULL DEFAULT 0,
      created_at REAL NOT NULL, updated_at REAL NOT NULL, deleted_at REAL
    );
    CREATE TABLE collection_items(
      id TEXT PRIMARY KEY, collection_id TEXT NOT NULL REFERENCES collections(id),
      item_id TEXT NOT NULL REFERENCES items(id),
      title TEXT,
      sort_key REAL NOT NULL,
      added_by TEXT NOT NULL,
      confirmed INTEGER NOT NULL,
      created_at REAL NOT NULL, updated_at REAL NOT NULL, deleted_at REAL
    );
    CREATE UNIQUE INDEX collection_items_live ON collection_items(collection_id, item_id) WHERE deleted_at IS NULL;

    CREATE TABLE ai_proposals(
      id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES items(id),
      collection_id TEXT, new_name TEXT, confidence REAL NOT NULL, reason TEXT,
      model TEXT NOT NULL, created_at REAL NOT NULL, status TEXT NOT NULL
    );
    """

    /// The FTS5 configuration row that makes a delete overwrite the text it removes. It is a setting stored in the file, so the store
    /// turns it off for a bulk delete and must put it back (§9.1).
    static let ftsSecureDeleteOn = "INSERT INTO items_fts(items_fts, rank) VALUES('secure-delete', 1)"
    static let ftsSecureDeleteOff = "INSERT INTO items_fts(items_fts, rank) VALUES('secure-delete', 0)"
}
