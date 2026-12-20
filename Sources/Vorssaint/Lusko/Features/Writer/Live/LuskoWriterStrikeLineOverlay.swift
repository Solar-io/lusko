// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8 (docs/design/STRIKE_UPDATE_VISUALS.md sections 1, 2.3, 6). APP-ONLY. Draws the thin red line that sweeps across a
// changed word. WHAT it draws (colour, opacity, thickness, y, the curves, the times, dashes, right-to-left, the two-line cap, which
// events clear it) is `LuskoWriterStrikeLine`, pure and tested; this file is the click-through window and the Core Animation that follow
// it. It is called AFTER the replacement was issued, so it cannot delay it, and an app that reports no word bounds never gets here.
// Nothing animates inside the text field: the line lives in its own borderless, non-activating, mouse-transparent panel.
//
// NOT unit tested (it needs a screen): the window, the layers and the animations. Tools/lusko-writer-live-check.sh lists it UNTESTED.
// Not wired: the Manual batch (several staggered lines) and tone rewrites. Their numbers are in `LuskoWriterStrikeLine` with tests.

import AppKit
import QuartzCore

@MainActor
final class LuskoWriterStrikeLineOverlay {
    enum Mark { case word, endMark, comma }

    private var panel: NSPanel?
    private var book = LuskoWriterStrikeLine.Book()
    private var layers: [Int: CAShapeLayer] = [:]
    private var nextID = 0
    private var observer: NSObjectProtocol?

