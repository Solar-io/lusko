// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The playlist feed: playlists published as static JSON that the person points the Player at (a feed address in
// the Player's settings; none is built in).
// Everything here is pure or behind a protocol, so every rule is pinned by a test with no network:
//   - the parser, which treats the files as untrusted input (a host check, a video-id check, size and
//     count caps, clamped text and durations, unknown fields ignored, version 1 only);
//   - the loader, which reads the index and then each playlist through a `LuskoPlayerFeedFetching`
//     and fails open to the last cached copy;
//   - the cache file, written atomically and moved aside when unreadable, like the snapshot store;
//   - the mapping from a feed playlist to queue entries, and the plain-language text the Saved tab shows.
//
// A feed playlist is never a `LuskoPlayerSavedSource`: it is not in the snapshot, so nothing the owner
// does to their own saved sources (rename, remove) can touch it (docs/lusko/WPP-PLAYER-DESIGN.md,
// "The feed").
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

// MARK: - Values

/// One track of a feed playlist. It plays by `youtubeID`; the url in the file is display only and is ignored.
struct LuskoPlayerFeedTrack: Codable, Equatable, Sendable {
    let youtubeID: String
    var title: String
    var artist: String?
    /// Seconds. Nil when the file gives none (a playlist may carry a `note` instead).
    var duration: Double?
    /// One line saying why the track was picked. Nil for playlists that carry none.
    var note: String?
}

struct LuskoPlayerFeedPlaylist: Codable, Equatable, Sendable, Identifiable {
    let id: String
    var title: String
    var description: String
    /// The file's own `updated` stamp, kept as text for display. Nil when absent.
    var updated: String?
    /// In the order the file lists them, which is the intended play order. Never re-sorted.
    var tracks: [LuskoPlayerFeedTrack]

    /// Counted from the tracks that survived validation, not from the file's `track_count`.
    var trackCount: Int { tracks.count }
    /// The sum of the known durations, in seconds. Tracks without one add nothing.
    var totalSeconds: Double { tracks.compactMap(\.duration).reduce(0, +) }
}

/// One line of `index.json`.
struct LuskoPlayerFeedIndexEntry: Equatable, Sendable {
    let id: String
    let url: URL
}

// MARK: - Where the feed lives

/// The feed the person configured, and the only place the Player will read from. Built from the index address:
/// https, a host, no credentials, no query or fragment, and a path ending in `.json`. Every playlist file the
/// index names must be on the same host and port, in the same folder.
struct LuskoPlayerFeedScope: Equatable, Sendable {
    let host: String
    let port: Int?
    /// The index's folder, with both slashes: `/playlists/` for `https://example.com/playlists/index.json`.
    let pathPrefix: String
    let indexURL: URL

    /// Nil for a blank or unusable address.
    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 200, !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value > 0x7E || $0 == "%" || $0 == "\\" }),
              let url = URL(string: trimmed),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.hasSuffix(".json"), let slash = parts.path.lastIndex(of: "/") else { return nil }
        self.host = host
        self.port = parts.port
        self.pathPrefix = String(parts.path[...slash])
        self.indexURL = url
    }
}

// MARK: - Validation and parsing

enum LuskoPlayerFeedParser {
    static let supportedVersion = 1
    static let maxIndexBytes = 256 * 1024
    static let maxPlaylistBytes = 1024 * 1024
    static let maxPlaylists = 100
    static let maxTracks = 2000
    static let maxIDLength = 64
    static let maxTitleLength = 200
    static let maxArtistLength = 200
    static let maxDescriptionLength = 500
    static let maxNoteLength = 300
    static let maxUpdatedLength = 40
    static let maxDuration: Double = 86_400

