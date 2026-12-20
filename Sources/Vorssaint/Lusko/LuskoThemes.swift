// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The colour themes. The person picks one theme for light and one for dark (Settings, General,
// Appearance); the app's System / Light / Dark choice decides which of the two is showing. Lusko's own
// warm cream and amber stays the default for both, so nothing changes until someone picks.
//
// Every theme fills the same tokens `LuskoTheme` draws with (`Lusko/Bridge/LuskoTheme.swift`), as plain
// 0xRRGGBB values so the self-test runner can hold each one to the contrast rule:
//   * text on a solid accent fill (`onAccent` on `accent`) and accent text on the page, a card, the
//     sidebar and the accent wash (`accentInk`) hold 4.5:1;
//   * ink, secondary ink and muted captions hold 4.5:1 on the page, a card, the sidebar and a well;
//   * ok / warn / bad hold 4.5:1 as text on the page and a card, and under `onAccent` as a fill.
// Values come from each theme's published palette (source on each theme). Where a published colour
// misses that rule on its own ground, the shade is moved within the same hue only as far as the rule
// needs, and the line says so ("deepened" / "lifted"). Steps a palette has no colour for (a middle text
// tone, a well between two greys, the accent wash) are mixes of two palette colours, also marked.
//
// Foundation only: the self-test runner compiles this file. The AppKit side (dynamic colours, redraw on
// change, the Settings rows) is in `Lusko/Bridge/LuskoThemeController.swift`.

import Foundation

/// One appearance's colours, 0xRRGGBB, one field per `LuskoTheme` token.
struct LuskoPalette: Equatable, Sendable {
    /// The page ground of every window and the dropdown.
    var window: UInt32
    /// Cards and groups, lifted off `window` by a hairline and a soft shadow.
    var surface: UInt32
    /// One step away from the ground: the sidebar, tab tracks, tiles inside a card.
    var sunk: UInt32
    /// The search field, the hovered row, the off switch.
    var well: UInt32
    var hairline: UInt32
    var line: UInt32
    var ink: UInt32
    var ink2: UInt32
    var muted: UInt32
    var accent: UInt32
    var accentSoft: UInt32
    var accentInk: UInt32
    var onAccent: UInt32
    var ok: UInt32
    var warn: UInt32
    var bad: UInt32
    /// The four chart colours, in the roles the charts already use (amber, teal, coral, blue).
    var seriesAmber: UInt32
    var seriesTeal: UInt32
    var seriesCoral: UInt32
    var seriesBlue: UInt32
    /// The colour a chart's empty track is drawn in, at a few percent.
    var chartTrack: UInt32
    /// The colour of a card's soft shadow.
    var cardShadow: UInt32

    var texts: [UInt32] { [ink, ink2, muted] }
    var textGrounds: [UInt32] { [window, surface, sunk, well] }
    var accentInkGrounds: [UInt32] { [window, surface, sunk, accentSoft] }
    var statuses: [UInt32] { [ok, warn, bad] }
    var series: [UInt32] { [seriesAmber, seriesTeal, seriesCoral, seriesBlue] }
}

/// WCAG 2 relative luminance and contrast ratio.
enum LuskoContrast {
    static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
    }

    static func ratio(_ first: UInt32, _ second: UInt32) -> Double {
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The pairs a palette must hold at 4.5:1, each with a label for a failure message.
    static func requiredPairs(_ palette: LuskoPalette) -> [(label: String, foreground: UInt32, background: UInt32)] {
        var pairs: [(String, UInt32, UInt32)] = [("onAccent on accent", palette.onAccent, palette.accent)]
        let grounds = [("window", palette.window), ("surface", palette.surface), ("sunk", palette.sunk), ("well", palette.well)]
        for (name, ground) in [("window", palette.window), ("surface", palette.surface), ("sunk", palette.sunk),
                               ("accentSoft", palette.accentSoft)] {
            pairs.append(("accentInk on \(name)", palette.accentInk, ground))
        }
        for (text, value) in [("ink", palette.ink), ("ink2", palette.ink2), ("muted", palette.muted)] {
            for (name, ground) in grounds { pairs.append(("\(text) on \(name)", value, ground)) }
        }
        for (status, value) in [("ok", palette.ok), ("warn", palette.warn), ("bad", palette.bad)] {
            pairs.append(("\(status) on window", value, palette.window))
            pairs.append(("\(status) on surface", value, palette.surface))
            pairs.append(("onAccent on \(status)", palette.onAccent, value))
        }
        return pairs
    }

    /// The weakest required pair, for tests and the Settings preview.
    static func leastRequired(_ palette: LuskoPalette) -> (label: String, ratio: Double) {
        requiredPairs(palette)
            .map { ($0.label, ratio($0.foreground, $0.background)) }
            .min { $0.1 < $1.1 } ?? ("", 21)
    }
}

