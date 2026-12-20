// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Playlist management as pure values: the repeat modes, what the add field says a link will do
// before it is added, the queue's one-line summary, renaming and refreshing a saved source, and the
// seeded shuffle. The Playlist view and the service read these answers, so every rule is pinned by a
// test without a window (docs/lusko/WPP-PLAYER-DESIGN.md, "Playlist management").
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

/// Off, the whole lane, or the current track.
enum LuskoPlayerRepeat: String, Codable, CaseIterable, Equatable, Sendable {
    case off
    case all
    case one

    /// One click of the repeat button: off, then all, then one, then off again (the Music app's order).
    var next: LuskoPlayerRepeat {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var symbol: String { self == .one ? "repeat.1" : "repeat" }

    /// What the button is, for VoiceOver and the tooltip, in plain words.
    var label: String {
        switch self {
        case .off: return "Repeat is off"
        case .all: return "Repeating the queue"
        case .one: return "Repeating this track"
        }
    }
}

/// What the add field says about the text in it, before anything is fetched.
enum LuskoPlayerAddPreview: Equatable, Sendable {
    case empty
    case video
    case playlist
    case stream
    case invalid

    static func of(_ text: String) -> LuskoPlayerAddPreview {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        switch LuskoPlayerURL.classify(text) {
        case .video: return .video
        case .playlist: return .playlist
        case .stream: return .stream
        case nil: return .invalid
        }
    }

    var canAdd: Bool { self == .video || self == .playlist || self == .stream }

    /// The chip beside the field. Nil while the field is empty.
    var chip: String? {
        switch self {
        case .empty: return nil
        case .video: return "Video"
        case .playlist: return "Playlist"
        case .stream: return "Stream"
        case .invalid: return "Not a link"
        }
    }

    var symbol: String {
        switch self {
        case .empty, .video: return "play.rectangle"
        case .playlist: return "music.note.list"
        case .stream: return "dot.radiowaves.left.and.right"
        case .invalid: return "questionmark.circle"
        }
    }

    /// One sentence under the field saying what Add will do.
    var sentence: String {
        switch self {
        case .empty: return "Paste a YouTube video, a YouTube playlist or a stream link."
        case .video: return "Adds this video to the end of the queue."
        case .playlist: return "Adds every video to the queue and keeps the playlist under Saved."
        case .stream: return "Keeps the stream under Live and Saved, and starts playing it."
        case .invalid: return "That is not a YouTube or stream link."
        }
    }
}

/// The add field's progress line: nothing, working, done or failed. Shown inline, never as an alert.
enum LuskoPlayerAddStatus: Equatable, Sendable {
    case idle
    case working(String)
    case done(String)
    case failed(String)
}

enum LuskoPlayerLibrary {
    /// "182 tracks · 12 h 4 min", "1 track · 3 min", "2 streams". Live entries have no length, so a lane
    /// of streams gives no time, and a mix of both counts only the timed ones.
    static func summary(_ items: [LuskoPlayerEntry]) -> String {
        guard !items.isEmpty else { return "Empty" }
        let streams = items.allSatisfy(\.isLive)
        let noun = streams ? (items.count == 1 ? "stream" : "streams") : (items.count == 1 ? "track" : "tracks")
        let seconds = items.compactMap(\.duration).reduce(0, +)
        guard seconds >= 60 else { return "\(items.count) \(noun)" }
        return "\(items.count) \(noun) · \(duration(seconds))"
    }

    /// "12 h 4 min", "3 min". Whole minutes, rounded down.
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 min" }
        let minutes = Int(seconds) / 60
        let hours = minutes / 60
        return hours > 0 ? "\(hours) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// The picture for a row: the entry's own thumbnail, or for a YouTube video without one (an entry
    /// saved before thumbnails were filled in), YouTube's standard still for its id. Streams have none.
    static func artworkURL(for entry: LuskoPlayerEntry) -> String? {
        if let own = entry.thumbnailURL { return own }
        guard entry.kind == .video, case .video(let id)? = LuskoPlayerURL.classify(entry.sourceURL) else { return nil }
        return LuskoPlayerURL.thumbnailURL(videoID: id)
    }

    /// The queue an Undo of Clear puts back: the same entries, order, place and repeat choice, paused,
    /// with no retry state (a stale retry would skip a track that has not failed this time).
    static func restoredAfterClear(_ cleared: LuskoPlayerQueue.State) -> LuskoPlayerQueue.State {
        var restored = cleared
        restored.isPlaying = false
        restored.retried = []
        restored.fellBack = []
        return restored
    }

    /// A rename: trimmed, at most 80 characters. Blank keeps the old name.
    static func renamed(_ proposed: String, keeping old: String) -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return old }
        return String(trimmed.prefix(80))
    }

    /// A refresh of a saved playlist: the fetched entries that are not already in the lane from that
    /// source (matched by video URL), in the playlist's order. Nothing already queued is touched.
    static func newEntries(fetched: [LuskoPlayerEntry], lane: [LuskoPlayerEntry], originID: String) -> [LuskoPlayerEntry] {
        let present = Set(lane.filter { $0.originID == originID }.map(\.sourceURL))
        var seen = Set<String>()
        return fetched.filter { entry in
            guard !present.contains(entry.sourceURL), !seen.contains(entry.sourceURL) else { return false }
            seen.insert(entry.sourceURL)
            return true
        }
    }

    /// The saved source's second line: "Playlist · 182 videos", "Stream · radio.example.org".
    static func sourceDetail(_ source: LuskoPlayerSavedSource) -> String {
        switch source.kind {
        case .playlist:
            guard let count = source.entryCount else { return "Playlist" }
            return "Playlist · \(count) \(count == 1 ? "video" : "videos")"
        case .stream:
            return "Stream · " + (URL(string: source.sourceURL)?.host ?? source.sourceURL)
        }
    }
}

/// A small, fast, seedable generator (SplitMix64), so a shuffle can be reproduced in a test.
struct LuskoPlayerSeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
