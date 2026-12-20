// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike HUD, the numbers (docs/design/STRIKE_UPDATE_VISUALS.md section 3). PURE: no AppKit windows, so every token, the size, the
// place next to the text and the glyph of each state are unit-tested (LuskoWriterDeltaTests.testHUD*). The panel that draws it is
// Live/LuskoWriterStrikeHUD.swift.
//
// The shipped build reused Quit Protection's confirmation (a centred 300 x 48 pt pill at the bottom of the screen, no glyph, no motion).
// The approved design is the same dark pill, but with a leading glyph per state, left-aligned text, 44/30 pt heights, at most 360 pt
// wide. It is a speech bubble: placed ABOVE the line that was fixed (below only when there is no room above), starting at the fixed
// word, with a small tail pointing at the line. It never covers the line itself.

import AppKit

/// The leading glyph, which tells the states apart by shape (section 3.2). Red only for "a fix landed"; problems are orange.
enum LuskoWriterHUDGlyph: Equatable {
    /// No glyph: Working, and any note this file does not know.
    case none
    /// A 12 x 2 pt solid red dash, a small strike: Fixed, Manual done.
    case fix
    /// The same dash, dashed 2/2: an offer that waits for the accept key (tone, rewrite).
    case offer
    /// `arrow.turn.down.left`, white 0.9: Return is held.
    case asked
    /// `checkmark`, white 0.68: Nothing to fix.
    case clean
    /// `arrow.uturn.backward`, white 0.68: Undone.
    case undone
    /// `pause.fill`, white 0.68: Paused.
    case paused
    /// `lock.fill`, white 0.68: a password field is active. Not an error: Strike stays out of it on purpose.
    case blocked
    /// `exclamationmark.triangle.fill`, orange #FF9F0A: Strike did not change anything, and says why.
    case problem

    /// SF Symbol name, nil for the drawn dashes and for none.
    var symbolName: String? {
        switch self {
        case .none, .fix, .offer: return nil
        case .asked: return "arrow.turn.down.left"
        case .clean: return "checkmark"
        case .undone: return "arrow.uturn.backward"
        case .paused: return "pause.fill"
        case .blocked: return "lock.fill"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }

    /// The glyph's colour as (hex, alpha) on the dark fill.
    var tint: (hex: String, alpha: Double) {
        switch self {
        case .fix, .offer: return ("#FF6961", 1)
        case .problem: return ("#FF9F0A", 1)
        case .asked: return ("#FFFFFF", 0.9)
        case .none, .clean, .undone, .paused, .blocked: return ("#FFFFFF", 0.68)
        }
    }
}

/// One HUD as the person sees it: what it says and which glyph it leads with.
struct LuskoWriterHUDContent: Equatable {
    var glyph: LuskoWriterHUDGlyph
    var title: String
    var detail: String
    /// The Working state's sliding track.
    var progress = false
    /// Seconds on screen.
    var seconds: TimeInterval

    /// The glyph for a note that arrives as (title, detail) only, from the flow's `showHUD(title:detail:seconds:)`. Matched on the
    /// strings LuskoWriterStrings hands out, so a note this file does not know shows without a glyph rather than with a wrong one.
    static func glyph(title: String, detail: String) -> LuskoWriterHUDGlyph {
        if detail == LuskoWriterStrings.hudAskDetail { return .asked }
        if title == LuskoWriterStrings.hudUndone { return .undone }
        if title == LuskoWriterStrings.hudManualClean { return .clean }
        if title == LuskoWriterStrings.hudManualProblem { return .problem }
        if title == LuskoWriterStrings.hudManualWorking { return .none }
        if title.hasPrefix("Fixed") { return .fix }
        return .none
    }

