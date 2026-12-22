// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Track A of the IA restructure (docs/design/ia/BUILD_PLAN.md): what the
// sidebar lists, what Available offers, and how Favorites are kept. These drive
// `LuskoNavModel` and `LuskoNavDefaults`, the same code the sidebar and the
// Available page call; the views themselves live in Lusko/Bridge/Nav, outside
// the test binary. Expected values are written out by hand from the catalog.

import Foundation

enum LuskoNavTests {
    static func run(_ suite: TestSuite) {
        suite.expect(LuskoNavCategory.navigable.count == 10 && LuskoNavCatalog.items(in: .system).count == 6,
                     "nav: ten categories, six items under System")
        sections(suite)
        available(suite)
        addOnsAndInstall(suite)
        favorites(suite)
        favoritesPersist(suite)
        opening(suite)
        footAndLegalLine(suite)
        search(suite)
    }

    private static func on(_ ids: [String]) -> LuskoNavModel.IsAvailable {
        let installed = Set(ids)
        return { installed.contains($0) }
    }

    private static let navigableIDs: [String] = LuskoNavCatalog.all.filter { $0.category != .gear }.map(\.id)

    // MARK: Installed, by category

    private static func sections(_ suite: TestSuite) {
        suite.expect(navigableIDs.count == 75, "nav: 75 items outside the gear (got \(navigableIDs.count))")

        let some = on(["downloader", "player", "shelf", "scrollInverter", "monitorGPU"])
        let listed = LuskoNavModel.installedSections(isAvailable: some).map { ($0.category, $0.items.map(\.id)) }
        suite.expect(listed.map(\.0) == [.files, .webMedia, .mouseKeyboard, .system],
                     "nav: only categories with something installed, in order (got \(listed.map(\.0)))")
        suite.expect(listed.map(\.1) == [["shelf"], ["downloader", "player"], ["scrollInverter"], ["systemMonitor"]],
                     "nav: installed items under their category, catalog order (got \(listed.map(\.1)))")

        // Everything installed: every item once, under its own category, the
        // gear's Lusko Config never.
        let all = LuskoNavModel.installedSections(isAvailable: { _ in true })
        let ids = all.flatMap { $0.items.map(\.id) }
        suite.expect(all.count == 10, "nav: all ten categories show when everything is installed")
        suite.expect(ids.count == 75 && Set(ids).count == 75 && Set(ids) == Set(navigableIDs),
                     "nav: every installed item appears exactly once (got \(ids.count), \(Set(ids).count) distinct)")
        suite.expect(all.allSatisfy { section in section.items.allSatisfy { $0.category == section.category } },
                     "nav: each item sits under its own category")
        suite.expect(!ids.contains("mixerConfig"), "nav: Lusko Config is under the gear, not a category")

        suite.expect(LuskoNavModel.installedSections(isAvailable: { _ in false }).isEmpty,
                     "nav: nothing installed, no category rows")
        // System Monitor is installed while any one of its tabs is.
        suite.expect(LuskoNavModel.isInstalled(LuskoNavCatalog.item(forID: "systemMonitor")!,
                                               isAvailable: on(["portManager"])),
                     "nav: System Monitor counts as installed with only Ports on")
    }

    // MARK: Available

