// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. How wide the menu bar pill may be, and how big its parts are. A status item wider than the menu
// bar's room is silently refused by macOS, so the pill's width is capped and its labels truncate inside
// that cap. The glyphs and artwork are sized to the menu bar's cap height, not to fill it. Pure, so the
// caps and sizes are pinned by tests (docs/lusko/WPP-PLAYER.md).
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import CoreGraphics

enum LuskoPlayerPillLayout {
    /// The narrowest a full or compact pill is, so the play and next buttons are never squeezed out.
    static let minimumLength: CGFloat = 48
    /// The narrowest an icon-only pill is: the glyph plus its insets.
    static let iconMinimumLength: CGFloat = 18
    /// The widest the item may be. Anything wider and macOS 26 declines to place it at all.
    static let maximumLength: CGFloat = 220
    /// Caps on the labels' widths. The title truncates first; the artist is shorter.
    static let titleMax: CGFloat = 120
    static let artistMax: CGFloat = 90
    /// Artwork is a square of this side, a little under the menu bar's height so it keeps a margin above
    /// and below, with a small corner radius.
    static let artworkSide: CGFloat = 16
    static let artworkRadius: CGFloat = 4
    /// The point size of the transport glyphs (play, pause, next). Smaller than the 12 pt title, so the
    /// title leads and the buttons read as controls beside it.
    static let glyphPoints: CGFloat = 10
    /// The point size of the state glyph (note, warning) beside the title. Small on purpose: it labels
    /// the title, it is not a picture.
    static let stateGlyphPoints: CGFloat = 9
    /// The chevron that says "click to open": the quietest part of the pill.
    static let chevronPoints: CGFloat = 8
    /// The point size of the icon-only form's glyph. It stands alone, so it is the size of the system's
    /// own menu bar glyphs, no larger.
    static let iconGlyphPoints: CGFloat = 13
    /// A transport button's hit area: wide enough to click, as tall as the pill.
    static let buttonWidth: CGFloat = 18
    /// The gap between items, and the insets at each end.
    static let spacing: CGFloat = 5
    static let leadingInset: CGFloat = 5
    static let trailingInset: CGFloat = 3
    static let iconInset: CGFloat = 4
    /// The progress line under a playing track.
    static let progressHeight: CGFloat = 2
    /// The pill's height. The content is centred on it, so every part shares one centre line.
    static let height: CGFloat = 22

    /// The narrowest the artist may be and still be shown. Narrower than this it would be a lone "…".
    static let artistMinimum: CGFloat = 36

    /// The width of a full playing pill without its two labels: insets, artwork, the gaps, play, next
    /// and the chevron. Whatever is left under the 220 pt cap is the labels' budget.
    static func fullFixedWidth(artwork: Bool) -> CGFloat {
        leadingInset + (artwork ? artworkSide + spacing : 0)
            + 4 + spacing                       // title to artist, artist to play
            + buttonWidth + 2 + buttonWidth + 1 // play, next, their gaps
            + 12 + trailingInset                // chevron, end inset
    }

    /// How wide the title and the artist are drawn. The title is what you look for, so it is served
    /// first, up to its own cap; the artist takes what is left, and is left out entirely rather than
    /// squeezed below `artistMinimum`. Nil artist means "do not show it".
    /// `reserved` is room for a part that must always show beside the title (the word "Live").
    static func labelWidths(titleNatural: CGFloat, artistNatural: CGFloat, artwork: Bool,
                            reserved: CGFloat = 0) -> (title: CGFloat, artist: CGFloat?) {
        let budget = maximumLength - fullFixedWidth(artwork: artwork) - reserved
        let title = min(titleNatural, titleMax, budget)
        let room = budget - title
        let wanted = min(artistNatural, artistMax)
        guard wanted > 0, room >= min(wanted, artistMinimum) else { return (title, nil) }
        return (title, min(wanted, room))
    }

    /// The status item's length for the pill's fitting width, held inside the allowed range.
    static func itemLength(fitting: CGFloat) -> CGFloat {
        min(max(fitting, minimumLength), maximumLength)
    }

    /// The length for a style. An icon pill takes its natural width (the glyph and its insets), held
    /// inside its own minimum and the shared cap; the other styles use the content-width rule above.
    static func itemLength(fitting: CGFloat, style: LuskoPlayerPillStyle) -> CGFloat {
        switch style {
        case .icon: return min(max(fitting, iconMinimumLength), maximumLength)
        case .full, .compact: return itemLength(fitting: fitting)
        }
    }

    /// The glyph for the one-icon pill: a note with nothing loaded, otherwise the play or pause state.
    static func iconSymbol(hasEntry: Bool, isPlaying: Bool) -> String {
        iconSymbol(hasEntry ? (isPlaying ? .playing : .paused) : .empty)
    }

    /// The glyph for the one-icon pill in each state. It shows what is happening, not a button: playing
    /// is a waveform (sound is coming out), paused is the pause bars, live is the broadcast mark, loading
    /// is an ellipsis, and both failures are a warning triangle.
    static func iconSymbol(_ state: LuskoPlayerPillState) -> String {
        switch state {
        case .empty: return "music.note"
        case .loading: return "ellipsis"
        case .playing: return "waveform"
        case .paused: return "pause.fill"
        case .live: return "dot.radiowaves.left.and.right"
        case .error, .engineMissing: return "exclamationmark.triangle"
        }
    }

    /// The small glyph beside the title when there is no track to picture.
    static func stateSymbol(_ state: LuskoPlayerPillState) -> String {
        switch state {
        case .error, .engineMissing: return "exclamationmark.triangle.fill"
        case .empty, .loading, .playing, .paused, .live: return "music.note"
        }
    }

    /// The pill's label when there is no track title to show; nil means "use the track's title".
    static func idleTitle(_ state: LuskoPlayerPillState) -> String? {
        switch state {
        case .empty: return LuskoPlayerStrings.title
        case .engineMissing: return LuskoPlayerStrings.pillEngineMissing
        case .loading, .playing, .paused, .live, .error: return nil
        }
    }

    /// The pill's words: the idle wording, else the track's title, else (a failure whose track has gone)
    /// the plain failure line.
    static func pillTitle(_ state: LuskoPlayerPillState, entryTitle: String?) -> String {
        if let idle = idleTitle(state) { return idle }
        if let entryTitle, !entryTitle.isEmpty { return entryTitle }
        return state == .error ? LuskoPlayerStrings.pillFailed : LuskoPlayerStrings.title
    }

    /// Whether the thin progress line shows: only for a track with a known length that is playing or paused.
    static func showsProgress(_ state: LuskoPlayerPillState, style: LuskoPlayerPillStyle) -> Bool {
        guard style != .icon else { return false }
        return state == .playing || state == .paused
    }

    /// The one sentence VoiceOver reads for the pill, whatever style is showing.
    static func accessibilityLabel(state: LuskoPlayerPillState, title: String?, artist: String?) -> String {
        let track = [title, artist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        switch state {
        case .empty: return "Player, nothing playing"
        case .engineMissing: return "Player, yt-dlp is missing"
        case .error: return track.isEmpty ? "Player, a track would not play" : "Player, \(track) would not play"
        case .loading: return "Player, loading \(track)"
        case .playing: return "Player, playing \(track)"
        case .paused: return "Player, paused, \(track)"
        case .live: return "Player, playing live, \(track)"
        }
    }
}
