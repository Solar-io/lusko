// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The colour themes: the catalogue, the published values each theme is built on, Lusko's own theme
// unchanged, the contrast rule for every palette, which palette is in force, the fall-back for unknown
// stored values, and the preferences. Expected values are hardcoded.

import Foundation

enum LuskoThemesTests {
    typealias T = LuskoThemeID

    static func run(_ suite: TestSuite) {
        suite.run("LuskoThemes.testCatalogue") { catalogue(suite) }
        suite.run("LuskoThemes.testPublishedValues") { publishedValues(suite) }
        suite.run("LuskoThemes.testLuskoThemeIsUnchanged") { luskoUnchanged(suite) }
        suite.run("LuskoThemes.testEveryPaletteHoldsTheContrastRule") { contrast(suite) }
        suite.run("LuskoThemes.testTheContrastCheckCanFail") { contrastCanFail(suite) }
        suite.run("LuskoThemes.testLightAndDarkPalettesAreWhatTheySay") { lightness(suite) }
        suite.run("LuskoThemes.testThePaletteInForce") { inForce(suite) }
        suite.run("LuskoThemes.testSanitizing") { sanitizing(suite) }
        suite.run("LuskoThemes.testPersistence") { persistence(suite) }
        suite.run("LuskoThemes.testPreferenceKeys") { preferenceKeys(suite) }
    }

    private static let palettes: [(String, LuskoPalette)] = [
        ("Lusko light", LuskoPalettes.luskoLight), ("Lusko dark", LuskoPalettes.luskoDark),
        ("Catppuccin Latte", LuskoPalettes.catppuccinLatte), ("Solarized Light", LuskoPalettes.solarizedLight),
        ("GitHub Light", LuskoPalettes.githubLight), ("Rosé Pine Dawn", LuskoPalettes.rosePineDawn),
        ("Dracula", LuskoPalettes.dracula), ("Catppuccin Mocha", LuskoPalettes.catppuccinMocha),
        ("Nord", LuskoPalettes.nord), ("Tokyo Night", LuskoPalettes.tokyoNight),
    ]

    private static func catalogue(_ suite: TestSuite) {
        suite.expect(T.allCases.count == 9, "themes: Lusko plus four light and four dark, got \(T.allCases.count)")
        suite.expect(T.lightChoices == [.lusko, .catppuccinLatte, .solarizedLight, .githubLight, .rosePineDawn],
                     "themes: the light choices, Lusko first")
        suite.expect(T.darkChoices == [.lusko, .dracula, .catppuccinMocha, .nord, .tokyoNight],
                     "themes: the dark choices, Lusko first")
        suite.expect(T.fallback == .lusko, "themes: Lusko is the default")
        let others = T.allCases.filter { $0 != .lusko }
        suite.expect(others.allSatisfy { T.lightChoices.contains($0) != T.darkChoices.contains($0) },
                     "themes: every theme but Lusko is in exactly one of the two lists")
        suite.expect(T.allCases.map(\.rawValue) == ["lusko", "catppuccin-latte", "solarized-light", "github-light",
                                                    "rose-pine-dawn", "dracula", "catppuccin-mocha", "nord", "tokyo-night"],
                     "themes: stored names are stable")
        suite.expect(Set(T.allCases.map(\.title)).count == 9 && T.catppuccinLatte.title == "Catppuccin Latte"
                        && T.rosePineDawn.title == "Rosé Pine Dawn" && T.tokyoNight.title == "Tokyo Night",
                     "themes: every theme has its own name")
        let distinct = Set(palettes.map { "\($0.1)" })
        suite.expect(distinct.count == palettes.count, "themes: ten distinct palettes")
    }

