// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-C's user-visible strings, in a file of ours.
//
// Same reason as `Lusko/LuskoStrings.swift` (plan §2.4): upstream's 13
// localisation files churn at ~14 commits per fortnight EACH, which makes them
// the worst place in the tree to put a line of ours. English only; their
// contract test runs over THEIR language list, so nothing here has to satisfy
// the thirteen-language rule.

import Foundation

enum LuskoWebStrings {
    static var featureTitle: String { LuskoToolWords.text("Web Portal") }
    static var featureSummary: String {
        LuskoToolWords.text("Websites one click away in the menu bar, each in its own panel with its own sign-in.")
    }

    // MARK: Settings page (WEB-PORTAL-REDESIGN §6)

    static var sitesSection: String { LuskoToolWords.text("Sites") }
    static var noSites: String { LuskoToolWords.text("No sites yet. Add one below.") }

    /// "YouTube is open." / nothing with no panel open. The count is not repeated: the heading beside it shows it.
    static func status(openNames: [String]) -> String? {
        guard !openNames.isEmpty else { return nil }
        let names = openNames.count == 1 ? openNames[0]
            : openNames.dropLast().joined(separator: ", ") + LuskoToolWords.text(" and ") + openNames[openNames.count - 1]
        return "\(names) " + (openNames.count == 1 ? LuskoToolWords.text("is open.") : LuskoToolWords.text("are open."))
    }

    static var openButton: String { LuskoToolWords.text("Open") }
    static var editButton: String { LuskoToolWords.text("Edit") }
    static var doneButton: String { LuskoToolWords.text("Done") }
    static var removeButton: String { LuskoToolWords.text("Remove site") }
    static var undoButton: String { LuskoToolWords.text("Undo") }
    static var savesNote: String { LuskoToolWords.text("Changes save as you make them.") }
    static func removed(_ name: String) -> String {
        String(format: LuskoToolWords.text("%@ removed. Its panel closed and its icon left the menu bar."), name)
    }

    /// "Loaded, 212 MB" while the site holds a web view. ("Loaded" rather than the spec's "Open", which is also the
    /// button beside it.)
    /// Nil unless the page actually arrived: a web view that failed, or is still loading, is held in memory but not loaded.
    static func loaded(state: LuskoWebLoadState, megabytes: Int?) -> String? {
        guard state == .ready else { return nil }
        return megabytes.map { String(format: LuskoToolWords.text("Loaded, %@ MB"), "\($0)") } ?? LuskoToolWords.text("Loaded")
    }

    static var placementOwn: String { LuskoToolWords.text("Menu bar icon") }
    static var placementMenu: String { LuskoToolWords.text("In Lusko menu") }
    static var placementOff: String { LuskoToolWords.text("Not in the menu bar") }

    static var cantLoadTag: String { LuskoToolWords.text("CAN'T LOAD") }

    // Field labels and choices
    static var nameLabel: String { LuskoToolWords.text("Name") }
    static var addressLabel: String { LuskoToolWords.text("Address") }
    static var iconLabel: String { LuskoToolWords.text("Icon") }
    static var menuBarLabel: String { LuskoToolWords.text("Menu bar") }
    static var closeLabel: String { LuskoToolWords.text("When closed") }
    static var linksLabel: String { LuskoToolWords.text("Other sites") }

    static var iconLogo: String { LuskoToolWords.text("Site's logo") }
    static var iconLetter: String { LuskoToolWords.text("Letter") }
    static var iconSymbol: String { LuskoToolWords.text("Config symbol") }
    static var iconNoLogoNote: String { LuskoToolWords.text("This site hasn't given Lusko a logo yet, so it shows a letter.") }

    static var menuBarOwn: String { LuskoToolWords.text("Own icon") }
    static var menuBarMenu: String { LuskoToolWords.text("In Lusko menu") }
    static var menuBarOff: String { LuskoToolWords.text("Off") }
    static var menuBarOffNote: String { LuskoToolWords.text("Open it with Open on this page.") }

    static var keepLoaded: String { LuskoToolWords.text("Keep loaded") }
    static var unloadLater: String { LuskoToolWords.text("Unload after 90 s") }
    static var unloadNow: String { LuskoToolWords.text("Unload right away") }
    static var keepWarmNote: String { LuskoToolWords.text("A loaded site keeps its own WebKit process, usually 80 to 250 MB, and opens instantly.") }

    static var linksBrowser: String { LuskoToolWords.text("Open in my browser") }
    static var linksPanel: String { LuskoToolWords.text("Open in its panel") }
    static var linksAsk: String { LuskoToolWords.text("Ask each time") }
    static var linksNote: String { LuskoToolWords.text("Sign-in pages always stay in the site's panel, so it keeps its own login.") }

