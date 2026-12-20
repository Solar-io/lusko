// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The player's appearance options and the layout decisions they drive, as pure values: which
// options are set (and how they are persisted), which blocks the panel shows for them, and which
// items the menu bar pill shows and how long it is. Nothing here draws. The AppKit pill and the SwiftUI
// panel read these answers, so every visible combination is pinned by a test without a window
// (docs/lusko/WPP-PLAYER.md, "Appearance").
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import CoreGraphics
import Foundation

/// How the menu bar pill looks. `full` is the pill as it has always been; `compact` is the title and play;
/// `icon` collapses the pill to one glyph whose click still opens the panel.
enum LuskoPlayerPillStyle: String, CaseIterable, Equatable, Sendable {
    case full
    case compact
    case icon
}

/// How the panel arranges its blocks. `combined` is one column; `separate` splits it into two views.
enum LuskoPlayerPanelLayout: String, CaseIterable, Equatable, Sendable {
    case combined
    case separate
}

/// The two views of the separate layout: the now-playing block, or the playlist (add field, lanes, Up next).
enum LuskoPlayerPanelTab: String, CaseIterable, Equatable, Sendable {
    case nowPlaying
    case playlist
}

/// Every appearance option. The defaults are the first-run player: the full pill with artwork, artwork in
/// the panel, the playlist shown, and the panel split into Now Playing and Playlist views, so the add field
/// and the list never crowd what is playing (solar.io, 2026-10-28). `panelTab` is remembered too, so a reopened
/// panel comes back on the view it was left on.
struct LuskoPlayerLayoutOptions: Equatable, Sendable {
    var pillStyle: LuskoPlayerPillStyle = .full
    var showPillArtwork = true
    var showPanelArtwork = true
    var showPlaylist = true
    var panelLayout: LuskoPlayerPanelLayout = .separate
    var panelTab: LuskoPlayerPanelTab = .nowPlaying
    /// The address of a playlist feed (an `index.json`) to list under Saved. Blank by default: no feed is built in,
    /// and nothing is fetched until the person sets one.
    var feedURL = ""
}

/// The persisted form of `LuskoPlayerLayoutOptions`. A missing or unreadable value reads as the default,
/// so an older or hand-edited preference never breaks the player.
enum LuskoPlayerLayoutDefaults {
    static let pillStyleKey = "mixerPlayerPillStyle"
    static let pillArtworkKey = "mixerPlayerPillArtwork"
    static let panelArtworkKey = "mixerPlayerPanelArtwork"
    static let showPlaylistKey = "mixerPlayerShowPlaylist"
    static let panelLayoutKey = "mixerPlayerPanelLayout"
    static let panelTabKey = "mixerPlayerPanelTab"
    static let feedURLKey = "mixerPlayerFeedURL"

    static func load(_ defaults: UserDefaults = .standard) -> LuskoPlayerLayoutOptions {
        let fallback = LuskoPlayerLayoutOptions()
        return LuskoPlayerLayoutOptions(
            pillStyle: (defaults.string(forKey: pillStyleKey)).flatMap(LuskoPlayerPillStyle.init(rawValue:)) ?? fallback.pillStyle,
            showPillArtwork: bool(defaults, pillArtworkKey) ?? fallback.showPillArtwork,
            showPanelArtwork: bool(defaults, panelArtworkKey) ?? fallback.showPanelArtwork,
            showPlaylist: bool(defaults, showPlaylistKey) ?? fallback.showPlaylist,
            panelLayout: (defaults.string(forKey: panelLayoutKey)).flatMap(LuskoPlayerPanelLayout.init(rawValue:)) ?? fallback.panelLayout,
            panelTab: (defaults.string(forKey: panelTabKey)).flatMap(LuskoPlayerPanelTab.init(rawValue:)) ?? fallback.panelTab,
            feedURL: defaults.string(forKey: feedURLKey) ?? fallback.feedURL)
    }