    /// Spot checks against each theme's published palette (sources in LuskoThemes.swift).
    private static func publishedValues(_ suite: TestSuite) {
        let dracula = LuskoPalettes.dracula
        suite.expect(dracula.window == 0x282A36 && dracula.ink == 0xF8F8F2 && dracula.accent == 0xBD93F9
                        && dracula.ok == 0x50FA7B && dracula.warn == 0xFFB86C && dracula.line == 0x6272A4,
                     "Dracula: background, foreground, purple, green, orange, comment")
        let mocha = LuskoPalettes.catppuccinMocha
        suite.expect(mocha.window == 0x1E1E2E && mocha.sunk == 0x181825 && mocha.ink == 0xCDD6F4
                        && mocha.accent == 0xCBA6F7 && mocha.bad == 0xF38BA8 && mocha.muted == 0xA6ADC8,
                     "Catppuccin Mocha: base, mantle, text, mauve, red, subtext0")
        let latte = LuskoPalettes.catppuccinLatte
        suite.expect(latte.window == 0xEFF1F5 && latte.sunk == 0xE6E9EF && latte.well == 0xDCE0E8
                        && latte.ink == 0x4C4F69 && latte.accent == 0x8839EF && latte.bad == 0xD20F39,
                     "Catppuccin Latte: base, mantle, crust, text, mauve, red")
        let nord = LuskoPalettes.nord
        suite.expect(nord.window == 0x2E3440 && nord.surface == 0x3B4252 && nord.ink == 0xECEFF4
                        && nord.accent == 0x88C0D0 && nord.ok == 0xA3BE8C && nord.warn == 0xEBCB8B,
                     "Nord: nord0, nord1, nord6, nord8, nord14, nord13")
        let tokyo = LuskoPalettes.tokyoNight
        suite.expect(tokyo.window == 0x1A1B26 && tokyo.sunk == 0x16161E && tokyo.ink == 0xC0CAF5
                        && tokyo.accent == 0x7AA2F7 && tokyo.bad == 0xF7768E,
                     "Tokyo Night: bg, bg_dark, fg, blue, red")
        let solarized = LuskoPalettes.solarizedLight
        suite.expect(solarized.window == 0xFDF6E3 && solarized.sunk == 0xEEE8D5 && solarized.ink == 0x073642
                        && solarized.onAccent == 0xFDF6E3,
                     "Solarized Light: base3, base2, base02")
        let github = LuskoPalettes.githubLight
        suite.expect(github.window == 0xFFFFFF && github.sunk == 0xF6F8FA && github.ink == 0x1F2328
                        && github.accent == 0x0969DA && github.accentSoft == 0xDDF4FF && github.muted == 0x59636E
                        && github.ok == 0x1A7F37 && github.warn == 0x9A6700 && github.bad == 0xD1242F,
                     "GitHub Light: Primer's default, muted, fg, accent, success, attention and danger")
        let dawn = LuskoPalettes.rosePineDawn
        suite.expect(dawn.window == 0xFAF4ED && dawn.surface == 0xFFFAF3 && dawn.ink == 0x464261
                        && dawn.ok == 0x286983 && dawn.line == 0xCECACD,
                     "Rosé Pine Dawn: base, surface, text, pine, highlight high")
    }

