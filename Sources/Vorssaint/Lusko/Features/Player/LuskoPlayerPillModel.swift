// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P. The decisions behind the menu bar pill, with no AppKit in them: what the pill shows (content),
// where each part sits and how wide the item is (geometry), which part a click lands on (hit target),
// and when the pill is worth repainting at all (repaint gate).
//
// The pill is ONE custom-drawn view. On macOS 26 every display's menu bar holds a replicant of a status
// item, and anything that dirties the button's view tree (a layout pass, a constraint solve, a layer
// change, an animating spinner) re-snapshots every replicant: `-[NSStatusItem _updateReplicants]` held
// the main thread at ~90% with the old NSStackView pill, even paused, because the player publishes its
// time every half second and each publish re-set the progress layer's frame. So the rules here are:
// draw only when something the pill shows changed, and repaint the progress line at most once a second.
//
// TEST-LINKED (build.sh's `Features/*/*.swift` glob).

import CoreGraphics

/// Everything the pill shows, as plain values. Two equal contents draw the same pill.
struct LuskoPlayerPillContent: Equatable {
    enum Tint: Equatable { case none, red, orange }

    var state: LuskoPlayerPillState
    var style: LuskoPlayerPillStyle
    /// The parts to draw, left to right. The artist is already dropped when there is none to show.
    var items: [LuskoPlayerPillItem]
    var title: String
    var artist: String
    var artworkURL: String?
    var isPlaying: Bool
    var playEnabled: Bool
    var nextEnabled: Bool
    var showsProgress: Bool
    var spoken: String

    static func make(options: LuskoPlayerLayoutOptions, state: LuskoPlayerPillState, entryTitle: String?,
                     entryArtist: String?, thumbnailURL: String?, duration: Double?, isPlaying: Bool,
                     engineAvailable: Bool, hasNext: Bool) -> LuskoPlayerPillContent {
        let artist = entryArtist ?? ""
        let items = LuskoPlayerLayout.pillItems(options, state: state).filter { $0 != .artist || !artist.isEmpty }
        return LuskoPlayerPillContent(
            state: state, style: options.pillStyle, items: items,
            title: LuskoPlayerPillLayout.pillTitle(state, entryTitle: entryTitle), artist: artist,
            artworkURL: thumbnailURL, isPlaying: isPlaying, playEnabled: engineAvailable,
            nextEnabled: engineAvailable && hasNext,
            showsProgress: LuskoPlayerPillLayout.showsProgress(state, style: options.pillStyle) && (duration ?? 0) > 0,
            spoken: LuskoPlayerPillLayout.accessibilityLabel(state: state, title: entryTitle, artist: entryArtist))
    }

    /// Paused and idle read quieter than playing, so the state shows without reading the glyphs. The menu
    /// bar recolours label colour for its own background but not the secondary colours, so quieter is
    /// label colour at lower alpha.
    var titleAlpha: CGFloat {
        switch state {
        case .playing, .live, .loading, .error, .engineMissing: return 1
        case .empty, .paused: return 0.7
        }
    }

    var tint: Tint {
        switch state {
        case .engineMissing: return .red
        case .error: return .orange
        default: return .none
        }
    }

    var playSymbol: String { isPlaying ? "pause.fill" : "play.fill" }
    var showsSpinner: Bool { items.contains(.spinner) }
}

/// The natural (untruncated) widths of the three text parts, measured by the view with the pill's fonts.
struct LuskoPlayerPillMeasure: Equatable {
    var title: CGFloat = 0
    var artist: CGFloat = 0
    var live: CGFloat = 0
}

/// What a click on the pill lands on.
enum LuskoPlayerPillTarget: Equatable {
    case play, next, chevron
    /// Anywhere else: opens the panel.
    case body
    /// A button that is drawn but disabled: the click does nothing.
    case disabled
}

/// Where each part sits, in a box `length` wide and `LuskoPlayerPillLayout.height` tall, origin bottom left.
struct LuskoPlayerPillGeometry: Equatable {
    struct Part: Equatable {
        var item: LuskoPlayerPillItem
        var frame: CGRect
    }

    var parts: [Part]
    /// The status item's length for this pill: the content, held inside the placeable range.
    var length: CGFloat

    static let iconWidth: CGFloat = 16
    static let glyphWidth: CGFloat = 12
    static let chevronWidth: CGFloat = 12

    static func make(_ content: LuskoPlayerPillContent, measure: LuskoPlayerPillMeasure) -> LuskoPlayerPillGeometry {
        var items = content.items
        let icon = content.style == .icon
        let live = items.contains(.live)
        let widths = LuskoPlayerPillLayout.labelWidths(
            titleNatural: ceil(measure.title), artistNatural: items.contains(.artist) ? ceil(measure.artist) : 0,
            artwork: items.contains(.artwork), reserved: live ? ceil(measure.live) + 4 : 0)
        // The artist shows only if it fits at a readable width.
        if widths.artist == nil { items.removeAll { $0 == .artist } }

        let height = LuskoPlayerPillLayout.height
        let hasPlay = items.contains(.play)
        let hasChevron = items.contains(.chevron)
        let leading = icon ? LuskoPlayerPillLayout.iconInset : LuskoPlayerPillLayout.leadingInset
        let trailing = icon ? LuskoPlayerPillLayout.iconInset
            : (!hasChevron && !hasPlay ? LuskoPlayerPillLayout.leadingInset + 1 : LuskoPlayerPillLayout.trailingInset)

        var parts: [Part] = []
        var x = leading
        for (index, item) in items.enumerated() {
            var width: CGFloat
            var side = height
            switch item {
            case .artwork: width = LuskoPlayerPillLayout.artworkSide; side = width
            case .glyph, .spinner: width = glyphWidth; side = glyphWidth
            case .icon: width = iconWidth; side = iconWidth
            case .title: width = widths.title
            case .artist: width = widths.artist ?? 0
            case .live: width = ceil(measure.live)
            case .play, .next: width = LuskoPlayerPillLayout.buttonWidth
            case .chevron: width = chevronWidth
            }
            width = max(0, width)
            parts.append(Part(item: item, frame: CGRect(x: x, y: (height - side) / 2, width: width, height: side)))
            x += width
            if index < items.count - 1 {
                switch item {
                case .title: x += 4
                case .play: x += 2
                case .next: x += 1
                default: x += LuskoPlayerPillLayout.spacing
                }
            }
        }
        x += trailing
        return LuskoPlayerPillGeometry(parts: parts, length: LuskoPlayerPillLayout.itemLength(fitting: x, style: content.style))
    }

