// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The words around the tools in the Settings window: the sidebar, the Lusko
// settings page, every item page's header, Additional applications, the
// search's empty line and the Lusko cards on upstream pages. English and
// German (Astra kzdss); every other language gets the English.
//
// One field per string, so a language that misses one does not build.
// A field ending in `Format` takes the `%@` and `%d` its English does, in the
// same order; `LuskoLocaleTests` checks that for German. TEST-LINKED.

import Foundation

struct LuskoSettingsStrings {
    // Sidebar
    let searchPlaceholder: String
    let favorites: String
    let favoritesEmpty: String
    let addToFavorites: String
    let removeFromFavorites: String
    let addItemToFavoritesFormat: String
    let removeItemFromFavoritesFormat: String
    let moveUp: String
    let moveDown: String
    let off: String
    let categoryCountFormat: String
    let expanded: String
    let collapsed: String
    let itemAppFormat: String

    // The Lusko settings page
    let gearCaption: String
    let gearGroup: String
    let captionGeneral: String
    let captionMenuBar: String
    let captionShortcuts: String
    let captionAIModels: String
    let captionNeverLearn: String
    let captionConfig: String
    let captionAdvanced: String
    let captionWhatsNew: String
    let captionAbout: String

    // An item page's header
    let tagApp: String
    let tagBeta: String
    let install: String
    let open: String
    let start: String
    let openItemFormat: String
    let itemOnFormat: String
    let itemOptionsFormat: String
    let tabs: String
    let extensions: String
    let uninstallItemMenuFormat: String
    let uninstallConfirmFormat: String
    let uninstall: String
    let cancel: String
    let uninstallMessage: String
    let noPermissions: String
    let needsFormat: String
    let statusUnavailable: String
    let statusMonitor: String
    let statusOnFormat: String
    let statusOffBelow: String
    let statusOffSwitch: String
    let statusReady: String
    let opensWindow: String
    let startsOnScreen: String
    let settingsBelow: String
    let monitorSummary: String
    let nothingElseFormat: String
    let howItWorks: String
    let showInMenuBar: String
    let ownIcon: String
    let inLuskoMenu: String
    let notInThisBuild: String

    // Additional applications
    let toAddOne: String
    let toAddFormat: String
    let bundlesTitle: String
    let bundlesCaption: String
    let categoriesTitle: String
    let categoriesCaption: String
    let everythingInstalled: String
    let parentTabsFormat: String
    let parentExtensionsFormat: String
    let allInstalled: String
    let done: String
    let addsFormat: String
    let uninstallsOthersFormat: String
    let addsListFormat: String
    let addCountFormat: String
    let addFromBundleFormat: String
    let notAvailableOnMac: String
    let notOnThisMac: String
    let installItemFormat: String
    let addedToSidebarFormat: String
    let addedToFormat: String
    let addedWord: String
    let undo: String
    let uninstallAgainFormat: String
    let showWithSettingsFormat: String
    let addedFormat: String

    // Search
    let noResultsFormat: String
    let clearSearch: String
    let browseAll: String
    let browseAllHelp: String

    // Lusko cards on upstream pages
    let reportTitle: String
    let reportCaption: String
    let reportButton: String
    let menuBarAppsHeading: String
    let launchersHeading: String

    // Appearance card on the General page
    let themeLightTitle: String
    let themeDarkTitle: String
    let themeInUse: String
    let themeCaption: String

    // About
    let sourceCode: String
    let disclaimer: String
    let close: String

    static func `for`(_ language: AppLanguage) -> LuskoSettingsStrings {
        language == .de ? .de : .en
    }

    static var current: LuskoSettingsStrings { .for(LuskoLocale.language) }