    /// Lusko's own theme is exactly what LuskoTheme drew before themes, so nothing changes by default.
    private static func luskoUnchanged(_ suite: TestSuite) {
        let light = LuskoPalettes.luskoLight
        suite.expect([light.window, light.surface, light.sunk, light.well, light.hairline, light.line]
                        == [0xFCFAF5, 0xFFFEFA, 0xF5F0E6, 0xF0EADF, 0xEAE3D6, 0xD9D0BF],
                     "Lusko light: the grounds are unchanged")
        suite.expect([light.ink, light.ink2, light.muted, light.accent, light.accentSoft, light.accentInk, light.onAccent,
                       light.ok, light.warn, light.bad]
                        == [0x1B1A16, 0x47443C, 0x6B665C, 0xA5640A, 0xFBEFD9, 0x8A5300, 0xFFFFFF, 0x2F7A3E, 0x8F5500, 0xB3261E],
                     "Lusko light: text, accent and status are unchanged")
        suite.expect(light.series == [0xC98516, 0x0E9482, 0xD0583A, 0x3D72C4] && light.chartTrack == 0x1B1A16
                        && light.cardShadow == 0x3C2D14,
                     "Lusko light: chart colours, track and shadow are unchanged")
        let dark = LuskoPalettes.luskoDark
        suite.expect([dark.window, dark.surface, dark.sunk, dark.well, dark.hairline, dark.line]
                        == [0x1B1814, 0x27231E, 0x201C18, 0x2F2A24, 0x37312A, 0x4C443A],
                     "Lusko dark: the grounds are unchanged")
        suite.expect([dark.ink, dark.ink2, dark.muted, dark.accent, dark.accentSoft, dark.accentInk, dark.onAccent,
                      dark.ok, dark.warn, dark.bad]
                        == [0xF2EEE6, 0xD4CDC1, 0xA69F92, 0xF0AE4A, 0x3D2F1C, 0xF3B95C, 0x1B1A16, 0x7CC48A, 0xF0B45A, 0xF08A80],
                     "Lusko dark: text, accent and status are unchanged")
        suite.expect(dark.series == [0xC4851A, 0x159C86, 0xD9603F, 0x5B87D6] && dark.chartTrack == 0xF6DEBE
                        && dark.cardShadow == 0x000000,
                     "Lusko dark: chart colours, track and shadow are unchanged")
        suite.expect(T.lusko.palette(dark: false) == light && T.lusko.palette(dark: true) == dark,
                     "Lusko: light and dark answer with their own palette")
    }

    private static func contrast(_ suite: TestSuite) {
        for (name, palette) in palettes {
            let pairs = LuskoContrast.requiredPairs(palette)
            suite.expect(pairs.count == 26, "\(name): 26 pairs are held to 4.5:1, got \(pairs.count)")
            for pair in pairs {
                let ratio = LuskoContrast.ratio(pair.foreground, pair.background)
                suite.expect(ratio >= 4.5, "\(name): \(pair.label) is \(String(format: "%.2f", ratio)):1, under 4.5:1")
            }
            // A switch or a selected segment has to stand out from what it sits on (3:1 for shapes).
            for (ground, value) in [("window", palette.window), ("surface", palette.surface)] {
                let ratio = LuskoContrast.ratio(palette.accent, value)
                suite.expect(ratio >= 3, "\(name): the accent is \(String(format: "%.2f", ratio)):1 on \(ground), under 3:1")
            }
            suite.expect(LuskoContrast.leastRequired(palette).ratio >= 4.5, "\(name): the weakest pair still holds 4.5:1")
        }
    }

    /// The rule is a real check: the contrast maths is right at its ends, and a palette that breaks it is caught.
    private static func contrastCanFail(_ suite: TestSuite) {
        suite.expectClose(LuskoContrast.ratio(0xFFFFFF, 0x000000), 21, "contrast: white on black is 21:1")
        suite.expectClose(LuskoContrast.ratio(0x777777, 0x777777), 1, "contrast: a colour on itself is 1:1")
        suite.expectClose(LuskoContrast.ratio(0x767676, 0xFFFFFF), 4.54, "contrast: #767676 on white is 4.54:1", tol: 0.01)
        var broken = LuskoPalettes.dracula
        broken.onAccent = 0xFFFFFF  // white on Dracula's purple
        let failing = LuskoContrast.requiredPairs(broken)
            .filter { LuskoContrast.ratio($0.foreground, $0.background) < 4.5 }.map(\.label)
        suite.expect(failing.contains("onAccent on accent") && LuskoContrast.leastRequired(broken).ratio < 4.5,
                     "contrast: white on Dracula purple is caught, got \(failing)")
        var dim = LuskoPalettes.githubLight
        dim.muted = 0x8C959F  // a grey that reads, but not at 4.5:1
        suite.expect(LuskoContrast.leastRequired(dim).ratio < 4.5, "contrast: a too-light caption grey is caught")
    }

