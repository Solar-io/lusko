// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Scratchpad colour presets: the table, readable text on every fill, the
// fall-back for an unknown stored value, the opacity rule and the preference.
// Expected values are hardcoded.

import Foundation

enum LuskoPadColorTests {
    typealias C = LuskoPadColor

    static func run(_ suite: TestSuite) {
        table(suite)
        readability(suite)
        sanitizing(suite)
        opacity(suite)
        preference(suite)
    }

    private static func table(_ suite: TestSuite) {
        suite.expect(C.allCases.count == 19, "pad colour: nineteen presets")
        suite.expect(C.allCases.first == .standard && C.standard.rawValue == "default"
                     && C.defaultsValue == "default",
                     "pad colour: Default is first and is the default value")
        suite.expect(C.standard.fill == nil && C.standard.textColor == nil
                     && C.standard.secondaryTextColor == nil && C.standard.forcesDarkAppearance == nil,
                     "pad colour: Default carries no fill, no text colour and leaves the appearance alone")
        suite.expect(C.white.fill == LuskoPadRGB(255, 255, 255), "pad colour: White is pure white")
        let fills = C.allCases.compactMap { $0.fill?.hex }
        suite.expect(fills.count == 18 && Set(fills).count == 18, "pad colour: eighteen distinct solid fills")
        suite.expect(Set(C.allCases.map(\.title)).count == 19 && !C.allCases.contains { $0.title.isEmpty },
                     "pad colour: every preset has its own name")
        suite.expect(C.paper.fill?.hex == 0xFBF8F1 && C.sage.fill?.hex == 0xE3EAD8
                     && C.charcoal.fill?.hex == 0x24201B && C.graphite.fill?.hex == 0x1D1E21,
                     "pad colour: fills are the documented hex values")
        suite.expect(C.coral.fill?.hex == 0xFAC4B0 && C.apricot.fill?.hex == 0xF9D2A4
                     && C.butter.fill?.hex == 0xF6E39C && C.mint.fill?.hex == 0xC2ECD3
                     && C.teal.fill?.hex == 0xA6DBD5 && C.sky.fill?.hex == 0xBFDCF5
                     && C.navy.fill?.hex == 0x1E2B45 && C.forest.fill?.hex == 0x1F3A2E,
                     "pad colour: the added colours are the documented hex values")
        // Raw values are what Settings stores: the old ones must never move.
        suite.expect(["default", "white", "paper", "sand", "sage", "mist", "rose", "lavender",
                      "slate", "charcoal", "graphite"].allSatisfy { C(rawValue: $0) != nil }
                     && C.lavender.rawValue == "lavender" && C.graphite.rawValue == "graphite",
                     "pad colour: every value stored by an earlier build still reads back")
        suite.expect(C.allCases.filter { $0.forcesDarkAppearance == true } == [.slate, .charcoal, .graphite, .navy, .forest],
                     "pad colour: exactly slate, charcoal, graphite, navy and forest are dark")
        suite.expect(C.menuRows == [[.white, .paper, .sand, .rose, .sage, .mist, .lavender],
                                    [.coral, .apricot, .butter, .mint, .teal, .sky],
                                    [.charcoal, .graphite, .slate, .navy, .forest]],
                     "pad colour: the grid is soft, bright and dark rows, warm to cool")
        suite.expect(C.menu.count == 18 && Set(C.menu) == Set(C.allCases.filter { $0 != .standard }),
                     "pad colour: the pad's menu shows every colour but Default, each once")
        suite.expect(C.menuRows[2].allSatisfy { $0.forcesDarkAppearance == true }
                     && C.menuRows[0...1].joined().allSatisfy { $0.forcesDarkAppearance == false },
                     "pad colour: the last row is exactly the dark fills")
        suite.expect(C.darkText.hex == 0x1B1A16 && C.lightText.hex == 0xF3EEE5,
                     "pad colour: text is Lusko's warm ink and cream")
    }

