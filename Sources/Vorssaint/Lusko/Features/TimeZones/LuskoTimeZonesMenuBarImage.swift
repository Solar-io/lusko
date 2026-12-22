// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Time Zones: the menu bar clock drawn as one image, one line at the menu bar's own size or two small ones. The width
// comes from the widest time there can be, not from the time shown, so 9:59 turning into 10:00 moves nothing.
// TEST-LINKED (AppKit text measuring only). A template image: macOS colours it for a light or dark menu bar.

import AppKit

enum LuskoTimeZonesMenuBarImage {
    private static let height: CGFloat = 20
    private static let gap: CGFloat = 4

    static func font(lines: Int) -> NSFont {
        lines > 1 ? MenuBarIndicatorDrawing.textFont : .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    }

    static func size(of text: LuskoTimeZonesMenuBarText) -> NSSize {
        let attributes = [NSAttributedString.Key.font: font(lines: text.lines.count)]
        func widest(_ strings: [String]) -> CGFloat {
            strings.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        }
        return NSSize(width: ceil(widest(text.lines.map(\.code)) + gap + widest(text.widestTimes)), height: height)
    }

    static func image(for text: LuskoTimeZonesMenuBarText) -> NSImage {
        let size = size(of: text)
        let font = font(lines: text.lines.count)
        let image = NSImage(size: size, flipped: false) { rect in
            let rowHeight: CGFloat = text.lines.count > 1 ? rect.height / 2 : rect.height
            for (index, line) in text.lines.enumerated() {
                // The code steps back a little, so the time is what the eye lands on.
                let code = NSAttributedString(string: line.code, attributes: [
                    .font: font, .foregroundColor: NSColor.black.withAlphaComponent(0.65)])
                let time = NSAttributedString(string: line.time, attributes: [
                    .font: font, .foregroundColor: NSColor.black])
                let top = rect.maxY - rowHeight * CGFloat(index)
                func y(_ string: NSAttributedString) -> CGFloat { top - (rowHeight + string.size().height) / 2 }
                code.draw(at: NSPoint(x: 0, y: y(code)))
                time.draw(at: NSPoint(x: rect.width - time.size().width, y: y(time)))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = text.spoken
        return image
    }
}