/// A theme. `lusko` has both a light and a dark palette; every other theme is one or the other.
enum LuskoThemeID: String, CaseIterable, Identifiable, Sendable {
    case lusko
    case catppuccinLatte = "catppuccin-latte"
    case solarizedLight = "solarized-light"
    case githubLight = "github-light"
    case rosePineDawn = "rose-pine-dawn"
    case dracula
    case catppuccinMocha = "catppuccin-mocha"
    case nord
    case tokyoNight = "tokyo-night"

    var id: String { rawValue }

    static let fallback: LuskoThemeID = .lusko
    /// The Light theme choices, in the order Settings shows them.
    static let lightChoices: [LuskoThemeID] = [.lusko, .catppuccinLatte, .solarizedLight, .githubLight, .rosePineDawn]
    /// The Dark theme choices, in the order Settings shows them.
    static let darkChoices: [LuskoThemeID] = [.lusko, .dracula, .catppuccinMocha, .nord, .tokyoNight]

    var title: String {
        switch self {
        case .lusko: return "Lusko"
        case .catppuccinLatte: return "Catppuccin Latte"
        case .solarizedLight: return "Solarized Light"
        case .githubLight: return "GitHub Light"
        case .rosePineDawn: return "Rosé Pine Dawn"
        case .dracula: return "Dracula"
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .nord: return "Nord"
        case .tokyoNight: return "Tokyo Night"
        }
    }

    /// A stored Light choice, made safe: missing, unknown or a dark-only theme falls back to Lusko.
    static func sanitizedLight(_ raw: String?) -> LuskoThemeID {
        guard let raw, let theme = LuskoThemeID(rawValue: raw), lightChoices.contains(theme) else { return fallback }
        return theme
    }

    /// A stored Dark choice, made safe: missing, unknown or a light-only theme falls back to Lusko.
    static func sanitizedDark(_ raw: String?) -> LuskoThemeID {
        guard let raw, let theme = LuskoThemeID(rawValue: raw), darkChoices.contains(theme) else { return fallback }
        return theme
    }

    /// The palette this theme paints with when the window is dark (`dark`) or light. A single-appearance
    /// theme asked for the other appearance answers with its own palette; the sanitizers keep that from
    /// happening in the app.
    func palette(dark: Bool) -> LuskoPalette {
        switch self {
        case .lusko: return dark ? LuskoPalettes.luskoDark : LuskoPalettes.luskoLight
        case .catppuccinLatte: return LuskoPalettes.catppuccinLatte
        case .solarizedLight: return LuskoPalettes.solarizedLight
        case .githubLight: return LuskoPalettes.githubLight
        case .rosePineDawn: return LuskoPalettes.rosePineDawn
        case .dracula: return LuskoPalettes.dracula
        case .catppuccinMocha: return LuskoPalettes.catppuccinMocha
        case .nord: return LuskoPalettes.nord
        case .tokyoNight: return LuskoPalettes.tokyoNight
        }
    }
}

// MARK: - The palettes

