// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G7. Every decision an auto-scrolling capture makes that is not about
// pixels (docs/lusko/WPG-SHOTTR.md section 4.7 and section 24): how far to scroll
// next, how to split that into wheel events, where to post them, what a surprise
// means, and when to stop. TEST-LINKED and PURE (Foundation and CoreGraphics only).
//
// `Live/LuskoAutoScroller.swift` takes the pictures, posts the events and asks
// this file what happened and what to do next.

import CoreGraphics
import Foundation

// MARK: - Settings and the script's request

/// What Settings holds: scroll for the person, which way, and how tall the finished
/// picture may get.
struct LuskoScrollSettings: Equatable, Sendable {
    /// Lusko scrolls the page itself. Off means the person scrolls (upstream's way).
    var automatic = true
    /// Scroll toward the start of the page instead of its end.
    var reverse = false
    /// The tallest finished picture, in pixels.
    var heightCap = LuskoScrollLimits.defaultHeightCap

    var direction: LuskoScrollDirection { reverse ? .up : .down }
}

/// What one scripted `capture scrolling` asked for. Every field is optional: what
/// is not named comes from Settings.
struct LuskoScrollRequest: Equatable, Sendable {
    var automatic: Bool?
    var reverse: Bool?
    var heightCap: Int?

    var isEmpty: Bool { automatic == nil && reverse == nil && heightCap == nil }

    func resolved(over settings: LuskoScrollSettings) -> LuskoScrollSettings {
        var out = settings
        if let automatic { out.automatic = automatic }
        if let reverse { out.reverse = reverse }
        if let heightCap { out.heightCap = LuskoScrollLimits.clampedHeightCap(heightCap) }
        // A direction other than "down" can only be done by scrolling for the person.
        if out.reverse { out.automatic = true }
        return out
    }
}

/// The one request waiting for the next scrolling capture to start.
enum LuskoScrollHook {
    nonisolated(unsafe) static var request: LuskoScrollRequest?

    /// True once per request, like `LuskoCaptureHook.takeRepeatRequest`.
    static func takeRequest() -> LuskoScrollRequest? {
        let wanted = request
        request = nil
        return wanted
    }

    /// The sentence for how the last automatic capture ended short of a clean finish
    /// (see `LuskoScrollStrings.message`), kept for a script waiting on it. Set by the
    /// scroller, read once by the scripting layer.
    nonisolated(unsafe) static var notice: String?

    static func takeNotice() -> String? {
        let text = notice
        notice = nil
        return text
    }
}

// MARK: - How far to scroll

/// How many image pixels one point of wheel movement moved the page, learned from
/// the steps already taken. Apps differ (some scale a pixel delta, some add
/// acceleration), so the step is measured, not assumed.
struct LuskoScrollCalibration: Equatable, Sendable {
    private(set) var pixelsPerPoint: Double?

    /// Folds in one step: `points` of wheel movement moved the page `shift` pixels.
    /// A step that moved nothing or implausibly much is ignored.
    mutating func observe(points: Int, shift: Int) {
        guard points > 0, shift > 0 else { return }
        let observed = Double(shift) / Double(points)
        guard observed.isFinite, observed >= 0.05, observed <= 64 else { return }
        if let old = pixelsPerPoint {
            pixelsPerPoint = (old + observed) / 2
        } else {
            pixelsPerPoint = observed
        }
    }

    /// The shift to expect for `points`, once something has been learned.
    func expectedShift(points: Int) -> Int? {
        guard let pixelsPerPoint, points > 0 else { return nil }
        let value = (pixelsPerPoint * Double(points)).rounded()
        guard value.isFinite, value >= 1, value < 1_000_000 else { return nil }
        return Int(value)
    }
}

enum LuskoAutoScrollPolicy {
    /// After the first step, each step aims to move the page this share of the
    /// moving part of the region, so the next picture shares the rest with the last.
    static let targetFraction = 0.70
    /// The first step is small: it only has to tell how far the page moves per point.
    static let firstFraction = 0.15
    /// No step is planned to move the page more than this share, whatever the retries.
    static let ceilingFraction = 0.80
    /// A single step never asks for more wheel movement than this, in points.
    static let maxPointsPerStep = 4_000

    /// Wheel points for the next step.
    ///
    /// - `bandHeightPixels`: the moving part of the region, in image pixels.
    /// - `scale`: image pixels per point on the display (2 on a Retina display).
    /// - `boost`: how many times the last step moved nothing; each doubles the step.
    /// - `shrink`: how many times the last step lost the page; each halves it.
    static func points(bandHeightPixels: Int, scale: Double, calibration: LuskoScrollCalibration,
                       boost: Int, shrink: Int) -> Int {
        guard bandHeightPixels > 0, scale.isFinite, scale > 0 else { return 1 }
        let perPoint = calibration.pixelsPerPoint ?? scale
        let fraction = calibration.pixelsPerPoint == nil ? firstFraction : targetFraction
        var pixels = Double(bandHeightPixels) * fraction
        pixels *= pow(2, Double(min(max(boost, 0), 6)))
        pixels /= pow(2, Double(min(max(shrink, 0), 6)))
        pixels = min(pixels, Double(bandHeightPixels) * ceilingFraction)
        let points = (pixels / perPoint).rounded(.up)
        guard points.isFinite else { return 1 }
        return Int(min(max(points, 1), Double(maxPointsPerStep)))
    }
}

