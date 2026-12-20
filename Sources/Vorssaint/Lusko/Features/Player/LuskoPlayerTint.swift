// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Player window's Now Playing side takes its colour from the artwork, so
// the window changes a little with each track (docs/design/apps, Player). This
// is the rule for that colour and for the window's two shapes. Foundation-only
// so the test runner covers it; the view is `Surface/LuskoPlayerWindowView.swift`.
//
// The artwork gives a hue. Dark mode puts it deep and fairly saturated with
// near-white ink; light mode puts it pale with deep ink. A grey or black-and-
// white picture has no hue worth keeping, so it falls back to Lusko's amber,
// held so low it reads as warm paper rather than as a colour: never grey.

import Foundation

struct LuskoPlayerTint: Equatable {
    /// sRGB, 0...1 per channel.
    struct RGB: Equatable {
        var r: Double
        var g: Double
        var b: Double

        init(_ r: Double, _ g: Double, _ b: Double) {
            self.r = r; self.g = g; self.b = b
        }

        /// WCAG 2.x relative luminance.
        var luminance: Double {
            func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }

        func contrast(with other: RGB) -> Double {
            let a = luminance, b = other.luminance
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        /// `self` laid over `ground` at `opacity`.
        func over(_ ground: RGB, opacity: Double) -> RGB {
            RGB(ground.r + (r - ground.r) * opacity, ground.g + (g - ground.g) * opacity, ground.b + (b - ground.b) * opacity)
        }

        /// Hue 0...1, saturation and brightness (HSB/HSV).
        var hsb: (h: Double, s: Double, v: Double) {
            let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
            var h = 0.0
            if delta > 0 {
                if maxC == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
                else if maxC == g { h = (b - r) / delta + 2 }
                else { h = (r - g) / delta + 4 }
                h /= 6
                if h < 0 { h += 1 }
            }
            return (h, maxC == 0 ? 0 : delta / maxC, maxC)
        }

        static func hsb(_ h: Double, _ s: Double, _ v: Double) -> RGB {
            let hue = (h - floor(h)) * 6
            let c = v * s
            let x = c * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1))
            let m = v - c
            let (r, g, b): (Double, Double, Double)
            switch Int(hue) {
            case 0: (r, g, b) = (c, x, 0)
            case 1: (r, g, b) = (x, c, 0)
            case 2: (r, g, b) = (0, c, x)
            case 3: (r, g, b) = (0, x, c)
            case 4: (r, g, b) = (x, 0, c)
            default: (r, g, b) = (c, 0, x)
            }
            return RGB(r + m, g + m, b + m)
        }
    }

    /// The panel behind the artwork.
    let background: RGB
    /// Title, times and glyphs on `background`.
    let ink: RGB

    /// Secondary text (artist, times) is `ink` at this opacity over `background`.
    static let secondaryOpacity = 0.74

    /// Lusko's amber hue (0xF0AE4A), for artwork with no colour of its own.
    static let fallbackHue = 36.0 / 360.0
    /// Below this saturation a picture counts as grey.
    static let greySaturation = 0.12

    /// The tint for the artwork's average colour, or for no artwork at all (nil).
    static func derive(from average: RGB?, dark: Bool) -> LuskoPlayerTint {
        let source = average?.hsb
        let colourful = source.map { $0.s >= greySaturation && $0.v >= 0.12 } ?? false
        let hue = colourful ? source!.h : fallbackHue
        let s = colourful ? source!.s : 0
        if dark {
            let saturation = colourful ? min(max(s, 0.30), 0.55) : 0.30
            return LuskoPlayerTint(background: .hsb(hue, saturation, 0.17), ink: .hsb(hue, 0.10, 0.97))
        }
        let saturation = colourful ? min(max(s * 0.35, 0.08), 0.16) : 0.10
        return LuskoPlayerTint(background: .hsb(hue, saturation, 0.97), ink: .hsb(hue, 0.55, 0.17))
    }

    var secondaryInk: RGB { ink.over(background, opacity: Self.secondaryOpacity) }
}

/// The Player window's two shapes: Now Playing beside the queue, or, narrower than `miniBelow`, the
/// mini player (Now Playing alone, the queue one click away).
enum LuskoPlayerWindowLayout {
    static let miniBelow: Double = 520
    /// The full window the queue button in the mini player grows back to.
    static let fullSize = (width: 960.0, height: 600.0)
    /// The title bar row: traffic lights, the add field and the gear.
    static let barHeight: Double = 52

    static func isMini(width: Double) -> Bool { width < miniBelow }

    /// The Now Playing column: 420 pt in the designed 960 pt window, never under 300 or over 420.
    static func nowPlayingWidth(windowWidth: Double) -> Double {
        min(420, max(300, (windowWidth * 0.44).rounded()))
    }

    /// The square artwork: as large as the column and the height allow, at most 300 pt (260 in the mini player).
    static func artworkSide(columnWidth: Double, height: Double, mini: Bool) -> Double {
        let chrome = mini ? 215.0 : 245.0
        let byWidth = columnWidth - (mini ? 40 : 72)
        let byHeight = height - barHeight - chrome
        return max(120, min(mini ? 260 : 300, byWidth, byHeight))
    }

    /// YouTube's 4:3 stills letterbox a 16:9 video in black bars. Filling a square from the 16:9 band in
    /// the middle, rather than from the whole picture, keeps the bars out of the artwork.
    static func letterboxZoom(width: Double, height: Double) -> Double {
        guard width > 0, height > 0 else { return 1 }
        let aspect = width / height
        return abs(aspect - 4.0 / 3.0) < 0.03 ? 4.0 / 3.0 : 1
    }
}