    /// A URL the feed may name or be fetched from: https, exactly the configured feed's host and port, no
    /// credentials, no query or fragment, and a path of the form `<the feed's folder><name>.json` where the
    /// name is plain characters only (no `..`, no encoding, no further directories).
    static func isFeedURL(_ url: URL, scope: LuskoPlayerFeedScope) -> Bool {
        let text = url.absoluteString
        guard text.count <= 200,
              !text.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value > 0x7E || $0 == "%" || $0 == "\\" }),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host?.lowercased() == scope.host,
              parts.user == nil, parts.password == nil, parts.port == scope.port,
              parts.query == nil, parts.fragment == nil else { return false }
        let path = parts.path
        guard path.hasPrefix(scope.pathPrefix), path.hasSuffix(".json") else { return false }
        let name = String(path.dropFirst(scope.pathPrefix.count).dropLast(".json".count))
        guard !name.isEmpty, name.count <= maxIDLength,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }),
              !name.contains("..") else { return false }
        return true
    }

    /// A playlist id: 1 to 64 of letters, digits, `-` and `_`.
    static func isPlaylistID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= maxIDLength
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// `^[A-Za-z0-9_-]{11}$`
    static func isVideoID(_ value: String) -> Bool {
        value.utf8.count == 11 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Controls and newlines out, whitespace collapsed at the ends, cut to `limit` characters. Nil when nothing is left.
    static func cleanText(_ raw: Any?, limit: Int) -> String? {
        guard let text = raw as? String else { return nil }
        let kept = text.unicodeScalars.map { scalar -> Character in
            (scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)) ? " " : Character(scalar)
        }
        let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(limit))
    }

    /// Seconds in 0...86400, or nil. Booleans and strings are not numbers here.
    static func cleanDuration(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value >= 0, value <= maxDuration else { return nil }
        return value
    }

    private static func object(_ data: Data, limit: Int) -> [String: Any]? {
        guard data.count <= limit,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = root["version"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(),
              version.doubleValue == Double(supportedVersion) else { return nil }
        return root
    }

    /// The playlists `index.json` lists, in its order. Nil when the file is oversize, unreadable or not
    /// version 1. An entry with a bad id or url is dropped, and so is a repeated id; at most 100 are kept.
    static func parseIndex(_ data: Data, scope: LuskoPlayerFeedScope) -> [LuskoPlayerFeedIndexEntry]? {
        guard let root = object(data, limit: maxIndexBytes), let list = root["playlists"] as? [Any] else { return nil }
        var seen = Set<String>()
        var entries: [LuskoPlayerFeedIndexEntry] = []
        for case let item as [String: Any] in list {
            guard entries.count < maxPlaylists,
                  let id = item["id"] as? String, isPlaylistID(id), !seen.contains(id),
                  let urlText = item["url"] as? String, let url = URL(string: urlText), isFeedURL(url, scope: scope) else { continue }
            seen.insert(id)
            entries.append(LuskoPlayerFeedIndexEntry(id: id, url: url))
        }
        return entries
    }

    /// One playlist file, under the id the index gave it. Nil when oversize, unreadable or not version 1.
    /// Tracks with a bad `youtube_id` are dropped; the rest keep the file's order, capped at 2000.
    static func parsePlaylist(_ data: Data, id: String) -> LuskoPlayerFeedPlaylist? {
        guard isPlaylistID(id), let root = object(data, limit: maxPlaylistBytes) else { return nil }
        var tracks: [LuskoPlayerFeedTrack] = []
        for case let item as [String: Any] in (root["tracks"] as? [Any]) ?? [] {
            guard tracks.count < maxTracks, let videoID = item["youtube_id"] as? String, isVideoID(videoID) else { continue }
            tracks.append(LuskoPlayerFeedTrack(
                youtubeID: videoID,
                title: cleanText(item["title"], limit: maxTitleLength) ?? videoID,
                artist: cleanText(item["artist"], limit: maxArtistLength),
                duration: cleanDuration(item["duration"]),
                note: cleanText(item["note"], limit: maxNoteLength)))
        }
        return LuskoPlayerFeedPlaylist(
            id: id,
            title: cleanText(root["title"], limit: maxTitleLength) ?? id,
            description: cleanText(root["description"], limit: maxDescriptionLength) ?? "",
            updated: cleanText(root["updated"], limit: maxUpdatedLength),
            tracks: tracks)
    }

    /// A playlist read back from the cache file: the same bounds, applied again, so a hand-edited cache
    /// cannot put a bad id or an oversize list into the queue.
    static func revalidated(_ playlist: LuskoPlayerFeedPlaylist) -> LuskoPlayerFeedPlaylist? {
        guard isPlaylistID(playlist.id) else { return nil }
        var copy = playlist
        copy.title = cleanText(playlist.title, limit: maxTitleLength) ?? playlist.id
        copy.description = cleanText(playlist.description, limit: maxDescriptionLength) ?? ""
        copy.tracks = Array(playlist.tracks.filter { isVideoID($0.youtubeID) }.prefix(maxTracks)).map { track in
            var t = track
            t.title = cleanText(track.title, limit: maxTitleLength) ?? track.youtubeID
            t.artist = cleanText(track.artist, limit: maxArtistLength)
            t.note = cleanText(track.note, limit: maxNoteLength)
            t.duration = cleanDuration(track.duration.map { NSNumber(value: $0) })
            return t
        }
        return copy
    }
}

// MARK: - Fetching and loading