    static func save(_ options: LuskoPlayerLayoutOptions, _ defaults: UserDefaults = .standard) {
        defaults.set(options.pillStyle.rawValue, forKey: pillStyleKey)
        defaults.set(options.showPillArtwork, forKey: pillArtworkKey)
        defaults.set(options.showPanelArtwork, forKey: panelArtworkKey)
        defaults.set(options.showPlaylist, forKey: showPlaylistKey)
        defaults.set(options.panelLayout.rawValue, forKey: panelLayoutKey)
        defaults.set(options.panelTab.rawValue, forKey: panelTabKey)
        defaults.set(options.feedURL, forKey: feedURLKey)
    }

    private static func bool(_ defaults: UserDefaults, _ key: String) -> Bool? {
        defaults.object(forKey: key) as? Bool
    }
}

/// One block of the panel. The view draws each block; this type only says which are on screen, in order.
enum LuskoPlayerPanelBlock: Hashable, Sendable {
    /// The Now Playing | Playlist switch. Shown only in the separate layout.
    case tabs
    case engineNotice
    case addField
    /// One plain line in place of the now-playing blocks while nothing is loaded.
    case emptyState
    case artwork
    case title
    case seek
    case transport
    case upNext
    case laneSwitch
}

/// What the panel is showing besides the options: whether yt-dlp is there, whether a track is loaded in the
/// active lane, and whether that lane holds anything at all.
struct LuskoPlayerPanelContext: Equatable, Sendable {
    var engineAvailable = true
    var hasEntry = true
    var hasItems = true
}

enum LuskoPlayerLayout {
    /// The blocks the panel shows with a track loaded. Kept for callers that only know the engine state.
    static func panelBlocks(_ options: LuskoPlayerLayoutOptions, engineAvailable: Bool) -> [LuskoPlayerPanelBlock] {
        panelBlocks(options, LuskoPlayerPanelContext(engineAvailable: engineAvailable))
    }

    /// The blocks the panel shows, top to bottom.
    ///
    /// Combined: add field, then what is playing (or the empty line), then Up next (when shown and the lane
    /// has items) and the Queue | Live switch. Separate: the switch, then one view. Now Playing never shares
    /// a view with the playlist, and shares it with the add field only while nothing is loaded, so a first
    /// open has somewhere to paste a link.
    static func panelBlocks(_ options: LuskoPlayerLayoutOptions, _ context: LuskoPlayerPanelContext) -> [LuskoPlayerPanelBlock] {
        let notice: [LuskoPlayerPanelBlock] = context.engineAvailable ? [] : [.engineNotice]
        // With yt-dlp missing the notice already says why nothing plays, so there is no empty line under it.
        let playing: [LuskoPlayerPanelBlock] = context.hasEntry
            ? artworkBlocks(options) + nowPlayingBlocks
            : (context.engineAvailable ? [.emptyState] : [])
        switch options.panelLayout {
        case .combined:
            return notice
                + [.addField]
                + playing
                + (options.showPlaylist && context.hasItems ? [.upNext] : [])
                + [.laneSwitch]
        case .separate:
            switch options.panelTab {
            case .nowPlaying:
                return [.tabs] + notice + playing + (context.hasEntry || !context.engineAvailable ? [] : [.addField])
            case .playlist:
                return [.tabs] + notice + [.addField, .laneSwitch] + (options.showPlaylist ? [.upNext] : [])
            }
        }
    }

    private static let nowPlayingBlocks: [LuskoPlayerPanelBlock] = [.title, .seek, .transport]

    private static func artworkBlocks(_ options: LuskoPlayerLayoutOptions) -> [LuskoPlayerPanelBlock] {
        options.showPanelArtwork ? [.artwork] : []
    }

    /// The items a playing pill shows, left to right.
    static func pillItems(_ options: LuskoPlayerLayoutOptions) -> [LuskoPlayerPillItem] {
        pillItems(options, state: .playing)
    }

    /// The items the pill shows for a state, left to right. Transport buttons appear only when there is
    /// something to control, and the state glyph (note or warning) stands in for artwork when there is no
    /// track to show. Icon only is always one glyph; `LuskoPlayerPillLayout.iconSymbol` says which.
    static func pillItems(_ options: LuskoPlayerLayoutOptions, state: LuskoPlayerPillState) -> [LuskoPlayerPillItem] {
        switch options.pillStyle {
        case .icon:
            return [.icon]
        case .compact:
            switch state {
            case .empty, .engineMissing, .error: return [.glyph, .title]
            case .loading: return [.spinner, .title, .play]
            case .playing, .paused, .live: return [.title, .play]
            }
        case .full:
            let art: [LuskoPlayerPillItem] = options.showPillArtwork ? [.artwork] : []
            switch state {
            case .empty, .engineMissing: return [.glyph, .title]
            case .error: return [.glyph, .title, .play, .chevron]
            case .loading: return [.spinner, .title, .play, .next, .chevron]
            case .playing, .paused: return art + [.title, .artist, .play, .next, .chevron]
            case .live: return art + [.title, .live, .play, .next, .chevron]
            }
        }
    }
}