    /// A light theme is light and a dark theme is dark, so neither list can show the wrong kind.
    private static func lightness(_ suite: TestSuite) {
        for theme in T.lightChoices {
            let palette = theme.palette(dark: false)
            suite.expect(LuskoContrast.luminance(palette.window) > 0.6
                            && LuskoContrast.luminance(palette.ink) < LuskoContrast.luminance(palette.window),
                         "\(theme.title) light: a light page with darker ink")
        }
        for theme in T.darkChoices {
            let palette = theme.palette(dark: true)
            suite.expect(LuskoContrast.luminance(palette.window) < 0.05
                            && LuskoContrast.luminance(palette.ink) > LuskoContrast.luminance(palette.window),
                         "\(theme.title) dark: a dark page with lighter ink")
        }
    }

    private static func inForce(_ suite: TestSuite) {
        typealias Choice = LuskoThemeSelection.Choice
        suite.expect(Choice.standard == Choice(light: .lusko, dark: .lusko, commandBar: .matchApp),
                     "in force: the standard choice is Lusko for both, bar matching the app")
        suite.expect(Choice.standard.palette(dark: false) == LuskoPalettes.luskoLight
                        && Choice.standard.palette(dark: true) == LuskoPalettes.luskoDark,
                     "in force: by default light draws Lusko light and dark draws Lusko dark")
        let picked = Choice(light: .githubLight, dark: .nord, commandBar: .light)
        suite.expect(picked.palette(dark: false) == LuskoPalettes.githubLight && picked.palette(dark: true) == LuskoPalettes.nord,
                     "in force: the light theme for light, the dark theme for dark")
        suite.expect(picked.theme(dark: false) == .githubLight && picked.theme(dark: true) == .nord,
                     "in force: the theme for each appearance")
        suite.expect(LuskoCommandBarTheme.isThemed(dark: true, choice: picked)
                        && LuskoCommandBarTheme.isThemed(dark: false, choice: picked)
                        && !LuskoCommandBarTheme.isThemed(dark: true, choice: .standard)
                        && !LuskoCommandBarTheme.isThemed(dark: false, choice: Choice(light: .lusko, dark: .dracula, commandBar: .matchApp))
                        && LuskoCommandBarTheme.isThemed(dark: true, choice: Choice(light: .lusko, dark: .dracula, commandBar: .matchApp)),
                     "in force: the bar wears a theme only when the appearance it shows has one other than Lusko")
        // What every LuskoTheme colour reads: set and read back, then put back as it was.
        let before = LuskoThemeSelection.current
        LuskoThemeSelection.setCurrent(Choice(light: .solarizedLight, dark: .tokyoNight, commandBar: .dark))
        suite.expect(LuskoThemeSelection.palette(dark: false) == LuskoPalettes.solarizedLight
                        && LuskoThemeSelection.palette(dark: true) == LuskoPalettes.tokyoNight,
                     "in force: the colours read the choice that was put in force")
        LuskoThemeSelection.setCurrent(before)
        suite.expect(LuskoThemeSelection.current == before, "in force: the choice is put back")
        suite.expect(LuskoCommandBarAppearance.matchApp.appearanceName == nil
                        && LuskoCommandBarAppearance.light.appearanceName == "NSAppearanceNameAqua"
                        && LuskoCommandBarAppearance.dark.appearanceName == "NSAppearanceNameDarkAqua",
                     "command bar: Match app inherits, Light and Dark pin Aqua and Dark Aqua")
        suite.expect(LuskoCommandBarAppearance.allCases.map(\.title) == ["Match app", "Light", "Dark"],
                     "command bar: the three choices in order")
    }