    func frame(of item: LuskoPlayerPillItem) -> CGRect? { parts.first { $0.item == item }?.frame }

    /// The part a click at `point` lands on. A button's target is its column over the full height.
    func target(at point: CGPoint, content: LuskoPlayerPillContent) -> LuskoPlayerPillTarget {
        let buttons: [(LuskoPlayerPillItem, Bool, LuskoPlayerPillTarget)] = [
            (.play, content.playEnabled, .play), (.next, content.nextEnabled, .next), (.chevron, true, .chevron)]
        for (item, enabled, target) in buttons {
            guard let frame = frame(of: item) else { continue }
            let column = CGRect(x: frame.minX, y: 0, width: frame.width, height: LuskoPlayerPillLayout.height)
            if column.contains(point) { return enabled ? target : .disabled }
        }
        return .body
    }

    /// The progress line's width in points for a fraction of the track, in half-point steps so the line
    /// moves in whole device pixels and a repaint is never asked for a sub-pixel change.
    func progressLineWidth(fraction: Double) -> CGFloat {
        let inset = LuskoPlayerPillLayout.leadingInset
        let track = max(0, length - inset * 2)
        let clamped = CGFloat(min(max(fraction, 0), 1))
        return (track * clamped * 2).rounded(.down) / 2
    }
}

/// Decides whether a refresh needs the pill redrawn. The player publishes every half second whatever
/// it is doing; almost none of those publishes change anything the pill shows.
struct LuskoPlayerPillRepaintGate {
    enum Decision: Equatable {
        /// Nothing visible changed: draw nothing, touch nothing.
        case none
        /// What the pill shows changed: re-measure, re-fit and redraw the whole pill.
        case full
        /// Only the progress line moved: redraw its strip.
        case progress
    }

    /// The progress line repaints at most this often (seconds).
    static let progressInterval: Double = 1

    private var content: LuskoPlayerPillContent?
    private var lastLine: CGFloat = -1
    private var lastProgressAt: Double = -.infinity

    /// `line` is the progress line's width now (`progressLineWidth`), `now` any monotonic clock in seconds.
    /// A line that did not move in whole half-points never repaints, which is the paused and idle case.
    /// A line that moved repaints at most once per `progressInterval`; a refused one is retried by the
    /// next publish, half a second later.
    mutating func evaluate(content new: LuskoPlayerPillContent, line: CGFloat, now: Double) -> Decision {
        if new != content {
            content = new
            lastLine = line
            lastProgressAt = now
            return .full
        }
        guard new.showsProgress, line != lastLine, now - lastProgressAt >= Self.progressInterval else { return .none }
        lastLine = line
        lastProgressAt = now
        return .progress
    }
}

/// The spinner is drawn by hand, a frame at a time, from a timer that runs only while loading.
enum LuskoPlayerPillSpinner {
    static let tickCount = 8
    /// Seconds between frames: slow on purpose, every frame re-snapshots each display's status item.
    static let interval: Double = 0.15

    static func next(_ tick: Int) -> Int { (tick + 1) % tickCount }

    /// Opacity of spoke `spoke` when the bright spoke is `tick`: a tail fading behind the bright one.
    static func alpha(spoke: Int, tick: Int) -> CGFloat {
        let behind = (tick - spoke + tickCount) % tickCount
        return max(0.15, 1 - CGFloat(behind) * 0.12)
    }
}

/// Counts what the pill did, so a run can show how often it really drew (`player pill status`).
struct LuskoPlayerPillCounters: Equatable {
    /// `draw(_:)` passes, whatever asked for them.
    var drawPasses = 0
    var fullInvalidations = 0
    var progressInvalidations = 0
    var spinnerInvalidations = 0
    var artworkInvalidations = 0
    /// Refreshes that arrived (service publishes plus option changes) and the status item length writes.
    var refreshes = 0
    var lengthWrites = 0

    var json: String {
        "{\"drawPasses\":\(drawPasses),\"fullInvalidations\":\(fullInvalidations),"
            + "\"progressInvalidations\":\(progressInvalidations),\"spinnerInvalidations\":\(spinnerInvalidations),"
            + "\"artworkInvalidations\":\(artworkInvalidations),\"refreshes\":\(refreshes),\"lengthWrites\":\(lengthWrites)}"
    }

    static func + (a: Self, b: Self) -> Self {
        Self(drawPasses: a.drawPasses + b.drawPasses, fullInvalidations: a.fullInvalidations + b.fullInvalidations,
             progressInvalidations: a.progressInvalidations + b.progressInvalidations,
             spinnerInvalidations: a.spinnerInvalidations + b.spinnerInvalidations,
             artworkInvalidations: a.artworkInvalidations + b.artworkInvalidations,
             refreshes: a.refreshes + b.refreshes, lengthWrites: a.lengthWrites + b.lengthWrites)
    }
}
