// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The audio player as a Lusko feature (docs/lusko/WPP-PLAYER.md). Ships UNINSTALLED: the
// owner opts in from the hub, like the Downloader.
//
// `settingsPageID` is a CLAIM, made good by `Surface/LuskoPlayerSurface.swift`. There is no panel
// section: the player's UI is the menu bar pill and the panel it drops down, owned by the Live side.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import Foundation

enum LuskoPlayerFeature: LuskoFeatureKind {
    static let descriptor = LuskoFeatureDescriptor(
        id: "player",
        group: .tools,
        symbolName: "music.note",
        title: LuskoPlayerStrings.title,
        summary: LuskoPlayerStrings.summary,
        // No enable key of its own: playing is an explicit action. The pill is a preference.
        enabledKeys: [],
        permissions: [],
        energy: .idle,
        availableByDefault: false,
        settingsPageID: "player",
        panelSectionID: nil,
        isInstanced: false)

    /// One menu bar item, present only while the pill is switched on and the feature is installed.
    static func instances() -> [LuskoFeatureInstance] {
        instances(pillEnabled: LuskoPlayerDefaults.pillEnabled())
    }

    /// The pure form: the status item's presence is a function of the toggle, nothing else.
    static func instances(pillEnabled: Bool) -> [LuskoFeatureInstance] {
        [LuskoFeatureInstance.sole(descriptor, wantsStatusItem: pillEnabled)]
    }
}

enum LuskoPlayerStrings {
    static let title = "Player"
    static let summary = "Plays the audio of a YouTube video, playlist or live stream from the menu bar. Audio only."

    static let settingsPillToggle = "Show the player in the menu bar"
    static let settingsPillNote = "Click it in the menu bar to open the full player. With this off, the player is only here in Settings."
    static let settingsEngineMissing = "The bundled yt-dlp is missing from this build, so the player cannot load audio."
    static let settingsSourcesSection = "Saved sources"
    static let settingsNoSources = "Playlists and streams you add are kept here."
    static let settingsSourcesNote = "Removing a source also takes its tracks out of the queue or Live."

    static let settingsAppearanceSection = "Menu bar"
    static let settingsPreviewLabel = "Preview"
    static let settingsPillStyle = "Style"
    static let pillStyleFull = "Full"
    static let pillStyleCompact = "Compact"
    static let pillStyleIcon = "Icon only"
    static let pillStyleFullNote = "Artwork, title, artist, play and next."
    static let pillStyleCompactNote = "Title and play. Takes less room."
    static let pillStyleIconNote = "One small icon that shows playing, paused or live."
    static let settingsPillArtwork = "Show artwork"
    static let settingsPillArtworkNote = "Only the full style shows artwork."
    static let settingsPanelSection = "Player panel"
    static let settingsPanelArtwork = "Show artwork"
    static let settingsShowPlaylist = "Show the playlist"
    static let settingsShowPlaylistNote = "When off, the add field and the Queue and Live switch stay."
    static let settingsFeedURL = "Playlist feed address"
    static let settingsFeedURLNote = "An index.json of playlists on a server you trust. Blank shows no feed. It is read when the player starts and when you refresh."
    static let settingsFeedURLPlaceholder = "https://example.com/playlists/index.json"
    static let settingsFeedURLInvalid = "That is not a usable address. Use an https address that ends in .json."
    static let settingsPanelLayout = "Layout"
    static let panelLayoutCombined = "Combined"
    static let panelLayoutSeparate = "Separate views"
    static let panelLayoutCombinedNote = "One column: add, now playing and the playlist together."
    static let panelLayoutSeparateNote = "Now Playing and Playlist are two views. Switch with the tabs at the top."
    static let settingsPlayerSection = "Player"
    static let settingsPlayerNote = "This is the same player the menu bar opens, and it changes as you change the options above."
    static let settingsTroubleshootingSection = "Troubleshooting"
    static let settingsTroubleshootingNote = "What the player and the output device report. Useful when nothing is audible."
    static let nowPlayingTab = "Now Playing"
    static let playlistTab = "Playlist"

