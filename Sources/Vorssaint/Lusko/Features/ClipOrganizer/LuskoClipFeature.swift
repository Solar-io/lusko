// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q2 (docs/lusko/WPQ-CLIPBOARD.md §1.1, §3.1, §12). The descriptor, the preference keys, the paths, the read-only status
// that `--config-validate` prints, and the pure decision of which conditions are missing. TEST-LINKED (build.sh's `Features/*/*.swift`): names
// only what the test binary links. The `sync()` witness lives in `Live/LuskoClipService.swift` and the pages in `Surface/`, both app-only.
//
// It ships UNINSTALLED: it keeps a new database of clipboard contents, so it should be chosen, as Filer's descriptor argues.

import Foundation
import SQLite3

enum LuskoClipFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "clipboardOrganizer",
        group: .clipboardFiles,
        symbolName: "list.bullet.clipboard",
        title: LuskoClipStrings.title,
        summary: LuskoClipStrings.summary,
        // Follows upstream's capture switch, so the hub's first-install rule and the permission listing follow capture.
        enabledKeys: [DefaultsKey.clipboardHistoryEnabled],
        // Paste.
        permissions: [.accessibility],
        // Subscriptions and one hourly tick; nothing polls.
        energy: .idle,
        availableByDefault: false,
        // MUST equal the feature id (see LuskoCameraMicFeature).
        settingsPageID: "clipboardOrganizer",
        panelSectionID: "clipboardOrganizer",
        isInstanced: false)
}

enum LuskoClipDefaults {
    /// "Clipboard shortcut opens Organizer". Off means upstream's own window opens, whatever else is true.
    static let opensWithShortcutKey = "mixer.clip.opensWithShortcut"
    /// How many History rows the store keeps, independent of upstream's own limit (§12.3).
    static let historyLimitKey = "mixer.clip.historyLimit"
    static let maxImageBytesKey = "mixer.clip.maxImageBytes"
    /// "Keep formatting": read the RTF and HTML of a copy so Return pastes it formatted (§3.5). On by default.
    static let keepRichTextKey = "mixer.clip.keepRichText"
    /// "Strip link trackers on paste" (R1, S14). On by default: a link row shows and pastes the cleaned address, and Option-Return sends the original.
    static let cleanLinksKey = "mixer.clip.cleanLinks"
    /// The most stored formatting the database keeps, oldest dropped first (§6.1, §14). The row stays; only its RTF and HTML go.
    static let maxRichBytesKey = "mixer.clip.maxRichBytes"
    /// A Clear pressed while the feature was uninstalled or still opening, as seconds since 1970. Applied before anything else on the next open.
    static let pendingClearBeforeKey = "mixer.clip.pendingClearBefore"

    /// The pin glyph: the panel stays open after a paste.
    static let keepOpenKey = "mixer.clip.keepOpen"
    /// Not in Settings: a measuring hook for how long a pinned paste steps the panel aside (see `LuskoClipPanelController.pasteGap`).
    static let pasteGapKey = "mixer.clip.pasteGap"

    /// Every preference the Organizer writes, so whatever resets or removes them has one list (R9: the panel's own keys were missing, and a test now holds the whole set).
    static let allKeys = [opensWithShortcutKey, historyLimitKey, maxImageBytesKey, keepRichTextKey, maxRichBytesKey, cleanLinksKey, pendingClearBeforeKey, keepOpenKey, pasteGapKey,
                          LuskoClipColorFormats.key, LuskoClipPanelFrames.key, LuskoClipBrowserModel.historyHiddenKey, LuskoClipBrowserModel.viewModesKey, LuskoClipBrowserModel.pinsOpenKey]
        + LuskoClipAppearance.allKeys + LuskoClipCodeOptions.allKeys + LuskoClipActivation.allKeys
    static let defaultHistoryLimit = 10_000
    static let historyLimits = [1_000, 5_000, 10_000, 50_000]
    /// The sizes the Settings picker offers, in bytes: 64 MB, 128 MB, 512 MB (the default), 2 GB.
    static let richBudgets: [Int64] = [64, 128, 512, 2_048].map { Int64($0) * 1_024 * 1_024 }
    /// The sizes the image budget offers: 512 MB, 1 GB, 2 GB (the default), 4 GB.
    static let imageBudgets: [Int64] = [512, 1_024, 2_048, 4_096].map { Int64($0) * 1_024 * 1_024 }