    private static func available(_ suite: TestSuite) {
        let installed = ["downloader", "player", "shelf", "scrollInverter", "monitorGPU"]
        let some = on(installed)
        let offered = LuskoNavModel.availableSections(isAvailable: some).flatMap { $0.items.map(\.id) }
        let shown = LuskoNavModel.installedSections(isAvailable: some).flatMap { $0.items.map(\.id) }
        let expected = navigableIDs.filter { !["downloader", "player", "shelf", "scrollInverter", "systemMonitor"]
            .contains($0) }
        suite.expect(offered == expected, "nav: Available lists exactly the uninstalled items, catalog order")
        suite.expect(offered.count == 70 && LuskoNavModel.availableCount(isAvailable: some) == 70,
                     "nav: 75 items, 5 installed, 70 available (got \(offered.count))")
        suite.expect(Set(offered).isDisjoint(with: shown) && Set(offered).union(shown) == Set(navigableIDs),
                     "nav: installed and Available split the catalog with no overlap and no gap")

        suite.expect(LuskoNavModel.availableCount(isAvailable: { _ in false }) == 75,
                     "nav: nothing installed, all 75 available")
        suite.expect(LuskoNavModel.availableCount(isAvailable: { _ in true }) == 0,
                     "nav: everything installed, Available is empty")

        // Installing Wallpaper moves it from Available into Display & Energy.
        let before = on(["keepAwake"])
        let after = on(["keepAwake", "wallpaper"])
        let energyBefore = LuskoNavModel.installedSections(isAvailable: before).first { $0.category == .displayEnergy }
        let energyAfter = LuskoNavModel.installedSections(isAvailable: after).first { $0.category == .displayEnergy }
        suite.expect(energyBefore?.items.map(\.id) == ["keepAwake"] && energyAfter?.items.map(\.id) == ["keepAwake", "wallpaper"],
                     "nav: installed Wallpaper shows under Display & Energy")
        suite.expect(LuskoNavModel.availableSections(isAvailable: before).flatMap { $0.items.map(\.id) }.contains("wallpaper")
                     && !LuskoNavModel.availableSections(isAvailable: after).flatMap { $0.items.map(\.id) }.contains("wallpaper"),
                     "nav: installed Wallpaper leaves Available")

        // Astra tzqz7: + on One-time codes made its row vanish and slid Cleaner's + under the pointer. An item added on
        // this visit keeps its place (the page draws it as an Added row with Open and Undo) and the rows around it stay put.
        let system = { (installed: LuskoNavModel.IsAvailable, keeping: Set<String>) in
            LuskoNavModel.availableSections(isAvailable: installed, keeping: keeping).first { $0.category == .system }?.items.map(\.id)
        }
        let withOTP = on(["otp"])
        suite.expect(system(on([]), []) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner", "otp"],
                     "nav: before +, System offers six (got \(String(describing: system(on([]), []))))")
        suite.expect(system(withOTP, []) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner"],
                     "nav: on the next visit an installed item is gone")
        suite.expect(system(withOTP, ["otp"]) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner", "otp"],
                     "nav: just added, it stays in its place on this visit (got \(String(describing: system(withOTP, ["otp"]))))")
        suite.expect(LuskoNavModel.availableCount(isAvailable: withOTP) == 74,
                     "nav: the count says what is left to add, not the kept row")
        suite.expect(LuskoNavModel.sidebarSectionID(for: .system) == 209 && LuskoNavModel.sidebarSectionID(for: .clipboardText) == 200
                     && LuskoNavModel.sidebarSectionID(for: .gear) == nil,
                     "nav: adding opens the item's own sidebar section")
        let kept = LuskoNavModel.addOns(isAvailable: on(["notch", "notchCalendar", "notchTimer"]), keeping: ["notchTimer"])
        suite.expect(kept.first?.members.contains("notchTimer") == true, "nav: an add-on just added keeps its row too")
        suite.expect(LuskoNavModel.addOns(isAvailable: on(["notch"]), keeping: ["notch"]).isEmpty,
                     "nav: a parent just added shows no add-ons beside its own Added row")
    }

    // MARK: Add-ons, install and uninstall

    private static func addOnsAndInstall(_ suite: TestSuite) {
        let island = ["notchNotifications", "notchGestures", "notchTimer", "notchAccessories", "notchLyrics",
                      "notchQueue", "notchLiveEqualizer", "notchDownloads", "notchAgents", "notchWatch", "notchMascot"]
        let monitorRest = ["monitorGPU", "monitorMemory", "monitorNetwork", "monitorDisk", "monitorPower",
                           "connectedDevices", "fanControl", "processes", "killProcess", "portManager"]
        let addOns = LuskoNavModel.addOns(isAvailable: on(["notch", "notchCalendar", "monitorCPU"]))
        suite.expect(addOns.map(\.parent.id) == ["notch", "systemMonitor"],
                     "nav: add-ons are offered for installed multi-part items (got \(addOns.map(\.parent.id)))")
        suite.expect(addOns.first?.members == island, "nav: the island's missing extensions are its add-ons")
        suite.expect(addOns.last?.members == monitorRest, "nav: System Monitor's missing tabs are its add-ons")
        suite.expect(LuskoNavModel.addOns(isAvailable: on(["notchCalendar"])).isEmpty,
                     "nav: no add-ons for an island that is not installed")

        let monitor = LuskoNavCatalog.item(forID: "systemMonitor")!
        let notch = LuskoNavCatalog.item(forID: "notch")!
        let beta: (String) -> Bool = { ["fanControl", "killProcess"].contains($0) }
        suite.expect(LuskoNavModel.installFeatures(for: monitor, isBeta: beta)
                     == ["monitorCPU", "monitorGPU", "monitorMemory", "monitorNetwork", "monitorDisk", "monitorPower",
                         "connectedDevices", "processes", "portManager"],
                     "nav: installing System Monitor brings every tab but the betas")
        suite.expect(LuskoNavModel.installFeatures(for: notch, isBeta: beta) == ["notch"]
                     && LuskoNavModel.installFeatures(for: LuskoNavCatalog.item(forID: "downloader")!, isBeta: beta)
                     == ["downloader"],
                     "nav: installing anything else installs its one feature")
        suite.expect(LuskoNavModel.uninstallFeatures(for: monitor, isAvailable: on(["monitorCPU", "fanControl"]))
                     == ["monitorCPU", "fanControl"],
                     "nav: uninstalling System Monitor removes exactly the tabs that are on")
        suite.expect(LuskoNavModel.uninstallFeatures(for: notch, isAvailable: { _ in true }) == ["notch"],
                     "nav: uninstalling the island keeps its extensions for a reinstall")
    }