    /// The HUD for a Manual press (section 3.2 and 4). Nil only when nothing is shown: a successful fix with "show a note" off.
    /// "Nothing to fix" is ONLY the clean pass; every refusal and failure says what happened, in orange, and never claims there was
    /// nothing to change.
    static func manual(_ outcome: LuskoWriterManualOutcome, noteSetting: Bool) -> LuskoWriterHUDContent? {
        switch outcome {
        case .fixed(_, _, let edits):
            guard noteSetting else { return nil }
            return LuskoWriterHUDContent(glyph: .fix, title: LuskoWriterStrings.hudManualFixed(edits: edits),
                                         detail: LuskoWriterStrings.hudManualUndoDetail, seconds: LuskoWriterHUDSpec.noteSeconds())
        case .unchanged:
            // An explicit press always answers: with notes off, a silent "nothing to change" looks like a hotkey that did not fire.
            return LuskoWriterHUDContent(glyph: .clean, title: LuskoWriterStrings.hudManualClean,
                                         detail: LuskoWriterStrings.hudManualCleanDetail, seconds: LuskoWriterHUDSpec.cleanSeconds)
        case .refused(.paused):
            return LuskoWriterHUDContent(glyph: .paused, title: LuskoWriterStrings.hudPaused, detail: LuskoWriterStrings.hudPausedDetail,
                                         seconds: LuskoWriterHUDSpec.pausedSeconds)
        case .refused(.secureInput):
            return LuskoWriterHUDContent(glyph: .blocked, title: LuskoWriterStrings.hudManualProblem,
                                         detail: outcome.errorMessage ?? "", seconds: LuskoWriterHUDSpec.problemSeconds)
        case .cancelled:
            return LuskoWriterHUDContent(glyph: .none, title: LuskoWriterStrings.hudManualProblem, detail: outcome.errorMessage ?? "",
                                         seconds: LuskoWriterHUDSpec.cleanSeconds)
        default:
            return LuskoWriterHUDContent(glyph: .problem, title: LuskoWriterStrings.hudManualProblem, detail: outcome.errorMessage ?? "",
                                         seconds: LuskoWriterHUDSpec.problemSeconds)
        }
    }
}

/// The tokens of section 3.1, and where the pill goes.
enum LuskoWriterHUDSpec {
    static let fillWhite: CGFloat = 0.09
    static let fillAlpha: CGFloat = 0.95
    static let strokeAlpha: CGFloat = 0.16
    static let strokeAlphaIncreaseContrast: CGFloat = 0.35
    static let heightWithDetail: CGFloat = 44
    static let heightTitleOnly: CGFloat = 30
    /// Added for the Working track.
    static let progressExtra: CGFloat = 8
    /// Added per extra detail line (a refusal or failure sentence may need two lines at 360 pt).
    static let detailLineHeight: CGFloat = 14
    static let maxDetailLines = 2
    static let horizontalPadding: CGFloat = 14
    static let glyphSlot: CGFloat = 16
    static let glyphGap: CGFloat = 8
    static let titleSize: CGFloat = 13
    static let detailSize: CGFloat = 10.5
    static let detailAlpha: CGFloat = 0.68
    static let maxWidth: CGFloat = 360
    /// Between the line and the bubble's tail tip, and the screen margin the bubble is clamped to.
    static let gapFromLine: CGFloat = 4
    static let screenMargin: CGFloat = 8
    /// The speech bubble: corner radius, and the tail (its height below or above the body, its base width, and how far its centre stays
    /// from the body's side edges, which is the radius plus half the base plus 1 so the tail never meets a corner).
    static let bubbleRadius: CGFloat = 14
    static let tailHeight: CGFloat = 7
    static let tailWidth: CGFloat = 14
    static let tailInset: CGFloat = 22
    /// The tail points at the line this far from the line's left edge at most (a long line is pointed at near its start).
    static let tailReach: CGFloat = 24
    /// No rect: bottom-centre, this far above the visible frame (Quit Protection's spot).
    static let fallbackBottom: CGFloat = 18
    static let enterSeconds: TimeInterval = 0.14
    static let enterRise: CGFloat = 4
    static let exitSeconds: TimeInterval = 0.18
    /// Section 3.2's "Stays" column.
    static let fixedSeconds: TimeInterval = 1.8
    static let manualDoneSeconds: TimeInterval = 2.0
    /// How long the "Fixed: ... Cmd-Z" note stays (2026-10-27: it vanished before he could read it). A setting, 1 to 30 s, default 6.
    static let noteSecondsRange: ClosedRange<TimeInterval> = 1...30
    static let defaultNoteSeconds: TimeInterval = 6
    static func noteSeconds(_ defaults: UserDefaults = .standard) -> TimeInterval {
        guard let v = defaults.object(forKey: LuskoWriterDefaults.noteSecondsKey) as? Double, v.isFinite else { return defaultNoteSeconds }
        return min(max(v, noteSecondsRange.lowerBound), noteSecondsRange.upperBound)
    }
    /// A note the person has to answer (an offer's accept key, a held Return) stays at least this long, whatever "Note stays for" says:
    /// at 1 s it would be gone before it could be read and answered.
    static let waitingMinimumSeconds: TimeInterval = 6
    static func waitingSeconds(noteSeconds: TimeInterval) -> TimeInterval { max(noteSeconds, waitingMinimumSeconds) }
    static let cleanSeconds: TimeInterval = 1.4
    static let pausedSeconds: TimeInterval = 1.6
    static let problemSeconds: TimeInterval = 3.0
    /// A fix's line rect is good as the HUD's anchor for this long after it was read.
    static let anchorFreshSeconds: TimeInterval = 1.0