    static var registered: [String: Any] {
        [opensWithShortcutKey: true, historyLimitKey: defaultHistoryLimit, maxImageBytesKey: Int(LuskoClipRetention.defaultMaxImageBytes), keepRichTextKey: true,
         cleanLinksKey: true, maxRichBytesKey: Int(LuskoClipRetention.defaultMaxRichBytes)]
    }

    static func opensWithShortcut(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: opensWithShortcutKey) as? Bool) ?? true
    }

    static func keepRichText(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: keepRichTextKey) as? Bool) ?? true
    }

    static func cleanLinks(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: cleanLinksKey) as? Bool) ?? true
    }

    static func historyLimit(_ defaults: UserDefaults = .standard) -> Int {
        let saved = defaults.integer(forKey: historyLimitKey)
        return saved > 0 ? saved : defaultHistoryLimit
    }

    /// A saved value of zero or less is a damaged one and reads as the default, as the history limit does.
    static func maxRichBytes(_ defaults: UserDefaults = .standard) -> Int64 {
        let saved = (defaults.object(forKey: maxRichBytesKey) as? Int).map(Int64.init) ?? 0
        return saved > 0 ? saved : LuskoClipRetention.defaultMaxRichBytes
    }

    static func maxImageBytes(_ defaults: UserDefaults = .standard) -> Int64 {
        let saved = defaults.object(forKey: maxImageBytesKey) as? Int
        return saved.map(Int64.init) ?? LuskoClipRetention.defaultMaxImageBytes
    }
}

/// Where the Clipboard Organizer keeps its files, under the app's own Application Support folder (§3.1).
struct LuskoClipPaths: Equatable, Sendable {
    let directory: URL

    init(container: URL) { directory = container.appendingPathComponent("clipboard-organizer", isDirectory: true) }

    var database: URL { directory.appendingPathComponent(LuskoClipStore.fileName) }
    var images: URL { directory.appendingPathComponent("images", isDirectory: true) }
    var collections: URL { directory.appendingPathComponent("collections.json") }
    /// Metadata only: when the window last opened and by which trigger. `--config-validate` prints it.
    var lastOpen: URL { directory.appendingPathComponent("last-open.json") }
    /// Metadata only: what the panel's lists held when the last answer applied. The live check reads it to see results land.
    var lastResults: URL { directory.appendingPathComponent("last-results.json") }
    /// Metadata only: the last store write that failed, and why. `--config-validate` prints it.
    var lastProblem: URL { directory.appendingPathComponent("last-problem.json") }

    static var live: LuskoClipPaths { LuskoClipPaths(container: LuskoConfigPaths.containerURL) }

    /// Upstream's image folder, which the store links from and reseats into. A sibling of this folder.
    var upstreamImages: URL {
        directory.deletingLastPathComponent().appendingPathComponent("ClipboardImages", isDirectory: true)
    }
}

/// A store write that failed: what it was and the reason in a few words. A SQLite message or a count, never a row's content.
struct LuskoClipProblem: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case clear, importing, write, upgrade }
    var kind: Kind
    var detail: String
    var at: Date

    init(kind: Kind, detail: String, at: Date = Date()) {
        self.kind = kind
        self.detail = detail
        self.at = at
    }

    static func describe(_ error: Error) -> String {
        if case let LuskoClipError.sql(why) = error { return String(why.prefix(120)) }
        return String(String(describing: error).prefix(120))
    }

    /// One token for the status line: no spaces, so it reads as a field.
    var token: String {
        let words = detail.split(whereSeparator: \.isWhitespace).joined(separator: "_")
        return words.isEmpty ? kind.rawValue : "\(kind.rawValue):\(words)"
    }
}

enum LuskoClipProblemLog {
    static func record(_ problem: LuskoClipProblem, to paths: LuskoClipPaths) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(problem) else { return }
        try? LuskoOrganizerSecureFile.write(data, to: paths.lastProblem)
    }

    static func read(from paths: LuskoClipPaths) -> LuskoClipProblem? {
        guard let data = try? LuskoOrganizerSecureFile.read(paths.lastProblem, maxBytes: 4_096) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoClipProblem.self, from: data)
    }
}