enum LuskoPalettes {
    /// Lusko light: warm cream, deep amber (the values `LuskoTheme` shipped with before themes).
    static let luskoLight = LuskoPalette(
        window: 0xFCFAF5, surface: 0xFFFEFA, sunk: 0xF5F0E6, well: 0xF0EADF, hairline: 0xEAE3D6, line: 0xD9D0BF,
        ink: 0x1B1A16, ink2: 0x47443C, muted: 0x6B665C,
        accent: 0xA5640A, accentSoft: 0xFBEFD9, accentInk: 0x8A5300, onAccent: 0xFFFFFF,
        ok: 0x2F7A3E, warn: 0x8F5500, bad: 0xB3261E,
        seriesAmber: 0xC98516, seriesTeal: 0x0E9482, seriesCoral: 0xD0583A, seriesBlue: 0x3D72C4,
        chartTrack: 0x1B1A16, cardShadow: 0x3C2D14)

    /// Lusko dark: warm near-black, bright amber.
    static let luskoDark = LuskoPalette(
        window: 0x1B1814, surface: 0x27231E, sunk: 0x201C18, well: 0x2F2A24, hairline: 0x37312A, line: 0x4C443A,
        ink: 0xF2EEE6, ink2: 0xD4CDC1, muted: 0xA69F92,
        accent: 0xF0AE4A, accentSoft: 0x3D2F1C, accentInk: 0xF3B95C, onAccent: 0x1B1A16,
        ok: 0x7CC48A, warn: 0xF0B45A, bad: 0xF08A80,
        seriesAmber: 0xC4851A, seriesTeal: 0x159C86, seriesCoral: 0xD9603F, seriesBlue: 0x5B87D6,
        chartTrack: 0xF6DEBE, cardShadow: 0x000000)

    /// Catppuccin Latte. Source: github.com/catppuccin/palette, palette.json, "latte".
    static let catppuccinLatte = LuskoPalette(
        window: 0xEFF1F5,      // base
        surface: 0xEFF1F5,     // base: the palette has nothing lighter; cards lift by hairline and shadow
        sunk: 0xE6E9EF,        // mantle
        well: 0xDCE0E8,        // crust
        hairline: 0xCCD0DA,    // surface0
        line: 0xBCC0CC,        // surface1
        ink: 0x4C4F69,         // text
        ink2: 0x545770,        // mix of text and subtext1
        muted: 0x5C5F77,       // subtext1 (subtext0 is under 4.5:1 on mantle and crust)
        accent: 0x8839EF,      // mauve
        accentSoft: 0xE5DFF4,  // mauve at 10% on base
        accentInk: 0x7D26ED,   // mauve, deepened for the wash and mantle
        onAccent: 0xEFF1F5,    // base
        ok: 0x317A21,          // green, deepened
        warn: 0x976014,        // yellow, deepened
        bad: 0xD20F39,         // red
        seriesAmber: 0xDF8E1D, seriesTeal: 0x179299, seriesCoral: 0xE64553, seriesBlue: 0x1E66F5,  // yellow, teal, maroon, blue
        chartTrack: 0x4C4F69, cardShadow: 0x4C4F69)

    /// Solarized Light. Source: ethanschoonover.com/solarized (github.com/altercation/solarized, README).
    static let solarizedLight = LuskoPalette(
        window: 0xFDF6E3,      // base3
        surface: 0xFDF6E3,     // base3
        sunk: 0xEEE8D5,        // base2
        well: 0xE0DDCD,        // base2 with 15% base1
        hairline: 0xD3D3C5,    // base2 with 30% base1
        line: 0xBCC1B8,        // base2 with 55% base1
        ink: 0x073642,         // base02 (base00, Solarized's body text, is 4.2:1 on base3)
        ink2: 0x2B4C56,        // mix of base02 and muted
        muted: 0x4F6369,       // base01, deepened
        accent: 0x2074AF,      // blue, deepened so base3 reads on it
        accentSoft: 0xE7E9DE,  // accent at 10% on base3
        accentInk: 0x1D699E,   // blue, deepened
        onAccent: 0xFDF6E3,    // base3
        ok: 0x667500,          // green, deepened
        warn: 0x8C6A00,        // yellow, deepened
        bad: 0xD72724,         // red, deepened
        seriesAmber: 0xB58900, seriesTeal: 0x2AA198, seriesCoral: 0xCB4B16, seriesBlue: 0x268BD2,  // yellow, cyan, orange, blue
        chartTrack: 0x002B36, cardShadow: 0x002B36)