    init() {
        // An app switch clears every line (section 1.5).
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.cancelAll() } }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    /// `axRect` is the changed text's rectangle as Accessibility reports it (top-left origin on the primary display). `text` is the
    /// new text (its first strong character gives the direction). `delay` staggers a line behind another one of the same pass.
    func show(axRect: CGRect, kind: LuskoWriterStrikeLine.Kind, text: String, mark: Mark = .word, delay: TimeInterval = 0,
              tuning: LuskoWriterStrikeLine.Tuning = .standard, maxLines: Int = LuskoWriterStrikeLine.maxLines) {
        guard let primary = NSScreen.screens.first else { return }
        let appKitRect = LuskoWriterStrikeLine.appKitRect(fromAX: axRect, primaryScreenHeight: primary.frame.height)
        guard LuskoWriterStrikeLine.rect(appKitRect, isOnAny: NSScreen.screens.map(\.frame)) else { return }
        // The HUD goes 10 pt under the line it reports (design section 3.1).
        LuskoWriterHUDAnchor.record(axRect: axRect)
        let workspace = NSWorkspace.shared
        let increaseContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        let reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearance: LuskoWriterStrikeLine.Appearance = dark ? .dark : .light

        // The geometry is made in Accessibility space, then flipped, so the 0.58 of the height is measured from the top.
        guard var geometry = LuskoWriterStrikeLine.geometry(wordRect: axRect, rightToLeft: LuskoWriterStrikeLine.isRightToLeft(text),
                                                            increaseContrast: increaseContrast, tuning: tuning) else { return }
        var sweep = tuning.sweep
        switch mark {
        case .word:
            if kind == .tone { sweep = LuskoWriterStrikeLine.toneSweepSeconds(totalWidth: geometry.width) }
        case .endMark:
            let range = LuskoWriterStrikeLine.endMarkSegment(markRect: axRect)
            geometry.startX = range.startX; geometry.endX = range.endX
            sweep = LuskoWriterStrikeLine.markSweepSeconds(tuning: tuning)
        case .comma:
            let range = LuskoWriterStrikeLine.commaSegment(commaRect: axRect)
            geometry.startX = range.startX; geometry.endX = range.endX
            sweep = LuskoWriterStrikeLine.markSweepSeconds(tuning: tuning)
        }
        let flipped = geometry.flipped(primaryScreenHeight: primary.frame.height)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let union = NSScreen.screens.dropFirst().reduce(primary.frame) { $0.union($1.frame) }
        if panel.frame != union { panel.setFrame(union, display: false, animate: false) }
        panel.orderFrontRegardless()
        guard let host = panel.contentView?.layer else { return }

        nextID += 1
        let id = nextID
        for old in book.begin(id, limit: max(maxLines, LuskoWriterStrikeLine.maxLines)) { fade(old, over: LuskoWriterStrikeLine.cancelFadeSeconds) }

        let opacity = LuskoWriterStrikeLine.opacity(kind: kind, appearance: appearance, increaseContrast: increaseContrast, tuning: tuning)
        // In the host layer's space (the panel covers the union of the screens).
        let local = LuskoWriterStrikeLine.Geometry(startX: flipped.startX - union.minX, endX: flipped.endX - union.minX,
                                                   y: flipped.y - union.minY, thickness: flipped.thickness)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let line = LuskoWriterStrikePanel.lineLayer(geometry: local, dashed: kind == .tone,
                                                    color: Self.color(LuskoWriterStrikeLine.colorHex(kind: kind, appearance: appearance)).cgColor,
                                                    opacity: opacity)
        host.addSublayer(line)
        CATransaction.commit()
        layers[id] = line

        let start = CACurrentMediaTime() + delay
        let total: TimeInterval
        if kind == .undo {
            total = reduceMotion ? LuskoWriterStrikeLine.undoReducedShowSeconds + LuskoWriterStrikeLine.undoReducedFadeSeconds : LuskoWriterStrikeLine.undoRetractSeconds
            if reduceMotion {
                line.add(Self.opacityFade(from: opacity, begin: start + LuskoWriterStrikeLine.undoReducedShowSeconds,
                                          duration: LuskoWriterStrikeLine.undoReducedFadeSeconds, curve: nil), forKey: "fade")
            } else {
                line.add(Self.stroke(from: 1, to: 0, begin: start, duration: LuskoWriterStrikeLine.undoRetractSeconds, curve: .easeIn), forKey: "retract")
            }
        } else if reduceMotion {
            total = LuskoWriterStrikeLine.reducedMotionTotalSeconds
            line.add(Self.opacityFade(from: opacity, begin: start + LuskoWriterStrikeLine.reducedMotionHoldSeconds,
                                      duration: LuskoWriterStrikeLine.reducedMotionFadeSeconds, curve: .easeIn), forKey: "fade")
        } else {
            total = sweep + tuning.hold + tuning.fade
            line.add(Self.stroke(from: 0, to: 1, begin: start, duration: sweep, curve: tuning.easeOut ? .easeOut : .linear), forKey: "sweep")
            line.add(Self.opacityFade(from: opacity, begin: start + sweep + tuning.hold, duration: tuning.fade, curve: .easeIn), forKey: "fade")
        }
        // Before its start (a staggered line) the layer must not show: the stroke animation holds its first value backwards.
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + total + 0.05) { [weak self] in self?.remove(id) }
    }

    /// Return, an arrow, Home/End/Page, a mouse down, a scroll, an app switch, a change of focus, a Delete into the word.
    func cancelAll() {
        for id in book.cancelAll() { fade(id, over: LuskoWriterStrikeLine.cancelFadeSeconds) }
    }

    private func fade(_ id: Int, over seconds: TimeInterval) {
        guard let layer = layers[id] else { return }
        layer.removeAnimation(forKey: "fade")
        let current = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = 0
        layer.add(Self.opacityFade(from: Double(current), begin: CACurrentMediaTime(), duration: seconds, curve: nil), forKey: "cancel")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.02) { [weak self] in self?.remove(id) }
    }

    private func remove(_ id: Int) {
        book.finish(id)
        layers.removeValue(forKey: id)?.removeFromSuperlayer()
        if layers.isEmpty { panel?.orderOut(nil) }
    }

    // MARK: pieces

    private static func timing(_ curve: LuskoWriterStrikeLine.Curve?) -> CAMediaTimingFunction {
        guard let c = curve else { return CAMediaTimingFunction(name: .linear) }
        return CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
    }

    private static func stroke(from: Double, to: Double, begin: CFTimeInterval, duration: TimeInterval,
                               curve: LuskoWriterStrikeLine.Curve) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "strokeEnd")
        a.fromValue = from
        a.toValue = to
        a.beginTime = begin
        a.duration = duration
        a.timingFunction = timing(curve)
        a.fillMode = .both
        return a
    }

    private static func opacityFade(from: Double, begin: CFTimeInterval, duration: TimeInterval,
                                    curve: LuskoWriterStrikeLine.Curve?) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = 0
        a.beginTime = begin
        a.duration = duration
        a.timingFunction = timing(curve)
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
        return a
    }

    private static func color(_ hex: String) -> NSColor {
        let digits = hex.dropFirst()
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return .systemRed }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// `LuskoWriterStrikePanel.make()`: no window animation, so the line appears where it belongs and only the sweep moves it.
    private func makePanel() -> NSPanel { LuskoWriterStrikePanel.make() }
}