/// Which way into the window a toggle came: the shortcut, or a click on the menu bar's clipboard item. Both reach the same upstream function, so the
/// difference is read from the event being handled: a mouse event that is a moment old is a click, anything else is the shortcut (§13.4).
enum LuskoClipTrigger {
    /// A click this recent is the reason for a toggle; a hot key's own handler runs well after the last click.
    static let recentClick: TimeInterval = 0.5

    static func forToggle(eventIsMouse: Bool, eventAge: TimeInterval?) -> String {
        if eventIsMouse, let eventAge, eventAge >= 0, eventAge <= recentClick { return "menubar" }
        return "hotkey"
    }
}

/// The metadata-only record of the last open (§13.4).
struct LuskoClipOpenRecord: Codable, Equatable {
    var at: Date
    var trigger: String
}

enum LuskoClipOpenLog {
    static func record(_ trigger: String, at date: Date = Date(), to paths: LuskoClipPaths) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(LuskoClipOpenRecord(at: date, trigger: trigger)) else { return }
        try? LuskoOrganizerSecureFile.write(data, to: paths.lastOpen)
    }

    static func read(from paths: LuskoClipPaths) -> LuskoClipOpenRecord? {
        guard let data = try? LuskoOrganizerSecureFile.read(paths.lastOpen, maxBytes: 4_096) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoClipOpenRecord.self, from: data)
    }
}

/// What the panel's lists held when an answer applied (R9, WPR §6.4): counts and a sequence, never a row's text. Written only while the panel is open.
struct LuskoClipResultsRecord: Codable, Equatable {
    struct Column: Codable, Equatable {
        var name: String
        var held: Int
        var shown: Int
    }
    var at: Date
    var seq: Int
    var refresh: Bool
    var queryLength: Int
    var columns: [Column]
}

enum LuskoClipResultsLog {
    static func record(_ record: LuskoClipResultsRecord, to paths: LuskoClipPaths) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record) else { return }
        try? LuskoOrganizerSecureFile.write(data, to: paths.lastResults)
    }

    static func read(from paths: LuskoClipPaths) -> LuskoClipResultsRecord? {
        guard let data = try? LuskoOrganizerSecureFile.read(paths.lastResults, maxBytes: 4_096) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LuskoClipResultsRecord.self, from: data)
    }
}

/// Counts only, read straight from the file without taking the store's lock or creating anything: `--config-validate` runs in another
/// process from the app, and a status check must never create, quarantine or migrate a database (§13.3).
struct LuskoClipStatus: Equatable {
    var exists = false
    var readable = false
    var schema = 0
    var items = 0
    var inHistory = 0
    var inUpstream = 0
    var collections = 0
    var richRows = 0
    /// Proposals waiting and automatic filings not yet kept: the panel's "Ready to review (N)".
    var reviewItems = 0
    var bytes: Int64 = 0
    var imageFiles = 0
    /// A `clips.pre-v<N>.sqlite` upgrade backup is in the folder (R2, S15).
    var backupPresent = false
    var pendingClear = false
    var lastOpen: LuskoClipOpenRecord?
    var lastProblem: LuskoClipProblem?

    /// The status for THIS process's window and panel, or nil while the store is opening (the opening ends in another refresh).
    ///
    /// A process that holds the store MUST NOT open a second connection to its file. A read-only connection racing the store's own `BEGIN IMMEDIATE` in the
    /// same process makes system SQLite fail that write with `disk I/O error` (SQLITE_IOERR_LOCK, errno EBADF): live, that was a launch whose stored Clear or
    /// whole import did not happen (docs/lusko/WPQ-CLIPBOARD.md §4.2, D6 and D7). So the counts come over the store's own connection; `read(paths:defaults:)`
    /// is for another process (`--config-validate`) and for a process with no store open.
    static func inProcess(store: LuskoClipStore?, opening: Bool, paths: LuskoClipPaths = .live, defaults: UserDefaults = .standard) -> LuskoClipStatus? {
        guard let store else { return opening ? nil : read(paths: paths, defaults: defaults) }
        var status = fileFacts(paths: paths, defaults: defaults)
        status.exists = true
        status.readable = true
        store.fillStatus(&status)
        return status
    }

