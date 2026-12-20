// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. What survives a relaunch: both lanes, the saved sources, and the local taste log. One JSON
// file, written atomically, read tolerantly. A file we cannot read is moved aside, not deleted, the
// same rule the Downloader's queue file follows (docs/lusko/WPP-PLAYER.md, acceptance A10).
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerLane: String, Codable, Sendable, CaseIterable {
    case queue
    case live
}

/// A pasted link the owner chose to keep. Playlists and streams are saved; a single video is just
/// a queue entry, so it is not a source.
struct LuskoPlayerSavedSource: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case playlist
        case stream
    }

    let id: String
    let kind: Kind
    /// The playlist URL, or the stream URL exactly as pasted.
    let sourceURL: String
    var title: String
    /// How many videos the playlist had when last read. Nil for streams, and in files written before
    /// it existed (optional, so an older snapshot still decodes).
    var entryCount: Int?
    /// When it was first saved. Nil in older files.
    var addedAt: Date?

    init(id: String, kind: Kind, sourceURL: String, title: String, entryCount: Int? = nil, addedAt: Date? = nil) {
        self.id = id
        self.kind = kind
        self.sourceURL = sourceURL
        self.title = title
        self.entryCount = entryCount
        self.addedAt = addedAt
    }
}

/// The owner's love / not-for-me taps. Local only, never sent anywhere; it exists so a later
/// recommendation feature has something to read.
struct LuskoPlayerTasteRecord: Codable, Equatable, Sendable {
    enum Verdict: String, Codable, Sendable {
        case love
        case notForMe
    }

    let at: Date
    let sourceURL: String
    let title: String
    let verdict: Verdict
}

struct LuskoPlayerSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1
    /// Keeps the taste log bounded; the oldest records go first.
    static let tasteLimit = 1000

    var version = LuskoPlayerSnapshot.currentVersion
    var queue = LuskoPlayerQueue.State()
    var live = LuskoPlayerQueue.State()
    var lane: LuskoPlayerLane = .queue
    var sources: [LuskoPlayerSavedSource] = []
    var taste: [LuskoPlayerTasteRecord] = []

    /// After a relaunch nothing plays by itself: the lanes come back paused, with their place.
    var restoredPaused: LuskoPlayerSnapshot {
        var copy = self
        copy.queue.isPlaying = false
        copy.queue.retried = []
        copy.queue.fellBack = []
        copy.live.isPlaying = false
        copy.live.retried = []
        copy.live.fellBack = []
        return copy
    }

    mutating func record(_ verdict: LuskoPlayerTasteRecord.Verdict, sourceURL: String, title: String, at date: Date) {
        taste.append(LuskoPlayerTasteRecord(at: date, sourceURL: sourceURL, title: title, verdict: verdict))
        if taste.count > Self.tasteLimit { taste.removeFirst(taste.count - Self.tasteLimit) }
    }
}

/// Reads and writes the snapshot file.
struct LuskoPlayerStore {
    let path: String

    /// `~/Library/Application Support/<bundle id>/player/state.json`, per variant like the Downloader.
    static func defaultPath(variant: LuskoCloudVariant, home: String) -> String {
        home + "/Library/Application Support/" + variant.bundleID + "/player/state.json"
    }

    func load() -> LuskoPlayerSnapshot {
        guard let data = FileManager.default.contents(atPath: path) else { return LuskoPlayerSnapshot() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let snapshot = try? decoder.decode(LuskoPlayerSnapshot.self, from: data),
           snapshot.version == LuskoPlayerSnapshot.currentVersion {
            return snapshot.restoredPaused
        }
        // Unreadable or from a newer version: keep it aside for inspection, start empty.
        let aside = path + ".corrupt-\(Int(Date().timeIntervalSince1970))"
        try? FileManager.default.moveItem(atPath: path, toPath: aside)
        return LuskoPlayerSnapshot()
    }

    func save(_ snapshot: LuskoPlayerSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
