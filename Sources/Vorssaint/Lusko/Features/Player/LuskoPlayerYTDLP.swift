// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Reads what the bundled yt-dlp prints, and nothing else: `-J` metadata, `--flat-playlist -J`
// entries, and `-g` stream URLs with their `expire=` time. Pure, so every shape we depend on is
// pinned by a test with a fixture rather than by a live YouTube call (docs/lusko/WPP-PLAYER.md,
// "Pieces" 1).
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerYTDLPParseError: Error, Equatable {
    case notJSON
    case missingField(String)
    case noStreamURL
}

/// One video's metadata, from `yt-dlp -J --no-playlist`.
struct LuskoPlayerMetadata: Equatable, Sendable {
    var title: String
    var artist: String?
    /// Nil for a live stream, which has no end. This is what makes the controller disable seek.
    var duration: Double?
    var thumbnailURL: String?
    var isLive: Bool

    static func parse(_ data: Data) throws -> LuskoPlayerMetadata {
        let object = try jsonObject(data)
        guard let title = object["title"] as? String, !title.isEmpty else {
            throw LuskoPlayerYTDLPParseError.missingField("title")
        }
        let live = (object["is_live"] as? Bool) == true
            || ["is_live", "is_upcoming", "post_live"].contains(object["live_status"] as? String ?? "")
        let duration = (object["duration"] as? NSNumber)?.doubleValue
        let artist = [object["artist"], object["creator"], object["uploader"], object["channel"]]
            .compactMap { $0 as? String }
            .first { !$0.isEmpty }
        return LuskoPlayerMetadata(title: title, artist: artist,
                                   duration: live ? nil : duration.flatMap { $0 > 0 ? $0 : nil },
                                   thumbnailURL: thumbnailURL(in: object), isLive: live)
    }

    /// `thumbnail` is the best single image yt-dlp names. Fall back to the largest listed one. Either
    /// is kept only if it passes `LuskoPlayerArtworkPolicy`; an unsafe URL is dropped, never fetched.
    private static func thumbnailURL(in object: [String: Any]) -> String? {
        if let direct = LuskoPlayerArtworkPolicy.safeThumbnail(object["thumbnail"] as? String) { return direct }
        let listed = ((object["thumbnails"] as? [[String: Any]]) ?? [])
            .filter { LuskoPlayerArtworkPolicy.safeThumbnail($0["url"] as? String) != nil }
        let best = listed.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
        return LuskoPlayerArtworkPolicy.safeThumbnail(best?["url"] as? String)
    }
}

/// One playlist, from `yt-dlp --flat-playlist -J`. Entries carry only what the listing gives, and
/// each resolves to a stream when it is played, so a long playlist costs one listing call.
struct LuskoPlayerPlaylist: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let videoID: String
        let title: String
        let artist: String?
        let duration: Double?
        let thumbnailURL: String?
    }

    /// Caps a runaway listing. A mix is usually a few hundred entries.
    static let maxEntries = 500

    var title: String?
    var entries: [Entry]

    static func parse(_ data: Data) throws -> LuskoPlayerPlaylist {
        let object = try jsonObject(data)
        let raw = (object["entries"] as? [[String: Any]]) ?? []
        var entries: [Entry] = []
        for item in raw {
            // Unavailable and private entries come back without a usable id: they are dropped,
            // not allowed to stall the queue.
            guard let id = item["id"] as? String, LuskoPlayerURL.isVideoID(id) else { continue }
            let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            let artist = [item["uploader"], item["channel"]].compactMap { $0 as? String }.first { !$0.isEmpty }
            let duration = (item["duration"] as? NSNumber)?.doubleValue
            entries.append(Entry(videoID: id, title: title, artist: artist,
                                 duration: duration.flatMap { $0 > 0 ? $0 : nil },
                                 thumbnailURL: LuskoPlayerArtworkPolicy.safeThumbnail(item["thumbnail"] as? String)))
            if entries.count == maxEntries { break }
        }
        return LuskoPlayerPlaylist(title: object["title"] as? String, entries: entries)
    }
}

enum LuskoPlayerStreamURL {
    /// `yt-dlp -g` prints the stream URL, one per line. A format that needs merging prints two;
    /// the first http(s) line is the audio we asked for.
    static func parse(stdout: String) throws -> URL {
        for line in stdout.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }
            return url
        }
        throw LuskoPlayerYTDLPParseError.noStreamURL
    }

    /// When a stream URL stops working. Progressive googlevideo URLs carry `expire=<unix seconds>` in
    /// the query; HLS manifest URLs carry it as a PATH segment, `/expire/<unix seconds>/`. Both forms
    /// are read, the query first. Nil when a URL says neither, and the caller then uses a short fixed
    /// lifetime.
    static func expiry(of url: URL) -> Date? {
        if let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "expire" })?.value,
           let seconds = TimeInterval(raw) {
            return Date(timeIntervalSince1970: seconds)
        }
        let parts = url.path.split(separator: "/").map(String.init)
        for index in parts.indices where parts[index] == "expire" && index + 1 < parts.count {
            let value = parts[index + 1]
            if !value.isEmpty, value.allSatisfy(\.isASCII), value.allSatisfy(\.isNumber),
               let seconds = TimeInterval(value) {
                return Date(timeIntervalSince1970: seconds)
            }
        }
        return nil
    }
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw LuskoPlayerYTDLPParseError.notJSON
    }
    return object
}