    /// The pill's size for text of the given rendered widths. `detailLines` is how many lines the detail wraps to (0 when there is none).
    static func size(titleWidth: CGFloat, detailWidth: CGFloat, detailLines: Int, glyph: Bool, progress: Bool) -> CGSize {
        let lead = glyph ? glyphSlot + glyphGap : 0
        let text = max(titleWidth, detailWidth).rounded(.up)
        let width = min(maxWidth, horizontalPadding * 2 + lead + text)
        let lines = min(max(detailLines, 0), maxDetailLines)
        var height = lines == 0 ? heightTitleOnly : heightWithDetail + CGFloat(lines - 1) * detailLineHeight
        if progress { height += progressExtra }
        return CGSize(width: width, height: height)
    }

    /// Width left for the title and detail text inside a pill of at most `maxWidth`.
    static func textWidthLimit(glyph: Bool) -> CGFloat {
        maxWidth - horizontalPadding * 2 - (glyph ? glyphSlot + glyphGap : 0)
    }

    /// The offer's anchor (Accessibility space). On one line: the sentence from its first letter to its end. A sentence that wraps is
    /// anchored on its FIRST line, so the bubble sits over the sentence and never covers a later line of it. Either rect may be missing;
    /// with neither there is no anchor.
    static func offerAnchor(first: CGRect?, last: CGRect?) -> CGRect? {
        guard let last else { return first }
        guard let first else { return last }
        guard abs(first.minY - last.minY) < max(first.height, last.height) / 2 else { return first }
        guard first.minX < last.maxX else { return last }
        return CGRect(x: first.minX, y: last.minY, width: last.maxX - first.minX, height: last.height)
    }

    /// Which side of the bubble the tail is on. `down` = the bubble is above the line and the tail points down at it.
    enum Tail: Equatable { case none, down, up }

    /// Where the bubble goes (AppKit coordinates, bottom-left origin). `size` is the panel: the body plus the tail strip.
    struct Placement: Equatable {
        var origin: CGPoint
        var size: CGSize
        var tail: Tail
        /// The tail's centre, measured from the panel's left edge. Zero without a tail.
        var tailX: CGFloat
    }

