// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (the maintainer's decision 2026-10-25 16:09; the designer's tokens in docs/design/STRIKE_UPDATE_VISUALS.md, sections 1, 4 and 6).
// PURE and TEST-LINKED: Foundation and CoreGraphics only. The inline cue for a changed word: a thin, semi-dimmed red line that
// sweeps across the word (a strike-through), holds a moment, then fades. Every number the overlay draws with is a named constant here
// and is pinned by a test, so the view (`Live/LuskoWriterStrikeLineOverlay.swift`) only draws what this file says:
//
//   * the colour, opacity (Increase Contrast too), thickness and vertical position of the line, per kind (fix, tone, undo);
//   * the curves and the times (the defaults: 180 ms ease-out sweep, 300 ms hold, 230 ms ease-in fade); the Reduce Motion variant;
//   * the end-mark and comma segments, the wrapped-word segments, the stagger of a batch, right-to-left, the cancel events and
//     the cap of two lines on screen;
//   * `isEnabled` (behind the HUD setting) and `geometry` (no rect, or a rect that cannot be a word, means NO line).
//
// The line is drawn after the replacement was issued and never delays it (A1 is measured to the replaced word). Tone detection does not
// exist yet: `Kind.tone` is only the visual treatment (dashed) so the hook is there when it does.

import CoreGraphics
import Foundation

enum LuskoWriterStrikeLine {
    // MARK: the kinds and what each looks like

    enum Kind: Equatable, CaseIterable {
        /// A spelling, grammar, ending or comma fix: a solid red line.
        case fix
        /// A tone rewrite: the same red, DASHED (shape carries the meaning, colour supports it).
        case tone
        /// Cmd-Z restoring the typed word: a neutral grey line that retracts.
        case undo
    }

    enum Appearance: Equatable { case light, dark }

    // MARK: colour (section 1.1, 1.10)

    /// systemRed's high-contrast variants: plain systemRed at the dimmed opacity falls to 2.1:1 on white.
    static let redLight = "#D70015"
    static let redDark = "#FF6961"
    static let greyLight = "#8E8E93"
    static let greyDark = "#98989D"

    static func colorHex(kind: Kind, appearance: Appearance) -> String {
        switch (kind, appearance) {
        case (.undo, .light): return greyLight
        case (.undo, .dark): return greyDark
        case (_, .light): return redLight
        case (_, .dark): return redDark
        }
    }

    /// "Semi-dimmed": 3.2:1 against the background and 4.4-5.2:1 against black or white text.
    static let opacityLight = 0.60
    static let opacityDark = 0.65
    /// The range the Appearance sliders offer for the two opacities (the prototype's 0.30 to 1.00).
    static let opacityRange: ClosedRange<Double> = 0.30...1.0
    static let opacityIncreaseContrast = 0.90
    /// The undo line is a quieter grey whatever the appearance.
    static let undoOpacity = 0.55

    static func opacity(kind: Kind, appearance: Appearance, increaseContrast: Bool, tuning: Tuning = .standard) -> Double {
        if increaseContrast { return max(opacityIncreaseContrast, appearance == .dark ? tuning.opacityDark : tuning.opacityLight) }
        if kind == .undo { return undoOpacity }
        return appearance == .dark ? tuning.opacityDark : tuning.opacityLight
    }

    // MARK: thickness, position and time (section 1.1; the numbers are the maintainer's, 2026-10-25 18:50, over the spec's)

    /// the defaults: a fixed 2 pt line, a 600 ms sweep, a 1 s hold and an 0.8 s fade (2026-10-27: the old maximums became the minimums), with ease-out on the sweep. They are
    /// only DEFAULTS: the Strike window's Appearance page changes them (`Tuning`), because tuning is by use.
    static let defaultThickness: CGFloat = 2
    static let defaultSweepSeconds: TimeInterval = 0.600
    static let defaultHoldSeconds: TimeInterval = 1.0
    static let defaultFadeSeconds: TimeInterval = 0.800
    static let defaultEaseOut = true
    static let increaseContrastExtraThickness: CGFloat = 0.5
    /// The middle of the x-height, where a typographic strike-through sits (`rect.midY` is about 1.5 pt too high, because the
    /// AX line box includes the descender). Measured from the TOP of the rect.
    static let yFractionFromTop: CGFloat = 0.58
    /// How far the INK runs past the word's rect at each end. Zero (2026-10-26: "only from the first letter to the last
    /// letter"): the round caps are pulled inside the rect (`Geometry.strokeEnds`), so nothing is drawn past the glyphs.
    static let overhang: CGFloat = 0

