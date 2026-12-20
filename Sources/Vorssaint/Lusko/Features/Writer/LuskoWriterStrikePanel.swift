// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-8. TEST-LINKED (AppKit). The click-through panel the red line is drawn in, and the line's layer, made here so the two
// things that decide what the maintainer sees on screen are under test (`Live/LuskoWriterStrikeLineOverlay.swift` only animates them):
//
//   * The panel must NOT animate when it is ordered in. An NSPanel's default `animationBehavior` plays the window "zoom in" on
//     `orderFront`, scaled about the panel's centre. The panel covers every screen, so the line rode in from the lower right toward
//     its place for about 120 ms: the sweep looked like it ran right to left (2026-10-26, measured on a 60 fps recording), and
//     the first frames of every line were spent in the wrong place.
//   * The line's layer has no implicit actions, so nothing but the sweep and the fade ever moves it.

import AppKit
import QuartzCore

enum LuskoWriterStrikePanel {
    /// Borderless, non-activating, mouse-transparent, on every Space, and with no window animation in or out.
    @MainActor
    static func make() -> NSPanel {
        let made = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        made.animationBehavior = .none
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.ignoresMouseEvents = true
        made.level = .statusBar
        made.isReleasedWhenClosed = false
        made.hidesOnDeactivate = false
        made.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        made.setAccessibilityElement(false)
        let content = NSView(frame: .zero)
        content.wantsLayer = true
        made.contentView = content
        return made
    }

    /// The layer for one line, `geometry` already in the host layer's coordinates. Round caps sit inside the word (see
    /// `LuskoWriterStrikeLine.Geometry.strokeEnds`); the dashed tone line uses butt caps. No implicit animation of any property.
    static func lineLayer(geometry: LuskoWriterStrikeLine.Geometry, dashed: Bool, color: CGColor, opacity: Double) -> CAShapeLayer {
        let line = CAShapeLayer()
        line.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "strokeEnd": NSNull(), "opacity": NSNull(),
                        "lineWidth": NSNull(), "strokeColor": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(), "contents": NSNull()]
        let ends = geometry.strokeEnds(roundCaps: !dashed)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: ends.start, y: geometry.y))
        path.addLine(to: CGPoint(x: ends.end, y: geometry.y))
        line.path = path
        line.fillColor = nil
        line.strokeColor = color
        line.lineWidth = geometry.thickness
        line.lineCap = dashed ? .butt : .round
        if dashed {
            line.lineDashPattern = [NSNumber(value: Double(LuskoWriterStrikeLine.toneDashLength)),
                                    NSNumber(value: Double(LuskoWriterStrikeLine.toneGapLength))]
        }
        line.opacity = Float(opacity)
        return line
    }
}