    private static func readability(_ suite: TestSuite) {
        for color in C.allCases {
            guard let fill = color.fill, let text = color.textColor, let dim = color.secondaryTextColor else { continue }
            let ratio = text.contrast(with: fill)
            suite.expect(ratio >= 4.5, "pad colour: \(color.title) text contrast \(ratio) is at least 4.5")
            let dimRatio = dim.contrast(with: fill)
            suite.expect(dimRatio >= 3.0, "pad colour: \(color.title) secondary text contrast \(dimRatio) is at least 3")
            // The pinned pin and the preview toggle are amber, the copied tick is
            // green (LuskoTheme's accent and ok, light and dark values): glyphs need 3:1.
            let dark = color.forcesDarkAppearance == true
            let amber = LuskoPadRGB(hex: dark ? 0xF0AE4A : 0xA5640A)
            let green = LuskoPadRGB(hex: dark ? 0x7CC48A : 0x2F7A3E)
            suite.expect(amber.contrast(with: fill) >= 3.0 && green.contrast(with: fill) >= 3.0,
                         "pad colour: \(color.title) keeps the amber and green glyphs at 3:1 or better")
        }
        suite.expect(C.textColor(onFill: LuskoPadRGB(255, 255, 255)) == C.darkText
                     && C.textColor(onFill: LuskoPadRGB(0, 0, 0)) == C.lightText,
                     "pad colour: dark text on white, light text on black")
        // A mid-tone where the wrong pick fails: 0x767676 is the darkest grey that
        // still takes dark text at 4.5; one step darker must flip to light text.
        suite.expect(C.textColor(onFill: LuskoPadRGB(0x80, 0x80, 0x80)) == C.darkText
                     && C.textColor(onFill: LuskoPadRGB(0x60, 0x60, 0x60)) == C.lightText,
                     "pad colour: the text colour flips between a light and a dark mid grey")
        suite.expect(abs(LuskoPadRGB(255, 255, 255).contrast(with: LuskoPadRGB(0, 0, 0)) - 21) < 0.001
                     && abs(LuskoPadRGB(255, 255, 255).contrast(with: LuskoPadRGB(255, 255, 255)) - 1) < 0.001,
                     "pad colour: the contrast ratio spans 1 to 21")
        suite.expect(C.slate.forcesDarkAppearance == true && C.white.forcesDarkAppearance == false
                     && C.sand.forcesDarkAppearance == false,
                     "pad colour: dark fills take the dark appearance, light fills the light one")
        suite.expect(LuskoPadRGB(0x33, 0x36, 0x3B).hex == 0x33363B && LuskoPadRGB(hex: 0x1D1E21).g == 0x1E,
                     "pad colour: hex round-trips")
    }

    private static func sanitizing(_ suite: TestSuite) {
        suite.expect(C.sanitized(nil) == .standard && C.sanitized("") == .standard
                     && C.sanitized("neon") == .standard && C.sanitized("SAGE") == .standard,
                     "pad colour: missing, blank, unknown and wrong-case values fall back to Default")
        suite.expect(C.allCases.allSatisfy { C.sanitized($0.rawValue) == $0 },
                     "pad colour: every stored value round-trips")
    }

    private static func opacity(_ suite: TestSuite) {
        suite.expect(C.standard.fillOpacity(slider: 0) == 0 && C.standard.fillOpacity(slider: 0.35) == 0.35,
                     "pad colour: Default keeps the slider's opacity, including zero")
        suite.expect(C.allCases.filter { $0 != .standard }.allSatisfy {
            $0.fillOpacity(slider: 0) == 1 && $0.fillOpacity(slider: 0.4) == 1
        }, "pad colour: a chosen colour is solid even with the slider at zero")
    }

    private static func preference(_ suite: TestSuite) {
        suite.expect((Defaults.registeredDefaults[DefaultsKey.luskoScratchpadColor] as? String) == "default"
                     && SettingsBackupSupport.exportKeys().contains(DefaultsKey.luskoScratchpadColor)
                     && DefaultsKey.luskoScratchpadColor == "mixerScratchpadColor",
                     "pad colour: defaults to Default, is backed up, key is stable")
    }
}
