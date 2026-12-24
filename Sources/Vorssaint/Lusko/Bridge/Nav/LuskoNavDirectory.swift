// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Where every nav item lives in the Settings router, and the sidebar sections
// `SettingsDirectory.sidebarSections` returns (its one `LUSKO:` seam).
//
// Each item keeps the destination it already had: its primary feature's
// `settingsDestination` (page plus section anchor), System Monitor the Monitor
// page, the Dynamic Island its own page. Two pages exist only in the nav and
// ride on upstream's `.mixer(String)` extension point with a leading `_`, which
// no registry page id has: the Lusko settings page under the gear, and a
// header-only page for an item with nothing to configure (Disk image
// installer). The Available page is upstream's `.features` route.

import SwiftUI

enum LuskoNavRoute {
    /// The Lusko settings page under the gear.
    static let gearPageID = "_mixerSettings"
    /// AI Models under the gear: every model setting, for every tool (docs/lusko/PLAN-CENTRAL-AI-MODELS.md §3.3).
    static let aiModelsPageID = LuskoAIModelsPageState.pageID
    /// Never learn from these apps, under the gear (docs/plans/app-exclusions.md).
    static let neverLearnPageID = LuskoNeverLearnStrings.pageID
    /// Prefix of a header-only item page.
    static let itemPagePrefix = "_item."

    static var gear: FeatureSettingsDestination { FeatureSettingsDestination(.mixer(gearPageID)) }
    static var available: FeatureSettingsDestination { FeatureSettingsDestination(.features) }

    static func isNavPage(_ pageID: String) -> Bool { pageID.hasPrefix("_") }

    /// The router destination an item opens at.
    static func destination(for item: LuskoNavItem) -> FeatureSettingsDestination {
        switch item.id {
        case "systemMonitor": return FeatureSettingsDestination(.monitor)
        case "notch": return FeatureSettingsDestination(.notch)
        default:
            guard let feature = AppFeature(rawValue: item.primary) else {
                return FeatureSettingsDestination(.mixer(itemPagePrefix + item.id))
            }
            let destination = feature.settingsDestination
            // No page of its own: upstream's fallback is the Features hub,
            // which is now Available. Give it a page of its own instead.
            if destination.page == .features {
                return FeatureSettingsDestination(.mixer(itemPagePrefix + item.id))
            }
            return destination
        }
    }

    /// The feature the router remembers alongside a destination, so two items
    /// on one anchor (Reverse and Horizontal scroll) select the right row.
    static func sidebarFeature(for item: LuskoNavItem) -> AppFeature? {
        guard item.members.count == 1 else { return nil }
        return AppFeature(rawValue: item.primary)
    }

    static func open(_ item: LuskoNavItem, router: SettingsRouter = .shared) {
        router.request(destination(for: item), sidebarFeature: sidebarFeature(for: item))
    }

    /// Brings Lusko's window forward at an item's page in the sidebar. The
    /// target of every "Settings..." for an item: an app window's gear, a menu
    /// bar icon's menu and the open link for a utility with no window. Takes
    /// an item id or any of its feature ids; false when nothing matches.
    @MainActor @discardableResult
    static func openPage(forItemID id: String) -> Bool {
        guard let item = LuskoNavCatalog.item(forID: id) ?? LuskoNavCatalog.item(forFeature: id) else { return false }
        open(item)
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
        return true
    }

    /// The mouse page opened by its own name in the search: all ten tools, under its own title.
    static let mouseOverview = FeatureSettingsDestination(.mouse)

    /// The item a destination belongs to, if any: the remembered feature first,
    /// then an exact destination match, then the page's own features (Kill
    /// Process and Port manager land on System Monitor, extensions on the
    /// island). Nil on the gear's pages, on Available and on the mouse overview.
    static func item(for destination: FeatureSettingsDestination, sidebarFeature: AppFeature?) -> LuskoNavItem? {
        if destination == mouseOverview { return nil }
        if case .mixer(let pageID) = destination.page, pageID.hasPrefix(itemPagePrefix) {
            return LuskoNavCatalog.item(forID: String(pageID.dropFirst(itemPagePrefix.count)))
        }
        if let sidebarFeature, sidebarFeature.settingsDestination == destination,
           let item = LuskoNavCatalog.item(forFeature: sidebarFeature.rawValue), item.category != .gear {
            return item
        }
        let candidates = LuskoNavCatalog.all.filter { $0.category != .gear }
        if let exact = candidates.first(where: { self.destination(for: $0) == destination }) {
            return exact
        }
        if destination.sectionAnchor != nil,
           let samePage = candidates.first(where: {
               self.destination(for: $0).page == destination.page && self.destination(for: $0).sectionAnchor == nil
           }) {
            return samePage
        }
        if let pageOwner = candidates.first(where: { self.destination(for: $0) == FeatureSettingsDestination(destination.page) }) {
            return pageOwner
        }
        for feature in FeatureVisibilitySupport.features(for: destination.page) {
            if let item = LuskoNavCatalog.item(forFeature: feature.rawValue), item.category != .gear { return item }
        }
        return nil
    }