    private static func sanitizing(_ suite: TestSuite) {
        for raw in [nil, "", "neon", "DRACULA", "Nord", "catppuccin_latte", " lusko"] as [String?] {
            suite.expect(T.sanitizedLight(raw) == .lusko && T.sanitizedDark(raw) == .lusko,
                         "sanitizing: \(raw.map { "\"\($0)\"" } ?? "nil") falls back to Lusko for both")
        }
        suite.expect(T.sanitizedLight("dracula") == .lusko && T.sanitizedLight("tokyo-night") == .lusko,
                     "sanitizing: a dark theme stored as the light one falls back to Lusko")
        suite.expect(T.sanitizedDark("github-light") == .lusko && T.sanitizedDark("rose-pine-dawn") == .lusko,
                     "sanitizing: a light theme stored as the dark one falls back to Lusko")
        suite.expect(T.lightChoices.allSatisfy { T.sanitizedLight($0.rawValue) == $0 }
                        && T.darkChoices.allSatisfy { T.sanitizedDark($0.rawValue) == $0 },
                     "sanitizing: every choice round-trips")
        suite.expect(LuskoCommandBarAppearance.sanitized(nil) == .matchApp
                        && LuskoCommandBarAppearance.sanitized("auto") == .matchApp
                        && LuskoCommandBarAppearance.sanitized("Dark") == .matchApp
                        && LuskoCommandBarAppearance.sanitized("match") == .matchApp
                        && LuskoCommandBarAppearance.sanitized("light") == .light
                        && LuskoCommandBarAppearance.sanitized("dark") == .dark,
                     "sanitizing: the bar's appearance falls back to Match app")
    }

    private static func persistence(_ suite: TestSuite) {
        let name = "vorss.tests.lusko-themes.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "themes: test defaults open")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        suite.expect(LuskoThemeSelection.load(from: defaults) == .standard,
                     "persistence: nothing stored loads Lusko for both, bar matching the app")
        let picked = LuskoThemeSelection.Choice(light: .rosePineDawn, dark: .catppuccinMocha, commandBar: .dark)
        LuskoThemeSelection.save(picked, to: defaults)
        suite.expect(defaults.string(forKey: "luskoThemeLight") == "rose-pine-dawn"
                        && defaults.string(forKey: "luskoThemeDark") == "catppuccin-mocha"
                        && defaults.string(forKey: "luskoCommandBarAppearance") == "dark",
                     "persistence: the choice is stored as plain names")
        suite.expect(LuskoThemeSelection.load(from: defaults) == picked, "persistence: the choice comes back")
        defaults.set("solarized-dark", forKey: DefaultsKey.luskoThemeLight)
        defaults.set("github-light", forKey: DefaultsKey.luskoThemeDark)
        defaults.set(42, forKey: DefaultsKey.luskoCommandBarAppearance)
        suite.expect(LuskoThemeSelection.load(from: defaults) == .standard,
                     "persistence: unknown, crossed or wrongly typed values fall back to the defaults")
    }

    private static func preferenceKeys(_ suite: TestSuite) {
        suite.expect(DefaultsKey.luskoThemeLight == "luskoThemeLight" && DefaultsKey.luskoThemeDark == "luskoThemeDark"
                        && DefaultsKey.luskoCommandBarAppearance == "luskoCommandBarAppearance",
                     "preferences: the keys are stable")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.luskoThemeLight] as? String == "lusko"
                        && Defaults.registeredDefaults[DefaultsKey.luskoThemeDark] as? String == "lusko"
                        && Defaults.registeredDefaults[DefaultsKey.luskoCommandBarAppearance] as? String == "match",
                     "preferences: registered defaults are Lusko, Lusko and Match app")
        let backup = SettingsBackupSupport.exportKeys()
        suite.expect(backup.contains(DefaultsKey.luskoThemeLight) && backup.contains(DefaultsKey.luskoThemeDark)
                        && backup.contains(DefaultsKey.luskoCommandBarAppearance),
                     "preferences: a settings backup carries the themes and the bar's appearance")
    }
}