    /// GitHub Light. Source: Primer primitives, dist/css/functional/themes/light.css (npm @primer/primitives).
    static let githubLight = LuskoPalette(
        window: 0xFFFFFF,      // bgColor-default
        surface: 0xFFFFFF,     // bgColor-default
        sunk: 0xF6F8FA,        // bgColor-muted / bgColor-inset
        well: 0xF0F1F2,        // bgColor-neutral-muted (#818b981f) over white
        hairline: 0xDFE4E9,    // borderColor-muted (#d1d9e0b3) over white
        line: 0xD1D9E0,        // borderColor-default
        ink: 0x1F2328,         // fgColor-default
        ink2: 0x3C434B,        // mix of fgColor-default and fgColor-muted
        muted: 0x59636E,       // fgColor-muted
        accent: 0x0969DA,      // bgColor-accent-emphasis
        accentSoft: 0xDDF4FF,  // bgColor-accent-muted
        accentInk: 0x0969DA,   // fgColor-accent
        onAccent: 0xFFFFFF,    // fgColor-onEmphasis
        ok: 0x1A7F37,          // fgColor-success
        warn: 0x9A6700,        // fgColor-attention
        bad: 0xD1242F,         // fgColor-danger
        seriesAmber: 0x9A6700, seriesTeal: 0x1F883D, seriesCoral: 0xBC4C00, seriesBlue: 0x0969DA,  // attention, success-emphasis, severe, accent
        chartTrack: 0x1F2328, cardShadow: 0x1F2328)

    /// Rosé Pine Dawn. Source: rosepinetheme.com/palette (github.com/rose-pine/neovim, palette.lua, "dawn").
    static let rosePineDawn = LuskoPalette(
        window: 0xFAF4ED,      // base
        surface: 0xFFFAF3,     // surface
        sunk: 0xF2E9E1,        // overlay
        well: 0xF4EDE8,        // highlight low
        hairline: 0xDFDAD9,    // highlight med
        line: 0xCECACD,        // highlight high
        ink: 0x464261,         // text
        ink2: 0x585472,        // mix of text and muted
        muted: 0x696582,       // subtle, deepened
        accent: 0x80679D,      // iris, deepened so surface reads on it
        accentSoft: 0xEEE6E5,  // accent at 10% on base
        accentInk: 0x725B8D,   // iris, deepened
        onAccent: 0xFFFAF3,    // surface
        ok: 0x286983,          // pine (the palette has no green; pine is its terminal green)
        warn: 0x9B6010,        // gold, deepened
        bad: 0xAB526C,         // love, deepened
        seriesAmber: 0xEA9D34, seriesTeal: 0x56949F, seriesCoral: 0xD7827E, seriesBlue: 0x286983,  // gold, foam, rose, pine
        chartTrack: 0x464261, cardShadow: 0x464261)

    /// Dracula. Source: draculatheme.com/contribute and github.com/dracula/visual-studio-code, src/dracula.yml.
    static let dracula = LuskoPalette(
        window: 0x282A36,      // background
        surface: 0x343746,     // BGLight
        sunk: 0x21222C,        // BGDark
        well: 0x424450,        // BGLighter
        hairline: 0x44475A,    // current line / selection
        line: 0x6272A4,        // comment
        ink: 0xF8F8F2,         // foreground
        ink2: 0xD2D6DE,        // mix of foreground and muted
        muted: 0xACB4CA,       // comment, lifted toward foreground (comment itself is 3:1 on background)
        accent: 0xBD93F9,      // purple
        accentSoft: 0x433D59,  // purple at 18% on background
        accentInk: 0xD6ACFF,   // bright purple (ANSI 12)
        onAccent: 0x282A36,    // background
        ok: 0x50FA7B,          // green
        warn: 0xFFB86C,        // orange
        bad: 0xFF7878,         // bright red (ANSI 9, #FF6E6E), lifted a step for BGLight
        seriesAmber: 0xFFB86C, seriesTeal: 0x8BE9FD, seriesCoral: 0xFF79C6, seriesBlue: 0xBD93F9,  // orange, cyan, pink, purple
        chartTrack: 0xF8F8F2, cardShadow: 0x000000)

