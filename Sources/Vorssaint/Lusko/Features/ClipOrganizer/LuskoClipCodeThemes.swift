// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R11 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, S13, G49, G50). The code card's colours and its three options. Eight themes of our own colours,
// each holding 4.5:1 on every ground the dark frosted panel can put under a code card (`ClipCode.themesHoldContrast`, RM30). TEST-LINKED.
//
//   * ONE GROUND, DERIVED. The panel is dark in both system appearances (S12), so a token is checked over the frost over a white desktop and over a black one, on a
//     hover or selection lift, and over the opaque Reduce Transparency fill, each with and without the code card's own black 15%. Those figures come from
//     `LuskoClipPalette`, not from here, so a change to the panel moves the check with it.
//   * LIGHT BECAUSE THE GROUND IS DARK. Over a white desktop the panel is about 14% grey after the lift, so a token needs a relative luminance near 0.6 to reach
//     4.5:1. The themes therefore differ in HUE and not in lightness; comments sit a notch down and desaturated, which is the only separation the ground leaves room for.
//   * OPTIONS ARE KEYS, NOT STATE. A card reads them when it draws, so a settings page binds to `LuskoClipCodeOptions.themeKey` and friends with `@AppStorage`.

import AppKit

struct LuskoClipCodeTheme: Equatable, Sendable {
    var id: String
    var name: String
    var keyword: LuskoClipPalette.RGB
    var type: LuskoClipPalette.RGB
    var call: LuskoClipPalette.RGB
    var string: LuskoClipPalette.RGB
    var number: LuskoClipPalette.RGB
    var comment: LuskoClipPalette.RGB

    /// Unscanned text is the panel's own ink.
    var plain: LuskoClipPalette.RGB { LuskoClipPalette.dark.ink }

    func color(_ kind: LuskoClipCodeKind?) -> LuskoClipPalette.RGB {
        switch kind {
        case .keyword: return keyword
        case .type: return type
        case .call: return call
        case .string: return string
        case .number: return number
        case .comment: return comment
        case nil: return plain
        }
    }

    /// Every colour the theme draws with, plain included.
    var colors: [LuskoClipPalette.RGB] { [plain, keyword, type, call, string, number, comment] }
}

enum LuskoClipCodeThemes {
    typealias RGB = LuskoClipPalette.RGB

    static let defaultID = "aurora"

    static let all: [LuskoClipCodeTheme] = [
        LuskoClipCodeTheme(id: "aurora", name: "Aurora", keyword: RGB(0xE0C8FC), type: RGB(0x84DFF1), call: RGB(0xB6D4FB), string: RGB(0x9AE2AC), number: RGB(0xFAC89C), comment: RGB(0xC9CDD4)),
        LuskoClipCodeTheme(id: "ember", name: "Ember", keyword: RGB(0xFDC4B9), type: RGB(0xF8CB73), call: RGB(0xF7C9A0), string: RGB(0xB6DD99), number: RGB(0xF0D106), comment: RGB(0xD1CCC7)),
        LuskoClipCodeTheme(id: "lagoon", name: "Lagoon", keyword: RGB(0x67E3EE), type: RGB(0x72E6BF), call: RGB(0xA9D7F8), string: RGB(0xC5DB82), number: RGB(0xF0C3F0), comment: RGB(0xC5CFD3)),
        LuskoClipCodeTheme(id: "orchid", name: "Orchid", keyword: RGB(0xF8C0EF), type: RGB(0xE6C7F5), call: RGB(0xF8C2DD), string: RGB(0x95E0C7), number: RGB(0xF6CD53), comment: RGB(0xD3CAD5)),
        LuskoClipCodeTheme(id: "meadow", name: "Meadow", keyword: RGB(0x9CE29C), type: RGB(0xBCDD79), call: RGB(0x8BE2C5), string: RGB(0xF1CD84), number: RGB(0xA9D8F0), comment: RGB(0xC7D0C5)),
        LuskoClipCodeTheme(id: "citrus", name: "Citrus", keyword: RGB(0xF9CD1D), type: RGB(0xFAC897), call: RGB(0xB1E081), string: RGB(0xFBC6AF), number: RGB(0x7AE3DA), comment: RGB(0xCFCDC4)),
        LuskoClipCodeTheme(id: "slate", name: "Slate", keyword: RGB(0xC4D2EE), type: RGB(0xBFD5E0), call: RGB(0xCFCFEF), string: RGB(0xB8D9C9), number: RGB(0xE4CEB8), comment: RGB(0xCACDD2)),
        LuskoClipCodeTheme(id: "rose", name: "Rose", keyword: RGB(0xFAC3D1), type: RGB(0xF7C7B7), call: RGB(0xF4C3E4), string: RGB(0xA7DDC2), number: RGB(0xA9D8F0), comment: RGB(0xD4CBCD)),
    ]