    static let pillEngineMissing = "yt-dlp missing"
    static let pillFailed = "Could not play"
    static let failedTitle = "That track would not play"
    static let failedDetail = "It was skipped. Pick another track, or paste a new link."
    static let emptyTitle = "Nothing is playing"
    static let emptyDetail = "Add a YouTube video, a playlist or a live stream to start listening."
    static let emptyDetailWithItems = "Pick a track in the playlist, or paste a new link."
    static let loadingLabel = "Loading…"
    static let liveCaption = "Live stream. Seeking is off."
    static let failedLabel = "This track would not play."
    static let tryAgainAction = "Try again"
    static let addAction = "Add"
    static let playAction = "Play"
    static let pauseAction = "Pause"
    static let nextAction = "Next track"
    static let openAction = "Open the player"
    static let volumeLabel = "Volume"
    static let seekLabel = "Position"
    static func upNextCount(_ count: Int) -> String { "\(count) up next" }

    static let addPlaceholder = "Paste a link"

    // Playlist management.
    static let pasteAction = "Paste"
    static let pasteHelp = "Paste the link on the clipboard"
    static let queueSection = "Queue"
    static let savedSection = "Saved"
    static let liveSection = "Live"
    static let shuffleAction = "Shuffle up next"
    static let shuffled = "Shuffled the tracks after this one."
    static let clearQueueAction = "Clear queue"
    static let queueCleared = "Queue cleared."
    static let undoAction = "Undo"
    static let playNextAction = "Play next"
    static let moreActions = "More"
    static let removeSelected = "Remove"
    static func selectedCount(_ count: Int) -> String { "\(count) selected" }
    static let savedEmpty = "Playlists and streams you add are kept here, so you can play them again in one click."
    static let queueEmpty = "The queue is empty. Paste a video or playlist link above to fill it."
    static let liveEmpty = "No live streams yet. Paste a stream link above, or play one from Saved."
    static let sourcePlay = "Play"
    static let sourceAddAll = "Add all to queue"
    static let sourceRefresh = "Refresh"
    static let sourceAddToLive = "Add to Live"
    static let sourceRename = "Rename"
    static let sourceRemove = "Remove"
    static let renameDone = "Done"
    static let nowPlayingRow = "Now playing"
    static func addedVideo(_ title: String) -> String { "Added “\(title)” to the queue." }
    static func addedLiveVideo(_ title: String) -> String { "“\(title)” is live, so it went to Live." }
    static func addedPlaylist(count: Int, title: String) -> String {
        count == 0 ? "Everything from “\(title)” is already in the queue."
                   : "Added \(count) \(count == 1 ? "video" : "videos") from “\(title)” to the queue."
    }
    static func addedStream(_ title: String) -> String { "“\(title)” is under Live and Saved." }
    static func refreshing(_ title: String) -> String { "Checking “\(title)” for new videos…" }
    static func refreshed(count: Int, title: String) -> String {
        count == 0 ? "“\(title)” has nothing new." : "Added \(count) new \(count == 1 ? "video" : "videos") from “\(title)”."
    }
    static let addRejected = "That does not look like a YouTube or stream URL."
    static let addQueued = "Added to the queue."
    static let addLive = "Saved to Live."
    static let addExpanding = "Reading the playlist…"
    static let addReading = "Reading the video…"
    static let addPlaylistEmpty = "That playlist has no playable videos."

    static let engineMissingTitle = "yt-dlp is missing"
    static let engineMissingDetail = "This build does not include yt-dlp, so nothing can play. Install a build that includes the Downloader engine."
    static let nothingQueued = "Nothing queued after this."
    static let emptyQueue = "The queue is empty. Paste a link above to add one."
    static let emptyLive = "No live streams saved yet. Paste a stream link above."
    static let upNext = "Up next"
    static let streamsHeader = "Streams"
    static let skipped = "Skipped a track that would not play."
    static let liveLabel = "LIVE"
    static let loveLabel = "Love it"
    static let notForMeLabel = "Not for me"
    static let queueTab = "Queue"
    static let liveTab = "Live"
    static let removeAction = "Remove"
    static let removeSourceAction = "Remove source"
    static let nowPlayingFallbackArtist = "YouTube"
    static let lovedNotice = "Noted: you love it."
    static let notForMeNotice = "Noted: not for you."
}