    /// Catppuccin Mocha. Source: github.com/catppuccin/palette, palette.json, "mocha".
    static let catppuccinMocha = LuskoPalette(
        window: 0x1E1E2E,      // base
        surface: 0x313244,     // surface0
        sunk: 0x181825,        // mantle
        well: 0x3B3C4F,        // mix of surface0 and surface1
        hairline: 0x45475A,    // surface1
        line: 0x585B70,        // surface2
        ink: 0xCDD6F4,         // text
        ink2: 0xBAC2DE,        // subtext1
        muted: 0xA6ADC8,       // subtext0
        accent: 0xCBA6F7,      // mauve
        accentSoft: 0x3D3652,  // mauve at 18% on base
        accentInk: 0xCBA6F7,   // mauve
        onAccent: 0x1E1E2E,    // base
        ok: 0xA6E3A1,          // green
        warn: 0xF9E2AF,        // yellow
        bad: 0xF38BA8,         // red
        seriesAmber: 0xFAB387, seriesTeal: 0x94E2D5, seriesCoral: 0xEBA0AC, seriesBlue: 0x89B4FA,  // peach, teal, maroon, blue
        chartTrack: 0xCDD6F4, cardShadow: 0x000000)

    /// Nord. Source: nordtheme.com/docs/colors-and-palettes (github.com/nordtheme/nord, src/nord.css).
    static let nord = LuskoPalette(
        window: 0x2E3440,      // nord0
        surface: 0x3B4252,     // nord1
        sunk: 0x343B49,        // mix of nord0 and nord1
        well: 0x434C5E,        // nord2
        hairline: 0x434C5E,    // nord2
        line: 0x4C566A,        // nord3
        ink: 0xECEFF4,         // nord6
        ink2: 0xD8DEE9,        // nord4
        muted: 0xB5BECD,       // between nord3 and nord4 (Nord has no mid grey that holds 4.5:1 on nord2)
        accent: 0x88C0D0,      // nord8
        accentSoft: 0x3B4854,  // nord8 at 14% on nord0
        accentInk: 0x88C0D0,   // nord8
        onAccent: 0x2E3440,    // nord0
        ok: 0xA3BE8C,          // nord14
        warn: 0xEBCB8B,        // nord13
        bad: 0xD9A2A8,         // nord11, lifted (nord11 is 2.8:1 on nord0)
        seriesAmber: 0xEBCB8B, seriesTeal: 0x8FBCBB, seriesCoral: 0xBF616A, seriesBlue: 0x81A1C1,  // nord13, nord7, nord11, nord9
        chartTrack: 0xECEFF4, cardShadow: 0x000000)

    /// Tokyo Night (the "night" style). Source: github.com/folke/tokyonight.nvim, lua/tokyonight/colors/night.lua
    /// and storm.lua, which night extends.
    static let tokyoNight = LuskoPalette(
        window: 0x1A1B26,      // bg
        surface: 0x24283B,     // storm bg, the family's next step up
        sunk: 0x16161E,        // bg_dark
        well: 0x292E42,        // bg_highlight
        hairline: 0x3B4261,    // fg_gutter
        line: 0x545C7E,        // dark3
        ink: 0xC0CAF5,         // fg
        ink2: 0xA9B1D6,        // fg_dark
        muted: 0x8E96BC,       // dark5, lifted toward fg_dark
        accent: 0x7AA2F7,      // blue
        accentSoft: 0x2B334C,  // blue at 18% on bg
        accentInk: 0x7AA2F7,   // blue
        onAccent: 0x1A1B26,    // bg
        ok: 0x9ECE6A,          // green
        warn: 0xE0AF68,        // yellow
        bad: 0xF7768E,         // red
        seriesAmber: 0xE0AF68, seriesTeal: 0x73DACA, seriesCoral: 0xF7768E, seriesBlue: 0x7AA2F7,  // yellow, green1, red, blue
        chartTrack: 0xC0CAF5, cardShadow: 0x000000)
}

