// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Covers: where one may come from, how big it may be, and when to fetch one. Apple Music hands over the picture.
// Spotify gives only an address, so its cover is downloaded, from Spotify's own image hosts and nowhere else; that is the
// one thing this tool ever fetches. The download itself is the Player's guarded one (`LuskoPlayerArtwork`). TEST-LINKED.

import Foundation

enum LuskoNowPlayingCovers {
    /// The cap the Dynamic Island's reader uses.
    static let maximumBytes = 12 * 1024 * 1024
    /// Longest side kept in memory. The largest cover drawn is 272 pt, twice that on a Retina display.
    static let keptSide = 640
    /// Checked from the header before a cover is decoded. At most 4096 x 4096, about 64 MB while it is open. Covers people
    /// add to Apple Music themselves are often 3000 x 3000, more than the Player's limit for thumbnails.
    static let maximumSide = 4096

    static func accepts(width: Int, height: Int) -> Bool {
        (1...maximumSide).contains(width) && (1...maximumSide).contains(height)
    }

    /// Hosts Spotify serves covers from, and their subdomains.
    static let spotifyHosts = ["scdn.co", "spotifycdn.com"]

    /// Nil unless the address is a cover on Spotify's hosts. Older Spotify versions write http; the same picture is
    /// asked for over https.
    static func address(_ raw: String?) -> URL? {
        guard var raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if raw.lowercased().hasPrefix("http://") { raw = "https://" + raw.dropFirst("http://".count) }
        return LuskoPlayerArtworkPolicy.safeURL(raw, hosts: spotifyHosts)
    }
}

/// Decides when a cover is read: once per song, and again a few times when the player had none yet (Apple Music can
/// name a streamed song a moment before its cover arrives).
struct LuskoNowPlayingCoverGate: Equatable {
    static let attempts = 3

    private(set) var id: String?
    private(set) var tries = 0
    private(set) var isLoading = false
    private(set) var isLoaded = false

    /// True when the caller must fetch the cover for `id` now.
    mutating func shouldLoad(_ id: String) -> Bool {
        if self.id != id {
            self = LuskoNowPlayingCoverGate()
            self.id = id
        }
        guard !isLoading, !isLoaded, tries < Self.attempts else { return false }
        tries += 1
        isLoading = true
        return true
    }

    /// False when the answer is for a song that is no longer on.
    mutating func finished(_ id: String, found: Bool) -> Bool {
        guard self.id == id else { return false }
        isLoading = false
        isLoaded = found
        return true
    }

    mutating func reset() { self = LuskoNowPlayingCoverGate() }
}
