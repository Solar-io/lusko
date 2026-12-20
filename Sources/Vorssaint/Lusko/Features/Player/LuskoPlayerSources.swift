// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. Turns a classified link into queue entries, and the defaults the player's pill is switched
// by. Pure: the uid generator and the clock are parameters, so a test pins every value.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerSources {
    /// What adding a link did, for the panel to say in one line.
    enum Addition: Equatable, Sendable {
        case queued(count: Int, lane: LuskoPlayerLane)
        case rejected
    }

    /// A single video. Its title is a placeholder until the resolver reads the real one.
    static func videoEntry(videoID: String, uid: String) -> LuskoPlayerEntry {
        LuskoPlayerEntry(uid: uid, kind: .video, sourceURL: LuskoPlayerURL.watchURL(videoID: videoID),
                         title: videoID, artist: nil, thumbnailURL: nil, duration: nil, originID: nil)
    }

    /// A live or direct stream. Its title is the host until metadata says otherwise.
    static func streamEntry(url: URL, uid: String, originID: String? = nil) -> LuskoPlayerEntry {
        LuskoPlayerEntry(uid: uid, kind: .stream, sourceURL: url.absoluteString,
                         title: url.host ?? url.absoluteString, artist: nil, thumbnailURL: nil,
                         duration: nil, originID: originID)
    }

    /// Entries for an expanded playlist. `makeUID` is called once per entry.
    static func playlistEntries(_ playlist: LuskoPlayerPlaylist, originID: String,
                                makeUID: () -> String) -> [LuskoPlayerEntry] {
        playlist.entries.map { entry in
            LuskoPlayerEntry(uid: makeUID(), kind: .video,
                             sourceURL: LuskoPlayerURL.watchURL(videoID: entry.videoID),
                             title: entry.title, artist: entry.artist,
                             thumbnailURL: entry.thumbnailURL ?? LuskoPlayerURL.thumbnailURL(videoID: entry.videoID),
                             duration: entry.duration, originID: originID)
        }
    }

    /// The saved-source row a playlist or stream adds. Nil for a single video, which is not kept.
    static func savedSource(for source: LuskoPlayerSource, id: String, title: String) -> LuskoPlayerSavedSource? {
        switch source {
        case .video:
            return nil
        case .playlist(let playlistID):
            return LuskoPlayerSavedSource(id: id, kind: .playlist,
                                          sourceURL: LuskoPlayerURL.playlistURL(playlistID: playlistID), title: title)
        case .stream(let url):
            return LuskoPlayerSavedSource(id: id, kind: .stream, sourceURL: url.absoluteString, title: title)
        }
    }
}

enum LuskoPlayerDefaults {
    /// The menu bar pill is on once the feature is installed, so installing the Player puts it somewhere you
    /// can see. It can be turned off in Settings; the player then lives on its Settings page only.
    static let pillEnabledKey = "mixerPlayerPillEnabled"

    /// Every player preference, registered with its first-run value. Registering is what puts a key into
    /// a Settings backup (`SettingsBackupSupport.exportKeys()` starts from the registered keys), so the
    /// pill switch AND the appearance choices travel to a new Mac or a fresh install with the backup.
    /// An explicit choice is stored over the registered value, so it is never reset by an update, by
    /// uninstalling the Player feature, or by installing it again (docs/lusko/WPP-PLAYER.md, "Settings
    /// that last").
    static var registered: [String: Any] {
        let first = LuskoPlayerLayoutOptions()
        return [
            pillEnabledKey: true,
            LuskoPlayerLayoutDefaults.pillStyleKey: first.pillStyle.rawValue,
            LuskoPlayerLayoutDefaults.pillArtworkKey: first.showPillArtwork,
            LuskoPlayerLayoutDefaults.panelArtworkKey: first.showPanelArtwork,
            LuskoPlayerLayoutDefaults.showPlaylistKey: first.showPlaylist,
            LuskoPlayerLayoutDefaults.panelLayoutKey: first.panelLayout.rawValue,
            LuskoPlayerLayoutDefaults.panelTabKey: first.panelTab.rawValue,
            LuskoPlayerLayoutDefaults.feedURLKey: first.feedURL,
        ]
    }

    /// The preference keys the player owns, for the tests that pin what survives an uninstall.
    static var ownedKeys: Set<String> { Set(registered.keys) }

    static func pillEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: pillEnabledKey)
    }
}