    /// What the person can adjust, the prototype's controls (docs/design/STRIKE_UPDATE_PROTOTYPE.html): thickness, sweep, hold,
    /// fade, whether the sweep eases out (or runs linear), and the line's opacity in light and in dark.
    struct Tuning: Equatable {
        var thickness: CGFloat = LuskoWriterStrikeLine.defaultThickness
        var sweep: TimeInterval = LuskoWriterStrikeLine.defaultSweepSeconds
        var hold: TimeInterval = LuskoWriterStrikeLine.defaultHoldSeconds
        var fade: TimeInterval = LuskoWriterStrikeLine.defaultFadeSeconds
        var easeOut = LuskoWriterStrikeLine.defaultEaseOut
        var opacityLight = LuskoWriterStrikeLine.opacityLight
        var opacityDark = LuskoWriterStrikeLine.opacityDark

        static let standard = Tuning()
        /// The limits the sliders offer and the loader enforces.
        static let thicknessRange: ClosedRange<CGFloat> = 1...4
        static let sweepRange: ClosedRange<TimeInterval> = 0.6...3.0
        static let holdRange: ClosedRange<TimeInterval> = 1.0...8.0
        static let fadeRange: ClosedRange<TimeInterval> = 0.8...4.0

        var total: TimeInterval { sweep + hold + fade }

        /// Every value inside its range; a value that is not a number becomes the default.
        func clamped() -> Tuning {
            func fit<T: BinaryFloatingPoint>(_ v: T, _ range: ClosedRange<T>, _ fallback: T) -> T {
                v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : fallback
            }
            return Tuning(thickness: fit(thickness, Self.thicknessRange, LuskoWriterStrikeLine.defaultThickness),
                          sweep: fit(sweep, Self.sweepRange, LuskoWriterStrikeLine.defaultSweepSeconds),
                          hold: fit(hold, Self.holdRange, LuskoWriterStrikeLine.defaultHoldSeconds),
                          fade: fit(fade, Self.fadeRange, LuskoWriterStrikeLine.defaultFadeSeconds),
                          easeOut: easeOut,
                          opacityLight: fit(opacityLight, LuskoWriterStrikeLine.opacityRange, LuskoWriterStrikeLine.opacityLight),
                          opacityDark: fit(opacityDark, LuskoWriterStrikeLine.opacityRange, LuskoWriterStrikeLine.opacityDark))
        }