// MARK: - The command bar

/// The command bar's own light or dark, independent of the app's. `matchApp` follows the app.
enum LuskoCommandBarAppearance: String, CaseIterable, Identifiable, Sendable {
    case matchApp = "match"
    case light
    case dark

    var id: String { rawValue }

    static let fallback: LuskoCommandBarAppearance = .matchApp

    static func sanitized(_ raw: String?) -> LuskoCommandBarAppearance {
        guard let raw, let value = LuskoCommandBarAppearance(rawValue: raw) else { return fallback }
        return value
    }

    var title: String {
        switch self {
        case .matchApp: return "Match app"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// The `NSAppearance.Name` raw value the bar's window takes, or nil to inherit the app's.
    var appearanceName: String? {
        switch self {
        case .matchApp: return nil
        case .light: return "NSAppearanceNameAqua"
        case .dark: return "NSAppearanceNameDarkAqua"
        }
    }
}

// MARK: - The choice in force

/// The stored choice, and the palette every `LuskoTheme` colour reads when it is drawn. The colours are
/// resolved at draw time on whatever thread draws them, so the choice sits behind a lock.
enum LuskoThemeSelection {
    struct Choice: Equatable, Sendable {
        var light: LuskoThemeID
        var dark: LuskoThemeID
        var commandBar: LuskoCommandBarAppearance

        static let standard = Choice(light: .lusko, dark: .lusko, commandBar: .matchApp)

        func theme(dark isDark: Bool) -> LuskoThemeID { isDark ? dark : light }
        func palette(dark isDark: Bool) -> LuskoPalette { theme(dark: isDark).palette(dark: isDark) }
    }

    /// What `Defaults.register()` registers.
    static var registered: [String: Any] {
        [
            DefaultsKey.luskoThemeLight: LuskoThemeID.fallback.rawValue,
            DefaultsKey.luskoThemeDark: LuskoThemeID.fallback.rawValue,
            DefaultsKey.luskoCommandBarAppearance: LuskoCommandBarAppearance.fallback.rawValue,
        ]
    }

    static func load(from defaults: UserDefaults) -> Choice {
        Choice(light: LuskoThemeID.sanitizedLight(defaults.string(forKey: DefaultsKey.luskoThemeLight)),
               dark: LuskoThemeID.sanitizedDark(defaults.string(forKey: DefaultsKey.luskoThemeDark)),
               commandBar: LuskoCommandBarAppearance.sanitized(defaults.string(forKey: DefaultsKey.luskoCommandBarAppearance)))
    }

    static func save(_ choice: Choice, to defaults: UserDefaults) {
        defaults.set(choice.light.rawValue, forKey: DefaultsKey.luskoThemeLight)
        defaults.set(choice.dark.rawValue, forKey: DefaultsKey.luskoThemeDark)
        defaults.set(choice.commandBar.rawValue, forKey: DefaultsKey.luskoCommandBarAppearance)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: Choice?

    /// The choice in force. Read from the standard defaults the first time, then kept here.
    static var current: Choice {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let loaded = load(from: .standard)
        cached = loaded
        return loaded
    }

    /// Puts a new choice in force (the caller saves it and redraws the windows).
    static func setCurrent(_ choice: Choice) {
        lock.lock()
        cached = choice
        lock.unlock()
    }

    static func palette(dark: Bool) -> LuskoPalette { current.palette(dark: dark) }
}

/// The command bar's window takes the theme in force for its own appearance: the theme's ground, ink and
/// accent. Under Lusko's own theme the bar keeps the look it has always had (the HUD material and the
/// system accent), so nothing changes for anyone who has not picked a theme.
enum LuskoCommandBarTheme {
    static func isThemed(dark: Bool, choice: LuskoThemeSelection.Choice) -> Bool {
        choice.theme(dark: dark) != .lusko
    }
}