    /// True when the destination is one of the pages under the gear.
    static func isGearDestination(_ destination: FeatureSettingsDestination) -> Bool {
        switch destination.page {
        case .general, .shortcuts, .advanced, .about, .releaseNotes, .support:
            return LuskoNavRoute.item(for: destination, sidebarFeature: nil) == nil
        case .mixer(let pageID):
            return pageID == gearPageID || pageID == aiModelsPageID || pageID == neverLearnPageID
                || LuskoRegistry.resolveSettingsPage(pageID)?.featureID == "mixerConfig"
        default:
            return false
        }
    }

    /// The nav item a sidebar row stands for.
    static func item(for sidebarItem: SettingsSidebarItem) -> LuskoNavItem? {
        let feature: AppFeature?
        if case .feature(let rowFeature) = sidebarItem.id { feature = rowFeature } else { feature = nil }
        return item(for: sidebarItem.destination, sidebarFeature: feature)
    }
}

enum LuskoNavDirectory {
    /// The nav replaces upstream's sidebar grouping. A constant rather than a
    /// bare `return`, so upstream's code after the seam stays compiled and
    /// merges cleanly.
    static let isEnabled = true

    /// The sidebar search field's placeholder. Upstream's localized text when the nav is off.
    static func searchPlaceholder(_ fallback: String) -> String {
        isEnabled ? LuskoSettingsStrings.current.searchPlaceholder : fallback
    }

    /// Id of the hidden last section that holds the pages under the gear. The
    /// sidebar does not draw it; it is there so upstream's own checks (which
    /// tool a General anchor shows, which destinations are still reachable)
    /// keep finding those pages.
    static let gearSectionID = 299

    /// The router request a nav row made, so the scroll after it is skipped.
    @MainActor static var sidebarRequestID: UUID?

    /// The row the sidebar scrolls to after a route from outside it (a link,
    /// search, the menu): the current item's row under its category. Upstream
    /// looks for a row with the exact destination, which a page reached
    /// through one of its parts (`settings/processes` is System Monitor) does
    /// not have. Nil under the gear, whose rows are pinned below the list.
    @MainActor
    static func scrollTarget(in sections: [SettingsSidebarSection],
                             router: SettingsRouter = .shared) -> SettingsSidebarItem.ID? {
        // A click in the nav is already in view; scrolling would jump the list.
        guard router.requestID != sidebarRequestID,
              let current = LuskoNavRoute.item(for: router.destination, sidebarFeature: router.sidebarFeature)
        else { return nil }
        return sections.lazy.filter { $0.id != gearSectionID }
            .flatMap(\.items)
            .first { LuskoNavRoute.item(for: $0)?.id == current.id }?.id
    }

    /// The sidebar the Settings window draws: one section per category with
    /// its installed items, each row keeping its existing destination, then
    /// the gear's pages. Section ids are stable across installs.
    static func sidebarSections(_ s: Strings, language: AppLanguage,
                                isAvailable: (AppFeature) -> Bool) -> [SettingsSidebarSection] {
        let available: (String) -> Bool = { id in AppFeature(rawValue: id).map(isAvailable) ?? false }
        let categories = LuskoNavModel.installedSections(isAvailable: available).map { section in
            SettingsSidebarSection(
                id: LuskoNavModel.sidebarSectionID(for: section.category) ?? 200,
                title: section.category.title,
                items: section.items.map(sidebarItem(for:)))
        }
        let gear = gearPages(s, language: language).map {
            SettingsSidebarItem(id: $0.id, destination: $0.destination, title: $0.title, icon: $0.icon)
        }
        return categories + [SettingsSidebarSection(id: gearSectionID, title: LuskoNavCategory.gear.title,
                                                    items: gear)]
    }

    struct GearPage: Identifiable {
        let id: SettingsSidebarItem.ID
        let destination: FeatureSettingsDestination
        let title: String
        let icon: String
        let caption: String
    }

