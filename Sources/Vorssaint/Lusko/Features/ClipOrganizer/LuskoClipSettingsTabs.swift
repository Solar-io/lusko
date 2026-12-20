// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R13 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7 R13, S17, G62, G63). The pure half of the Settings page: its tabs, and the two Appearance settings the panel reads,
// the view lock and the text size. TEST-LINKED. The page is `Surface/LuskoClipSettingsPage.swift`.
//
//   * THE TABS ARE THE WEBSITE'S SIX PLUS COLLECTIONS AND AI (G62), inside Mixer's Settings (S17), as Filer's and the Dynamic Island's pages have theirs.
//   * THE TEXT SIZE IS A SHORT LIST OF STEPS. A card's height comes from `LuskoClipCardMetrics.height(row, scale:)`, so one bad stored value would change every row. It reads as 100%.

import Foundation

enum LuskoClipSettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general, appearance, colors, history, shortcuts, exclusions, collections, ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .colors: return "Colors"
        case .history: return "History"
        case .shortcuts: return "Shortcuts"
        case .exclusions: return "Exclusions"
        case .collections: return "Collections"
        case .ai: return "AI"
        }
    }
}

extension LuskoClipViewLock: CaseIterable {
    static let allCases: [LuskoClipViewLock] = [.automatic, .columns, .tabs, .compact]

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .columns: return "Columns"
        case .tabs: return "Tabs"
        case .compact: return "Compact"
        }
    }
}

enum LuskoClipAppearance {
    /// A `LuskoClipViewLock`. Automatic when absent or unknown, so a typo cannot lock anyone out of a view.
    static let viewLockKey = "mixer.clip.viewLock"
    /// One of `textScales`.
    static let textScaleKey = "mixer.clip.textScale"
    static let allKeys = [viewLockKey, textScaleKey]

    static let textScales = [0.9, 1.0, 1.1, 1.2, 1.3]

    static func viewLock(raw: String?) -> LuskoClipViewLock {
        raw.flatMap(LuskoClipViewLock.init(rawValue:)) ?? .automatic
    }

    static func textScale(_ defaults: UserDefaults = .standard) -> Double {
        textScale(raw: defaults.double(forKey: textScaleKey))
    }

    /// The nearest step, and 100% for anything that is not near one: 0 is what an unset key reads as.
    static func textScale(raw: Double) -> Double {
        guard raw >= textScales[0] - 0.05, raw <= textScales[textScales.count - 1] + 0.05 else { return 1 }
        return textScales.min { abs($0 - raw) < abs($1 - raw) } ?? 1
    }
}

extension LuskoClipCardMetrics {
    /// How many tiles a row of the grid holds at this list width and text size: tiles grow with the text, so fewer fit.
    static func tilesPerRow(width: Double, scale: Double) -> Int { tilesPerRow(width: width / scale) }
    static func stripPerRow(width: Double, scale: Double) -> Int { stripPerRow(width: width / scale) }
    static func tileHeight(scale: Double) -> Double { (tile * scale).rounded() }
    static func stripHeight(scale: Double) -> Double { (strip * scale).rounded() }
}

// The page's words. Notes that were already on the page stay in `LuskoClipStrings.swift`.
extension LuskoClipStrings {
    static let settingsOpening = "Opening"
    static let settingsPasting = "Pasting"
    static let settingsPanel = "Panel"
    static let settingsCode = "Code"
    static let settingsColorFormats = "Color formats"
    static let settingsPrivacy = "Privacy"
    static let settingsExcludedApps = "Excluded apps"
    static let settingsExcludedSites = "Excluded sites"
    static let settingsClear = "Clear and erase"
    static let settingsOpenShortcut = "Open"

    static let viewLock = "View"
    static let viewLockNote = "Automatic follows the width of the panel. Any other choice stays, however narrow the panel gets."
    static let textSize = "Text size"
    static let textSizeNote = "Scales the search, the column titles and every card."
    static func textSizePercent(_ scale: Double) -> String { "\(Int((scale * 100).rounded()))%" }

    static let retentionNote = "Shared with Clipboard History. Pinned items and items in collections are kept regardless."
    static let moreInClipboardSettings = "What is captured, the menu bar preview and clearing the pasteboard are in Clipboard settings."
    static let clearHistoryButton = "Clear history…"
    static let clearHistoryNote = "Opens the panel and asks first, with the true count. Pinned items and items in collections stay."

    static let secretsNote = "Passwords and anything an app marks as secret are never kept. There is no switch for this."
    static let openShortcutNote = "The same shortcut as Clipboard History."
    static let shortcutsFixedNote = "These keys work while the panel is open. They cannot be changed yet."

    static let doubleTapToggle = "Double-tap a modifier to open"
    static let doubleTapModifier = "Modifier"
    static func doubleTapTaken(_ modifier: String) -> String { "\(modifier), used by Strike" }
    static let doubleTapNeedsPermission = "Input Monitoring is off, so double-tap cannot hear the key."
    static let doubleTapOpenPrivacy = "Open System Settings"
    static let excludedSitesField = "example.com"
    static let excludedSitesAdd = "Add"
    static func excludedSitesRemove(_ site: String) -> String { "Remove \(site)" }
    static func excludedSitesFull(_ count: Int) -> String { "That is the most it holds: \(count) sites." }
    static let codeTheme = "Theme"
    static let codeFont = "Font"
    static let codeAutoDetect = "Detect the language of code"
    /// Three short lines of Swift that use every kind of token a theme colours.
    static let codeSample = "// Sample of the theme\nlet total: Int = rows.count + 12\nprint(\"kept \" + String(total))"
    static func codeSampleLabel(_ theme: String) -> String { "Sample of code in \(theme)" }
    static let moveUp = "Move Up"
    static let moveDown = "Move Down"
}
