// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §10.5). The colours: warm paper and ink in both appearances for what follows the system, and dark frosted in the panel, whatever the system does (S12), with
// the system accent as the one accent and amber and red only where they mean something. A table of plain values rather than a colour set in an asset
// catalog, so a test can read it: every text colour must clear 4.5:1 on every surface it is drawn on, in both appearances. TEST-LINKED; the SwiftUI
// wrappers are in `Surface/LuskoClipTheme.swift`.

import AppKit

enum LuskoClipPalette {
    struct RGB: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        init(_ hex: UInt32) {
            red = Double((hex >> 16) & 0xFF) / 255
            green = Double((hex >> 8) & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
        }

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

        /// WCAG relative luminance.
        var luminance: Double {
            func linear(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        func contrast(with other: RGB) -> Double {
            let (a, b) = (luminance, other.luminance)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        /// How far this is from a grey, 0 to 1.
        var saturation: Double {
            let (top, bottom) = (max(red, green, blue), min(red, green, blue))
            return top == 0 ? 0 : (top - bottom) / top
        }

        func blended(toward other: RGB, by fraction: Double) -> RGB {
            RGB(red: red + (other.red - red) * fraction, green: green + (other.green - green) * fraction, blue: blue + (other.blue - blue) * fraction)
        }
    }

    /// One appearance's worth of colours.
    struct Scheme: Equatable, Sendable {
        /// The item list and the preview.
        var ground: RGB
        /// The collection sidebar, one step away from the ground.
        var sidebar: RGB
        /// The search field, cards, overlays.
        var raised: RGB
        var ink: RGB
        var secondary: RGB
        var tertiary: RGB
        var amber: RGB
        var red: RGB
        /// A link's second line.
        var link: RGB

        var surfaces: [RGB] { [ground, sidebar, raised] }
        var texts: [RGB] { [ink, secondary, tertiary, amber, red, link] }
    }

    static let light = Scheme(ground: RGB(0xFDFCF9), sidebar: RGB(0xF5F2EA), raised: RGB(0xFFFFFF), ink: RGB(0x1B1A16), secondary: RGB(0x5F5B52),
                              tertiary: RGB(0x6E695F), amber: RGB(0x855400), red: RGB(0xA3261C), link: RGB(0x2257AE))
    /// The dark text tokens are also the dark frosted panel's (S12), which is dark in both system appearances, so they are the ones that hold 4.5:1 over the
    /// frost with a white desktop behind it, on a hover or selection fill (`panelFillAlpha`, and the composite step of the palette test).
    static let dark = Scheme(ground: RGB(0x1D1C19), sidebar: RGB(0x181714), raised: RGB(0x272622), ink: RGB(0xF7F5F0), secondary: RGB(0xDAD7D0),
                             tertiary: RGB(0xCFCBC3), amber: RGB(0xF0C97F), red: RGB(0xFCBDB5), link: RGB(0xB4CFFB))

    // MARK: The dark frosted panel (S12)

    /// What `NSVisualEffectView.Material.fullScreenUI`, dark and behind the window, puts on screen with nothing over it: read back from VM screenshots
    /// (macOS 26.6.2, `Spike/clip-columns/cells.swift`) as 0x8F over a pure white desktop and 0x1A over pure black, and taken a little past that here. The material
    /// is what lets the fill be this thin: it darkens a white desktop by itself, and it keeps a coloured one's colour where `hudWindow` greys it out.
    static let panelMaterialOverWhite = RGB(0x969798)
    static let panelMaterialOverBlack = RGB(0x1A1C1E)
    /// The fill under the text, drawn over the material at `panelFillAlpha`. 55% is the least that holds 4.5:1 for every text token over a white desktop on a
    /// hover or selection fill (`panelRaisedLift`).
    static let panelFill = RGB(0x0D0D0C)
    static let panelFillAlpha = 0.55
    /// The same panel with Reduce Transparency on, and the fallback backdrop: opaque.
    static let panelSolidFill = RGB(0x141311)
    /// How far a hover or selection fill sits toward white from the panel at the most. There are no raised cards in the panel.
    static let panelRaisedLift = 0.06

    /// `fill` at `alpha` over a flat `backdrop`, the way the window server blends it (in the encoded values).
    static func composite(_ fill: RGB, alpha: Double, over backdrop: RGB) -> RGB { backdrop.blended(toward: fill, by: alpha) }

    /// The fill of a button that deletes, with white text on it in both appearances.
    static let dangerFill = RGB(0xB3261E)

    static func scheme(dark isDark: Bool) -> Scheme { isDark ? dark : light }

    /// A colour that follows the appearance of whatever draws it.
    static func dynamic(_ pick: @escaping @Sendable (Scheme) -> RGB) -> NSColor {
        NSColor(name: nil) { appearance in
            pick(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light).color
        }
    }
}
