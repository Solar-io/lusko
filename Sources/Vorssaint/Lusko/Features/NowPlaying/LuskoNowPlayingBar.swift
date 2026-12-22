// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The menu bar item as data: which parts each style shows, how wide they are, and which part a click lands on. The item
// is drawn as ONE picture (`Live/LuskoNowPlayingBarImage.swift`), and the settings page draws the same one, so what it
// shows is what the menu bar gets. TEST-LINKED.

import Foundation

struct LuskoNowPlayingBar: Equatable {
    enum Target: Equatable { case card, previous, playPause, next }

    enum Part: Equatable {
        /// An SF Symbol, in the menu bar's own colour.
        case symbol(String)
        case text(String)
        /// The cover, or a note on a faint tile while there is none. Paused, it dims under a pause sign.
        case cover(paused: Bool)
    }

    struct Segment: Equatable {
        var part: Part
        var target: Target
        var x: Double
        var width: Double
        var enabled = true
    }

    private(set) var segments: [Segment] = []
    private(set) var width: Double = 0

    /// A button's own room. The menu bar is about 24 pt tall, so the width is what makes it easy to hit.
    static let buttonWidth = 36.0
    static let iconWidth = 28.0
    static let coverSide = 18.0
    static let arrowWidth = 24.0
    static let glyphWidth = 25.0
    static let edge = 6.0

    static let icon = "music.quarternote.3"

    private mutating func add(_ part: Part, _ target: Target, width: Double, enabled: Bool = true) {
        segments.append(Segment(part: part, target: target, x: self.width, width: width, enabled: enabled))
        self.width += width
    }

    private mutating func pad(_ points: Double) { width += points }

    /// - Parameters:
    ///   - room: the most the whole bar may take, for a preview; the menu bar has no such limit.
    ///   - measure: the width of a string in the menu bar's font.
    static func make(_ state: LuskoNowPlayingState, options: LuskoNowPlayingOptions, words: LuskoNowPlayingStrings,
                     room: Double = .infinity, measure: (String) -> Double) -> LuskoNowPlayingBar {
        var bar = LuskoNowPlayingBar()
        let track = state.track
        func cut(_ text: String, leaving after: Double) -> String {
            fit(text, into: max(0, min(options.textLength.points, room - bar.width - after)), measure: measure)
        }
        switch options.style {
        case .card:
            bar.add(.symbol(icon), .card, width: iconWidth)

        case .art:
            bar.add(track == nil ? .symbol(icon) : .cover(paused: !state.isPlaying), .card, width: iconWidth)

        case .text:
            guard let text = text(state, fields: options.textFields, words: words) else {
                bar.add(.symbol(icon), .card, width: iconWidth)
                break
            }
            bar.pad(edge)
            bar.add(.symbol(track != nil && !state.isPlaying ? "pause.fill" : icon), .card, width: glyphWidth)
            let fitted = cut(text, leaving: edge)
            bar.add(.text(fitted), .card, width: measure(fitted).rounded(.up))
            bar.pad(edge)

        case .buttons:
            let controls: Set<LuskoNowPlayingReading.Control>
            switch state {
            case .track(let reading): controls = reading.controls
            // Play alone: it is what starts a player that is open with nothing on.
            case .idle: controls = [.playPause]
            // No player to control, so three dead buttons would only take up room.
            case .noPlayers, .closed, .ask, .blocked:
                bar.add(.symbol(icon), .card, width: iconWidth)
                return bar
            }
            if track == nil || controls.contains(.previous) {
                bar.add(.symbol("backward.fill"), .previous, width: buttonWidth, enabled: controls.contains(.previous))
            }
            bar.add(.symbol(state.isPlaying ? "pause.fill" : "play.fill"), .playPause, width: buttonWidth,
                    enabled: controls.contains(.playPause))
            if track == nil || controls.contains(.next) {
                bar.add(.symbol("forward.fill"), .next, width: buttonWidth, enabled: controls.contains(.next))
            }
            if options.buttonsTitle, let track {
                bar.pad(2)
                let fitted = cut(track.title, leaving: arrowWidth)
                bar.add(.text(fitted), .card, width: measure(fitted).rounded(.up))
            }
            bar.add(.symbol("chevron.down"), .card, width: arrowWidth)
        }
        return bar
    }

    /// The bar at exactly `width`, with empty room at its end, or nil when it needs more than that.
    func held(to width: Double) -> LuskoNowPlayingBar? {
        guard self.width <= width else { return nil }
        var bar = self
        bar.width = width
        return bar
    }

    /// What the text style writes, or nil for the icon alone.
    static func text(_ state: LuskoNowPlayingState, fields: LuskoNowPlayingTextFields,
                     words: LuskoNowPlayingStrings) -> String? {
        if case .ask = state { return words.barAllow }
        guard let track = state.track else { return nil }
        let parts: [String?]
        switch fields {
        case .title: parts = [track.title]
        case .artistTitle: parts = [track.artist, track.title]
        case .artistTitleAlbum: parts = [track.artist, track.title, track.album]
        }
        return parts.compactMap { $0 }.joined(separator: " – ")
    }

    /// The most of `text` that fits, ending in an ellipsis when something was left out.
    static func fit(_ text: String, into points: Double, measure: (String) -> Double) -> String {
        guard measure(text) > points else { return text }
        let characters = Array(text)
        func cut(_ count: Int) -> String {
            String(characters.prefix(count)).trimmingCharacters(in: CharacterSet(charactersIn: " –")) + "…"
        }
        var low = 0, high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            if measure(cut(middle)) <= points { low = middle } else { high = middle - 1 }
        }
        return cut(low)
    }

    /// What a click at `x` does. Nil on a button that cannot act now; anything that is not a button opens the card.
    func target(atX x: Double) -> Target? {
        guard let segment = segments.first(where: { x >= $0.x && x < $0.x + $0.width }) else { return .card }
        return segment.enabled ? segment.target : nil
    }
}
