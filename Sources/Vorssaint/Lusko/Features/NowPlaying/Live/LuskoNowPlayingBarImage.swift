// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Draws a `LuskoNowPlayingBar`. One picture for the menu bar and for the settings page. APP-ONLY.
//
// Everything but the cover is drawn in black for a template image, so macOS picks the colour for each display's menu
// bar, light or dark. A picture with a cover in it keeps its own colours.

import AppKit

@MainActor
enum LuskoNowPlayingBarImage {
    static let height: CGFloat = 22
    static let font = NSFont.menuBarFont(ofSize: 0)

    static func measure(_ text: String) -> Double {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// - Parameter pressed: the button to show as pressed, for the moment after a click.
    static func image(_ bar: LuskoNowPlayingBar, cover: NSImage?, pressed: LuskoNowPlayingBar.Target? = nil) -> NSImage {
        let image = NSImage(size: NSSize(width: bar.width, height: height), flipped: false) { _ in
            for segment in bar.segments {
                draw(segment, cover: cover, pressed: pressed != nil && segment.target == pressed)
            }
            return true
        }
        image.isTemplate = !(cover != nil && bar.segments.contains { if case .cover = $0.part { return true } else { return false } })
        return image
    }

    private static func draw(_ segment: LuskoNowPlayingBar.Segment, cover: NSImage?, pressed: Bool) {
        let room = NSRect(x: segment.x, y: 0, width: segment.width, height: height)
        if pressed {
            NSColor.black.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: room.insetBy(dx: 3, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        switch segment.part {
        case .symbol(let name):
            let size: CGFloat = name == "chevron.down" ? 9 : name == "music.quarternote.3" ? 14 : name == "pause.fill" && segment.target == .card ? 10 : 12.5
            symbol(name, size: size, in: room, alpha: segment.enabled ? 1 : 0.35)
        case .text(let text):
            let line = text as NSString
            let size = line.size(withAttributes: [.font: font])
            // A point above the middle, on the line the clock and the app menus are written on.
            line.draw(at: NSPoint(x: room.minX, y: ((height - size.height) / 2).rounded() + 1),
                      withAttributes: [.font: font, .foregroundColor: NSColor.black])
        case .cover(let paused):
            let side = LuskoNowPlayingBar.coverSide
            let tile = NSRect(x: room.midX - side / 2, y: (height - side) / 2, width: side, height: side)
            let shape = NSBezierPath(roundedRect: tile, xRadius: 4, yRadius: 4)
            guard let cover else {
                NSColor.black.withAlphaComponent(0.2).setFill()
                shape.fill()
                symbol(paused ? "pause.fill" : "music.note", size: 10, in: tile, alpha: 1)
                return
            }
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            NSGraphicsContext.current?.imageInterpolation = .high
            cover.draw(in: tile, from: square(cover.size), operation: .sourceOver, fraction: 1)
            if paused {
                NSColor.black.withAlphaComponent(0.45).setFill()
                tile.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            if paused { symbol("pause.fill", size: 9, in: tile, alpha: 1, color: .white) }
        }
    }

    /// The middle square of a cover that is not one.
    private static func square(_ size: NSSize) -> NSRect {
        let side = min(size.width, size.height)
        return NSRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
    }

    private static func symbol(_ name: String, size: CGFloat, in room: NSRect, alpha: CGFloat, color: NSColor = .black) {
        let style = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color.withAlphaComponent(alpha)]))
        guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
        glyph.draw(in: NSRect(x: room.midX - glyph.size.width / 2, y: room.midY - glyph.size.height / 2,
                              width: glyph.size.width, height: glyph.size.height))
    }
}
