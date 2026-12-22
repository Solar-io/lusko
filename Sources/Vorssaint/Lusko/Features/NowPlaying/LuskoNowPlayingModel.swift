// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Now Playing knows: the two players, one reading of a player, and the one state every style draws. Which player
// is shown when both are open is decided here (`LuskoNowPlayingChooser`), so the menu bar, the card and the mini player
// can never disagree. TEST-LINKED.

import Foundation

enum LuskoNowPlayingApp: String, CaseIterable, Equatable, Sendable {
    case music, spotify

    var bundleIdentifier: String {
        switch self {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        }
    }

    /// The product's name, the same in every language.
    var name: String {
        switch self {
        case .music: return "Apple Music"
        case .spotify: return "Spotify"
        }
    }

    /// Posted by the player itself on every play, pause and song change. It needs no permission, so it is what tells
    /// Lusko to look again; between two of them nothing has to be asked.
    var changeNotification: String {
        switch self {
        case .music: return "com.apple.Music.playerInfo"
        case .spotify: return "com.spotify.client.PlaybackStateChanged"
        }
    }

    var other: LuskoNowPlayingApp { self == .music ? .spotify : .music }
}

enum LuskoNowPlayingPlayback: Equatable, Sendable { case playing, paused, stopped }

/// Spotify's dictionary can only switch repeat on and off; Apple Music can also repeat one song.
enum LuskoNowPlayingRepeat: Equatable, Sendable {
    case off, all, one

    func next(for app: LuskoNowPlayingApp) -> LuskoNowPlayingRepeat {
        switch self {
        case .off: return .all
        case .all: return app == .music ? .one : .off
        case .one: return .off
        }
    }
}

struct LuskoNowPlayingTrack: Equatable, Sendable {
    /// The player's own id for the song, or its words when it gives none. A cover belongs to one of these.
    var id: String
    var title: String
    var artist: String?
    var album: String?
    /// Seconds. Nil for a radio station or a player that does not say.
    var duration: Double?
    /// Spotify only: where the cover is. Apple Music hands over the picture itself.
    var coverAddress: String?
}

struct LuskoNowPlayingReading: Equatable, Sendable {
    enum Control: Hashable, Sendable { case playPause, next, previous, seek, shuffle, repeats }

    var app: LuskoNowPlayingApp
    var playback: LuskoNowPlayingPlayback
    var track: LuskoNowPlayingTrack?
    /// Seconds into the song at `sampledAt`.
    var position: Double?
    var sampledAt: Date
    /// Nil when the player does not say: its button is then not drawn.
    var shuffle: Bool?
    var repeatMode: LuskoNowPlayingRepeat?
    /// What the player's dictionary declares. A control that is not here is hidden, never shown broken.
    var controls: Set<Control>

    var isPlaying: Bool { playback == .playing }

    /// The position now, carried forward from the last reading while the song plays.
    func position(at date: Date) -> Double? {
        guard let position else { return nil }
        let moved = position + (isPlaying ? max(0, date.timeIntervalSince(sampledAt)) : 0)
        return max(0, min(moved, track?.duration ?? moved))
    }

    /// 0 to 1, or nil when there is no length to measure against.
    func fraction(at date: Date) -> Double? {
        guard let duration = track?.duration, duration > 0, let position = position(at: date) else { return nil }
        return min(1, position / duration)
    }

    /// The same thing to look at: only the clock moved, and it moved as expected. Such a reading is not published, so
    /// an ordinary poll redraws nothing.
    func showsTheSame(as other: LuskoNowPlayingReading) -> Bool {
        var a = self, b = other
        a.sampledAt = b.sampledAt
        a.position = nil
        b.position = nil
        guard a == b else { return false }
        switch (position, other.position(at: sampledAt)) {
        case (nil, nil): return true
        case let (now?, expected?): return abs(now - expected) < 1.5
        default: return false
        }
    }
}

/// Whether macOS lets Lusko control the player (Automation, asked once per player).
enum LuskoNowPlayingAccess: Equatable, Sendable {
    case granted
    /// Not asked yet. Lusko asks only when a button says so.
    case ask
    case denied
    /// The player is not open, or macOS gave no answer.
    case unknown
}