    /// What needs no connection.
    private static func fileFacts(paths: LuskoClipPaths, defaults: UserDefaults) -> LuskoClipStatus {
        var status = LuskoClipStatus()
        status.pendingClear = defaults.object(forKey: LuskoClipDefaults.pendingClearBeforeKey) != nil
        status.lastOpen = LuskoClipOpenLog.read(from: paths)
        status.lastProblem = LuskoClipProblemLog.read(from: paths)
        var info = stat()
        if lstat(paths.database.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG {
            status.exists = true
            status.bytes = Int64(info.st_size)
            status.imageFiles = (try? FileManager.default.contentsOfDirectory(atPath: paths.images.path).count) ?? 0
            status.backupPresent = ((try? FileManager.default.contentsOfDirectory(atPath: paths.directory.path)) ?? []).contains(where: LuskoClipStore.isUpgradeBackupName)
        }
        return status
    }

    static func read(paths: LuskoClipPaths = .live, defaults: UserDefaults = .standard) -> LuskoClipStatus {
        var status = fileFacts(paths: paths, defaults: defaults)
        guard status.exists else { return status }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(paths.database.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return status
        }
        defer { sqlite3_close(handle) }
        sqlite3_busy_timeout(handle, 500)
        func count(_ sql: String) -> Int? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int64(statement, 0)) : nil
        }
        guard let schema = count("PRAGMA user_version") else { return status }
        status.readable = true
        status.schema = schema
        status.items = count("SELECT count(*) FROM items") ?? 0
        status.inHistory = count("SELECT count(*) FROM items WHERE in_history = 1") ?? 0
        status.inUpstream = count("SELECT count(*) FROM items WHERE in_upstream = 1") ?? 0
        status.collections = count("SELECT count(*) FROM collections WHERE deleted_at IS NULL") ?? 0
        status.richRows = count("SELECT count(*) FROM item_rich") ?? 0
        status.reviewItems = count("SELECT count(*) FROM ai_proposals WHERE status IN ('pending', 'filed')") ?? 0
        return status
    }

    /// One line, counts and codes only (§4.1): never a preview, a source app or a collection name.
    var line: String {
        let iso = ISO8601DateFormatter()
        let opened = (lastOpen.map { " lastOpen=\(iso.string(from: $0.at)) trigger=\($0.trigger)" } ?? "")
            + (lastProblem.map { " lastProblem=\($0.token) problemAt=\(iso.string(from: $0.at))" } ?? "")
        guard exists else { return "clipboard-organizer: store=absent pendingClear=\(pendingClear ? "yes" : "no")\(opened)" }
        return "clipboard-organizer: store=\(readable ? "present" : "unreadable") schema=\(schema) items=\(items) history=\(inHistory) upstream=\(inUpstream) "
            + "collections=\(collections) rich=\(richRows) images=\(imageFiles) bytes=\(bytes) backup=\(backupPresent ? "present" : "absent") pendingClear=\(pendingClear ? "yes" : "no")\(opened)"
    }
}

/// What has to be true for the shortcut to reach the organizer (§12.2). Pure, so the Settings page and the window lead with one line per
/// missing condition and a test can pin the list.
enum LuskoClipDependency {
    enum Missing: String, CaseIterable, Equatable {
        case historyNotInstalled, captureOff, shortcutOff, shortcutNotRegistered, opensWithShortcutOff
    }

    /// Installing the organizer while upstream's history is not installed installs it through the hub's own path, which applies upstream's
    /// first-install rule: capture turns on only when nothing was saved, so a saved OFF choice stays off.
    static func needsHistoryInstall(organizerInstalled: Bool, historyInstalled: Bool) -> Bool {
        organizerInstalled && !historyInstalled
    }

    static func missing(historyInstalled: Bool, captureOn: Bool, shortcutOn: Bool, shortcutRegistered: Bool, opensWithShortcut: Bool) -> [Missing] {
        var out: [Missing] = []
        if !historyInstalled { out.append(.historyNotInstalled) }
        if historyInstalled, !captureOn { out.append(.captureOff) }
        if historyInstalled, captureOn, !shortcutOn { out.append(.shortcutOff) }
        if historyInstalled, captureOn, shortcutOn, !shortcutRegistered { out.append(.shortcutNotRegistered) }
        if !opensWithShortcut { out.append(.opensWithShortcutOff) }
        return out
    }
}