    // MARK: Favorites

    private static func favorites(_ suite: TestSuite) {
        var stored: [String] = []
        stored = LuskoNavModel.toggledFavorite("downloader", stored: stored)
        stored = LuskoNavModel.toggledFavorite("shelf", stored: stored)
        stored = LuskoNavModel.toggledFavorite("player", stored: stored)
        suite.expect(stored == ["downloader", "shelf", "player"], "nav: starring adds at the end (got \(stored))")
        suite.expect(LuskoNavModel.toggledFavorite("shelf", stored: stored) == ["downloader", "player"],
                     "nav: unstarring removes")

        // Shelf uninstalled: hidden, kept, and back in its slot on reinstall.
        let withoutShelf = on(["downloader", "player", "cloudMount"])
        suite.expect(LuskoNavModel.visibleFavorites(stored: stored, isAvailable: withoutShelf).map(\.id)
                     == ["downloader", "player"], "nav: an uninstalled favourite is hidden")
        suite.expect(LuskoNavModel.isFavorite("shelf", stored: stored), "nav: a hidden favourite is still starred")
        suite.expect(LuskoNavModel.visibleFavorites(stored: stored, isAvailable: on(["downloader", "player", "shelf"]))
                     .map(\.id) == ["downloader", "shelf", "player"],
                     "nav: a reinstalled favourite comes back in its place")

        // Reordering moves the visible ones and leaves the hidden one in its slot.
        let four = ["downloader", "shelf", "player", "cloudMount"]
        let visible = ["downloader", "player", "cloudMount"]
        let lastToTop = LuskoNavModel.movedFavorites(stored: four, visible: visible,
                                                     from: IndexSet(integer: 2), to: 0)
        suite.expect(lastToTop == ["cloudMount", "shelf", "downloader", "player"],
                     "nav: drag the last favourite to the top (got \(lastToTop))")
        let firstToEnd = LuskoNavModel.movedFavorites(stored: four, visible: visible,
                                                      from: IndexSet(integer: 0), to: 3)
        suite.expect(firstToEnd == ["player", "shelf", "cloudMount", "downloader"],
                     "nav: drag the first favourite to the end (got \(firstToEnd))")

        let down = LuskoNavModel.nudgedFavorite("downloader", by: 1, stored: four, visible: visible)
        suite.expect(down == ["player", "shelf", "downloader", "cloudMount"], "nav: Move Down (got \(down))")
        let up = LuskoNavModel.nudgedFavorite("cloudMount", by: -1, stored: four, visible: visible)
        suite.expect(up == ["downloader", "shelf", "cloudMount", "player"], "nav: Move Up (got \(up))")
        suite.expect(LuskoNavModel.nudgedFavorite("downloader", by: -1, stored: four, visible: visible) == four
                     && LuskoNavModel.nudgedFavorite("cloudMount", by: 1, stored: four, visible: visible) == four,
                     "nav: nudging past either end changes nothing")
        suite.expect(LuskoNavModel.visibleFavorites(stored: ["mixerConfig"], isAvailable: { _ in true }).isEmpty,
                     "nav: the gear's page is never a favourite row")
    }

