// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the menu bar icon looks like in each state. APP-ONLY (Surface/).

import AppKit

/// The icon's pictures, all on one canvas so the icons beside it never move.
enum LuskoShareIconImage {
    static let size = NSSize(width: 19, height: 18)

    static func image(_ icon: LuskoShareIcon) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            switch icon {
            case .idle: symbol(LuskoShareFilesFeature.descriptor.symbolName, 14.5, .regular, in: rect)
            case .dropping: symbol("arrow.up.doc.fill", 14.5, .regular, in: rect)
            case .copied: symbol("checkmark", 13, .semibold, in: rect)
            case .problem: symbol("exclamationmark.circle", 14.5, .medium, in: rect)
            case .uploading(let step): ring(step, in: rect)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight, in rect: NSRect) {
        guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight)) else { return }
        glyph.draw(in: NSRect(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2,
                              width: glyph.size.width, height: glyph.size.height))
    }

    private static func ring(_ step: Int?, in rect: NSRect) {
        let centre = NSPoint(x: rect.midX, y: rect.midY), radius: CGFloat = 7.4
        let track = NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        track.lineWidth = 2
        NSColor.black.withAlphaComponent(0.28).setStroke()
        track.stroke()
        if let step, step > 0 {
            let done = NSBezierPath()
            done.appendArc(withCenter: centre, radius: radius, startAngle: 90,
                           endAngle: 90 - 360 * min(1, CGFloat(step) / CGFloat(LuskoShareIcon.steps)), clockwise: true)
            done.lineWidth = 2
            done.lineCapStyle = .round
            NSColor.black.setStroke()
            done.stroke()
        }
        symbol("arrow.up", 8, .bold, in: rect)
    }
}