    /// Everything about Lusko itself, in the order the Lusko settings page
    /// lists it.
    static func gearPages(_ s: Strings, language: AppLanguage) -> [GearPage] {
        let words = LuskoSettingsStrings.for(language)
        var pages = [
            GearPage(id: .page(.general), destination: FeatureSettingsDestination(.general),
                     title: s.tabGeneral, icon: "gearshape",
                     caption: words.captionGeneral),
            GearPage(id: .setting(.panelConfiguration),
                     destination: FeatureSettingsDestination(.general, sectionAnchor: .panelConfiguration),
                     title: s.menuBarSection, icon: "menubar.rectangle",
                     caption: words.captionMenuBar),
            GearPage(id: .page(.shortcuts), destination: FeatureSettingsDestination(.shortcuts),
                     title: s.shortcutsPageTitle, icon: "command",
                     caption: words.captionShortcuts),
            GearPage(id: .page(.mixer(LuskoNavRoute.aiModelsPageID)),
                     destination: FeatureSettingsDestination(.mixer(LuskoNavRoute.aiModelsPageID)),
                     title: LuskoAIModelsStrings.for(language).pageTitle, icon: "cpu",
                     caption: words.captionAIModels),
            GearPage(id: .page(.mixer(LuskoNavRoute.neverLearnPageID)),
                     destination: FeatureSettingsDestination(.mixer(LuskoNavRoute.neverLearnPageID)),
                     title: LuskoNeverLearnStrings.for(language).pageTitle, icon: "hand.raised",
                     caption: words.captionNeverLearn),
        ]
        if let config = LuskoRegistry.settingsPages.first(where: { $0.descriptor.id == "mixerConfig" }) {
            pages.append(GearPage(id: .page(.mixer(config.pageID)), destination: FeatureSettingsDestination(.mixer(config.pageID)),
                                  title: LuskoLocale.featureTitle(config.descriptor, language: language), icon: "doc.text",
                                  caption: words.captionConfig))
        }
        pages += [
            GearPage(id: .page(.advanced), destination: FeatureSettingsDestination(.advanced),
                     title: s.tabAdvanced, icon: "wrench.and.screwdriver",
                     caption: words.captionAdvanced),
            GearPage(id: .page(.releaseNotes), destination: FeatureSettingsDestination(.releaseNotes),
                     title: s.tabReleaseNotes, icon: "list.bullet.rectangle",
                     caption: words.captionWhatsNew),
            GearPage(id: .page(.about), destination: FeatureSettingsDestination(.about),
                     title: s.tabAbout, icon: "info.circle",
                     caption: words.captionAbout),
        ]
        return pages.filter { LuskoUpstreamPrompts.isSettingsPageShown($0.destination.page) }
    }

    static func sidebarItem(for item: LuskoNavItem) -> SettingsSidebarItem {
        let destination = LuskoNavRoute.destination(for: item)
        let id: SettingsSidebarItem.ID
        if let feature = LuskoNavRoute.sidebarFeature(for: item) {
            id = .feature(feature)
        } else {
            id = .page(destination.page)
        }
        return SettingsSidebarItem(id: id, destination: destination, title: item.title, icon: item.symbolName)
    }

    /// The Lusko pages the command bar and the sidebar search index, in place
    /// of the old single "Lusko" section: every registry page under its nav
    /// title, plus the Lusko settings page and Available. A page's summary
    /// finds it without being listed as a result of its own
    /// (`LuskoSearchTerms.attach`); its registry title is a row only where
    /// it differs from the nav title.
    static func searchSections() -> [(title: String, items: [SettingsDirectoryItem])] {
        var items = LuskoRegistry.settingsPages.map { page -> SettingsDirectoryItem in
            let item = LuskoNavCatalog.item(forID: page.descriptor.id)
            // Compared in English, so a translated name does not add the English one as a row of its own
            // (`LuskoSearchTerms.attach` makes it find the page instead).
            let english = item?.englishTitle ?? page.descriptor.title
            return SettingsDirectoryItem(page: .mixer(page.pageID),
                                         title: item?.title ?? LuskoLocale.featureTitle(page.descriptor),
                                         icon: page.descriptor.symbolName,
                                         keywords: page.descriptor.title == english ? [] : [page.descriptor.title])
        }
        items.append(SettingsDirectoryItem(page: .mixer(LuskoNavRoute.gearPageID),
                                           title: LuskoNavCategory.gear.title, icon: "gearshape",
                                           keywords: ["Lusko", "preferences", "permissions", "about"]))
        // AI Models and Never learn from these apps: found by their names in the app's language; `LuskoSearchTerms` adds what people type.
        items.append(SettingsDirectoryItem(page: .mixer(LuskoNavRoute.aiModelsPageID),
                                           title: LuskoAIModelsStrings.current.pageTitle, icon: "cpu"))
        items.append(SettingsDirectoryItem(page: .mixer(LuskoNavRoute.neverLearnPageID),
                                           title: LuskoNeverLearnStrings.current.pageTitle, icon: "hand.raised"))
        if let disk = LuskoNavCatalog.item(forID: "diskImageInstaller") {
            items.append(SettingsDirectoryItem(page: .mixer(LuskoNavRoute.itemPagePrefix + disk.id),
                                               title: disk.title, icon: disk.symbolName,
                                               keywords: ["dmg", "install"]))
        }
        return [("Lusko", items)]
    }
}