// MARK: - Wheel events and where they go

enum LuskoScrollWheel {
    /// The most wheel movement in one event, in points. A long scroll is a short
    /// run of these, like a quick flick, instead of one enormous delta.
    static let maxPerEvent = 40

    /// Signed pixel deltas whose sum is `points` toward `direction`. A synthetic
    /// scroll event with a NEGATIVE delta moves the page toward its end (the
    /// content slides up), so `.down` is negative.
    static func chunks(points: Int, direction: LuskoScrollDirection) -> [Int32] {
        guard points > 0 else { return [] }
        var left = points
        var out: [Int32] = []
        let sign: Int32 = direction == .down ? -1 : 1
        while left > 0 {
            let part = min(left, maxPerEvent)
            out.append(sign * Int32(part))
            left -= part
        }
        return out
    }
}

enum LuskoScrollGeometry {
    /// The point, in Quartz global coordinates (origin at the top-left of the primary
    /// display, y growing down), where wheel events are posted: the middle of the
    /// region. `anchor` is the region in Cocoa global coordinates (origin at the
    /// bottom-left of the primary display, y growing up).
    static func eventPoint(anchor: CGRect, primaryScreenHeight: CGFloat) -> CGPoint? {
        guard anchor.minX.isFinite, anchor.minY.isFinite, anchor.width.isFinite, anchor.height.isFinite,
              anchor.width > 0, anchor.height > 0, primaryScreenHeight.isFinite, primaryScreenHeight > 0
        else { return nil }
        return CGPoint(x: anchor.midX, y: primaryScreenHeight - anchor.midY)
    }

    /// True when the pointer has left the spot the scroller parked it on: the person
    /// took the mouse, so scrolling stops and what was captured is kept.
    static func pointerMoved(parked: CGPoint, now: CGPoint, tolerance: CGFloat = 24) -> Bool {
        guard now.x.isFinite, now.y.isFinite, parked.x.isFinite, parked.y.isFinite else { return true }
        let dx = now.x - parked.x, dy = now.y - parked.y
        return (dx * dx + dy * dy).squareRoot() > tolerance
    }
}

// MARK: - What happened, and what to do about it

enum LuskoScrollEnd: Equatable, Sendable {
    /// Two nudges in a row moved nothing after the page had been moving: the end.
    case endOfContent
    case heightCap
    case pixelLimit
    /// The person pressed Done (or repeated the shortcut).
    case userDone
    case cancelled
    /// The page could not be followed: the overlap was lost three times running.
    case lostTrack
    /// The picture never stopped changing (a video, an animation, a live feed).
    case contentChanging
    case pointerMoved
    case timeLimit
    case frameLimit
    case accessibilityLost
    /// Three attempts moved nothing and nothing had moved before.
    case scrollIgnored
}

enum LuskoScrollResultKind: Equatable, Sendable {
    case success, limited, partial, failed, cancelled
}

enum LuskoScrollOutcome {
    /// Which of upstream's result kinds an end maps to. A stop that could not follow
    /// the page is `partial` when something was captured and `failed` when not.
    static func kind(for end: LuskoScrollEnd, progressed: Bool) -> LuskoScrollResultKind {
        switch end {
        case .endOfContent, .userDone: return .success
        case .heightCap, .pixelLimit: return .limited
        case .cancelled: return .cancelled
        case .scrollIgnored: return .failed
        case .lostTrack, .contentChanging, .pointerMoved, .timeLimit, .frameLimit, .accessibilityLost:
            return progressed ? .partial : .failed
        }
    }
}

enum LuskoScrollObservation: Equatable, Sendable {
    /// The page moved `shift` pixels for `points` of wheel movement.
    case moved(shift: Int, points: Int)
    /// A settled picture identical to the last.
    case unchanged
    /// The overlap could not be found, or was ambiguous.
    case lost
    /// The picture did not stop changing within the settle time.
    case unsettled
}

enum LuskoScrollDecision: Equatable, Sendable {
    /// Scroll again. `backtrack` points of wheel movement the OTHER way come first
    /// (0 for none), to get back near the last good picture.
    case scroll(backtrack: Int)
    case stop(LuskoScrollEnd)
}

