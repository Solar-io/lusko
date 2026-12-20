// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Player window's artwork tint and its two shapes. Expected values are hardcoded.

import Foundation

enum LuskoPlayerTintTests {
    typealias T = LuskoPlayerTint
    typealias RGB = LuskoPlayerTint.RGB

    static func run(_ suite: TestSuite) {
        suite.run("PlayerTintTests.testInkReadsOnEveryTint") { readable(suite) }
        suite.run("PlayerTintTests.testHueFollowsTheArtwork") { hue(suite) }
        suite.run("PlayerTintTests.testGreyArtworkIsWarmNotGrey") { grey(suite) }
        suite.run("PlayerTintTests.testWindowShapes") { shapes(suite) }
    }

    private static let samples: [RGB] = [
        RGB(0.85, 0.40, 0.25), RGB(0.10, 0.30, 0.90), RGB(0.20, 0.75, 0.30), RGB(1, 1, 0),
        RGB(0.5, 0.5, 0.5), RGB(0, 0, 0), RGB(1, 1, 1), RGB(0.95, 0.10, 0.60),
    ]

    private static func readable(_ suite: TestSuite) {
        for dark in [true, false] {
            for sample in samples + [nil] {
                let tint = T.derive(from: sample, dark: dark)
                let ink = tint.ink.contrast(with: tint.background)
                let secondary = tint.secondaryInk.contrast(with: tint.background)
                suite.expect(ink >= 7, "tint: ink \(ink) reads at 7:1 on \(String(describing: sample)) dark=\(dark)")
                suite.expect(secondary >= 4.5,
                             "tint: secondary \(secondary) reads at 4.5:1 on \(String(describing: sample)) dark=\(dark)")
            }
        }
    }

    private static func hue(_ suite: TestSuite) {
        // The mockup's own pair: a terracotta cover gives a deep brown panel in dark and a blush one in light.
        let dark = T.derive(from: RGB(0.80, 0.42, 0.25), dark: true)
        let light = T.derive(from: RGB(0.80, 0.42, 0.25), dark: false)
        suite.expect(abs(dark.background.hsb.h * 360 - 19) < 2 && abs(dark.background.hsb.v - 0.17) < 0.005,
                     "tint: dark panel keeps the artwork's hue, deep (\(dark.background.hsb))")
        suite.expect(abs(light.background.hsb.h * 360 - 19) < 2 && light.background.hsb.v > 0.96
                     && light.background.hsb.s <= 0.16,
                     "tint: light panel keeps the artwork's hue, pale (\(light.background.hsb))")
        let blue = T.derive(from: RGB(0.10, 0.30, 0.90), dark: true)
        suite.expect(abs(blue.background.hsb.h * 360 - 225) < 2, "tint: a blue cover gives a blue panel")
        suite.expect(blue.background.hsb.s <= 0.55 + 1e-9, "tint: saturation is capped so the panel never shouts")
    }

    private static func grey(_ suite: TestSuite) {
        for sample in [RGB(0.5, 0.5, 0.5), RGB(0, 0, 0), RGB(1, 1, 1), nil] {
            for dark in [true, false] {
                let background = T.derive(from: sample, dark: dark).background.hsb
                suite.expect(abs(background.h - T.fallbackHue) < 0.005 && background.s >= 0.08,
                             "tint: grey or missing artwork falls back to warm amber paper, not grey (\(background))")
            }
        }
        suite.expect(T.derive(from: RGB(0.55, 0.5, 0.5), dark: true) == T.derive(from: nil, dark: true),
                     "tint: a nearly grey picture counts as grey")
    }

    private static func shapes(_ suite: TestSuite) {
        typealias L = LuskoPlayerWindowLayout
        suite.expect(L.isMini(width: 340) && L.isMini(width: 519) && !L.isMini(width: 520) && !L.isMini(width: 960),
                     "player window: narrower than 520 pt is the mini player")
        suite.expect(L.nowPlayingWidth(windowWidth: 960) == 420 && L.nowPlayingWidth(windowWidth: 520) == 300
                     && L.nowPlayingWidth(windowWidth: 800) == 352,
                     "player window: Now Playing is 420 pt at the designed size and never under 300")
        suite.expect(L.artworkSide(columnWidth: 420, height: 600, mini: false) == 300
                     && L.artworkSide(columnWidth: 420, height: 500, mini: false) == 203
                     && L.artworkSide(columnWidth: 340, height: 520, mini: true) == 253,
                     "player window: artwork is as large as fits, at most 300 pt (260 in the mini player)")
        suite.expect(L.letterboxZoom(width: 480, height: 360) == 4.0 / 3.0 && L.letterboxZoom(width: 1280, height: 720) == 1
                     && L.letterboxZoom(width: 500, height: 500) == 1,
                     "player window: only a 4:3 still is zoomed past its letterbox bars")
    }
}
