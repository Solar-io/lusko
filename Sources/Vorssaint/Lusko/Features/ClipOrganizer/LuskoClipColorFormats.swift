// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R10 (docs/lusko/WPR-CLIPBOARD-PANEL.md §3.9, G46, G47). Which colour formats the item menu offers, and in what order. PURE over a `UserDefaults`, TEST-LINKED.
//
// ONE KEY, `mixer.clip.colorFormats`: the enabled formats in menu order, as the family ids joined with commas ("hex,rgb,hsl"). A string and not an array so a settings tab can bind it with
// `@AppStorage(LuskoClipColorFormats.key)` and write it with `LuskoClipColorFormats.encode`. Disabled is whatever is not in it, so there is no second list to drift. ABSENT means the default order;
// an empty string means the person turned every format off. Ids this build does not know are dropped and repeats are ignored, so an older or newer build's value never breaks the menu.
// ⌘1 to ⌘9, ⌘0 and ⌘− follow the order (`shortcutKeys`), so a format past the eleventh has a row and no key.

import Foundation

enum LuskoClipColorFormats {
    static let key = "mixer.clip.colorFormats"

    /// Eleven, because the menu has eleven keys. Hex first, the way every other tool offers them; the rest are what a developer or designer reaches for.
    static let defaultOrder: [LuskoClipColorFamily] = [.hex, .rgb, .hsl, .hsb, .lab, .oklab, .oklch, .cmyk, .swiftUI, .uiColor, .nsColor]

    /// The string a settings control shows before the person has changed anything.
    static var defaultRaw: String { encode(defaultOrder) }

    /// The key equivalents in order: ⌘1 to ⌘9, ⌘0, ⌘−.
    static let shortcutKeys: [String] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-"]

    static func shortcut(at index: Int) -> String? { shortcutKeys.indices.contains(index) ? shortcutKeys[index] : nil }

    static func encode(_ list: [LuskoClipColorFamily]) -> String { list.map(\.rawValue).joined(separator: ",") }

    static func decode(_ raw: String?) -> [LuskoClipColorFamily] {
        guard let raw else { return defaultOrder }
        var seen = Set<LuskoClipColorFamily>()
        return raw.split(separator: ",").compactMap { part in
            guard let family = LuskoClipColorFamily(rawValue: part.trimmingCharacters(in: .whitespaces)), seen.insert(family).inserted else { return nil }
            return family
        }
    }

    static func enabled(_ defaults: UserDefaults = .standard) -> [LuskoClipColorFamily] { decode(defaults.string(forKey: key)) }

    static func save(_ list: [LuskoClipColorFamily], _ defaults: UserDefaults = .standard) { defaults.set(encode(list), forKey: key) }

    /// Every family, the enabled ones first in their order, then the rest: the rows a settings list draws, with `enabled` saying which are on.
    static func settingsRows(_ defaults: UserDefaults = .standard) -> [(family: LuskoClipColorFamily, enabled: Bool)] {
        let on = enabled(defaults)
        return on.map { ($0, true) } + LuskoClipColorFamily.allCases.filter { !on.contains($0) }.map { ($0, false) }
    }

    /// `list` with this family on, at the end, or off.
    static func setting(_ family: LuskoClipColorFamily, on: Bool, in list: [LuskoClipColorFamily]) -> [LuskoClipColorFamily] {
        let rest = list.filter { $0 != family }
        return on ? rest + [family] : rest
    }

    /// `list` with this family at the place `target` holds now, which is what a drag shows as it reaches another row. A family that is not in the list leaves it as it was.
    static func moving(_ family: LuskoClipColorFamily, to target: LuskoClipColorFamily, in list: [LuskoClipColorFamily]) -> [LuskoClipColorFamily] {
        guard family != target, let from = list.firstIndex(of: family), let to = list.firstIndex(of: target) else { return list }
        var out = list
        out.remove(at: from)
        out.insert(family, at: to)
        return out
    }

    /// Posted by the item menu's Customize Formats. `LuskoClipService` listens and opens Settings on the Colors tab.
    static let customizeRequested = Notification.Name("cloud.noet.lusko.clip.customizeColorFormats")
}

extension LuskoClipStrings {
    static let menuCustomizeFormats = "Customize Formats…"
    static func menuPasteColor(_ label: String, _ text: String) -> String { "\(label)    \(text)" }
    /// What the Colors tab shows every format with. Lusko's own link blue, so no format reads as a mistake on a grey.
    static let colorFormatsSample = "#2257AE"
    static let colorFormatsNote = "A color's menu lists these, in this order. Drag a row to move it. The first eleven take ⌘1 to ⌘9, ⌘0 and ⌘−."
    static let colorFormatsNone = "Every format is off, so a color's menu only offers to paste what was copied."
    static let colorFormatsOff = "Off"
    static func colorFormatKey(_ key: String) -> String { "⌘" + (key == "-" ? "−" : key) }
}