/// The step-by-step state of one capture. Pure: the loop tells it what it saw.
struct LuskoAutoScrollMachine: Equatable, Sendable {
    /// A step that moved nothing is retried this many times before the first move
    /// counts as "the app ignores scroll events".
    static let ignoredAttempts = 3
    /// Two nudges in a row that move nothing, after the page moved, are the end.
    static let endConfirmations = 2
    static let lostAttempts = 3
    static let unsettledAttempts = 2

    private(set) var calibration = LuskoScrollCalibration()
    private(set) var advances = 0
    private(set) var boost = 0
    private(set) var shrink = 0
    private(set) var lastPoints = 0
    private var unchangedStreak = 0
    private var lostStreak = 0
    private var unsettledStreak = 0

    /// The wheel points for the next step, and remembered as the last one.
    mutating func nextPoints(bandHeightPixels: Int, scale: Double) -> Int {
        let points = LuskoAutoScrollPolicy.points(bandHeightPixels: bandHeightPixels, scale: scale,
                                                  calibration: calibration, boost: boost, shrink: shrink)
        lastPoints = points
        return points
    }

    /// The shift the last step should have produced, when something has been learned.
    var expectedShift: Int? { calibration.expectedShift(points: lastPoints) }

    var progressed: Bool { advances > 0 }

    mutating func consume(_ observation: LuskoScrollObservation) -> LuskoScrollDecision {
        switch observation {
        case .moved(let shift, let points):
            advances += 1
            unchangedStreak = 0
            lostStreak = 0
            unsettledStreak = 0
            boost = 0
            shrink = 0
            calibration.observe(points: points, shift: shift)
            return .scroll(backtrack: 0)
        case .unchanged:
            lostStreak = 0
            unsettledStreak = 0
            unchangedStreak += 1
            if advances == 0 {
                if unchangedStreak >= Self.ignoredAttempts { return .stop(.scrollIgnored) }
            } else if unchangedStreak >= Self.endConfirmations {
                return .stop(.endOfContent)
            }
            boost += 1
            return .scroll(backtrack: 0)
        case .lost:
            unchangedStreak = 0
            unsettledStreak = 0
            lostStreak += 1
            if lostStreak >= Self.lostAttempts { return .stop(.lostTrack) }
            shrink += 1
            return .scroll(backtrack: lastPoints)
        case .unsettled:
            unchangedStreak = 0
            unsettledStreak += 1
            if unsettledStreak >= Self.unsettledAttempts { return .stop(.contentChanging) }
            return .scroll(backtrack: 0)
        }
    }

    /// Checked before every step. The first reason that applies wins, in this order:
    /// cancelled, Accessibility withdrawn, the pointer taken, Done pressed, the time
    /// limit, the picture limit.
    static func precheck(cancelled: Bool, accessibilityGranted: Bool, pointerMoved: Bool,
                         doneRequested: Bool, elapsed: TimeInterval, frames: Int) -> LuskoScrollEnd? {
        if cancelled { return .cancelled }
        if !accessibilityGranted { return .accessibilityLost }
        if pointerMoved { return .pointerMoved }
        if doneRequested { return .userDone }
        if !(elapsed < LuskoScrollLimits.maximumDuration) { return .timeLimit }
        if frames >= LuskoScrollLimits.maximumFrames { return .frameLimit }
        return nil
    }
}

// MARK: - Words

enum LuskoScrollStrings {
    static let hudAutomatic = "Scrolling for you. Done keeps what is captured; Esc or Cancel stops."
    static let hudAutomaticReverse = "Scrolling up for you. Done keeps what is captured; Esc or Cancel stops."
    static let hudNeedsAccessibility =
        "Automatic scrolling needs Accessibility access. Scroll the page yourself, then press Done."

    /// One sentence per way a capture can end short of a clean finish. Success
    /// (the end of the content, or Done) has none.
    static func message(for end: LuskoScrollEnd, progressed: Bool) -> String? {
        switch end {
        case .endOfContent, .userDone, .cancelled: return nil
        case .heightCap: return "Stopped at the height limit."
        case .pixelLimit: return "Stopped at the size limit for one picture."
        case .scrollIgnored:
            return "Nothing moved. This app may ignore scrolling from other apps, or the content is already at its end."
        case .lostTrack:
            return progressed ? "Lost the page while scrolling. The part captured so far was kept."
                : "Could not follow the page. Nothing was captured."
        case .contentChanging:
            return progressed ? "The content kept changing. The part captured so far was kept."
                : "The content keeps changing, so it cannot be joined."
        case .pointerMoved:
            return progressed ? "You moved the pointer. The part captured so far was kept."
                : "You moved the pointer. Nothing was captured."
        case .timeLimit:
            return progressed ? "Stopped after three minutes. The part captured so far was kept."
                : "Stopped after three minutes."
        case .frameLimit:
            return progressed ? "Stopped at the picture limit. The part captured so far was kept."
                : "Stopped at the picture limit."
        case .accessibilityLost:
            return progressed ? "Accessibility access was turned off. The part captured so far was kept."
                : "Accessibility access was turned off."
        }
    }
}