enum LuskoPlayerFeedFailure: Error, Equatable, Sendable {
    case offline
    case badStatus
    case tooLarge
    case refusedURL
}

/// Fetches one feed URL, reading at most `maxBytes`. The live one is `LuskoPlayerFeedFetcher`; tests stub it.
protocol LuskoPlayerFeedFetching: Sendable {
    func fetch(_ url: URL, maxBytes: Int) async throws -> Data
}

/// What a refresh produced: the playlists to show, and whether every file was read this time.
struct LuskoPlayerFeedOutcome: Equatable, Sendable {
    var playlists: [LuskoPlayerFeedPlaylist]
    /// False when the index or any playlist could not be read and a cached copy (or nothing) stands in.
    var complete: Bool
}

struct LuskoPlayerFeedLoader: Sendable {
    let fetcher: any LuskoPlayerFeedFetching
    let scope: LuskoPlayerFeedScope

    /// Reads the index and then each playlist. Fails open: when the index cannot be read, the cached
    /// playlists are returned unchanged and `complete` is false; when a single playlist cannot be read,
    /// its cached copy (if there is one) stands in. A playlist missing from a good index is removed.
    func refresh(cache: [LuskoPlayerFeedPlaylist]) async -> LuskoPlayerFeedOutcome {
        guard let data = try? await fetcher.fetch(scope.indexURL, maxBytes: LuskoPlayerFeedParser.maxIndexBytes),
              let entries = LuskoPlayerFeedParser.parseIndex(data, scope: scope) else {
            return LuskoPlayerFeedOutcome(playlists: cache, complete: false)
        }
        var complete = true
        var playlists: [LuskoPlayerFeedPlaylist] = []
        // Four at a time, results put back in the index's order.
        var start = 0
        while start < entries.count {
            let batch = Array(entries[start..<min(start + 4, entries.count)])
            start += 4
            let fetched = await withTaskGroup(of: (Int, LuskoPlayerFeedPlaylist?).self) { group -> [(Int, LuskoPlayerFeedPlaylist?)] in
                for (offset, entry) in batch.enumerated() {
                    group.addTask {
                        guard let body = try? await fetcher.fetch(entry.url, maxBytes: LuskoPlayerFeedParser.maxPlaylistBytes) else {
                            return (offset, nil)
                        }
                        return (offset, LuskoPlayerFeedParser.parsePlaylist(body, id: entry.id))
                    }
                }
                var results: [(Int, LuskoPlayerFeedPlaylist?)] = []
                for await result in group { results.append(result) }
                return results
            }
            for (offset, playlist) in fetched.sorted(by: { $0.0 < $1.0 }) {
                if let playlist {
                    playlists.append(playlist)
                } else if let old = cache.first(where: { $0.id == batch[offset].id }) {
                    playlists.append(old)
                    complete = false
                } else {
                    complete = false
                }
            }
        }
        return LuskoPlayerFeedOutcome(playlists: playlists, complete: complete)
    }
}

// MARK: - Cache file

/// What the cache file holds.
struct LuskoPlayerFeedCache: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = LuskoPlayerFeedCache.currentVersion
    /// The feed address this copy came from. A copy from another address (or from before the address was a setting) is not shown.
    var feedAddress: String?
    /// When a refresh last read the whole feed. Nil until one has.
    var updatedAt: Date?
    var playlists: [LuskoPlayerFeedPlaylist] = []
}

/// Reads and writes `feed.json` beside the player's `state.json`, so it lives with the other persistent
/// player files and outlasts an uninstall of the Player.
struct LuskoPlayerFeedStore: Sendable {
    let path: String

    static func defaultPath(variant: LuskoCloudVariant, home: String) -> String {
        home + "/Library/Application Support/" + variant.bundleID + "/player/feed.json"
    }

