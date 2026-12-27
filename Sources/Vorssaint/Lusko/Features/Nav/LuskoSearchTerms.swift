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
        "timeZones": ["world clock", "timezone", "meeting time", "meeting finder", "meeting planner", "working hours", "convert time",
                      "utc", "daylight saving"],
        "clipboardHistory": ["paste history", "copy history", "clipboard manager"],
        "keepAwake": ["caffeine", "amphetamine", "prevent sleep", "stay awake", "no sleep"],
        "windowLayout": ["snap", "tiling", "rectangle", "magnet", "window manager"],
        "switcher": ["alt-tab", "alt tab", "app switcher", "cmd-tab"],
        "processes": ["task manager", "activity monitor"],
        "killProcess": ["force quit", "kill"],
        "textSnippets": ["text expander", "textexpander", "abbreviations", "autotext"],
        "noticed": ["snippet suggestions", "repeated text", "repeated typing", "suggestions", "move rules", "moved files"],
        "uninstaller": ["appcleaner", "remove app", "delete app"],
        "cleaner": ["cleanmymac", "large files", "old files", "similar photos", "duplicates", "duplicate files",
                    "screenshots", "installers", "dmg", "docker images", "node_modules", "browser history", "tracking cookies",
                    "iphone backups", "empty trash", "whatsapp"],
        "mouseAcceleration": ["pointer", "pointer acceleration", "pointer speed", "cursor acceleration",
                              "Mauszeiger", "Zeigerbeschleunigung"],
        "notchAgents": ["ai agents", "claude code", "codex", "opencode", "github copilot", "cursor", "ai usage",
                        "tokens"],
        "scrollInverter": ["natural scrolling", "invert scroll", "scroll direction"],
        "screenOCR": ["ocr", "text recognition"],
        "screenRecorder": ["record audio", "audio recorder", "sound recorder"],
        "colorPicker": ["eyedropper", "colour picker", "hex colour", "hex color"],
        "mixer": ["per-app volume", "app volume", "audio mixer"],
        "shelf": ["drop zone", "dropover", "yoink"],
        "meetingNotes": ["record meeting", "transcript", "minutes", "call notes", "granola", "jamie", "to-dos"],
        "shareFiles": ["share link", "short link", "file sharing", "upload", "send file", "dropshare", "droplr", "cloudapp"],
        "folderRules": ["hazel", "auto sort", "organize downloads", "organise downloads"],
        "downloader": ["youtube download", "yt-dlp", "video download"],
        "jiggler": ["mouse jiggler", "keep active"],
        "shareShield": ["screen sharing", "screen share", "hide desktop icons", "presentation mode", "do not disturb", "meeting"],
        "scratchpad": ["side notes", "sidenotes", "sticky notes", "notepad", "docked notes", "screen edge"],
        "nowPlaying": ["spotify", "apple music", "music player", "music control", "mini player", "album art", "song"],
        "editFile": ["image editor", "photo editor", "picture editor", "video editor", "crop", "resize image", "compress image",
                     "convert image", "rotate", "flip", "brightness", "contrast", "remove background", "annotate", "blur", "trim video"],
        "convert": ["converter", "convert", "transcode", "heic to jpg", "webp", "mp3", "extract audio", "video to gif", "compress video",
                    "file size", "handbrake", "pdf", "merge pdf", "combine pdf", "split pdf", "rotate pdf", "compress pdf", "pdf to jpg"],
        "jotCalc": ["calculator", "notepad calculator", "calc sheet", "maths", "math", "sums", "unit conversion", "currency converter",
                    "exchange rates"],
        "deskSetups": ["window arrangement", "save window positions", "monitors", "stay"],
        "mixerConfig": ["configuration", "settings file", "yaml", "dotfile"],
    ]

    /// The report card on General, findable by what people call it.
    static let reportSynonyms = ["feedback", "bug", "bug report", "issue", "contact",
                                 "suggestion", "feature request", "support"]

    /// The words written on System Monitor's alerts, at the foot of its page.
    static let monitorAlertsSynonyms = ["alert", "alerts", "cpu alert", "temperature", "readout", "memory alert", "disk alert",
                                        "battery alert", "warning"]

    /// The Monitor page's menu bar groups.
    static let menuBarAppsSynonyms = ["menubar apps", "status bar apps", "status items", "bartender"]
    static let launchersSynonyms = ["menubar launchers", "status bar launchers"]

    /// Lusko's own menu bar page under the gear.
    static let menuBarPageSynonyms = ["menubar", "status bar", "menu bar icon"]

    /// AI Models under the gear (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3): the servers and services people name, and the English page name,
    /// so it is found in any language.
    static let aiModelsSynonyms = ["AI", "AI models", "model", "models", "LLM", "Ollama", "OpenAI", "OpenAI-compatible", "LM Studio", "vLLM",
                                   "OpenRouter", "Anthropic", "Claude", "Gemini", "API key", "provider", "on-device model", "KI"]

    /// Never learn from these apps, under the gear (docs/plans/app-exclusions.md): what people call leaving an app out, in English and German.
    static let neverLearnSynonyms = ["Never learn from these apps", "exclude", "excluded apps", "exclusions", "ignore", "ignored apps", "block",
                                     "password", "password manager", "1Password", "Bitwarden", "privacy", "private", "sensitive",
                                     "ausschließen", "ausgeschlossen", "Ausnahmen", "ignorieren", "Passwort", "Passwortmanager", "Datenschutz",
                                     "Privatsphäre"]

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
            SettingsSearchItem(id: .setting(.luskoMonitorAlerts),
                               destination: FeatureSettingsDestination(.monitor, sectionAnchor: .luskoMonitorAlerts),
                               title: LuskoToolWords.text("System Monitor alerts"),
                               icon: "bell.badge",
                               synonyms: monitorAlertsSynonyms),
        ]
    }

    /// The name the sidebar shows for a tool, or nil for a feature that only
    /// has a name inside its item (the parts of System Monitor and the island).
    static func sidebarName(of feature: AppFeature) -> String? {
        guard let item = LuskoNavCatalog.item(forFeature: feature.rawValue), item.members.count == 1 else { return nil }
        return item.title
    }

    /// The result under the name the sidebar shows. Upstream names its tools
    /// itself ("Rename shortcut", "Displays"), so typing the name you see in
    /// the sidebar ("Rename in Finder", "Brightness") found nothing, and a
    /// result carried a name that is nowhere else in Lusko. Upstream's name
    /// still finds the tool.
    private static func namedAsInSidebar(_ item: SettingsSearchItem,
                                         upstreamTitles: [AppFeature: String]) -> SettingsSearchItem {
        var item = item
        let name: String?
        switch item.id {
        case .page(.monitor): name = LuskoNavCatalog.item(forID: "systemMonitor")?.title
        case .page, .feature: name = item.feature.flatMap(sidebarName)
        case .setting: name = nil
        }
        if let name, name != item.title {
            item.upstreamTitle = item.title
            item.synonyms.append(item.title)
            item.title = name
        }
        // A page lists its tools by name as well; Additional applications lists nothing else.
        for (index, owner) in item.keywordFeatures.enumerated() where item.keywords.indices.contains(index) {
            guard let owner, let name = sidebarName(of: owner),
                  item.id == .page(.features) || item.keywords[index] == upstreamTitles[owner] else { continue }
            item.keywords[index] = name
        }
        return item
    }

    /// What people type when in trouble. All of it is on Settings > Advanced.
    static let advancedSynonyms = ["backup", "back up", "restore", "export settings", "import settings", "reset",
                                   "uninstall Lusko", "remove Lusko"]

    /// The index with Lusko's words added: the sidebar's names, synonyms on
    /// the results they describe, Lusko's cards on upstream pages, and each
    /// Lusko page's one-line summary, which finds the page without listing
    /// the sentence.
    static func attach(_ items: [SettingsSearchItem]) -> [SettingsSearchItem] {
        let upstreamTitles = Dictionary(items.compactMap { item in item.feature.map { ($0, item.title) } },
                                        uniquingKeysWith: { first, _ in first })
        let described = items.map { item in
            var item = namedAsInSidebar(item, upstreamTitles: upstreamTitles)
            if let feature = item.feature, let words = featureSynonyms[feature.rawValue] {
                item.synonyms += words
            }
            switch item.id {
            case .page(.advanced):
                item.synonyms += advancedSynonyms
            case .setting(.panelConfiguration):
                item.synonyms += menuBarPageSynonyms
            case .page(.mixer(LuskoAIModelsPageState.pageID)):
                item.synonyms += aiModelsSynonyms.filter { $0 != item.title }
            case .page(.mixer(LuskoNeverLearnStrings.pageID)):
                item.synonyms += neverLearnSynonyms.filter { $0 != item.title }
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