    static func theme(id: String?) -> LuskoClipCodeTheme { all.first { $0.id == id } ?? all[0] }

    /// What a code card's text can sit on, from the panel's own figures. The worst is the lifted frost over a white desktop.
    static var grounds: [RGB] {
        var panels: [RGB] = []
        for backdrop in [LuskoClipPalette.panelMaterialOverWhite, LuskoClipPalette.panelMaterialOverBlack] {
            panels.append(LuskoClipPalette.composite(LuskoClipPalette.panelFill, alpha: LuskoClipPalette.panelFillAlpha, over: backdrop))
        }
        panels.append(LuskoClipPalette.panelSolidFill)
        let white = RGB(0xFFFFFF), black = RGB(0x000000)
        var out: [RGB] = []
        for panel in panels {
            let lifted = panel.blended(toward: white, by: LuskoClipPalette.panelRaisedLift)
            out += [panel, lifted, panel.blended(toward: black, by: codeFillAlpha), lifted.blended(toward: black, by: codeFillAlpha)]
        }
        return out
    }

    /// The code card's own fill, black at this opacity (`Surface/LuskoClipCards`).
    static let codeFillAlpha = 0.15

    /// The least contrast any token of `theme` has against any ground.
    static func leastContrast(_ theme: LuskoClipCodeTheme) -> Double {
        let against = grounds
        return theme.colors.flatMap { colour in against.map { colour.contrast(with: $0) } }.min() ?? 0
    }
}

/// The three settings of the code card (G50). Bind a settings control to these keys; the card reads them as it draws.
enum LuskoClipCodeOptions {
    /// A `LuskoClipCodeThemes` id. Default `aurora`.
    static let themeKey = "mixer.clip.code.theme"
    /// A name in `fonts`. Empty is the system's monospaced font.
    static let fontKey = "mixer.clip.code.font"
    /// Guess the language of a code row. Off scans every row generically. Default on.
    static let autoDetectKey = "mixer.clip.code.autoDetect"
    static let allKeys = [themeKey, fontKey, autoDetectKey]

    /// The monospaced faces macOS ships, as (stored name, title, font name). Stored name "" is the system's.
    static let fonts: [(id: String, title: String, face: String)] = [
        ("", "System Mono", ""), ("menlo", "Menlo", "Menlo-Regular"), ("monaco", "Monaco", "Monaco"), ("courier", "Courier New", "CourierNewPSMT"), ("andale", "Andale Mono", "AndaleMono"),
    ]

    static func themeID(_ defaults: UserDefaults = .standard) -> String { LuskoClipCodeThemes.theme(id: defaults.string(forKey: themeKey)).id }
    static func autoDetect(_ defaults: UserDefaults = .standard) -> Bool { (defaults.object(forKey: autoDetectKey) as? Bool) ?? true }

    static func font(size: CGFloat, _ defaults: UserDefaults = .standard) -> NSFont {
        let id = defaults.string(forKey: fontKey) ?? ""
        let key = "\(id)@\(size)"
        if let cached = cache.value(for: key) { return cached }
        let face = fonts.first { $0.id == id }?.face ?? ""
        let font = (face.isEmpty ? nil : NSFont(name: face, size: size)) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        cache.set(font, for: key)
        return font
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var fonts: [String: NSFont] = [:]
        func value(for key: String) -> NSFont? { lock.lock(); defer { lock.unlock() }; return fonts[key] }
        func set(_ font: NSFont, for key: String) { lock.lock(); fonts[key] = font; lock.unlock() }
    }
    private static let cache = Cache()
}