    // The panel's size and Keep on top (solar.io, 2026-12-21)
    static var sizeLabel: String { LuskoToolWords.text("Size") }
    static func sizeName(_ size: LuskoWebPanelSize) -> String {
        switch size {
        case .compact: return LuskoToolWords.text("Compact")
        case .medium:  return LuskoToolWords.text("Medium")
        case .large:   return LuskoToolWords.text("Large")
        case .wide:    return LuskoToolWords.text("Wide")
        }
    }
    /// "1024 × 768", the same in every language.
    static func dimensions(_ size: LuskoWebPanelSize) -> String {
        "\(Int(size.size.width)) × \(Int(size.size.height))"
    }
    /// Under the Size choice: "420 × 640. On a smaller screen the panel shrinks to fit."
    static func sizeNote(_ size: LuskoWebPanelSize) -> String {
        dimensions(size) + ". " + LuskoToolWords.text("On a smaller screen the panel shrinks to fit.")
    }
    /// A row of the panel's Size menu: "Large (1024 × 768)".
    static func sizeMenuItem(_ size: LuskoWebPanelSize) -> String {
        "\(sizeName(size)) (\(dimensions(size)))"
    }
    static var pinLabel: String { LuskoToolWords.text("Pin") }
    static var keepOnTop: String { LuskoToolWords.text("Keep on top") }
    static var stopKeepingOnTop: String { LuskoToolWords.text("Stop keeping on top") }
    static var keepOnTopNote: String {
        LuskoToolWords.text("The panel stays above other windows and doesn't close when you click away. The pin on the panel does the same.")
    }

    static var addressInvalid: String { LuskoToolWords.text("Lusko opens web addresses only.") }

    static func configNote(_ options: [String]) -> String {
        String(format: LuskoToolWords.text("Also set in the config file: %@."), options.joined(separator: ", "))
    }
    static var showConfigFile: String { LuskoToolWords.text("Show config file") }

    // Add a site
    static var addTitle: String { LuskoToolWords.text("Add a site") }
    static var addAddressPlaceholder: String { LuskoToolWords.text("Address, like abc.com") }
    static var addNamePlaceholder: String { LuskoToolWords.text("Name (optional)") }
    static var addButton: String { LuskoToolWords.text("Add site") }
    static var addAnyway: String { LuskoToolWords.text("Add anyway") }
    static var addHelp: String { LuskoToolWords.text("It gets its own panel, its own saved sign-in and an icon in the menu bar.") }
    static func checking(_ host: String) -> String { String(format: LuskoToolWords.text("Checking %@…"), host) }
    static func added(_ name: String) -> String { String(format: LuskoToolWords.text("%@ added. Its icon is in the menu bar."), name) }
    static func unreachable(_ host: String) -> String {
        String(format: LuskoToolWords.text("%@ didn't answer. Check the address, or add it anyway."), host)
    }

    // Advanced
    static var advancedSection: String { LuskoToolWords.text("Advanced") }
    static var inspectorToggle: String { LuskoToolWords.text("Web Inspector") }
    static var inspectorNote: String { LuskoToolWords.text("Right-click a page and choose Inspect Element.") }
    static var sweepLabel: String { LuskoToolWords.text("Unused storage") }
    static var sweepNote: String { LuskoToolWords.text("Removes sign-ins left behind by sites you removed.") }
    static var sweepButton: String { LuskoToolWords.text("Clean up") }
    static var configFileLabel: String { LuskoToolWords.text("Config file") }
    static var configFileNote: String { LuskoToolWords.text("Every site is also saved in Lusko's config file, with a few rare options.") }

    // MARK: Panel states

    static func switchingTitle(_ environmentName: String) -> String {
        String(format: LuskoToolWords.text("Switching to %@…"), environmentName)
    }
    static var switchingDetail: String {
        LuskoToolWords.text("Building a fresh session for this environment. Nothing is shared between environments, which is the point.")
    }

    static var retryButton: String { LuskoToolWords.text("Retry") }
    static var copyDetailsButton: String { LuskoToolWords.text("Copy Details") }
    static var openInBrowserButton: String { LuskoToolWords.text("Open in Browser") }
    static var stayHereButton: String { LuskoToolWords.text("Stay Here") }

    static func blockedTitle(_ appName: String) -> String {
        String(format: LuskoToolWords.text("This link opens outside %@"), appName)
    }

    static func tlsStripText(_ host: String) -> String {
        String(format: LuskoToolWords.text("TLS verification is switched off for %@. Traffic to this site is not verified."), host)
    }

    static var noEnvironmentsTitle: String { LuskoToolWords.text("No address set") }
    static var noEnvironmentsDetail: String {
        LuskoToolWords.text("This site has no address to load. Add one in Settings › Web Portal, or with a \"url\" in Lusko's config file.")
    }

    static var browserWindowSection: String { LuskoToolWords.text("Open in a browser app window") }
    static var copyAddressButton: String { LuskoToolWords.text("Copy Address") }
    static var reloadIgnoringCacheButton: String { LuskoToolWords.text("Reload Ignoring Cache") }

    // MARK: Menu bar item and the panel's ⋯ menu

    static func menuOpen(_ name: String) -> String { String(format: LuskoToolWords.text("Open %@"), name) }
    static var menuReload: String { LuskoToolWords.text("Reload") }
    static var menuOpenInBrowser: String { LuskoToolWords.text("Open in Browser") }
    static var menuEnvironment: String { LuskoToolWords.text("Address") }
    static func editInSettings(_ name: String) -> String { String(format: LuskoToolWords.text("Edit %@ in Settings…"), name) }

    /// A site, for VoiceOver and the tooltip: "Notes, 3 unread".
    static func frameTile(_ name: String, unread: Int?) -> String {
        guard let unread else { return name }
        return String(format: LuskoToolWords.text("%@, %@ unread"), name, LuskoWebUnread.badge(unread))
    }
}
