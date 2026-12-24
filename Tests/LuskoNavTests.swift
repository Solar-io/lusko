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
        suite.expect(LuskoNavCategory.navigable.count == 10 && LuskoNavCatalog.items(in: .system).count == 8,
                     "nav: ten categories, eight items under System")
        sections(suite)
        available(suite)
        addOnsAndInstall(suite)
        favorites(suite)
        favoritesPersist(suite)
        opening(suite)
        footAndLegalLine(suite)
        search(suite)
        searchBySidebarName(suite)
        oneToolPerPage(suite)
    }

    private static func on(_ ids: [String]) -> LuskoNavModel.IsAvailable {
        let installed = Set(ids)
        return { installed.contains($0) }
    }

    private static let navigableIDs: [String] = LuskoNavCatalog.all.filter { $0.category != .gear }.map(\.id)

    // MARK: Installed, by category

    private static func sections(_ suite: TestSuite) {
        suite.expect(navigableIDs.count == 85, "nav: 85 items outside the gear (got \(navigableIDs.count))")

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
        suite.expect(ids.count == 85 && Set(ids).count == 85 && Set(ids) == Set(navigableIDs),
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
        suite.expect(offered.count == 80 && LuskoNavModel.availableCount(isAvailable: some) == 80,
                     "nav: 85 items, 5 installed, 80 available (got \(offered.count))")
        suite.expect(Set(offered).isDisjoint(with: shown) && Set(offered).union(shown) == Set(navigableIDs),
                     "nav: installed and Available split the catalog with no overlap and no gap")

        suite.expect(LuskoNavModel.availableCount(isAvailable: { _ in false }) == 85,
                     "nav: nothing installed, all 85 available")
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
        suite.expect(system(on([]), []) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner", "jotCalc", "otp", "timeZones"],
                     "nav: before +, System offers eight (got \(String(describing: system(on([]), []))))")
        suite.expect(system(withOTP, []) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner", "jotCalc", "timeZones"],
                     "nav: on the next visit an installed item is gone")
        suite.expect(system(withOTP, ["otp"]) == ["systemMonitor", "appUpdates", "homebrew", "uninstaller", "cleaner", "jotCalc", "otp", "timeZones"],
                     "nav: just added, it stays in its place on this visit (got \(String(describing: system(withOTP, ["otp"]))))")
        suite.expect(LuskoNavModel.availableCount(isAvailable: withOTP) == 84,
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

    /// Every tool in the sidebar is found by the name the sidebar shows for it, once, whatever upstream calls it.
    /// Upstream's names are stand-ins here that share no word with the sidebar's, as "Rename shortcut" (Rename in
    /// Finder), "Displays" (Brightness) and "Quit on close" (Auto quit) really do not.
    private static func searchBySidebarName(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        for language in [AppLanguage.enUS, .de] {
            L10n.shared.language = language
            func upstream(_ feature: AppFeature) -> String { "upstream \(AppFeature.allCases.firstIndex(of: feature)!)." }
            // The pages upstream built for one tool, the shared pages, and the two items that stand for many features.
            let owned = AppFeature.allCases.map(\.settingsDestination.page).filter { $0 != .features }
            var seen: Set<SettingsPage> = []
            let pages = (owned + [.monitor, .notch, .features]).filter { seen.insert($0).inserted }.map { page -> SettingsSearchItem in
                let title = page == .notch ? FeatureStrings.notch(language).title : "page \(page)"
                let features = page == .features ? AppFeature.allCases
                    : FeatureVisibilitySupport.features(for: page).filter { $0.settingsDestination.page == page }
                return SettingsSearchItem(id: .page(page), destination: FeatureSettingsDestination(page), title: title, icon: "gear",
                                          keywords: features.map(upstream), keywordFeatures: features)
            }
            let index = LuskoSearchTerms.attach(SettingsSearchSupport.combinedItems(
                pageItems: pages, featureItems: SettingsSearchSupport.featureItems(language: language, title: upstream)))
            for item in LuskoNavCatalog.all {
                for installed in [true, false] {
                    // Installed or not, what the search lists under this name; not installed, it is a row on Additional applications.
                    let groups = SettingsSearchSupport.groupedMatchingItems(
                        query: item.title, items: index,
                        isAvailable: { installed || !item.members.contains($0.rawValue) }, hubListsOnlyUninstalled: true)
                    let named = groups.filter { $0.parentMatches && $0.pageItem.title == item.title }.map(\.pageItem.id)
                        + groups.flatMap(\.suggestions).filter { $0.title == item.title }.map(\.item.id)
                    // The island and System Monitor are pages; not installed, their page is not there to be found.
                    if !installed, item.members.count > 1 { continue }
                    suite.expect(named.count == 1, "search \(language.rawValue): \(installed ? "" : "not installed, ")\(item.id) is found once by its name \(item.title) (got \(named.count))")
                }
            }
            // The name upstream gives it still finds the tool, under the sidebar's name.
            let old = SettingsSearchSupport.matchingItems(query: upstream(.finderRename), items: index).map(\.title)
            suite.expect(old.contains(LuskoNavCatalog.item(forID: "finderRename")!.title), "search \(language.rawValue): upstream's name still finds the tool (got \(old))")
        }
    }

    private static func search(_ suite: TestSuite) {
        let index = searchIndex()
        // Lusko's defaults: everything that ships on is on, One-time codes and Time Zones are not.
        let shipped: (AppFeature) -> Bool = { $0 != .otp && $0 != .timeZones && $0 != .noticed }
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
        for query in ["world clock", "timezone", "time zones", "utc", "meeting planner"] {
            suite.expect(rows(query) == ["Additional applications > Time Zones"],
                         "search: \(query) finds Time Zones to add (got \(rows(query)))")
        }
        suite.expect(rows("one-time codes") == ["Additional applications > One-time codes"],
                     "search: the tool's own name still finds it (got \(rows("one-time codes")))")
        // Upstream calls this one "Screen recording"; the sidebar says Screen recorder.
        for query in ["recorder", "screen recorder", "record audio"] {
            let found = SettingsSearchSupport.matchingItems(query: query, items: index).map(\.title)
            suite.expect(found.contains("Screen recorder"), "search: \(query) finds Screen recorder (got \(found))")
        }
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
        suite.expect(rows("menu bar apps") == ["System Monitor > Apps in the Menu Bar"],
                     "search: menu bar apps finds Apps in the Menu Bar, words in any order (got \(rows("menu bar apps")))")
        suite.expect(rows("menubar apps") == ["System Monitor > Apps in the Menu Bar"],
                     "search: menubar apps, one word, finds it too (got \(rows("menubar apps")))")
        suite.expect(rows("launchers menu bar") == ["System Monitor > Launchers in the Menu Bar"],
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

    // MARK: One tool per page

    /// The eight tools that share upstream's quick tools page: each opens a page
    /// that draws that tool and no other.
    private static func oneToolPerPage(_ suite: TestSuite) {
        // What each shared page holds. Reverse and Horizontal scroll share one section, told apart by the tool that was clicked.
        let pages: [(SettingsPage, [AppFeature])] = [
            (.quickTools, [.quickLauncher, .quickToggles, .quitApps, .micMute, .cameraPreview, .wallpaper, .scratchpad, .cleaningMode]),
            (.clipboard, [.clipboardHistory, .pastePlain]),
            (.cutPaste, [.finderCutPaste, .finderRename]),
            (.dock, [.dockPreview, .dockClick, .spacesOrder]),
            (.windowLayout, [.windowLayout, .windowMaximizer]),
            (.mouse, [.scrollInverter, .focusFollowsMouse, .smoothScroll, .linearScroll, .mouseAcceleration, .mouseNavigation,
                      .mouseButtonShortcuts, .middleClick, .mouseClickDebounce]),
        ]
        suite.expect(Set(LuskoToolPage.pages) == Set(pages.map(\.0)), "one tool per page: these are the pages that hold several tools")
        for (page, tools) in pages {
            let held = FeatureVisibilitySupport.features(for: page).filter { $0.settingsDestination.page == page && $0 != .scrollHorizontal }
            suite.expect(Set(held) == Set(tools) && held.count == tools.count, "one tool per page: \(page) holds \(tools.map(\.rawValue)) (got \(held.map(\.rawValue)))")
            for tool in tools {
                let focus = LuskoToolPage.focus(tool.settingsDestination, isAvailable: { _ in true })
                let drawn = tools.filter { LuskoToolPage.shows($0, focus: focus) }
                suite.expect(tool.settingsDestination.page == page && drawn == [tool],
                             "one tool per page: \(tool.rawValue) opens on its own settings (drew \(drawn.map(\.rawValue)))")
            }
        }

        // The sidebar and the search go to the same place.
        let clicked = LuskoNavCatalog.all.first { $0.id == "scratchpad" }
            .flatMap { AppFeature(rawValue: $0.primary) }?.settingsDestination
        let row = FeatureSettingsDestination(.quickTools, sectionAnchor: .scratchpad)
        suite.expect(clicked == row && LuskoToolPage.focus(row, isAvailable: { _ in true }) == .scratchpad,
                     "one tool per page: the Scratchpad's sidebar item is the place its search row opens")

        // A result that names the page and no tool opens the tool whose name the page carries.
        let named: [(SettingsPage, AppFeature)] = [(.quickTools, .quickLauncher), (.clipboard, .clipboardHistory),
                                                   (.cutPaste, .finderCutPaste), (.dock, .dockPreview)]
        for (page, tool) in named {
            let destination = FeatureSettingsDestination(page)
            suite.expect(LuskoToolPage.focus(destination, isAvailable: { $0 == tool }) == tool.settingsDestination.sectionAnchor,
                         "one tool per page: the name of \(page) opens \(tool.rawValue)")
            let without = LuskoToolPage.focus(destination, isAvailable: { $0 != tool })
            suite.expect(without == nil && pages.first { $0.0 == page }!.1.allSatisfy { LuskoToolPage.shows($0, focus: without) },
                         "one tool per page: without \(tool.rawValue) the name of \(page) still opens the whole page")
        }
        let mouse = LuskoToolPage.focus(FeatureSettingsDestination(.mouse), isAvailable: { _ in true })
        suite.expect(mouse == nil && FeatureVisibilitySupport.features(for: .mouse).allSatisfy { LuskoToolPage.shows($0, focus: mouse) },
                     "one tool per page: Mouse names no tool, so it opens the overview of them all")

        // A tool that is not installed keeps its own page, not a neighbour's.
        suite.expect(LuskoToolPage.focus(row, isAvailable: { $0 == .quickLauncher }) == .scratchpad,
                     "one tool per page: an uninstalled tool does not fall back to another tool's settings")

        // Going from one of them to another is a visit, so Back returns to it.
        for (first, second) in [(AppFeature.scratchpad, AppFeature.micMute), (.clipboardHistory, .pastePlain), (.finderCutPaste, .finderRename),
                                (.windowLayout, .windowMaximizer), (.dockPreview, .dockClick), (.smoothScroll, .middleClick)] {
            let router = SettingsRouter()
            router.request(first.settingsDestination)
            router.request(second.settingsDestination)
            router.goBack()
            suite.expect(router.destination == first.settingsDestination,
                         "one tool per page: Back from \(second.rawValue) returns to \(first.rawValue)")
            router.goForward()
            suite.expect(router.destination == second.settingsDestination,
                         "one tool per page: Forward goes to \(second.rawValue) again")
        }

        // These two share an address, and are still two pages.
        let scroll = SettingsRouter()
        scroll.request(AppFeature.scrollInverter.settingsDestination, sidebarFeature: .scrollInverter)
        scroll.request(AppFeature.scrollHorizontal.settingsDestination, sidebarFeature: .scrollHorizontal)
        scroll.request(AppFeature.scrollHorizontal.settingsDestination, sidebarFeature: .scrollHorizontal)
        scroll.goBack()
        suite.expect(scroll.page == .mouse && scroll.sidebarFeature == .scrollInverter,
                     "one tool per page: Back from Horizontal scroll returns to Reverse scroll")
        scroll.goForward()
        suite.expect(scroll.sidebarFeature == .scrollHorizontal,
                     "one tool per page: Forward goes to Horizontal scroll again")
    }
}