struct LuskoNowPlayingStatus: Equatable, Sendable {
    var app: LuskoNowPlayingApp
    var installed = false
    var running = false
    var access = LuskoNowPlayingAccess.unknown
    var reading: LuskoNowPlayingReading?
    /// The player's own notification said it is playing. Known even before access is granted.
    var announcedPlaying = false
    /// When this player last went from not playing to playing.
    var startedAt: Date?
}

/// The one state every style draws.
enum LuskoNowPlayingState: Equatable, Sendable {
    /// Both players are switched off in the settings.
    case noPlayers
    /// No player is open. The ones that are installed can be opened from the card.
    case closed([LuskoNowPlayingApp])
    /// macOS has not been asked yet.
    case ask(LuskoNowPlayingApp)
    case blocked(LuskoNowPlayingApp)
    /// Open and allowed, with nothing on.
    case idle(LuskoNowPlayingApp)
    case track(LuskoNowPlayingReading)

    var app: LuskoNowPlayingApp? {
        switch self {
        case .noPlayers, .closed: return nil
        case .ask(let app), .blocked(let app), .idle(let app): return app
        case .track(let reading): return reading.app
        }
    }

    var reading: LuskoNowPlayingReading? {
        if case .track(let reading) = self { return reading }
        return nil
    }

    var track: LuskoNowPlayingTrack? { reading?.track }
    var isPlaying: Bool { reading?.isPlaying == true }
}

enum LuskoNowPlayingChooser {
    /// How much a player has to say, highest first. Only equal players are settled by preference.
    private static func rank(_ status: LuskoNowPlayingStatus) -> Int {
        guard status.running else { return -1 }
        switch status.access {
        case .granted:
            guard let reading = status.reading, reading.track != nil else { return 1 }
            return reading.isPlaying ? 6 : 4
        // Playing where Lusko cannot see it yet beats a paused song in the other player.
        case .ask: return status.announcedPlaying ? 5 : 3
        case .denied: return status.announcedPlaying ? 2 : 0
        case .unknown: return 0
        }
    }

    /// - Parameters:
    ///   - statuses: the players that are switched on.
    ///   - preferred: the player to show when both are playing; nil is whichever started last.
    ///   - pinned: the player picked by hand in the card. It holds until it closes or the other one starts.
    ///   - last: the player shown until now, kept when nothing else decides.
    static func choose(_ statuses: [LuskoNowPlayingStatus], preferred: LuskoNowPlayingApp? = nil,
                       pinned: LuskoNowPlayingApp? = nil, last: LuskoNowPlayingApp? = nil) -> LuskoNowPlayingState {
        guard !statuses.isEmpty else { return .noPlayers }
        let open = statuses.filter(\.running)
        guard !open.isEmpty else { return .closed(statuses.filter(\.installed).map(\.app)) }
        if let pinned, let status = open.first(where: { $0.app == pinned }) { return state(of: status) }
        let best = open.map(rank).max() ?? 0
        let equal = open.filter { rank($0) == best }
        guard equal.count > 1 else { return state(of: equal[0]) }
        if let preferred, let status = equal.first(where: { $0.app == preferred }) { return state(of: status) }
        if best == 6, let latest = equal.max(by: { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }),
           Set(equal.map { $0.startedAt ?? .distantPast }).count > 1 {
            return state(of: latest)
        }
        return state(of: equal.first { $0.app == last } ?? equal[0])
    }

    static func state(of status: LuskoNowPlayingStatus) -> LuskoNowPlayingState {
        guard status.running else { return .closed(status.installed ? [status.app] : []) }
        switch status.access {
        case .ask: return .ask(status.app)
        case .denied: return .blocked(status.app)
        case .granted, .unknown:
            guard let reading = status.reading, reading.track != nil else { return .idle(status.app) }
            return .track(reading)
        }
    }
}

/// How often to look when no notification arrives: it catches a scrub made in the player's own window. With no player
/// open there is no timer at all.
enum LuskoNowPlayingPace {
    static func interval(anyRunning: Bool, playing: Bool, watched: Bool) -> TimeInterval? {
        guard anyRunning else { return nil }
        if watched { return 2 }
        return playing ? 5 : 15
    }
}

enum LuskoNowPlayingClock {
    /// "3:07", or "1:02:03" past an hour.
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let whole = Int(max(0, min(seconds, 604_800)))
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