    private static func favoritesPersist(_ suite: TestSuite) {
        // A namespace build.sh sweeps after every run (PreferenceNamespaceTests).
        let name = "vorss.tests.lusko-nav"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "nav: could not open a scratch defaults suite")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        suite.expect(LuskoNavDefaults.favoriteIDs(in: defaults).isEmpty, "nav: no favourites to start")
        LuskoNavDefaults.setFavoriteIDs(["downloader", "shelf", "downloader", "noSuchItem"], in: defaults)
        defaults.synchronize()
        // A second handle on the same domain stands in for the next launch.
        let reopened = UserDefaults(suiteName: name)!
        suite.expect(LuskoNavDefaults.favoriteIDs(in: reopened) == ["downloader", "shelf"],
                     "nav: favourites persist in order, once each, unknown ids dropped (got \(LuskoNavDefaults.favoriteIDs(in: reopened)))")

        let moved = LuskoNavModel.movedFavorites(stored: LuskoNavDefaults.favoriteIDs(in: reopened),
                                                 visible: ["downloader", "shelf"], from: IndexSet(integer: 1), to: 0)
        LuskoNavDefaults.setFavoriteIDs(moved, in: reopened)
        suite.expect(LuskoNavDefaults.favoriteIDs(in: defaults) == ["shelf", "downloader"],
                     "nav: a reorder persists")
        LuskoNavDefaults.setFavoriteIDs(LuskoNavModel.toggledFavorite("shelf", stored: moved), in: reopened)
        suite.expect(LuskoNavDefaults.favoriteIDs(in: defaults) == ["downloader"], "nav: a removal persists")
    }

    // MARK: Where the window opens

    private static func opening(_ suite: TestSuite) {
        let installed = on(["player", "downloader"])
        suite.expect(LuskoNavModel.openingItemID(lastItem: "player", favorites: ["downloader"], isAvailable: installed)
                     == "player", "nav: opens on the last item while it is installed")
        suite.expect(LuskoNavModel.openingItemID(lastItem: "shelf", favorites: ["shelf", "downloader"],
                                                 isAvailable: installed) == "downloader",
                     "nav: last item uninstalled, opens on the first favourite that is installed")
        suite.expect(LuskoNavModel.openingItemID(lastItem: "mixerConfig", favorites: ["player"],
                                                 isAvailable: { _ in true }) == "player",
                     "nav: a stale gear id falls through to the favourites")
        suite.expect(LuskoNavModel.openingItemID(lastItem: "noSuchItem", favorites: [], isAvailable: installed) == nil,
                     "nav: nothing to restore, opens on Lusko settings")
    }

    // MARK: The foot's words and About's legal line

    private static func footAndLegalLine(_ suite: TestSuite) {
        let en = FeatureStrings.luskoNav(.enUS)
        suite.expect(en.additionalApps == "Additional applications",
                     "nav: the foot card and its page are called Additional applications (got \(en.additionalApps))")
        suite.expect(en.moreToAdd(45) == "45 more you can add" && en.moreToAdd(1) == "1 more you can add",
                     "nav: the card counts what is left to add (got \(en.moreToAdd(45)))")
        for language in AppLanguage.allCases where language != .enUS {
            let s = FeatureStrings.luskoNav(language)
            let code = language.rawValue
            suite.expect(!s.additionalApps.isEmpty && s.additionalApps != en.additionalApps,
                         "nav: \(code) translates Additional applications")
            let count = s.moreToAdd(45)
            suite.expect(s.moreToAddFormat != en.moreToAddFormat && count.contains("45") && !count.contains("%"),
                         "nav: \(code) translates the count line and fills in the number (got \(count))")
            let credit = s.includesSource(from: "Vorssaint")
            suite.expect(s.includesSourceFormat != en.includesSourceFormat && credit.contains("Vorssaint")
                         && !credit.contains("%"),
                         "nav: \(code) translates the source credit and names the project (got \(credit))")
        }

        // About keeps crediting the project Lusko is a fork of, and names the licence, in every language.
        suite.expect(AppInfo.legalNotice(.enUS) == "Includes source code from Vorssaint · GPL-3.0",
                     "about: the English legal line is solar.io's wording (got \(AppInfo.legalNotice(.enUS)))")
        for language in AppLanguage.allCases {
            let line = AppInfo.legalNotice(language)
            suite.expect(line.contains("Vorssaint") && line.hasSuffix(" · GPL-3.0"),
                         "about: \(language.rawValue) legal line names Vorssaint and the licence (got \(line))")
        }
        suite.expect(AppInfo.licenseURL.absoluteString == "https://www.gnu.org/licenses/gpl-3.0.html",
                     "about: the licence links to the GPL-3.0 text")
    }

    // MARK: Settings search (Astra g8zj3)

    /// The index the sidebar search reads, built the way
    /// `SettingsDirectory.searchItems` builds it for the pages these checks
    /// need: Lusko's pages as `LuskoNavDirectory.searchSections` lists them,
    /// General, Monitor, Lusko's menu bar page, Additional applications with
    /// every feature's name, and one row per feature; then `LuskoSearchTerms`.
    private static func searchIndex() -> [SettingsSearchItem] {
        // A Lusko feature's hub name is its descriptor's title, as `hubTitle`'s Lusko arm answers.
        let title: (AppFeature) -> String = { feature in
            LuskoRegistry.descriptor(forID: feature.rawValue)?.title
                ?? LuskoNavCatalog.item(forFeature: feature.rawValue)?.title ?? feature.rawValue
        }
        let lusko = LuskoRegistry.settingsPages.map { page -> SettingsSearchItem in
            let navTitle = LuskoNavCatalog.item(forID: page.descriptor.id)?.title ?? page.descriptor.title
            return SettingsSearchItem(id: .page(.mixer(page.pageID)),
                                      destination: FeatureSettingsDestination(.mixer(page.pageID)),
                                      title: navTitle, icon: page.descriptor.symbolName,
                                      keywords: page.descriptor.title == navTitle ? [] : [page.descriptor.title])
        }
        let pages = [
            SettingsSearchItem(id: .page(.general), destination: FeatureSettingsDestination(.general),
                               title: "General", icon: "gearshape", keywords: ["Launch at login"]),
            SettingsSearchItem(id: .page(.monitor), destination: FeatureSettingsDestination(.monitor),
                               title: "Monitor", icon: "chart.xyaxis.line"),
            SettingsSearchItem(id: .page(.features), destination: FeatureSettingsDestination(.features),
                               title: "Additional applications", icon: "square.grid.2x2",
                               keywords: AppFeature.allCases.map(title), keywordFeatures: AppFeature.allCases),
        ] + lusko
        var items = SettingsSearchSupport.combinedItems(
            pageItems: pages, featureItems: SettingsSearchSupport.featureItems(language: .enUS, title: title))
        items.append(SettingsSearchItem(id: .setting(.panelConfiguration),
                                        destination: FeatureSettingsDestination(.general, sectionAnchor: .panelConfiguration),
                                        title: "Menu bar", icon: "menubar.rectangle"))
        return LuskoSearchTerms.attach(items)
    }

    private static func search(_ suite: TestSuite) {
        let index = searchIndex()
        // Lusko's defaults: everything that ships on is on, One-time codes is not.
        let shipped: (AppFeature) -> Bool = { $0 != .otp }
        func groups(_ query: String, onlyUninstalled: Bool = true) -> [SettingsSearchGroup] {
            SettingsSearchSupport.groupedMatchingItems(query: query, items: index, isAvailable: shipped,
                                                       hubListsOnlyUninstalled: onlyUninstalled)
        }
        func rows(_ query: String) -> [String] {
            groups(query).flatMap { group in
                (group.parentMatches ? [group.pageItem.title] : []) + group.suggestions.map { "\(group.pageItem.title) > \($0.title)" }
            }
        }

        // The words Astra typed. Each finds the thing it means, under its real name.
        for query in ["otp", "OTP", "2fa", "authenticator", "verification code"] {
            suite.expect(rows(query) == ["Additional applications > One-time codes"],
                         "search: \(query) finds One-time codes to add (got \(rows(query)))")
        }
        suite.expect(rows("one-time codes") == ["Additional applications > One-time codes"],
                     "search: the tool's own name still finds it (got \(rows("one-time codes")))")
        for query in ["feedback", "bug report", "report"] {
            suite.expect(rows(query) == ["General > Report a problem or idea"],
                         "search: \(query) finds the report card on General (got \(rows(query)))")
        }
        func destination(_ query: String) -> FeatureSettingsDestination? {
            groups(query).first?.suggestions.first.map { SettingsSearchSupport.route(for: $0, isAvailable: shipped).destination }
        }
        suite.expect(destination("feedback") == FeatureSettingsDestination(.general, sectionAnchor: .luskoReport),
                     "search: the report row opens General at the report card")
        suite.expect(destination("menu bar apps") == FeatureSettingsDestination(.monitor, sectionAnchor: .luskoMenuBarApps)
                        && destination("launchers") == FeatureSettingsDestination(.monitor, sectionAnchor: .luskoLaunchers),
                     "search: the menu bar groups open Monitor at their cards")
        suite.expect(LuskoSearchTerms.cardItems().allSatisfy { $0.destination.hasValidSectionAnchor },
                     "search: each card's anchor belongs to the page it opens")
        suite.expect(rows("menu bar apps") == ["Monitor > Apps in the Menu Bar"],
                     "search: menu bar apps finds Apps in the Menu Bar, words in any order (got \(rows("menu bar apps")))")
        suite.expect(rows("menubar apps") == ["Monitor > Apps in the Menu Bar"],
                     "search: menubar apps, one word, finds it too (got \(rows("menubar apps")))")
        suite.expect(rows("launchers menu bar") == ["Monitor > Launchers in the Menu Bar"],
                     "search: launchers menu bar finds the launchers group (got \(rows("launchers menu bar")))")
        suite.expect(rows("status bar").contains("General > Menu bar"),
                     "search: status bar finds Lusko's menu bar page (got \(rows("status bar")))")

        // Duplicates: one hit per thing.
        suite.expect(rows("config") == ["Lusko Config"],
                     "search: config shows Lusko Config once, no summary row, no Additional applications row (got \(rows("config")))")
        suite.expect(rows("processes") == ["Processes"],
                     "search: processes shows Processes once (got \(rows("processes")))")
        suite.expect(groups("processes", onlyUninstalled: false).map(\.pageItem.title) == ["Processes", "Additional applications"],
                     "search: upstream's hub, which lists installed tools, keeps its row (got \(groups("processes", onlyUninstalled: false).map { "\($0.pageItem.title) \($0.suggestions.map(\.title))" }))")
        suite.expect(rows("memory").contains("Processes") && !rows("memory").contains { $0.contains("See how much memory") },
                     "search: a page's summary finds it without listing the sentence (got \(rows("memory")))")
        let pageNamedTwice = SettingsSearchItem(id: .page(.mixer("config")), destination: FeatureSettingsDestination(.mixer("config")),
                                                title: "Lusko Config", icon: "doc", keywords: ["Lusko Config", "Problems"])
        let named = SettingsSearchSupport.groupedMatchingItems(query: "lusko config", items: [pageNamedTwice], isAvailable: { _ in true })
        suite.expect(named.count == 1 && named[0].parentMatches && named[0].suggestions.isEmpty,
                     "search: a keyword that repeats its page's name is the page row, not a second row")
        // An installed tool whose only hit is on Additional applications keeps it.
        let hubOnly = SettingsSearchSupport.groupedMatchingItems(
            query: "keep awake", items: [index.first { $0.id == .page(.features) }!], isAvailable: { _ in true },
            hubListsOnlyUninstalled: true)
        suite.expect(hubOnly.first?.suggestions.map(\.title) == ["Keep awake"],
                     "search: an installed tool with no other hit is not dropped")

        // Nothing found.
        suite.expect(groups("zzqx").isEmpty, "search: a nonsense query finds nothing")
        suite.expect(LuskoSearchTerms.noResults(for: "  zzqx ", language: .enUS) == "Nothing matches \u{201C}zzqx\u{201D}."
                        && LuskoSearchTerms.noResults(for: "zzqx", language: .de) == "Nichts passt zu \u{201E}zzqx\u{201C}.",
                     "search: the empty line names the trimmed query, in English or German")

        // Words in any order, and the synonym table names real tools.
        suite.expect(SettingsSearchSupport.containsAllWords("menu bar apps", in: "Apps in the Menu Bar")
                        && !SettingsSearchSupport.containsAllWords("menu bar apps", in: "Menu bar")
                        && SettingsSearchSupport.containsAllWords("bar", in: "Menu bar"),
                     "search: every word must be in one label, in any order")
        let unknown = LuskoSearchTerms.featureSynonyms.keys.filter { AppFeature(rawValue: $0) == nil }
        suite.expect(unknown.isEmpty, "search: every synonym key is a feature id (unknown \(unknown.sorted()))")
    }
}
