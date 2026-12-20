// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. What a pasted link IS: a single YouTube video, a YouTube playlist (or mix), or any other
// http(s) stream. Pure: no network, no AppKit, so the URL parser is unit-tested in the test binary
// (docs/lusko/WPP-PLAYER.md, "Pieces" 3 and "Added by solar.io").
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerSource: Equatable, Sendable {
    /// One video. `id` is YouTube's 11-character id.
    case video(id: String)
    /// A playlist or mix. Expanded with `yt-dlp --flat-playlist -J`, entries resolve lazily.
    case playlist(id: String)
    /// Any other http(s) URL: a live stream or a direct audio URL, handed to yt-dlp as is.
    case stream(url: URL)
}

enum LuskoPlayerURL {
    /// Accepts a pasted string and says what it is, or nil when Lusko cannot play it.
    /// Whitespace is trimmed, and a bare `youtube.com/...` or `youtu.be/...` gets `https://`.
    static func classify(_ text: String) -> LuskoPlayerSource? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        let candidate = withScheme(trimmed)
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        guard isYouTube(host: host) else { return .stream(url: url) }
        return youTubeSource(host: normalizedHost(host), url: url)
    }

    /// The `https://www.youtube.com/watch?v=` form handed to yt-dlp, so the same video always has
    /// the same cache key whichever link form was pasted.
    static func watchURL(videoID: String) -> String {
        "https://www.youtube.com/watch?v=\(videoID)"
    }

    /// YouTube's standard 320x180 still for a video id. A flat playlist listing often carries no
    /// thumbnail, and this host is on the artwork allowlist, so the list still shows a picture per row.
    static func thumbnailURL(videoID: String) -> String {
        "https://i.ytimg.com/vi/\(videoID)/mqdefault.jpg"
    }

    static func playlistURL(playlistID: String) -> String {
        "https://www.youtube.com/playlist?list=\(playlistID)"
    }

    /// The start a pasted link names with `t=` or `start=` (`t` wins when both are present). Nil when
    /// the link names no start, or names one that is not a positive time.
    static func startOffset(in text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: withScheme(trimmed)) else { return nil }
        let query = queryItems(url)
        guard let raw = query["t"] ?? query["start"] else { return nil }
        return parseTime(raw)
    }

    /// YouTube's time forms: a bare number of seconds (`1402`), or units (`1402s`, `2m3s`, `1h2m3s`).
    /// A bare number is seconds only when no unit came before it, so `1h2` is refused. Nil when the
    /// text is not a positive time.
    /// 48 hours. The longest start a link may name.
    static let maximumStartSeconds: Double = 172_800

    static func parseTime(_ text: String) -> Double? {
        let units: [Character: Double] = ["h": 3600, "m": 60, "s": 1]
        var total = 0.0
        var digits = ""
        var sawUnit = false
        for character in text.lowercased() {
            if character.isASCII, character.isNumber {
                digits.append(character)
            } else if let multiplier = units[character], let value = Double(digits) {
                total += value * multiplier
                digits = ""
                sawUnit = true
            } else {
                return nil
            }
        }
        if !digits.isEmpty {
            guard !sawUnit, let value = Double(digits) else { return nil }
            total = value
        }
        // Refused past 48 hours, and anything non-finite: a start is a position in one video, and an
        // unbounded value would reach Int conversions downstream.
        guard total.isFinite, total <= maximumStartSeconds else { return nil }
        return total > 0 ? total : nil
    }

    /// YouTube ids are 11 characters of `[A-Za-z0-9_-]`. Playlist ids are the same alphabet, of any
    /// length, so both checks share one character set and differ only in length.
    static func isVideoID(_ value: String) -> Bool {
        value.count == 11 && value.allSatisfy(isIDCharacter)
    }

    static func isPlaylistID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 80 && value.allSatisfy(isIDCharacter)
    }

    // MARK: - Internals

    private static func isIDCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_" || character == "-")
    }

    private static func withScheme(_ text: String) -> String {
        let lower = text.lowercased()
        let bareHosts = ["youtube.com/", "www.youtube.com/", "m.youtube.com/", "music.youtube.com/", "youtu.be/"]
        if bareHosts.contains(where: { lower.hasPrefix($0) }) { return "https://" + text }
        return text
    }

    private static func isYouTube(host: String) -> Bool {
        let normalized = normalizedHost(host)
        return normalized == "youtube.com" || normalized == "youtu.be"
    }

    /// `www.`, `m.` and `music.` all name the same site for our purposes.
    private static func normalizedHost(_ host: String) -> String {
        for prefix in ["www.", "m.", "music."] where host.hasPrefix(prefix) {
            return String(host.dropFirst(prefix.count))
        }
        return host
    }

    private static func youTubeSource(host: String, url: URL) -> LuskoPlayerSource? {
        let parts = url.path.split(separator: "/").map(String.init)
        let query = queryItems(url)

        if host == "youtu.be" {
            // youtu.be/<id>, and youtu.be/<id>?list=<playlist> is a video in a playlist: video wins.
            guard let id = parts.first, isVideoID(id) else { return nil }
            return .video(id: id)
        }

        if parts.first == "watch" || parts.isEmpty {
            if let id = query["v"], isVideoID(id) { return .video(id: id) }
            if let list = query["list"], isPlaylistID(list) { return .playlist(id: list) }
            return nil
        }

        if parts == ["playlist"] {
            guard let list = query["list"], isPlaylistID(list) else { return nil }
            return .playlist(id: list)
        }

        // /shorts/<id>, /embed/<id>, /live/<id>, /v/<id>: all one video.
        if parts.count >= 2, ["shorts", "embed", "live", "v"].contains(parts[0]), isVideoID(parts[1]) {
            return .video(id: parts[1])
        }
        return nil
    }

    private static func queryItems(_ url: URL) -> [String: String] {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return [:] }
        var values: [String: String] = [:]
        for item in items where values[item.name] == nil {
            if let value = item.value, !value.isEmpty { values[item.name] = value }
        }
        return values
    }
}
