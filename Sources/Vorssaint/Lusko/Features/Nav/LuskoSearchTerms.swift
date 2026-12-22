// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words people type in the Settings search that the result's own name
// does not contain (Astra g8zj3: "otp", "feedback" and "menu bar apps" found
// nothing while "one-time codes" did). Added to the search index by
// `SettingsDirectory.searchItems` (its `LUSKO:` seam); never shown as rows.
//
// Kept to the names people actually use: the common abbreviation, the other
// common phrasing, and the well-known Mac app a tool stands in for. Keyed by
// feature id so they work whatever language the app speaks. TEST-LINKED.

import Foundation

enum LuskoSearchTerms {
    /// Feature id to the words that find it.
    static let featureSynonyms: [String: [String]] = [
        "otp": ["otp", "2fa", "totp", "mfa", "two-factor", "two factor", "2-step",
                "authenticator", "verification code", "one-time password"],
        "clipboardHistory": ["paste history", "copy history", "clipboard manager"],
        "keepAwake": ["caffeine", "amphetamine", "prevent sleep", "stay awake", "no sleep"],
        "windowLayout": ["snap", "tiling", "rectangle", "magnet", "window manager"],
        "switcher": ["alt-tab", "alt tab", "app switcher", "cmd-tab"],
        "processes": ["task manager", "activity monitor"],
        "killProcess": ["force quit", "kill"],
        "textSnippets": ["text expander", "textexpander", "abbreviations", "autotext"],
        "uninstaller": ["appcleaner", "remove app", "delete app"],
        "scrollInverter": ["natural scrolling", "invert scroll", "scroll direction"],
        "screenOCR": ["ocr", "text recognition"],
        "colorPicker": ["eyedropper", "colour picker", "hex colour", "hex color"],
        "mixer": ["per-app volume", "app volume", "audio mixer"],
        "shelf": ["drop zone", "dropover", "yoink"],
        "folderRules": ["hazel", "auto sort", "organize downloads", "organise downloads"],
        "downloader": ["youtube download", "yt-dlp", "video download"],
        "jiggler": ["mouse jiggler", "keep active"],
        "deskSetups": ["window arrangement", "save window positions", "monitors", "stay"],
        "mixerConfig": ["configuration", "settings file", "yaml", "dotfile"],
    ]

    /// The report card on General, findable by what people call it.
    static let reportSynonyms = ["feedback", "bug", "bug report", "issue", "contact",
                                 "suggestion", "feature request", "support"]

    /// The Monitor page's menu bar groups.
    static let menuBarAppsSynonyms = ["menubar apps", "status bar apps", "status items", "bartender"]
    static let launchersSynonyms = ["menubar launchers", "status bar launchers"]

    /// Lusko's own menu bar page under the gear.
    static let menuBarPageSynonyms = ["menubar", "status bar", "menu bar icon"]

    /// AI Models under the gear (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3): the servers and services people name, and the English page name,
    /// so it is found in any language.
    static let aiModelsSynonyms = ["AI", "AI models", "model", "models", "LLM", "Ollama", "OpenAI", "OpenAI-compatible", "LM Studio", "vLLM",
                                   "OpenRouter", "Anthropic", "Claude", "Gemini", "API key", "provider", "on-device model", "KI"]

    /// The cards Lusko adds to upstream pages, as results of their own that
    /// open at the card: Report a problem or idea on General, and the two
    /// menu bar groups on Monitor.
    static func cardItems() -> [SettingsSearchItem] {
        [
            SettingsSearchItem(id: .setting(.luskoReport),
                               destination: FeatureSettingsDestination(.general, sectionAnchor: .luskoReport),
                               title: LuskoReportStrings.settingsTitle,
                               icon: "bubble.left.and.text.bubble.right",
                               synonyms: reportSynonyms),
            SettingsSearchItem(id: .setting(.luskoMenuBarApps),
                               destination: FeatureSettingsDestination(.monitor, sectionAnchor: .luskoMenuBarApps),
                               title: LuskoMenuBarAppsStrings.appsHeading,
                               icon: "square.grid.2x2",
                               synonyms: menuBarAppsSynonyms),
            SettingsSearchItem(id: .setting(.luskoLaunchers),
                               destination: FeatureSettingsDestination(.monitor, sectionAnchor: .luskoLaunchers),
                               title: LuskoMenuBarAppsStrings.launchersHeading,
                               icon: "bolt.square",
                               synonyms: launchersSynonyms),
        ]
    }

    /// The index with Lusko's words added: synonyms on the results they
    /// describe, Lusko's cards on upstream pages, and each Lusko page's
    /// one-line summary, which finds the page without listing the sentence.
    static func attach(_ items: [SettingsSearchItem]) -> [SettingsSearchItem] {
        let described = items.map { item in
            var item = item
            if let feature = item.feature, let words = featureSynonyms[feature.rawValue] {
                item.synonyms += words
            }
            switch item.id {
            case .setting(.panelConfiguration):
                item.synonyms += menuBarPageSynonyms
            case .page(.mixer(LuskoAIModelsPageState.pageID)):
                item.synonyms += aiModelsSynonyms.filter { $0 != item.title }
            case .page(.mixer(let pageID)):
                if let page = LuskoRegistry.settingsPages.first(where: { $0.pageID == pageID }) {
                    // In another language the English name and description still find it.
                    let words = [LuskoLocale.featureSummary(page.descriptor), page.descriptor.summary,
                                 page.descriptor.title]
                    for word in words where word != item.title && !item.synonyms.contains(word) {
                        item.synonyms.append(word)
                    }
                }
            default:
                break
            }
            return item
        }
        let present = Set(items.map(\.id))
        return described + cardItems().filter { !present.contains($0.id) }
    }

    // MARK: No results

    /// The sidebar's line when nothing matches, in the app's language (`LuskoSettingsStrings`).
    static var clearSearch: String { LuskoSettingsStrings.current.clearSearch }
    static var browseAll: String { LuskoSettingsStrings.current.browseAll }
    static var browseAllHelp: String { LuskoSettingsStrings.current.browseAllHelp }

    static func noResults(for query: String, language: AppLanguage = LuskoLocale.language) -> String {
        String(format: LuskoSettingsStrings.for(language).noResultsFormat,
               query.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