        /// From the defaults store. A key that is missing or the wrong type is the default; a number out of range is clamped.
        static func load(from defaults: UserDefaults) -> Tuning {
            var t = Tuning()
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineThicknessKey) as? Double { t.thickness = CGFloat(v) }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineSweepKey) as? Double { t.sweep = v }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineHoldKey) as? Double { t.hold = v }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineFadeKey) as? Double { t.fade = v }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineEaseOutKey) as? Bool { t.easeOut = v }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineOpacityLightKey) as? Double { t.opacityLight = v }
            if let v = defaults.object(forKey: LuskoWriterDefaults.lineOpacityDarkKey) as? Double { t.opacityDark = v }
            return t.clamped()
        }
    }

    /// The prototype's "Slow motion ×8", for the Appearance page's stage and Preview only: every time eight times longer.
    static let previewSlowFactor: Double = 8
    static func previewTuning(_ tuning: Tuning, slowMotion: Bool) -> Tuning {
        guard slowMotion else { return tuning }
        var slow = tuning
        slow.sweep *= previewSlowFactor; slow.hold *= previewSlowFactor; slow.fade *= previewSlowFactor
        return slow
    }

    /// The line's thickness: the tuned value, half a point more with Increase Contrast.
    static func thickness(tuning: Tuning, increaseContrast: Bool) -> CGFloat {
        tuning.thickness + (increaseContrast ? increaseContrastExtraThickness : 0)
    }

    /// Reduce Motion: no sweep, the whole line at once, held and faded (opacity changes are fine, travel is not).
    static let reducedMotionHoldSeconds: TimeInterval = 0.200
    static let reducedMotionFadeSeconds: TimeInterval = 0.150
    static var reducedMotionTotalSeconds: TimeInterval { reducedMotionHoldSeconds + reducedMotionFadeSeconds }
    /// An end mark (`.` to `?`) sweeps faster: it is a short mark.
    static let endMarkSweepSeconds: TimeInterval = 0.090

    /// An end mark or a comma never sweeps longer than 90 ms, and never longer than the person tuned the sweep to.
    static func markSweepSeconds(tuning: Tuning) -> TimeInterval { min(endMarkSweepSeconds, tuning.sweep) }
    /// The end-mark line starts this long after a word line in the same pass.
    static let endMarkDelayAfterWordSeconds: TimeInterval = 0.040
    /// Undo: the grey line retracts from the end of the word to its start; there is no hold and no fade.
    static let undoRetractSeconds: TimeInterval = 0.125
    static let undoReducedShowSeconds: TimeInterval = 0.150
    static let undoReducedFadeSeconds: TimeInterval = 0.120
    /// Read the rect within this long of the replacement, or skip the line: a late line on a word the person typed past is noise.
    static let startBudgetSeconds: TimeInterval = 0.050
    /// A sentence review asks for its lines after the write has read back and the text is settled, so it can wait longer than a word fix.
    static let reviewBudgetSeconds: TimeInterval = 0.35
    /// A line sent away early (a third one starting, a cancel event) fades over this.
    static let cancelFadeSeconds: TimeInterval = 0.060
    /// At most this many lines are on screen at once (a Manual batch is limited by its stagger instead).
    static let maxLines = 2

    /// A cubic-bezier timing curve with control points (x1, y1) and (x2, y2), the CSS and Core Animation kind.
    struct Curve: Equatable {
        var x1: Double, y1: Double, x2: Double, y2: Double

        /// The sweep: it looks like a quick pen stroke. A linear sweep would look like a progress bar.
        static let easeOut = Curve(x1: 0.25, y1: 0, x2: 0, y2: 1)
        /// The sweep when ease-out is switched off in the settings.
        static let linear = Curve(x1: 0, y1: 0, x2: 1, y2: 1)
        /// The fade and the undo retraction.
        static let easeIn = Curve(x1: 0.4, y1: 0, x2: 1, y2: 1)

        /// The output for input progress `t` in 0...1 (solved by bisection on x).
        func value(at t: Double) -> Double {
            let t = min(max(t, 0), 1)
            if t == 0 { return 0 }
            if t == 1 { return 1 }
            func bezier(_ u: Double, _ a: Double, _ b: Double) -> Double {
                let inv = 1 - u
                return 3 * inv * inv * u * a + 3 * inv * u * u * b + u * u * u
            }
            var lo = 0.0, hi = 1.0
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                if bezier(mid, x1, x2) < t { lo = mid } else { hi = mid }
            }
            return bezier((lo + hi) / 2, y1, y2)
        }
    }

    /// Whether the line draws at all for a kind of edit: a capital letter alone gets none (a red mark over one letter reads as an
    /// error, and Charm shows nothing there either); an end mark, a comma and a word do.
    static func showsLine(for kind: LuskoWriterEdit.Kind) -> Bool { kind != .capital }

    /// The line has its own switch. The note ("Show Strike bubble") no longer decides it (2026-10-31).
    static func isEnabled(_ settings: LuskoWriterSettings) -> Bool { settings.line }

    // MARK: geometry (section 1.1, 1.3, 1.7, 1.9)

    /// A rect taller or wider than this is not one word (an app answered with the whole field or garbage): no line.
    static let maxWordWidth: CGFloat = 600
    static let maxWordHeight: CGFloat = 80

    /// Where the line is, in the SAME coordinate space as the rect it was made from (Accessibility's top-left, y down, unless
    /// `flipped(primaryScreenHeight:)` was applied).
    struct Geometry: Equatable {
        var startX: CGFloat
        var endX: CGFloat
        var y: CGFloat
        var thickness: CGFloat
        /// The sweep runs from `startX` to `endX`; right-to-left text starts at the right.
        var width: CGFloat { abs(endX - startX) }
        var minX: CGFloat { min(startX, endX) }
        var maxX: CGFloat { max(startX, endX) }

        /// The stroke's own end points. A round cap reaches half the thickness past its end point, so for a round-capped line the
        /// end points are pulled in by that much and the INK ends exactly at `startX` and `endX` (the word's first and last glyph).
        /// A line shorter than its thickness becomes a dot in the middle. Butt caps (the dashed tone line) end where they are drawn.
        func strokeEnds(roundCaps: Bool) -> (start: CGFloat, end: CGFloat) {
            guard roundCaps else { return (startX, endX) }
            let inset = min(thickness / 2, width / 2)
            let direction: CGFloat = endX >= startX ? 1 : -1
            return (startX + direction * inset, endX - direction * inset)
        }

        /// The x extent of the ink `progress` (0...1) of the way through the sweep, as Core Animation draws a stroke whose
        /// `strokeEnd` is `progress`: the start never moves, the far edge travels toward `endX` (left to right for a left-to-right
        /// word). Nil before anything is drawn.
        func inkSpan(progress: Double, roundCaps: Bool) -> ClosedRange<CGFloat>? {
            let p = CGFloat(min(max(progress, 0), 1))
            guard p > 0 else { return nil }
            let ends = strokeEnds(roundCaps: roundCaps)
            let cap = roundCaps ? min(thickness / 2, width / 2) : 0
            let tip = ends.start + (ends.end - ends.start) * p
            let a = ends.start - (ends.end >= ends.start ? cap : -cap)
            let b = tip + (ends.end >= ends.start ? cap : -cap)
            return min(a, b)...max(a, b)
        }

        /// The same line in AppKit's bottom-left space.
        func flipped(primaryScreenHeight: CGFloat) -> Geometry {
            Geometry(startX: startX, endX: endX, y: primaryScreenHeight - y, thickness: thickness)
        }
    }

    /// Nil when there is no rect to draw on: an app that does not report word bounds gets no line (it fails open, and there is no
    /// guess from the caret, the mouse or the window). `rect` is Accessibility's, top-left origin.
    static func geometry(wordRect: CGRect?, rightToLeft: Bool = false, increaseContrast: Bool = false,
                         tuning: Tuning = .standard) -> Geometry? {
        guard let rect = wordRect, sane(rect) else { return nil }
        let left = rect.minX - overhang, right = rect.maxX + overhang
        return Geometry(startX: rightToLeft ? right : left, endX: rightToLeft ? left : right,
                        y: rect.minY + rect.height * yFractionFromTop,
                        thickness: thickness(tuning: tuning, increaseContrast: increaseContrast))
    }

    /// Chromium: one line of text, not a wrapped word's two (measured line heights there are 15-30 points).
    static let chromiumMaxWordHeight: CGFloat = 40

    static func sane(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0 && rect.width <= maxWordWidth && rect.height <= maxWordHeight
    }

    /// A rect that can be ONE word of `length` UTF-16 units: sane, at least 1 x 6 points, at most `maxHeight` points tall, no
    /// wider than the characters could be, and, when the field's frame is known, centred inside it. Rejects what Chromium answers while
    /// its word geometry is off: a zero-size placeholder at the page's or the screen's corner, or the whole page area.
    static func plausibleWordRect(_ rect: CGRect, field: CGRect?, length: Int, maxHeight: CGFloat = maxWordHeight) -> Bool {
        guard sane(rect), rect.width >= 1, rect.height >= 6, rect.height <= maxHeight else { return false }
        guard rect.width <= CGFloat(max(1, length)) * rect.height * 1.1 + 8 else { return false }
        if let field, field.width > 0, field.height > 0 {
            guard field.insetBy(dx: -4, dy: -4).contains(CGPoint(x: rect.midX, y: rect.midY)), rect.width <= field.width + 8 else { return false }
        }
        return true
    }

    /// Section 1.3: a rect that does not intersect any of the screens (or the window, when it is known) is in the wrong coordinate
    /// space, and would put a red line somewhere random.
    static func rect(_ rect: CGRect, isOnAny containers: [CGRect]) -> Bool {
        sane(rect) && containers.contains { $0.intersects(rect) }
    }

    /// Section 1.7: the sweep follows the writing direction, taken from the first strong character of the new word. Hebrew, Arabic,
    /// Syriac, Thaana and N'Ko are right to left.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x0590...0x08FF).contains(v) || (0xFB1D...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v) { return true }
            if scalar.properties.isAlphabetic { return false }
        }
        return false
    }

    /// An Accessibility rect (top-left origin, y down, on the primary display) in AppKit's bottom-left coordinates.
    static func appKitRect(fromAX rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.origin.x, y: primaryScreenHeight - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }

    /// The field range of the word a fix just wrote: `wordStart` is its UTF-16 offset in the buffer that ends at the caret.
    static func replacedWordFieldRange(caret: Int, bufferUTF16Count: Int, wordStart: Int, newWordUTF16Count: Int) -> NSRange? {
        LuskoWriterAutomatic.fieldRange(caret: caret, bufferUTF16Count: bufferUTF16Count, word: wordStart..<(wordStart + newWordUTF16Count))
    }

    // MARK: the frame at a given time

    struct Frame: Equatable {
        /// 0...1 of the line drawn, from its start.
        var progress: Double
        var alpha: Double
    }

    /// The line `elapsed` seconds after the replacement was issued, or nil before it starts and once it has faded out. `opacity` is
    /// the line's full opacity (`opacity(kind:appearance:increaseContrast:)`). Not for `Kind.undo`: see `undoFrame`.
    static func frame(at elapsed: TimeInterval, opacity: Double = opacityLight, reduceMotion: Bool = false,
                      tuning: Tuning = .standard, sweepSeconds: TimeInterval? = nil) -> Frame? {
        guard elapsed.isFinite, elapsed >= 0 else { return nil }
        if reduceMotion {
            guard elapsed < reducedMotionTotalSeconds else { return nil }
            if elapsed < reducedMotionHoldSeconds { return Frame(progress: 1, alpha: opacity) }
            let fade = (elapsed - reducedMotionHoldSeconds) / reducedMotionFadeSeconds
            return Frame(progress: 1, alpha: opacity * (1 - Curve.easeIn.value(at: fade)))
        }
        // `sweepSeconds` overrides the tuned sweep for a shorter mark (an end mark) or a longer span (tone).
        let sweep = sweepSeconds ?? tuning.sweep
        let total = sweep + tuning.hold + tuning.fade
        guard elapsed < total else { return nil }
        if elapsed < sweep { return Frame(progress: (tuning.easeOut ? Curve.easeOut : Curve.linear).value(at: elapsed / sweep), alpha: opacity) }
        if elapsed < sweep + tuning.hold { return Frame(progress: 1, alpha: opacity) }
        let fade = (elapsed - sweep - tuning.hold) / tuning.fade
        return Frame(progress: 1, alpha: opacity * (1 - Curve.easeIn.value(at: fade)))
    }

    /// The undo line: full length at the start, retracting from the end of the word to its start over `undoRetractSeconds` (ease-in),
    /// full opacity throughout. Reduce Motion: shown whole for 150 ms, then faded over 120 ms.
    static func undoFrame(at elapsed: TimeInterval, opacity: Double = undoOpacity, reduceMotion: Bool = false) -> Frame? {
        guard elapsed.isFinite, elapsed >= 0 else { return nil }
        if reduceMotion {
            guard elapsed < undoReducedShowSeconds + undoReducedFadeSeconds else { return nil }
            if elapsed < undoReducedShowSeconds { return Frame(progress: 1, alpha: opacity) }
            return Frame(progress: 1, alpha: opacity * (1 - (elapsed - undoReducedShowSeconds) / undoReducedFadeSeconds))
        }
        guard elapsed < undoRetractSeconds else { return nil }
        return Frame(progress: 1 - Curve.easeIn.value(at: elapsed / undoRetractSeconds), alpha: opacity)
    }

    // MARK: tone, end marks, commas (sections 1.9, 2.3)

    /// The tone line is dashed: 4 pt dash, 3 pt gap, butt caps (round caps on dashes turn into dots).
    static let toneDashLength: CGFloat = 4
    static let toneGapLength: CGFloat = 3

    /// A tone rewrite sweeps its whole span: `clamp(125 + (width - 60) / 4, 125, 300)` ms across all segments.
    static func toneSweepSeconds(totalWidth: CGFloat) -> TimeInterval {
        let ms = min(max(125 + (Double(totalWidth) - 60) / 4, 125), 300)
        return ms / 1000
    }

    /// An end mark's line: at least 10 pt long, extended to the LEFT only, from `maxX - 10` to `maxX + 1` (it never runs into empty
    /// space after the sentence). Returns the x range.
    static let endMarkMinLength: CGFloat = 10
    static let endMarkRightOverhang: CGFloat = 1

    static func endMarkSegment(markRect: CGRect) -> (startX: CGFloat, endX: CGFloat) {
        (min(markRect.minX - overhang, markRect.maxX - endMarkMinLength), markRect.maxX + endMarkRightOverhang)
    }

    /// A comma's line: the same minimum length, centred on the comma.
    static func commaSegment(commaRect: CGRect) -> (startX: CGFloat, endX: CGFloat) {
        (commaRect.midX - endMarkMinLength / 2, commaRect.midX + endMarkMinLength / 2)
    }

    // MARK: a word that wraps (section 1.6)

    /// True when the word's rect is taller than 1.5 times its first character's: only then are the first and last characters asked for.
    static func mayWrap(wordRect: CGRect, firstCharacterRect: CGRect) -> Bool { wordRect.height > firstCharacterRect.height * 1.5 }

    /// The x ranges to draw for a word asked by its first and last character. One range on one line; two ranges across two lines
    /// (the first from the first character to the line's right edge, the second from the line's left edge to the last character);
    /// nil for more than two lines or when the rects do not make sense. `union` is the rect of the whole word.
    static func wrappedSegments(first: CGRect, last: CGRect, union: CGRect) -> [(startX: CGFloat, endX: CGFloat)]? {
        guard sane(first), sane(last), union.height > 0 else { return nil }
        let line = first.height
        if abs(first.midY - last.midY) < line * 0.5 { return [(first.minX, last.maxX)] }
        guard union.height <= line * 2.5 else { return nil }
        return [(first.minX, union.maxX), (union.minX, last.maxX)]
    }

    /// The sweep's time is shared out by width, so a wrapped word sweeps as one stroke (the second segment starts when the first ends).
    static func sweepShares(widths: [CGFloat], total: TimeInterval = LuskoWriterStrikeLine.defaultSweepSeconds) -> [TimeInterval] {
        let sum = widths.reduce(0, +)
        guard sum > 0 else { return widths.map { _ in 0 } }
        return widths.map { total * Double($0 / sum) }
    }

    // MARK: a batch (Manual, section 4.2)

    static let maxBatchSpans = 20
    static let batchRectBudgetSeconds: TimeInterval = 0.060
    static let staggerCapSeconds: TimeInterval = 0.030
    static let staggerWindowSeconds: TimeInterval = 0.300

    /// `min(30, 300 / (n - 1))` ms between the starts, so the last line starts within 300 ms however many there are.
    static func stagger(forSpans n: Int) -> TimeInterval {
        guard n > 1 else { return 0 }
        return min(staggerCapSeconds, staggerWindowSeconds / Double(n - 1))
    }

    /// No lines for a batch of more than 20 spans, when the rect reads took over 60 ms in all, or when the fix went in by paste.
    static func batchAllowed(spans: Int, rectReadSeconds: TimeInterval, viaPaste: Bool) -> Bool {
        spans > 0 && spans <= maxBatchSpans && rectReadSeconds <= batchRectBudgetSeconds && !viaPaste
    }

    // MARK: what clears the lines (section 1.5)

    enum Event: Equatable, CaseIterable {
        case plainLetter
        case returnKey, arrowKey, homeEndPageKey, mouseDown, scrollWheel, appSwitch, focusChange
        /// A Delete that reaches into the replaced word.
        case deleteIntoWord
        /// A Delete that stays after the word.
        case deleteAfterWord
    }

    /// Plain letters typed after a fix do not cancel its line: typed-ahead letters sit to the right of the word.
    static func cancelsLines(_ event: Event) -> Bool {
        switch event {
        case .plainLetter, .deleteAfterWord: return false
        case .returnKey, .arrowKey, .homeEndPageKey, .mouseDown, .scrollWheel, .appSwitch, .focusChange, .deleteIntoWord: return true
        }
    }

    /// The event a key code stands for, when it is one that clears lines (Return, an arrow, Home, End, Page Up, Page Down). Letters,
    /// Delete and everything else are not mapped here: a Delete only clears the lines when it reaches into the replaced word, which
    /// needs the buffer, so it is decided where the buffer is.
    static func event(forKeyCode code: Int) -> Event? {
        switch code {
        case 36, 76: return .returnKey
        case 123, 124, 125, 126: return .arrowKey
        case 115, 116, 119, 121: return .homeEndPageKey
        default: return nil
        }
    }

    /// Where an edit's NEW text sits in the text after ALL the edits were applied: its start moves by the length changes of the
    /// edits before it. `edits` are against the original text.
    static func newRange(of edit: LuskoWriterEdit, among edits: [LuskoWriterEdit]) -> Range<Int> {
        var shift = 0
        for other in edits where other.range.upperBound <= edit.range.lowerBound && other != edit {
            shift += other.new.utf16.count - other.old.utf16.count
        }
        let start = max(0, edit.range.lowerBound + shift)
        return start..<(start + edit.new.utf16.count)
    }

    /// One red line a review asks for: where the changed text sits in the text after ALL the edits, what it is, and which kind of mark.
    struct LineRequest: Equatable {
        var range: Range<Int>
        var text: String
        var kind: LuskoWriterEdit.Kind
        var delay: TimeInterval
    }

    /// The lines T2 draws over `edits`: a word line for each changed word, a comma and the end mark (a capital alone gets none).
    static func terminatorLineRequests(for edits: [LuskoWriterEdit]) -> [LineRequest] {
        let drawn = edits.filter { showsLine(for: $0.kind) }
        let hasWord = drawn.contains { $0.kind.changesWords }
        return drawn.map { edit in
            let range = newRange(of: edit, among: edits)
            return LineRequest(range: range, text: edit.new, kind: edit.kind,
                               delay: (edit.kind == .endMark && hasWord) ? endMarkDelayAfterWordSeconds : 0)
        }
    }

    /// The lines on screen, oldest first. Starting one beyond `maxLines` sends the oldest away.
    struct Book: Equatable {
        private(set) var active: [Int] = []

        /// Registers a new line and returns the ids that must now fade out (over `cancelFadeSeconds`). One review that draws more lines
        /// than `maxLines` passes its own count as `limit`, so its first words are not sent away by its last.
        mutating func begin(_ id: Int, limit: Int = LuskoWriterStrikeLine.maxLines) -> [Int] {
            active.append(id)
            var evicted = [Int]()
            while active.count > limit { evicted.append(active.removeFirst()) }
            return evicted
        }

        mutating func finish(_ id: Int) { active.removeAll { $0 == id } }

        /// Every cancel event: all lines fade; returns them.
        mutating func cancelAll() -> [Int] {
            defer { active = [] }
            return active
        }
    }
}