    static let en = LuskoSettingsStrings(
        searchPlaceholder: "Search Lusko",
        favorites: "Favorites",
        favoritesEmpty: "Star an item to keep it here.",
        addToFavorites: "Add to Favorites",
        removeFromFavorites: "Remove from Favorites",
        addItemToFavoritesFormat: "Add %@ to Favorites",
        removeItemFromFavoritesFormat: "Remove %@ from Favorites",
        moveUp: "Move Up",
        moveDown: "Move Down",
        off: "Off",
        categoryCountFormat: "%@, %d items",
        expanded: "Expanded",
        collapsed: "Collapsed",
        itemAppFormat: "%@, app",
        gearCaption: "How Lusko itself behaves. The tools have their own pages in the sidebar.",
        gearGroup: "Lusko",
        captionGeneral: "Start at login, language, appearance.",
        captionMenuBar: "The Lusko icon and what its menu shows.",
        captionShortcuts: "Keyboard shortcuts for every tool.",
        captionAIModels: "Which model each tool uses, on this Mac or in the cloud.",
        captionNeverLearn: "Password managers, and any app you add.",
        captionConfig: "The config file, web apps and menu bar items it sets up.",
        captionAdvanced: "Backups, resets and diagnostics.",
        captionWhatsNew: "What changed in each build.",
        captionAbout: "Version and updates.",
        tagApp: "App",
        tagBeta: "Beta",
        install: "Install",
        open: "Open",
        start: "Start",
        openItemFormat: "Open %@",
        itemOnFormat: "%@ on",
        itemOptionsFormat: "%@ options",
        tabs: "Tabs",
        extensions: "Extensions",
        uninstallItemMenuFormat: "Uninstall %@…",
        uninstallConfirmFormat: "Uninstall %@?",
        uninstall: "Uninstall",
        cancel: "Cancel",
        uninstallMessage: "It stops running and leaves the sidebar. Nothing is deleted: its settings, its star and its "
            + "menu bar place come back when you install it again from Additional applications.",
        noPermissions: "No permissions",
        needsFormat: "Needs %@",
        statusUnavailable: "Not available in this build.",
        statusMonitor: "On. Live readouts stay in the menu bar; the full monitor opens in its own window.",
        statusOnFormat: "On. %@.",
        statusOffBelow: "Off. Nothing runs until you turn on a setting below.",
        statusOffSwitch: "Off. Nothing runs until you switch it on.",
        statusReady: "Ready. It runs only when you use it.",
        opensWindow: "Opens in its own window. Double-click it in the sidebar to open it.",
        startsOnScreen: "Starts on screen, with no window of its own. Press Start, or double-click it in the sidebar.",
        settingsBelow: "Its settings are below.",
        monitorSummary: "CPU, memory, disk, network, battery and processes, live. The readouts stay in the menu bar.",
        nothingElseFormat: "Nothing else to set up for %@.",
        howItWorks: "How it works",
        showInMenuBar: "Show in menu bar",
        ownIcon: "Own icon",
        inLuskoMenu: "In Lusko menu",
        notInThisBuild: "Not available in this build",
        toAddOne: "1 thing you can add",
        toAddFormat: "%d things you can add",
        bundlesTitle: "Start with a bundle",
        bundlesCaption: "several tools in one click",
        categoriesTitle: "Everything else, by category",
        categoriesCaption: "the + adds it to that category in the sidebar",
        everythingInstalled: "Everything is installed.",
        parentTabsFormat: "%@ tabs",
        parentExtensionsFormat: "%@ extensions",
        allInstalled: "All installed",
        done: "Done",
        addsFormat: "Adds %d",
        uninstallsOthersFormat: "Uninstalls %d others",
        addsListFormat: "Adds %d: %@",
        addCountFormat: "Add %d",
        addFromBundleFormat: "Add %d from %@",
        notAvailableOnMac: "Not available on this Mac",
        notOnThisMac: "Not on this Mac",
        installItemFormat: "Install %@",
        addedToSidebarFormat: "Added to %@ in the sidebar",
        addedToFormat: "Added to %@",
        addedWord: "Added",
        undo: "Undo",
        uninstallAgainFormat: "Uninstall %@ again",
        showWithSettingsFormat: "Show %@ and its settings",
        addedFormat: "%@ added",
        noResultsFormat: "Nothing matches \u{201C}%@\u{201D}.",
        clearSearch: "Clear search",
        browseAll: "Browse all",
        browseAllHelp: "Clear the search and open every category in the sidebar",
        reportTitle: "Report a problem or idea",
        reportCaption: "Send a bug report or a feature idea, with a screenshot of the Lusko window, straight to the "
            + "Lusko maintainer.",
        reportButton: "Report…",
        menuBarAppsHeading: "Apps in the Menu Bar",
        launchersHeading: "Launchers in the Menu Bar",
        themeLightTitle: LuskoStrings.themeLightTitle,
        themeDarkTitle: LuskoStrings.themeDarkTitle,
        themeInUse: LuskoStrings.themeInUse,
        themeCaption: LuskoStrings.themeCaption,
        sourceCode: "Source code",
        disclaimer: "Disclaimer",
        close: "Close")