    /// The cached feed, or an empty one when there is no file. A file that cannot be read, or is from
    /// another version, is moved aside (not deleted) and the feed starts empty.
    func load() -> LuskoPlayerFeedCache {
        guard let data = FileManager.default.contents(atPath: path) else { return LuskoPlayerFeedCache() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if data.count <= 8 * LuskoPlayerFeedParser.maxPlaylistBytes,
           var cache = try? decoder.decode(LuskoPlayerFeedCache.self, from: data),
           cache.version == LuskoPlayerFeedCache.currentVersion {
            cache.playlists = Array(cache.playlists.prefix(LuskoPlayerFeedParser.maxPlaylists))
                .compactMap(LuskoPlayerFeedParser.revalidated)
            return cache
        }
        let aside = path + ".corrupt-\(Int(Date().timeIntervalSince1970))"
        try? FileManager.default.moveItem(atPath: path, toPath: aside)
        return LuskoPlayerFeedCache()
    }

    func save(_ cache: LuskoPlayerFeedCache) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(cache) else { return }
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Queue entries

enum LuskoPlayerFeedMapping {
    /// Every feed entry's `originID` starts with this, so the queue can tell them from saved-source entries.
    static let originPrefix = "feed:"

    static func originID(for playlist: LuskoPlayerFeedPlaylist) -> String { originPrefix + playlist.id }

    /// YouTube's `hqdefault` still, which the artwork allowlist already permits.
    static func thumbnailURL(videoID: String) -> String { "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg" }

    /// Queue entries straight from the feed, in the feed's order: nothing is looked up before play (yt-dlp
    /// resolves the stream at play time). A track whose id is not a video id is dropped. `makeUID` is
    /// called once per kept entry.
    static func entries(for playlist: LuskoPlayerFeedPlaylist, makeUID: () -> String) -> [LuskoPlayerEntry] {
        playlist.tracks.compactMap { track in
            guard LuskoPlayerFeedParser.isVideoID(track.youtubeID) else { return nil }
            return LuskoPlayerEntry(uid: makeUID(), kind: .video,
                                    sourceURL: LuskoPlayerURL.watchURL(videoID: track.youtubeID),
                                    title: track.title, artist: track.artist,
                                    thumbnailURL: thumbnailURL(videoID: track.youtubeID),
                                    duration: track.duration, originID: originID(for: playlist))
        }
    }
}

// MARK: - The Saved tab's section

/// What the feed section shows and says. Pure, so the always-present rule and every sentence are pinned.
enum LuskoPlayerFeedSection {
    static let title = "From the feed"
    static let sourceLabel = "Feed"
    static let refreshAction = "Refresh"
    static let refreshing = "Refreshing…"
    static let playAction = "Play"
    static let addAllAction = "Add all to queue"
    static let noCache = "The feed's playlists could not be loaded."
    static let staleCache = "The feed's playlists could not be loaded. Showing the last copy."
    static let loading = "Loading the feed's playlists…"
    static let empty = "The feed has no playlists right now."

    /// The cards to draw. Independent of the owner's saved sources: they are not an input, so renaming,
    /// removing or clearing those can never hide a feed playlist. Only the setting hides them.
    static func cards(feed: [LuskoPlayerFeedPlaylist], enabled: Bool) -> [LuskoPlayerFeedPlaylist] {
        enabled ? feed : []
    }

    /// The one line under the section header, or nil when there is nothing to say.
    static func message(hasCards: Bool, hasLoaded: Bool, lastFailed: Bool, isRefreshing: Bool) -> String? {
        if hasCards { return lastFailed && !isRefreshing ? staleCache : nil }
        if isRefreshing || !hasLoaded && !lastFailed { return loading }
        return lastFailed ? noCache : empty
    }

    /// "12 tracks · 1 h 05 min", "1 track · 4 min", "3 tracks" when no track has a length.
    static func summary(_ playlist: LuskoPlayerFeedPlaylist) -> String {
        let count = playlist.trackCount
        let noun = count == 1 ? "track" : "tracks"
        let minutes = Int(playlist.totalSeconds) / 60
        guard minutes > 0 else { return "\(count) \(noun)" }
        let hours = minutes / 60
        let time = hours > 0 ? "\(hours) h " + (minutes % 60 < 10 ? "0" : "") + "\(minutes % 60) min" : "\(minutes) min"
        return "\(count) \(noun) · \(time)"
    }

    /// "Updated just now", "Updated 5 min ago", "Updated 3 h ago", "Updated 2 days ago". Nil with no date.
    static func updatedCaption(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "Updated just now" }
        if seconds < 3600 { return "Updated \(seconds / 60) min ago" }
        if seconds < 86_400 { return "Updated \(seconds / 3600) h ago" }
        let days = seconds / 86_400
        return "Updated \(days) \(days == 1 ? "day" : "days") ago"
    }
}

/// How a feed card spends its lines, so the card never cuts a short title or its length line. The
/// title wraps to two lines before it would truncate; the description takes at most two and truncates at
/// the tail; the "12 tracks · 1 h 05 min" line is one line and is never truncated or scaled.
enum LuskoPlayerFeedCardLayout {
    static let titleLines = 2
    static let descriptionLines = 2
    static let metadataLines = 1
    /// Play is a compact icon beside the menu, so the text column keeps the width.
    static let playShowsLabel = false
}