/// One item of the menu bar pill.
enum LuskoPlayerPillItem: Hashable, Sendable {
    case artwork
    /// The small state glyph shown when there is no track to picture: a note, or a warning.
    case glyph
    /// A small spinner while a track is being read or buffered.
    case spinner
    case title
    case artist
    /// The word "Live" in place of the artist, for a live stream.
    case live
    case play
    case next
    case chevron
    case icon
}

/// What the pill is telling you, in order of precedence: a missing yt-dlp, a track that would not
/// play (even once it has left the lane), nothing loaded, a track still loading, then live, playing or paused.
enum LuskoPlayerPillState: Hashable, Sendable {
    case empty
    case loading
    case playing
    case paused
    case live
    case error
    case engineMissing

    static func resolve(engineAvailable: Bool, hasEntry: Bool, isPlaying: Bool, isLoading: Bool,
                        isLive: Bool, failed: Bool) -> LuskoPlayerPillState {
        guard engineAvailable else { return .engineMissing }
        // A failure outlives its track: when the last track is skipped nothing is current any more, and
        // the pill must still say something went wrong rather than fall back to the quiet empty state.
        if failed { return .error }
        guard hasEntry else { return .empty }
        if isPlaying && isLoading { return .loading }
        if !isPlaying { return .paused }
        return isLive ? .live : .playing
    }
}

/// The player panel's chrome, taken from Lusko's own menu panel (`MenuPanelView`, `PanelCardModifier`
/// and its section switch) so the two are the same kind of thing: the same width, padding, gaps, card
/// and tab radii, and the same surface. solar.io, 2026-10-28: "I don't want the player to use a frosted
/// view. It should look like everything else in the menu bar." Pure, so drifting from the main panel's
/// numbers fails a test.
enum LuskoPlayerPanelChrome {
    /// What is behind the panel. `menuPanel` is the main panel's own surface (`View.panelGlassSurface()`
    /// with the popover hosting full-size content); `popoverMaterial` is the plain system popover the
    /// player used before, which showed the frosted, tinted material.
    enum Surface: Equatable, Sendable {
        case menuPanel
        case popoverMaterial
    }

    static let surface: Surface = .menuPanel
    /// The main panel is 332 pt wide with 12 pt padding and 12 pt between sections.
    static let width: CGFloat = 332
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 12
    /// `panelCard()`: 10 pt corners and 10 pt inside.
    static let cardRadius: CGFloat = 10
    static let cardPadding: CGFloat = 10
    /// The section switch: a 12 pt container with 4 pt padding around 8 pt tabs, 30 pt tall.
    static let tabBarRadius: CGFloat = 12
    static let tabRadius: CGFloat = 8
    static let tabHeight: CGFloat = 30
    static let tabBarPadding: CGFloat = 4
}

/// Which appearance the player's own surfaces use. solar.io, 2026-10-28: "We should use the dark interface all
/// of the time for this." The panel, its views and the player card in Settings are dark whatever the
/// system is set to; the menu bar pill is not on this list, because the menu bar draws it. Pure, so the
/// rule is a test, not a habit.
enum LuskoPlayerAppearance {
    enum Scheme: Equatable, Sendable {
        case light
        case dark
    }

    /// The scheme the player's surfaces resolve to for a given system scheme: always dark.
    static func panelScheme(system: Scheme) -> Scheme { .dark }

    /// The AppKit appearance name for the popover and hosted views (`NSAppearance.Name.darkAqua`).
    static let appearanceName = "NSAppearanceNameDarkAqua"

    /// The pill follows the menu bar: nil means "inherit", so macOS draws it light or dark as it likes.
    static let pillAppearanceName: String? = nil
}