    /// Informal "du", as upstream's German speaks. Ellipses after a space, as macOS's German menus write them.
    static let de = LuskoSettingsStrings(
        searchPlaceholder: "Lusko durchsuchen",
        favorites: "Favoriten",
        favoritesEmpty: "Mit dem Stern hier anheften.",
        addToFavorites: "Zu Favoriten hinzufügen",
        removeFromFavorites: "Aus Favoriten entfernen",
        addItemToFavoritesFormat: "%@ zu Favoriten hinzufügen",
        removeItemFromFavoritesFormat: "%@ aus Favoriten entfernen",
        moveUp: "Nach oben",
        moveDown: "Nach unten",
        off: "Aus",
        categoryCountFormat: "%@, %d Einträge",
        expanded: "Aufgeklappt",
        collapsed: "Zugeklappt",
        itemAppFormat: "%@, App",
        gearCaption: "Wie sich Lusko selbst verhält. Die Werkzeuge haben eigene Seiten in der Seitenleiste.",
        gearGroup: "Lusko",
        captionGeneral: "Start bei der Anmeldung, Sprache, Erscheinungsbild.",
        captionMenuBar: "Das Lusko-Symbol und was sein Menü zeigt.",
        captionShortcuts: "Tastaturkurzbefehle für jedes Werkzeug.",
        captionAIModels: "Das Modell jedes Werkzeugs: auf dem Mac oder in der Cloud.",
        captionNeverLearn: "Passwortmanager und jede App, die du hinzufügst.",
        captionConfig: "Die Konfigurationsdatei und die Web-Apps und Menüleistenobjekte, die sie einrichtet.",
        captionAdvanced: "Backups, Zurücksetzen und Diagnose.",
        captionWhatsNew: "Was sich in jedem Build geändert hat.",
        captionAbout: "Version und Updates.",
        tagApp: "App",
        tagBeta: "Beta",
        install: "Installieren",
        open: "Öffnen",
        start: "Starten",
        openItemFormat: "%@ öffnen",
        itemOnFormat: "%@ ein",
        itemOptionsFormat: "Optionen für %@",
        tabs: "Tabs",
        extensions: "Erweiterungen",
        uninstallItemMenuFormat: "%@ deinstallieren …",
        uninstallConfirmFormat: "%@ deinstallieren?",
        uninstall: "Deinstallieren",
        cancel: "Abbrechen",
        uninstallMessage: "Es wird beendet und verschwindet aus der Seitenleiste. Nichts wird gelöscht: Einstellungen, "
            + "Stern und Platz in der Menüleiste kommen zurück, wenn du es unter „Weitere Apps“ wieder installierst.",
        noPermissions: "Keine Berechtigungen",
        needsFormat: "Braucht %@",
        statusUnavailable: "In diesem Build nicht verfügbar.",
        statusMonitor: "Ein. Live-Werte bleiben in der Menüleiste; der ganze Monitor öffnet sich in einem eigenen Fenster.",
        statusOnFormat: "Ein. %@.",
        statusOffBelow: "Aus. Nichts läuft, bis du unten eine Einstellung einschaltest.",
        statusOffSwitch: "Aus. Nichts läuft, bis du es einschaltest.",
        statusReady: "Bereit. Es läuft nur, wenn du es benutzt.",
        opensWindow: "Öffnet sich in einem eigenen Fenster. Doppelklicke es in der Seitenleiste, um es zu öffnen.",
        startsOnScreen: "Startet direkt auf dem Bildschirm, ohne eigenes Fenster. Drücke „Starten“ oder doppelklicke es "
            + "in der Seitenleiste.",
        settingsBelow: "Die Einstellungen stehen unten.",
        monitorSummary: "CPU, Speicher, Festplatte, Netzwerk, Batterie und Prozesse, live. Die Werte bleiben in der "
            + "Menüleiste.",
        nothingElseFormat: "Für %@ gibt es nichts weiter einzurichten.",
        howItWorks: "So funktioniert es",
        showInMenuBar: "In der Menüleiste",
        ownIcon: "Eigenes Symbol",
        inLuskoMenu: "Im Lusko-Menü",
        notInThisBuild: "In diesem Build nicht verfügbar",
        toAddOne: "Noch 1 zum Hinzufügen",
        toAddFormat: "Noch %d zum Hinzufügen",
        bundlesTitle: "Mit einem Paket beginnen",
        bundlesCaption: "mehrere Werkzeuge mit einem Klick",
        categoriesTitle: "Alles Weitere, nach Kategorie",
        categoriesCaption: "das + fügt es dieser Kategorie in der Seitenleiste hinzu",
        everythingInstalled: "Alles ist installiert.",
        parentTabsFormat: "Tabs von %@",
        parentExtensionsFormat: "Erweiterungen von %@",
        allInstalled: "Alles installiert",
        done: "Fertig",
        addsFormat: "Fügt %d hinzu",
        uninstallsOthersFormat: "Deinstalliert %d andere",
        addsListFormat: "Fügt %d hinzu: %@",
        addCountFormat: "%d hinzufügen",
        addFromBundleFormat: "%d aus %@ hinzufügen",
        notAvailableOnMac: "Auf diesem Mac nicht verfügbar",
        notOnThisMac: "Nicht auf diesem Mac",
        installItemFormat: "%@ installieren",
        addedToSidebarFormat: "Zu %@ in der Seitenleiste hinzugefügt",
        addedToFormat: "Zu %@ hinzugefügt",
        addedWord: "Hinzugefügt",
        undo: "Widerrufen",
        uninstallAgainFormat: "%@ wieder deinstallieren",
        showWithSettingsFormat: "%@ und seine Einstellungen zeigen",
        addedFormat: "%@ hinzugefügt",
        noResultsFormat: "Nichts passt zu „%@“.",
        clearSearch: "Suche löschen",
        browseAll: "Alle anzeigen",
        browseAllHelp: "Die Suche löschen und jede Kategorie in der Seitenleiste aufklappen",
        reportTitle: "Problem oder Idee melden",
        reportCaption: "Schick einen Fehlerbericht oder eine Idee, mit einem Bildschirmfoto des Lusko-Fensters, direkt "
            + "an den Entwickler von Lusko.",
        reportButton: "Melden …",
        menuBarAppsHeading: "Apps in der Menüleiste",
        launchersHeading: "Starter in der Menüleiste",
        themeLightTitle: "Helles Design",
        themeDarkTitle: "Dunkles Design",
        themeInUse: "Aktiv",
        themeCaption: "Lusko zeigt das helle Design, solange es hell ist, und das dunkle, solange es dunkel ist. "
            + "Die Befehlsleiste kann auf ihrer eigenen Seite unabhängig hell oder dunkel sein.",
        sourceCode: "Quellcode",
        disclaimer: "Hinweise zur Nutzung",
        close: "Schließen")

    func format(_ format: String, _ arguments: CVarArg...) -> String {
        String(format: format, arguments: arguments)
    }
}
