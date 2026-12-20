// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §3.5, §10.5 item 10). How an RTF preview stays legible when the source set its own colours: black text
// copied from a white page must not vanish into the dark preview, and a white page must not paint a glaring band behind every line. PURE, TEST-LINKED.
//
// It changes only what is DRAWN in the preview. The stored bytes and what Return pastes are untouched, so a paste still carries the source's own colours.
//
//   * A page colour is not a highlight. A grey at either end of the scale behind the text is the source's page showing through, so it goes. A coloured or
//     mid-grey background is a highlight the author chose, and stays.
//   * Text keeps its hue wherever it can. A grey that fails 4.5:1 on what is behind it becomes the theme's ink. A colour that fails is moved toward white or
//     black just far enough to pass, so a red word stays a red word.
//   * Text with no colour of its own takes the ink, which is what makes an RTF with no colour table legible at all: AppKit would draw it black.
//   * A heading set at 72 points is cut to the size of the card; the smaller sizes keep their differences.

import AppKit

enum LuskoClipRichLegibility {
    static let minimumContrast = 4.5
    static let largestSize: CGFloat = 24
    /// Below this saturation a colour counts as a grey.
    private static let greyLimit = 0.12

    static func adapted(_ text: NSAttributedString, dark: Bool) -> NSAttributedString {
        let scheme = LuskoClipPalette.scheme(dark: dark)
        let out = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: out.length)
        text.enumerateAttributes(in: whole, options: []) { attributes, range, _ in
            var behind = scheme.ground
            if let highlight = (attributes[.backgroundColor] as? NSColor).flatMap(rgb) {
                if isPageColour(highlight) {
                    out.removeAttribute(.backgroundColor, range: range)
                } else {
                    behind = highlight
                }
            }
            let own = (attributes[.foregroundColor] as? NSColor).flatMap(rgb)
            out.addAttribute(.foregroundColor, value: legible(own, on: behind, scheme: scheme).color, range: range)
            if let font = attributes[.font] as? NSFont, font.pointSize > largestSize,
               let smaller = NSFont(descriptor: font.fontDescriptor, size: largestSize) {
                out.addAttribute(.font, value: smaller, range: range)
            }
        }
        return out
    }

    static func isPageColour(_ colour: LuskoClipPalette.RGB) -> Bool {
        colour.saturation < greyLimit && (colour.luminance > 0.7 || colour.luminance < 0.03)
    }

    static func legible(_ own: LuskoClipPalette.RGB?, on behind: LuskoClipPalette.RGB, scheme: LuskoClipPalette.Scheme) -> LuskoClipPalette.RGB {
        guard let own else { return best(scheme.ink, on: behind) }
        if own.contrast(with: behind) >= minimumContrast { return own }
        if own.saturation < greyLimit { return best(scheme.ink, on: behind) }
        let target = behind.luminance < 0.18 ? LuskoClipPalette.RGB(0xFFFFFF) : LuskoClipPalette.RGB(0x000000)
        for step in 1...10 {
            let moved = own.blended(toward: target, by: Double(step) / 10)
            if moved.contrast(with: behind) >= minimumContrast { return moved }
        }
        return target
    }

    /// The ink, or black or white when a highlight leaves the ink unreadable.
    private static func best(_ ink: LuskoClipPalette.RGB, on behind: LuskoClipPalette.RGB) -> LuskoClipPalette.RGB {
        if ink.contrast(with: behind) >= minimumContrast { return ink }
        let (black, white) = (LuskoClipPalette.RGB(0x000000), LuskoClipPalette.RGB(0xFFFFFF))
        return black.contrast(with: behind) >= white.contrast(with: behind) ? black : white
    }

    private static func rgb(_ colour: NSColor) -> LuskoClipPalette.RGB? {
        guard let srgb = colour.usingColorSpace(.sRGB) else { return nil }
        return LuskoClipPalette.RGB(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
    }
}