    /// Where the speech bubble goes. `body` is the bubble without its tail; `line` is the line being evaluated or fixed, in AppKit space.
    /// The bubble sits ABOVE the line (its tail tip `gapFromLine` over the line's top), with its left edge at the line's left edge; only
    /// when there is no room above does it sit below, tail up. It is clamped to `visible` with 8 pt margins and never covers the line. When
    /// neither side has room it stays above, pushed down to the margin. Without a line it sits bottom-centre, 18 pt above the visible
    /// frame, with no tail.
    static func placement(body: CGSize, line: CGRect?, visible: CGRect) -> Placement {
        guard let line else {
            return Placement(origin: CGPoint(x: (visible.midX - body.width / 2).rounded(), y: (visible.minY + fallbackBottom).rounded()),
                             size: body, tail: .none, tailX: 0)
        }
        let size = CGSize(width: body.width, height: body.height + tailHeight)
        let minX = visible.minX + screenMargin, maxX = visible.maxX - size.width - screenMargin
        let x = min(max(line.minX, minX), max(minX, maxX))
        let above = line.maxY + gapFromLine
        let below = line.minY - gapFromLine - size.height
        let fitsAbove = above + size.height <= visible.maxY - screenMargin
        let fitsBelow = below >= visible.minY + screenMargin
        let tail: Tail = fitsAbove || !fitsBelow ? .down : .up
        var y = tail == .down ? above : below
        y = min(max(y, visible.minY + screenMargin), visible.maxY - size.height - screenMargin)
        let target = min(line.midX, line.minX + tailReach)
        let tailX = min(max(target - x, tailInset), max(tailInset, size.width - tailInset))
        return Placement(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size, tail: tail, tailX: tailX.rounded())
    }

    /// Whether a note with this glyph is drawn. "Show Strike bubble" off hides every bubble-style note (Fixed, Working, Nothing to fix,
    /// offers, Paused, Undone); a problem Strike needs the person to know about, and the held-Return note (the only sign that a message
    /// waits for its second Return), still show.
    static func shows(glyph: LuskoWriterHUDGlyph, bubbleOn: Bool) -> Bool {
        bubbleOn || glyph == .problem || glyph == .asked
    }

    /// "Show Strike bubble", read live from the defaults so the toggle needs no restart. Default on.
    static func bubbleEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: LuskoWriterDefaults.hudKey) as? Bool) ?? true
    }
}

/// Where the last fix was drawn, so the bubble can sit over it. Main thread only. The red line's overlay records every rect it draws.
@MainActor
enum LuskoWriterHUDAnchor {
    private static var last: (axRect: CGRect, at: TimeInterval)?
    /// Posted (object: the AX rect as NSValue) when a newer rect arrives, so a HUD that is up can move onto the text it reports.
    static let updated = Notification.Name("LuskoWriterHUDAnchor.updated")
    /// A rect older than this is not a place the bubble can trust, but it is still better than the bottom of the screen.
    static let lastKnownSeconds: TimeInterval = 120

    static func record(axRect: CGRect, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        last = (axRect, now)
        NotificationCenter.default.post(name: updated, object: NSValue(rect: axRect))
    }

    /// Remembers a rect without announcing it (a caret rect read for a bubble that is already going up).
    static func remember(axRect: CGRect, now: TimeInterval = ProcessInfo.processInfo.systemUptime) { last = (axRect, now) }

    static func recent(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGRect? {
        guard let last, now - last.at <= LuskoWriterHUDSpec.anchorFreshSeconds else { return nil }
        return last.axRect
    }

    static func lastKnown(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGRect? {
        guard let last, now - last.at <= lastKnownSeconds else { return nil }
        return last.axRect
    }

    /// The order of preference when a bubble has no rect of its own: a fix's line from the last second, the caret's line as Accessibility
    /// reports it now, the last rect known. Only when all three are missing does the bubble go to the bottom of the screen.
    nonisolated static func choose(fresh: CGRect?, caret: CGRect?, lastKnown: CGRect?) -> CGRect? { fresh ?? caret ?? lastKnown }

    static func clear() { last = nil }
}
