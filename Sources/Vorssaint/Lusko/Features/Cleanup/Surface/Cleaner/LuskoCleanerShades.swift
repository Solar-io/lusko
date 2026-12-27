// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the few colours it needs beyond the theme: soft washes behind the good, careful and permanent parts,
// the red button, the used part of the disk and the four ages of the file map. Lusko's own theme has the approved values;
// every other theme mixes them from its own palette, moved only as far as text on them needs (4.5:1). TEST-LINKED.

import Foundation

struct LuskoCleanerShades: Equatable {
    var used: UInt32
    var okFill: UInt32
    var okSoft: UInt32
    var warnSoft: UInt32
    var badSoft: UInt32
    /// The permanent button, under white.
    var badFill: UInt32
    /// Under six months, under a year, under two, above.
    var ages: [UInt32]
    /// Text on each of `ages`.
    var ageTexts: [UInt32]

    static func of(_ palette: LuskoPalette) -> LuskoCleanerShades {
        if palette == LuskoPalettes.luskoLight { return light }
        if palette == LuskoPalettes.luskoDark { return dark }
        return mixed(palette)
    }

    private static let light = LuskoCleanerShades(
        used: 0xD8CDB8, okFill: 0x5B9C69, okSoft: 0xE9F1E4, warnSoft: 0xFBEFD9, badSoft: 0xF9E7E1, badFill: 0xB3261E,
        ages: [0xECE2CD, 0xE8CD97, 0xD9A344, 0x9A5C08], ageTexts: [0x1B1A16, 0x1B1A16, 0x1B1A16, 0xFFFFFF])

    private static let dark = LuskoCleanerShades(
        used: 0x554A3D, okFill: 0x5B9C69, okSoft: 0x22301F, warnSoft: 0x3D2F1C, badSoft: 0x42231D, badFill: 0xBF3A2E,
        ages: [0x3A332A, 0x5E4522, 0x96671C, 0xE0A03C], ageTexts: [0xF2EEE6, 0xF2EEE6, 0xFFFFFF, 0x1B1A16])

    private static func mixed(_ palette: LuskoPalette) -> LuskoCleanerShades {
        func soft(_ status: UInt32) -> UInt32 {
            // As much of the status colour as still carries the ink and the status itself.
            for part in [0.16, 0.13, 0.1, 0.07, 0.04] {
                let wash = mix(palette.surface, status, part)
                if LuskoContrast.ratio(palette.ink, wash) >= 4.5, LuskoContrast.ratio(palette.ink2, wash) >= 4.5,
                   LuskoContrast.ratio(status, wash) >= 4.5 { return wash }
            }
            return palette.surface
        }
        let ages = [0.12, 0.38, 0.7, 1].map { mix(palette.well, palette.seriesAmber, $0) }.map { fill -> UInt32 in
            // A fill halfway between the two texts carries neither; it moves toward the ground.
            var fill = fill
            while ratio(fill, best(palette, fill)) < 4.5 { fill = mix(fill, palette.well, 0.08) }
            return fill
        }
        var badFill = palette.bad
        while LuskoContrast.ratio(0xFFFFFF, badFill) < 4.5 { badFill = mix(badFill, 0x000000, 0.06) }
        return LuskoCleanerShades(
            used: mix(palette.well, palette.muted, 0.3), okFill: mix(palette.ok, palette.surface, 0.2),
            okSoft: soft(palette.ok), warnSoft: soft(palette.warn), badSoft: soft(palette.bad), badFill: badFill,
            ages: ages, ageTexts: ages.map { best(palette, $0) })
    }

    private static func ratio(_ first: UInt32, _ second: UInt32) -> Double { LuskoContrast.ratio(first, second) }

    /// The theme's ink or its ground, whichever reads better on `fill`.
    private static func best(_ palette: LuskoPalette, _ fill: UInt32) -> UInt32 {
        ratio(palette.ink, fill) >= ratio(palette.window, fill) ? palette.ink : palette.window
    }

    static func mix(_ first: UInt32, _ second: UInt32, _ part: Double) -> UInt32 {
        [16, 8, 0].reduce(UInt32(0)) { sum, shift in
            let (a, b) = (Double((first >> shift) & 0xFF), Double((second >> shift) & 0xFF))
            return sum | (UInt32((a + (b - a) * part).rounded()) << shift)
        }
    }
}
