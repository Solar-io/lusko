// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Lusko's German (Astra kzdss: choosing Deutsch left the first run's notice,
// the menu and the Settings chrome in English). Drives the shipped tables and
// the same lookups the views call; expected words are written out by hand.

import Foundation

enum LuskoLocaleTests {
    static func run(_ suite: TestSuite) {
        chromeTables(suite)
        names(suite)
        notice(suite)
        lookups(suite)
        liveSwitch(suite)
        agentsAndPointerSearch(suite)
        germanSearch(suite)
        toolPages(suite)
        germanPages(suite)
        flashLog(suite)
        backupAndTools(suite)
        renamerWindow(suite)
        windowLines(suite)
        assembledWords(suite)
        bareViewWords(suite)
    }

    // MARK: The tool pages' words

    /// The English each tool page shows, written out here. A word that is not in `LuskoToolWords.german` shows English
    /// in German, and this fails on it. A view literal that no one adds to this list is not checked.
    private static let toolPageWords: [(page: String, words: [String])] = [
        ("Filer first run", ["Choose who reads your files", "Choose a folder to try", "Choose an empty place for the result",
                             "Continue without AI", "Skip Setup", "Start Over", "Back", "Open Workbench", "Continue", "Empty",
                             "Folder to read", "Drop a folder here, or choose another", "Counting…", "First Run"]),
        ("Filer settings", ["AI", "Use AI", "Open Filer", "Library", "Setting up", "Set Up Again", "Notifications", "Reading",
                            "Note sync", "Sync server", "Sign Out", "Sign in with GitHub", "Check Connection", "Save Prompt",
                            "Use the Original", "Save Words", "More", "Default folder", "Model: none chosen", "Light", "Deep", "Full", "Speech, minutes", "1 to 8.",
                            "Change model", "Add a model"]),
        ("Flash window", ["Write image", "Back up", "Restore", "Copy", "Image", "Drive", "Write", "Choose image…", "Choose a drive",
                          "Refresh", "Flash!", "Cancel", "Erase this drive?", "Erase and write", "Validate after writing",
                          "Skip validation", "Flash another", "Start over", "Will be erased", "Validated", "Written"]),
        ("Flash Disks page", ["Image tools", "Disks", "Not mounted", "Shrink an .img", "Expand an .img", "Close", "Choose…",
                              "Show in Finder", "Shrink", "Expand", "Save as"]),
        ("Flash options", ["Options", "Trim unused space in ext partitions", "Decompress the image first",
                           "Desktop notification when finished", "Allow unencrypted downloads", "Keep the unshrunk image"]),
        ("Web Portal settings", ["Sites", "Add a site", "Advanced", "Open", "Edit", "Done", "Remove site", "Undo", "Add site",
                                 "Web Inspector", "Clean up", "Retry", "Copy Details", "Stay Here", "Menu bar icon",
                                 "In Lusko menu", "Not in the menu bar", "Keep loaded", "Show config file",
                                 "Size", "Compact", "Medium", "Large", "Wide", "On a smaller screen the panel shrinks to fit.",
                                 "Pin", "Keep on top",
                                 "The panel stays above other windows and doesn't close when you click away. The pin on the panel does the same."]),
        ("Web Portal panel", ["Size", "Compact", "Medium", "Large", "Wide", "Keep on top", "Stop keeping on top"]),
        ("AI Models on-device cards", ["Download", "Not downloaded", "Downloaded", "Resume", "Remove", "Cancel", "Default",
                                       "Partly downloaded (%d%%)", "The model file is damaged. Remove it and download again."]),
        ("What\u{2019}s New", ["What’s new in Lusko", "What’s New", "New features", "Bug fixes", "INSTALLED", "Done", "See all releases",
                                "Show what’s new after updating",
                                "Opens once, the first time a new build starts, and covers every build since the last one you saw.",
                                "No Lusko releases are listed yet.", "Vorssaint’s notes",
                                "Lusko is built on Vorssaint %@, which keeps its own release notes.", "You are running %@."]),
        ("Flash log sheet", ["Nothing logged yet", "1 line", "%d lines", "Copy", "Save…", "Clear",
                             "Passwords and secret parts of addresses are removed before a line is kept. Also saved to %@.",
                             "Each write, backup, restore and image tool adds its steps here."]),
        ("Scratchpad settings", ["Where it opens", "Window", "Left edge", "Right edge",
                                 "Opens in the Dynamic Island. Double-click it in the sidebar.",
                                 "Opens at the left edge. Double-click it in the sidebar to open it.",
                                 "Opens at the right edge. Double-click it in the sidebar to open it.",
                                 "The pad stays hidden at the side of the screen. The shortcut below slides it out and puts it away.",
                                 "Pointer at the screen edge", "With Command held", "On its own, after a pause", "Off",
                                 "Hold Command and push the pointer against the left edge of the screen. Do it again to put the pad away.",
                                 "Hold Command and push the pointer against the right edge of the screen. Do it again to put the pad away.",
                                 "Rest the pointer against the edge for a moment. With Command held the pad opens at once.",
                                 "Only the shortcut, the menu and the Open button bring the pad out.",
                                 "Width", "You can also drag the inner edge of the pad."]),
        ("Docked scratchpad", ["Hide"]),
        ("Scratchpad place icon", ["Dock at the side of the screen", "Undock or change sides",
                                   "At an edge, %@ slides the pad out and puts it away."]),
    ]

    private static func toolPages(_ suite: TestSuite) {
        let all = toolPageWords.flatMap(\.words)
        let missing = toolPageWords.flatMap { page in page.words.filter { LuskoToolWords.german[$0] == nil }.map { "\(page.page): \($0)" } }
        suite.expect(missing.isEmpty, "tool pages: every word they show has a German (missing \(missing))")
        let untranslated = all.filter { LuskoToolWords.text($0, language: .de) == $0 }
        suite.expect(untranslated.isEmpty, "tool pages: each word reads German in German (still English: \(untranslated))")
        let mismatched = LuskoToolWords.german.filter { specifiers($0.key) != specifiers($0.value) }.map(\.key).sorted()
        suite.expect(mismatched.isEmpty, "tool pages: each German format takes the English arguments (\(mismatched))")
        let empty = LuskoToolWords.german.filter { $0.value.isEmpty }.map(\.key).sorted()
        suite.expect(empty.isEmpty, "tool pages: no German word is empty (\(empty))")

        suite.expect(LuskoToolWords.text("Use AI", language: .de) == "KI verwenden"
                        && LuskoToolWords.text("Options", language: .de) == "Optionen"
                        && LuskoToolWords.text("Sites", language: .de) == "Websites"
                        && LuskoToolWords.text("Add a site", language: .de) == "Website hinzufügen"
                        && LuskoToolWords.text("Advanced", language: .de) == "Erweitert"
                        && LuskoToolWords.text("Download", language: .de) == "Herunterladen"
                        && LuskoToolWords.text("Not downloaded", language: .de) == "Nicht heruntergeladen",
                     "tool pages: the words Astra saw in English read German")
        suite.expect(LuskoToolWords.text("Use AI", language: .enUS) == "Use AI"
                        && LuskoToolWords.text("Use AI", language: .fr) == "Use AI"
                        && LuskoToolWords.text("A word not in the table", language: .de) == "A word not in the table",
                     "tool pages: English stays English, and a word the table lacks stays English")

        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .de
        suite.expect(FilerFirstRunStep.provider.title == "Wähle, wer deine Dateien liest"
                        && FilerFirstRunStep.provider.counter == "Schritt 1 von 3"
                        && LuskoFlashStrings.confirmTitle == "Dieses Laufwerk löschen?"
                        && LuskoWebStrings.sitesSection == "Websites"
                        && LuskoAIModelLine.addButton == "Modell hinzufügen",
                     "switch: Filer's first run, Flash's confirm sheet, Web Portal and the model line are German")
        L10n.shared.language = .enUS
        suite.expect(FilerFirstRunStep.provider.title == "Choose who reads your files"
                        && FilerFirstRunStep.provider.counter == "Step 1 of 3"
                        && LuskoFlashStrings.confirmTitle == "Erase this drive?"
                        && LuskoWebStrings.sitesSection == "Sites",
                     "switch: back in English, the tool pages are English again")
    }

    // MARK: The two chrome tables

    /// `%@` and `%d` in order, so a German format takes the arguments its English is given.
    private static func specifiers(_ text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:l?d|@)")
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func fields<T>(_ value: T) -> [(String, String)] {
        Mirror(reflecting: value).children.compactMap { child in
            guard let label = child.label, let text = child.value as? String else { return nil }
            return (label, text)
        }
    }

    private static func check<T>(_ name: String, en: T, de: T, sameInBoth: Set<String>, emptyInGerman: Set<String>, atLeast: Int = 41,
                                 _ suite: TestSuite) {
        let english = fields(en), german = fields(de)
        let fieldCount = Mirror(reflecting: en).children.count
        suite.expect(english.count == fieldCount && german.count == fieldCount && fieldCount >= atLeast,
                     "\(name): every field is a string (\(english.count) of \(fieldCount))")
        let empty = german.filter { $0.1.isEmpty }.map(\.0)
        suite.expect(Set(empty) == emptyInGerman, "\(name): German fills every string (empty: \(empty))")
        let mismatched = zip(english, german).filter { specifiers($0.1) != specifiers($1.1) }.map(\.0.0)
        suite.expect(mismatched.isEmpty, "\(name): each German format takes the English arguments (\(mismatched))")
        let same = zip(english, german).filter { $0.1 == $1.1 }.map(\.0.0)
        suite.expect(Set(same) == sameInBoth, "\(name): only names and brand words read the same (got \(same.sorted()))")
    }

    private static func chromeTables(_ suite: TestSuite) {
        check("settings words", en: LuskoSettingsStrings.en, de: LuskoSettingsStrings.de,
              sameInBoth: ["tagApp", "tagBeta", "gearGroup", "tabs"], emptyInGerman: [], suite)
        check("AI Models words", en: LuskoAIModelsStrings.en, de: LuskoAIModelsStrings.de,
              sameInBoth: [], emptyInGerman: [], suite)
        check("never learn words", en: LuskoNeverLearnStrings.en, de: LuskoNeverLearnStrings.de,
              sameInBoth: [], emptyInGerman: [], atLeast: 26, suite)
        check("menu words", en: LuskoMenuStrings.en, de: LuskoMenuStrings.de,
              sameInBoth: ["tabCPU", "tabGPU", "offline"], emptyInGerman: ["mainsUnit"], suite)
        suite.expect(LuskoSettingsStrings.for(.de).searchPlaceholder == "Lusko durchsuchen"
                        && LuskoSettingsStrings.for(.enUS).searchPlaceholder == "Search Lusko"
                        && LuskoSettingsStrings.for(.fr).searchPlaceholder == "Search Lusko",
                     "l10n: German has its own words, a language without them gets the English")
        suite.expect(LuskoMenuStrings.for(.de).title(of: .memory) == "Speicher"
                        && LuskoMenuStrings.for(.enUS).title(of: .memory) == "Memory",
                     "l10n: the monitor cards name their tab in the language")
    }

    // MARK: Item and feature names

    private static func names(_ suite: TestSuite) {
        let catalogIDs = Set(LuskoNavCatalog.all.map(\.id))
        let registryIDs = Set(LuskoRegistry.all.map { $0.descriptor.id })

        let missing = LuskoNavCatalog.all.filter { LuskoGerman.itemTitles[$0.id] == nil }.map(\.id)
        suite.expect(missing.isEmpty, "names: every sidebar item has a German name (missing \(missing))")
        let stale = LuskoNavCatalog.all.compactMap { item -> String? in
            guard let entry = LuskoGerman.itemTitles[item.id], entry.en != item.englishTitle else { return nil }
            return "\(item.id): table says \(entry.en), catalog says \(item.englishTitle)"
        }
        suite.expect(stale.isEmpty, "names: each German name translates the catalog's current English (\(stale))")
        let unknown = Set(LuskoGerman.itemTitles.keys).subtracting(catalogIDs).subtracting(registryIDs)
        suite.expect(unknown.isEmpty, "names: the table names only real items and features (\(unknown.sorted()))")

        let noTitle = registryIDs.filter { LuskoGerman.itemTitles[$0] == nil }
        let noSummary = registryIDs.filter { LuskoGerman.featureSummaries[$0] == nil }
        suite.expect(noTitle.isEmpty && noSummary.isEmpty,
                     "names: every Lusko feature has a German name and description (\(noTitle.sorted()), \(noSummary.sorted()))")
        let extraSummaries = Set(LuskoGerman.featureSummaries.keys).subtracting(registryIDs)
        suite.expect(extraSummaries.isEmpty, "names: no description for a feature that is gone (\(extraSummaries.sorted()))")
        let staleProcesses = LuskoGerman.itemTitles["processes"]?.en == LuskoRegistry.descriptor(forID: "processes")?.title
        suite.expect(staleProcesses, "names: Processes, a feature but not an item, translates its current English")

        let untranslated = LuskoNavCategory.allCases.filter { LuskoGerman.categoryTitles[$0] == nil }
        suite.expect(untranslated.isEmpty, "names: every category has a German name (\(untranslated))")
        let sameCategories = LuskoNavCategory.allCases.filter { LuskoGerman.categoryTitles[$0] == $0.englishTitle }
        suite.expect(sameCategories == [.system], "names: only System reads the same (got \(sameCategories))")
    }

    // MARK: The first run's notice

    private static func notice(_ suite: TestSuite) {
        let english = LuskoLocale.disclaimerBlocks(.enUS), german = LuskoLocale.disclaimerBlocks(.de)
        suite.expect(english == LuskoDisclaimer.blocks && LuskoLocale.disclaimerTitle(.enUS) == LuskoDisclaimer.title,
                     "notice: English is the published text (docs/DISCLAIMER.md)")
        suite.expect(german.count == english.count, "notice: German has a paragraph for every English one")
        suite.expect(zip(english, german).allSatisfy { $0.hasPrefix("- ") == $1.hasPrefix("- ") },
                     "notice: bullets sit where the English has them")
        suite.expect(zip(english, german).allSatisfy { $0.hasPrefix("**") == $1.hasPrefix("**") }
                        && german.allSatisfy { $0.components(separatedBy: "**").count % 2 == 1 },
                     "notice: the bold lead-ins match and every bold run closes")
        suite.expect(LuskoLocale.disclaimerTitle(.de) == "Hinweise zur Nutzung von Lusko"
                        && german.allSatisfy { !english.contains($0) },
                     "notice: every German paragraph is translated")
        suite.expect(german.contains { $0.contains(LuskoSettingsStrings.de.reportTitle) },
                     "notice: it names the report card by its German name")
        suite.expect(!german.contains { $0.contains("keinen eigenen Server") }
                        && german.contains { $0.contains("Problemberichte") && $0.contains("Lusko-Dienst") },
                     "notice: German says what reaches a Lusko service, not that there is no server")
        suite.expect(LuskoLocale.disclaimerBlocks(.ja) == english, "notice: a language without its own reads the English")
    }

    // MARK: Lookups

    private static func lookups(_ suite: TestSuite) {
        suite.expect(LuskoLocale.itemTitle(id: "otp", english: "One-time codes", language: .de) == "Einmalcodes"
                        && LuskoLocale.itemTitle(id: "otp", english: "One-time codes", language: .enUS) == "One-time codes"
                        && LuskoLocale.itemTitle(id: "otp", english: "One-time codes", language: .fr) == "One-time codes",
                     "lookups: an item's name follows the language")
        suite.expect(LuskoLocale.itemTitle(id: "notAThing", english: "Not a thing", language: .de) == "Not a thing",
                     "lookups: a name the table lacks stays English")
        // The shape of `LuskoRegistry.unclaimedDescriptor`, built here so no lookup is recorded.
        let unclaimed = LuskoFeatureDescriptor(id: "zzUnclaimed", group: .tools,
                                               symbolName: LuskoRegistry.unclaimedSymbolName,
                                               title: "\(LuskoRegistry.unclaimedMarker): zzUnclaimed",
                                               summary: "\(LuskoRegistry.unclaimedMarker): lost arm",
                                               availableByDefault: false)
        suite.expect(LuskoLocale.featureTitle(unclaimed, language: .de).contains(LuskoRegistry.unclaimedMarker)
                        && LuskoLocale.featureSummary(unclaimed, language: .de).contains(LuskoRegistry.unclaimedMarker),
                     "lookups: the loud placeholder for a lost upstream arm stays loud in German")
        if let otp = LuskoRegistry.descriptor(forID: "otp") {
            suite.expect(LuskoLocale.featureSummary(otp, language: .de).hasPrefix("Hält deine Codes")
                            && LuskoLocale.featureSummary(otp, language: .enUS) == otp.summary,
                         "lookups: a feature's description follows the language")
        } else {
            suite.expect(false, "lookups: One-time codes is a Lusko feature")
        }
        suite.expect(LuskoLocale.list(["A", "B", "C"], language: .de) == "A, B und C"
                        && LuskoLocale.list(["A", "B"], language: .enUS) == "A and B"
                        && LuskoLocale.list(["A", "B"], language: .fr) == "A and B",
                     "lookups: a list joins in the sentence's language (got \(LuskoLocale.list(["A", "B", "C"], language: .de)))")
        suite.expect(LuskoAppLaunch.openingSentence(.window, language: .de).hasPrefix("Öffnet sich in einem eigenen Fenster")
                        && LuskoAppLaunch.openingSentence(nil, language: .enUS) == "Its settings are below.",
                     "lookups: an app page's status sentence follows the language")
    }

    // MARK: Switching the app's language

    /// What the views read without passing a language: catalog names, category names, the monitor's cards,
    /// the search's empty line. Set to German and back, as the language picker does.
    private static func liveSwitch(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }

        L10n.shared.language = .de
        let keepAwake = LuskoNavCatalog.item(forID: "keepAwake")
        suite.expect(keepAwake?.title == "Wachhalten" && keepAwake?.englishTitle == "Keep awake",
                     "switch: in German the sidebar says Wachhalten (got \(keepAwake?.title ?? "nil"))")
        suite.expect(LuskoNavCategory.files.title == "Dateien" && LuskoNavCategory.gear.title == "Lusko-Einstellungen",
                     "switch: categories and the gear page are German")
        suite.expect(LuskoMonitorTab.network.title == "Netzwerk"
                        && LuskoMonitorFormat.battery(percent: nil, hasBattery: false)?.value == "Netzteil",
                     "switch: the menu's monitor cards are German")
        suite.expect(LuskoSearchTerms.clearSearch == "Suche löschen"
                        && LuskoSearchTerms.noResults(for: "zzqx") == "Nichts passt zu \u{201E}zzqx\u{201C}.",
                     "switch: the search's empty line is German")
        suite.expect(LuskoReportStrings.settingsTitle == "Problem oder Idee melden"
                        && LuskoMenuBarAppsStrings.appsHeading == "Apps in der Menüleiste",
                     "switch: Lusko's cards on General and Monitor are German")

        L10n.shared.language = .enUS
        suite.expect(LuskoNavCatalog.item(forID: "keepAwake")?.title == "Keep awake"
                        && LuskoNavCategory.files.title == "Files"
                        && LuskoMonitorTab.network.title == "Network"
                        && LuskoMonitorFormat.battery(percent: nil, hasBattery: false).map { "\($0.value) \($0.unit)" } == "AC power"
                        && LuskoReportStrings.settingsTitle == "Report a problem or idea",
                     "switch: back in English, every one of them is English again")
    }

    // MARK: AI Agents' Add button and "pointer"

    private static func agentsAndPointerSearch(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .enUS
        let items = LuskoSearchTerms.attach([
            SettingsSearchItem(id: .page(.features), destination: FeatureSettingsDestination(.features),
                               title: "Additional applications", icon: "square.grid.2x2"),
            SettingsSearchItem(id: .page(.notch), destination: FeatureSettingsDestination(.notch),
                               title: "Dynamic Island", icon: "capsule",
                               keywords: ["AI Agents", "Codex"], keywordFeatures: [.notchAgents, .notchAgents]),
            SettingsSearchItem(id: .page(.mouse), destination: FeatureSettingsDestination(.mouse),
                               title: "Mouse", icon: "computermouse"),
            SettingsSearchItem(id: .feature(.notchAgents), destination: AppFeature.notchAgents.settingsDestination,
                               title: "AI Agents", icon: "sparkles", feature: .notchAgents),
            SettingsSearchItem(id: .feature(.mouseAcceleration),
                               destination: AppFeature.mouseAcceleration.settingsDestination,
                               title: "Mouse acceleration", icon: "computermouse", feature: .mouseAcceleration),
        ])
        for query in ["AI Agents", "codex"] {
            let groups = SettingsSearchSupport.groupedMatchingItems(query: query, items: items,
                                                                    isAvailable: { _ in true },
                                                                    hubListsOnlyUninstalled: true,
                                                                    agentsShow: { false })
            let rows = groups.flatMap { ($0.parentMatches ? [$0.parentSuggestion] : []) + $0.suggestions }
            suite.expect(rows.map(\.title) == ["AI Agents"], "agents: \(query) is one result (got \(rows.map(\.title)))")
            let routed = rows.first.map {
                SettingsSearchSupport.route(for: $0, isAvailable: { _ in true }, agentsShow: { false })
            }
            suite.expect(routed?.destination.page == .features && routed?.targetFeature == .notchAgents,
                         "agents: \(query) lands on the Add button")
        }
        let shown = SettingsSearchSupport.route(for: items[3], isAvailable: { _ in true }, agentsShow: { true })
        suite.expect(shown.destination.page == .notch && shown.targetFeature == .notchAgents,
                     "agents: once showing, the result opens the Dynamic Island")
        let router = SettingsRouter()
        router.request(AppFeature.notch.settingsDestination)
        suite.expect(router.notchModule == nil, "agents: the island by itself opens as it was")
        router.request(shown.destination, targetFeature: shown.targetFeature)
        suite.expect(router.destination.page == .notch && router.notchModule == .agents,
                     "agents: opening it asks the island page for the AI section")
        let pointer = SettingsSearchSupport.matchingItems(query: "pointer", items: items).map(\.id)
        suite.expect(pointer == [.feature(.mouseAcceleration)], "search: pointer finds Mouse acceleration (\(pointer))")

        let suiteName = "vorss.tests.agents-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: AppFeature.notch.availabilityKey)
        defaults.set(true, forKey: AppFeature.notchAgents.availabilityKey)
        defaults.set("music,agents", forKey: DefaultsKey.notchHiddenModules)
        suite.expect(!NotchAgentSupport.isEnabled(in: defaults), "agents: off before Add")
        NotchAgentSupport.switchOn(in: defaults)
        suite.expect(NotchAgentSupport.isEnabled(in: defaults)
                        && defaults.string(forKey: DefaultsKey.notchHiddenModules) == "music",
                     "agents: Add turns on the island, the section and its page, and nothing else")
    }

    // MARK: Search in German

    /// A German page title is found by its German name and, for someone who knows the English one, by that too,
    /// as the page itself and not as a second row.
    private static func germanSearch(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .de

        guard let page = LuskoRegistry.settingsPages.first(where: { page in
                  guard let entry = LuskoGerman.itemTitles[page.descriptor.id] else { return false }
                  return entry.de != entry.en && LuskoNavCatalog.item(forID: page.descriptor.id) != nil
              }),
              let item = LuskoNavCatalog.item(forID: page.descriptor.id) else {
            suite.expect(false, "german search: a Lusko page has a German name to search for")
            return
        }
        let indexed = LuskoSearchTerms.attach([
            SettingsSearchItem(id: .page(.mixer(page.pageID)), destination: FeatureSettingsDestination(.mixer(page.pageID)),
                               title: item.title, icon: item.symbolName),
        ])
        func found(_ query: String) -> [String] {
            SettingsSearchSupport.groupedMatchingItems(query: query, items: indexed, isAvailable: { _ in true }).flatMap {
                ($0.parentMatches ? [$0.pageItem.title] : []) + $0.suggestions.map(\.title)
            }
        }
        suite.expect(found(item.title) == [item.title], "german search: \(item.title) finds its page (got \(found(item.title)))")
        suite.expect(found(item.englishTitle) == [item.title],
                     "german search: the English \(item.englishTitle) finds the German page once (got \(found(item.englishTitle)))")
    }

    // MARK: Strike, Renamer, Disk Usage, Filer's failures and the Flash log

    /// Every plain string of Strike's pages, read through the property a view reads.
    private static let strikeWords: [(name: String, text: () -> String)] = [
        ("title", { LuskoWriterStrings.title }),
        ("summary", { LuskoWriterStrings.summary }),
        ("masterToggle", { LuskoWriterStrings.masterToggle }),
        ("masterDetail", { LuskoWriterStrings.masterDetail }),
        ("defaultModeHeader", { LuskoWriterStrings.defaultModeHeader }),
        ("defaultModeLabel", { LuskoWriterStrings.defaultModeLabel }),
        ("modeHelpAutomatic", { LuskoWriterStrings.modeHelpAutomatic }),
        ("modeHelpSentenceEnd", { LuskoWriterStrings.modeHelpSentenceEnd }),
        ("modeHelpManual", { LuskoWriterStrings.modeHelpManual }),
        ("modeHelpOff", { LuskoWriterStrings.modeHelpOff }),
        ("modeAutomatic", { LuskoWriterStrings.modeAutomatic }),
        ("modeSentenceEnd", { LuskoWriterStrings.modeSentenceEnd }),
        ("modeManual", { LuskoWriterStrings.modeManual }),
        ("modeManualAuto", { LuskoWriterStrings.modeManualAuto }),
        ("modeEndingOnly", { LuskoWriterStrings.modeEndingOnly }),
        ("askHeader", { LuskoWriterStrings.askHeader }),
        ("askLabel", { LuskoWriterStrings.askLabel }),
        ("askAlways", { LuskoWriterStrings.askAlways }),
        ("askWhenWordsChange", { LuskoWriterStrings.askWhenWordsChange }),
        ("askNever", { LuskoWriterStrings.askNever }),
        ("askDetail", { LuskoWriterStrings.askDetail }),
        ("triggersHeader", { LuskoWriterStrings.triggersHeader }),
        ("triggerT2", { LuskoWriterStrings.triggerT2 }),
        ("triggerT2Detail", { LuskoWriterStrings.triggerT2Detail }),
        ("triggerT3Label", { LuskoWriterStrings.triggerT3Label }),
        ("writeWhileTypingToggle", { LuskoWriterStrings.writeWhileTypingToggle }),
        ("writeWhileTypingDetail", { LuskoWriterStrings.writeWhileTypingDetail }),
        ("triggerT3Detail", { LuskoWriterStrings.triggerT3Detail }),
        ("hotkeyHeader", { LuskoWriterStrings.hotkeyHeader }),
        ("hotkeyDetail", { LuskoWriterStrings.hotkeyDetail }),
        ("hotkeyReset", { LuskoWriterStrings.hotkeyReset }),
        ("shortcutsHeader", { LuskoWriterStrings.shortcutsHeader }),
        ("shortcutsAction", { LuskoWriterStrings.shortcutsAction }),
        ("shortcutsTrigger", { LuskoWriterStrings.shortcutsTrigger }),
        ("shortcutsKeys", { LuskoWriterStrings.shortcutsKeys }),
        ("shortcutsRecord", { LuskoWriterStrings.shortcutsRecord }),
        ("dialectHeader", { LuskoWriterStrings.dialectHeader }),
        ("dialectLabel", { LuskoWriterStrings.dialectLabel }),
        ("dialectUS", { LuskoWriterStrings.dialectUS }),
        ("dialectGB", { LuskoWriterStrings.dialectGB }),
        ("hudToggle", { LuskoWriterStrings.hudToggle }),
        ("hudDetail", { LuskoWriterStrings.hudDetail }),
        ("engineHeader", { LuskoWriterStrings.engineHeader }),
        ("engineRulesOnly", { LuskoWriterStrings.engineRulesOnly }),
        ("engineNoModel", { LuskoWriterStrings.engineNoModel }),
        ("engineNotLoaded", { LuskoWriterStrings.engineNotLoaded }),
        ("modelRowHeader", { LuskoWriterStrings.modelRowHeader }),
        ("appsDetail", { LuskoWriterStrings.appsDetail }),
        ("appsAdd", { LuskoWriterStrings.appsAdd }),
        ("appsRestoreDefaults", { LuskoWriterStrings.appsRestoreDefaults }),
        ("appsRestoreConfirmTitle", { LuskoWriterStrings.appsRestoreConfirmTitle }),
        ("appsRestoreConfirmBody", { LuskoWriterStrings.appsRestoreConfirmBody }),
        ("appsLocked", { LuskoWriterStrings.appsLocked }),
        ("appsLockedHelp", { LuskoWriterStrings.appsLockedHelp }),
        ("appsCustom", { LuskoWriterStrings.appsCustom }),
        ("appsChanged", { LuskoWriterStrings.appsChanged }),
        ("appsShipped", { LuskoWriterStrings.appsShipped }),
        ("appsInstalled", { LuskoWriterStrings.appsInstalled }),
        ("appsColumnAccess", { LuskoWriterStrings.appsColumnAccess }),
        ("appsColumnProfile", { LuskoWriterStrings.appsColumnProfile }),
        ("appsOrigin", { LuskoWriterStrings.appsOrigin }),
        ("appsSearch", { LuskoWriterStrings.appsSearch }),
        ("appsNoMatch", { LuskoWriterStrings.appsNoMatch }),
        ("appsReset", { LuskoWriterStrings.appsReset }),
        ("appsExclude", { LuskoWriterStrings.appsExclude }),
        ("profileDefaultLabel", { LuskoWriterStrings.profileDefaultLabel }),
        ("profileAppLabel", { LuskoWriterStrings.profileAppLabel }),
        ("rewriteHotkeyLabel", { LuskoWriterStrings.rewriteHotkeyLabel }),
        ("toggleHotkeyLabel", { LuskoWriterStrings.toggleHotkeyLabel }),
        ("acceptHotkeyLabel", { LuskoWriterStrings.acceptHotkeyLabel }),
        ("doubleTapWindowLabel", { LuskoWriterStrings.doubleTapWindowLabel }),
        ("rewritePreviewToggle", { LuskoWriterStrings.rewritePreviewToggle }),
        ("rewritePreviewDetail", { LuskoWriterStrings.rewritePreviewDetail }),
        ("doubleTapPermissionNote", { LuskoWriterStrings.doubleTapPermissionNote }),
        ("hotkeyKindChord", { LuskoWriterStrings.hotkeyKindChord }),
        ("hotkeyKindDoubleShift", { LuskoWriterStrings.hotkeyKindDoubleShift }),
        ("hotkeyKindDoubleControl", { LuskoWriterStrings.hotkeyKindDoubleControl }),
        ("hotkeyKindDoubleOption", { LuskoWriterStrings.hotkeyKindDoubleOption }),
        ("hotkeyKindDoubleCommand", { LuskoWriterStrings.hotkeyKindDoubleCommand }),
        ("profilesHeader", { LuskoWriterStrings.profilesHeader }),
        ("customProfileDetail", { LuskoWriterStrings.customProfileDetail }),
        ("customStrengthLabel", { LuskoWriterStrings.customStrengthLabel }),
        ("autoApplyDetail", { LuskoWriterStrings.autoApplyDetail }),
        ("rewritePreviewTitle", { LuskoWriterStrings.rewritePreviewTitle }),
        ("rewritePreviewReplace", { LuskoWriterStrings.rewritePreviewReplace }),
        ("appsChromiumAccessibility", { LuskoWriterStrings.appsChromiumAccessibility }),
        ("appsChromiumAccessibilityHelp", { LuskoWriterStrings.appsChromiumAccessibilityHelp }),
        ("appsExcludeHelp", { LuskoWriterStrings.appsExcludeHelp }),
        ("appsSuggestedHeader", { LuskoWriterStrings.appsSuggestedHeader }),
        ("appsSuggestedDetail", { LuskoWriterStrings.appsSuggestedDetail }),
        ("appsDismiss", { LuskoWriterStrings.appsDismiss }),
        ("appsExcluded", { LuskoWriterStrings.appsExcluded }),
        ("appsAddLockedRefused", { LuskoWriterStrings.appsAddLockedRefused }),
        ("badgeAX", { LuskoWriterStrings.badgeAX }),
        ("badgeKeys", { LuskoWriterStrings.badgeKeys }),
        ("badgePaste", { LuskoWriterStrings.badgePaste }),
        ("badgeAXHelp", { LuskoWriterStrings.badgeAXHelp }),
        ("badgeKeysHelp", { LuskoWriterStrings.badgeKeysHelp }),
        ("badgePasteHelp", { LuskoWriterStrings.badgePasteHelp }),
        ("appsAutoSwitchedLabel", { LuskoWriterStrings.appsAutoSwitchedLabel }),
        ("appsResetAutoSwitch", { LuskoWriterStrings.appsResetAutoSwitch }),
        ("appsResetAutoSwitchItem", { LuskoWriterStrings.appsResetAutoSwitchItem }),
        ("appsAutoSwitchedHelp", { LuskoWriterStrings.appsAutoSwitchedHelp }),
        ("appsUnloadLabel", { LuskoWriterStrings.appsUnloadLabel }),
        ("unloadDetail", { LuskoWriterStrings.unloadDetail(rssBytes: nil, modelBytes: 2_500_000_000) }),
        ("unloadDetailNow", { LuskoWriterStrings.unloadDetail(rssBytes: 11_300_000_000, modelBytes: 2_500_000_000) }),
        ("lineToggle", { LuskoWriterStrings.lineToggle }),
        ("lineDetail", { LuskoWriterStrings.lineDetail }),
        ("commasToggle", { LuskoWriterStrings.commasToggle }),
        ("commasDetail", { LuskoWriterStrings.commasDetail }),
        ("dictTabWords", { LuskoWriterStrings.dictTabWords }),
        ("dictTabForced", { LuskoWriterStrings.dictTabForced }),
        ("dictTabUndone", { LuskoWriterStrings.dictTabUndone }),
        ("dictWordsHeader", { LuskoWriterStrings.dictWordsHeader }),
        ("dictWordsEmpty", { LuskoWriterStrings.dictWordsEmpty }),
        ("dictAddWordPlaceholder", { LuskoWriterStrings.dictAddWordPlaceholder }),
        ("dictAdd", { LuskoWriterStrings.dictAdd }),
        ("dictRefusedWord", { LuskoWriterStrings.dictRefusedWord }),
        ("dictRefusedSaving", { LuskoWriterStrings.dictRefusedSaving }),
        ("dictForcedHeader", { LuskoWriterStrings.dictForcedHeader }),
        ("dictForcedEmpty", { LuskoWriterStrings.dictForcedEmpty }),
        ("dictFromPlaceholder", { LuskoWriterStrings.dictFromPlaceholder }),
        ("dictToPlaceholder", { LuskoWriterStrings.dictToPlaceholder }),
        ("dictRefusedForced", { LuskoWriterStrings.dictRefusedForced }),
        ("dictBuiltInToggle", { LuskoWriterStrings.dictBuiltInToggle }),
        ("dictLookupPlaceholder", { LuskoWriterStrings.dictLookupPlaceholder }),
        ("dictLookupMissing", { LuskoWriterStrings.dictLookupMissing }),
        ("dictSuppressedHeader", { LuskoWriterStrings.dictSuppressedHeader }),
        ("dictSuppressedDetail", { LuskoWriterStrings.dictSuppressedDetail }),
        ("dictSnippetsNote", { LuskoWriterStrings.dictSnippetsNote }),
        ("dictOpenSnippets", { LuskoWriterStrings.dictOpenSnippets }),
        ("panelOn", { LuskoWriterStrings.panelOn }),
        ("panelOff", { LuskoWriterStrings.panelOff }),
        ("panelOffDetail", { LuskoWriterStrings.panelOffDetail }),
        ("panelPaused", { LuskoWriterStrings.panelPaused }),
        ("panelNeedsAccess", { LuskoWriterStrings.panelNeedsAccess }),
        ("panelNeedsAccessDetail", { LuskoWriterStrings.panelNeedsAccessDetail }),
        ("panelNoApp", { LuskoWriterStrings.panelNoApp }),
        ("panelSecureField", { LuskoWriterStrings.panelSecureField }),
        ("panelOwnWindow", { LuskoWriterStrings.panelOwnWindow }),
        ("unreadableBody", { LuskoWriterStrings.unreadableBody }),
        ("unreadableKeepTrying", { LuskoWriterStrings.unreadableKeepTrying }),
        ("panelAutoSwitchedShort", { LuskoWriterStrings.panelAutoSwitchedShort }),
        ("panelAutoSwitchedNote", { LuskoWriterStrings.panelAutoSwitchedNote }),
        ("panelModeLabel", { LuskoWriterStrings.panelModeLabel }),
        ("panelPause", { LuskoWriterStrings.panelPause }),
        ("panelLastFix", { LuskoWriterStrings.panelLastFix }),
        ("panelBefore", { LuskoWriterStrings.panelBefore }),
        ("panelAfter", { LuskoWriterStrings.panelAfter }),
        ("panelAddToDictionary", { LuskoWriterStrings.panelAddToDictionary }),
        ("panelUndoUnavailable", { LuskoWriterStrings.panelUndoUnavailable }),
        ("panelUndoFailed", { LuskoWriterStrings.panelUndoFailed }),
        ("panelEngineRulesOnly", { LuskoWriterStrings.panelEngineRulesOnly }),
        ("panelEngineNoModel", { LuskoWriterStrings.panelEngineNoModel }),
        ("panelEngineReady", { LuskoWriterStrings.panelEngineReady }),
        ("panelEngineLoaded", { LuskoWriterStrings.panelEngineLoaded }),
        ("appearanceNoteHeader", { LuskoWriterStrings.appearanceNoteHeader }),
        ("appearanceLineHeader", { LuskoWriterStrings.appearanceLineHeader }),
        ("appearanceThickness", { LuskoWriterStrings.appearanceThickness }),
        ("appearanceSweep", { LuskoWriterStrings.appearanceSweep }),
        ("appearanceHold", { LuskoWriterStrings.appearanceHold }),
        ("appearanceFade", { LuskoWriterStrings.appearanceFade }),
        ("appearanceNoteStays", { LuskoWriterStrings.appearanceNoteStays }),
        ("appearanceEaseOut", { LuskoWriterStrings.appearanceEaseOut }),
        ("appearanceOpacityLight", { LuskoWriterStrings.appearanceOpacityLight }),
        ("appearanceOpacityDark", { LuskoWriterStrings.appearanceOpacityDark }),
        ("appearanceSlowMotion", { LuskoWriterStrings.appearanceSlowMotion }),
        ("appearancePreview", { LuskoWriterStrings.appearancePreview }),
        ("appearanceReplay", { LuskoWriterStrings.appearanceReplay }),
        ("appearanceReset", { LuskoWriterStrings.appearanceReset }),
        ("appearanceSampleLead", { LuskoWriterStrings.appearanceSampleLead }),
        ("appearanceSampleTypo", { LuskoWriterStrings.appearanceSampleTypo }),
        ("appearanceSampleFixed", { LuskoWriterStrings.appearanceSampleFixed }),
        ("appearanceSampleTail", { LuskoWriterStrings.appearanceSampleTail }),
        ("windowGroupSystem", { LuskoWriterStrings.windowGroupSystem }),
        ("pageOverview", { LuskoWriterStrings.pageOverview }),
        ("pageBehavior", { LuskoWriterStrings.pageBehavior }),
        ("pageApps", { LuskoWriterStrings.pageApps }),
        ("pageDictionary", { LuskoWriterStrings.pageDictionary }),
        ("pageRewriting", { LuskoWriterStrings.pageRewriting }),
        ("pageAppearance", { LuskoWriterStrings.pageAppearance }),
        ("pageModel", { LuskoWriterStrings.pageModel }),
        ("pageRules", { LuskoWriterStrings.pageRules }),
        ("pageAppearanceShort", { LuskoWriterStrings.pageAppearanceShort }),
        ("pageModelShort", { LuskoWriterStrings.pageModelShort }),
        ("pageRulesShort", { LuskoWriterStrings.pageRulesShort }),
        ("openStrike", { LuskoWriterStrings.openStrike }),
        ("panelSettings", { LuskoWriterStrings.panelSettings }),
        ("openSystemSettings", { LuskoWriterStrings.openSystemSettings }),
        ("hostKeyboardSettings", { LuskoWriterStrings.hostKeyboardSettings }),
        ("windowBringAllToFront", { LuskoWriterStrings.windowBringAllToFront }),
        ("statusPaused", { LuskoWriterStrings.statusPaused }),
        ("statusNeedsAccess", { LuskoWriterStrings.statusNeedsAccess }),
        ("overviewOffDetail", { LuskoWriterStrings.overviewOffDetail }),
        ("overviewPausedDetail", { LuskoWriterStrings.overviewPausedDetail }),
        ("overviewLastUsedApp", { LuskoWriterStrings.overviewLastUsedApp }),
        ("overviewProfile", { LuskoWriterStrings.overviewProfile }),
        ("overviewNoFix", { LuskoWriterStrings.overviewNoFix }),
        ("today", { LuskoWriterStrings.today }),
        ("todayUndone", { LuskoWriterStrings.todayUndone }),
        ("todayPrivacy", { LuskoWriterStrings.todayPrivacy }),
        ("todayMemory", { LuskoWriterStrings.todayMemory }),
        ("todayEmpty", { LuskoWriterStrings.todayEmpty }),
        ("todayEmptyDetail", { LuskoWriterStrings.todayEmptyDetail }),
        ("todayYouUndid", { LuskoWriterStrings.todayYouUndid }),
        ("todayRewriteTag", { LuskoWriterStrings.todayRewriteTag }),
        ("todayKeepSpelling", { LuskoWriterStrings.todayKeepSpelling }),
        ("todayAppsHeader", { LuskoWriterStrings.todayAppsHeader }),
        ("todayShortcutsHeader", { LuskoWriterStrings.todayShortcutsHeader }),
        ("todayFixSelection", { LuskoWriterStrings.todayFixSelection }),
        ("todayRewriteSelection", { LuskoWriterStrings.todayRewriteSelection }),
        ("todayDictionary", { LuskoWriterStrings.todayDictionary }),
        ("todayModelOnMac", { LuskoWriterStrings.todayModelOnMac }),
        ("todayModelRulesOnly", { LuskoWriterStrings.todayModelRulesOnly }),
        ("todaySettings", { LuskoWriterStrings.todaySettings }),
        ("overviewHealth", { LuskoWriterStrings.overviewHealth }),
        ("healthAccessibility", { LuskoWriterStrings.healthAccessibility }),
        ("healthAllowed", { LuskoWriterStrings.healthAllowed }),
        ("healthNotAllowed", { LuskoWriterStrings.healthNotAllowed }),
        ("healthLogs", { LuskoWriterStrings.healthLogs }),
        ("healthLogsDetail", { LuskoWriterStrings.healthLogsDetail }),
        ("healthLogsSave", { LuskoWriterStrings.healthLogsSave }),
        ("healthLogsNone", { LuskoWriterStrings.healthLogsNone }),
        ("rewriteInstruction", { LuskoWriterStrings.rewriteInstruction }),
        ("rewriteApplyWithoutKey", { LuskoWriterStrings.rewriteApplyWithoutKey }),
        ("rulesPrompt", { LuskoWriterStrings.rulesPrompt }),
        ("rulesEdited", { LuskoWriterStrings.rulesEdited }),
        ("rulesPromptReset", { LuskoWriterStrings.rulesPromptReset }),
        ("rulesPromptDetail", { LuskoWriterStrings.rulesPromptDetail }),
        ("rulesHeader", { LuskoWriterStrings.rulesHeader }),
        ("rulesChecksReset", { LuskoWriterStrings.rulesChecksReset }),
        ("rulesSizeHeader", { LuskoWriterStrings.rulesSizeHeader }),
        ("rulesThresholdLabel", { LuskoWriterStrings.rulesThresholdLabel }),
        ("rulesSafety", { LuskoWriterStrings.rulesSafety }),
        ("rulesResetAll", { LuskoWriterStrings.rulesResetAll }),
        ("rulesEngineOff", { LuskoWriterStrings.rulesEngineOff }),
        ("rulesTryHeader", { LuskoWriterStrings.rulesTryHeader }),
        ("rulesTryDetail", { LuskoWriterStrings.rulesTryDetail }),
        ("rulesTryPlaceholder", { LuskoWriterStrings.rulesTryPlaceholder }),
        ("rulesTry", { LuskoWriterStrings.rulesTry }),
        ("rulesTryAgain", { LuskoWriterStrings.rulesTryAgain }),
        ("rulesTryAsking", { LuskoWriterStrings.rulesTryAsking }),
        ("rulesTryModel", { LuskoWriterStrings.rulesTryModel }),
        ("rulesTryStrike", { LuskoWriterStrings.rulesTryStrike }),
        ("rulesTryNoEngine", { LuskoWriterStrings.rulesTryNoEngine }),
        ("rulesTryNothing", { LuskoWriterStrings.rulesTryNothing }),
        ("rulesTryNoAnswer", { LuskoWriterStrings.rulesTryNoAnswer }),
        ("rulesTryUnreadable", { LuskoWriterStrings.rulesTryUnreadable }),
        ("rulesTryStale", { LuskoWriterStrings.rulesTryStale }),
        ("rulesVerdictApplies", { LuskoWriterStrings.rulesVerdictApplies }),
        ("rulesVerdictOffered", { LuskoWriterStrings.rulesVerdictOffered }),
        ("rulesVerdictUnchanged", { LuskoWriterStrings.rulesVerdictUnchanged }),
        ("rulesVerdictIgnored", { LuskoWriterStrings.rulesVerdictIgnored }),
        ("offerDetail", { LuskoWriterStrings.offerDetail }),
        ("offerAdd", { LuskoWriterStrings.offerAdd }),
        ("offerDismiss", { LuskoWriterStrings.offerDismiss }),
        ("hudAskDetail", { LuskoWriterStrings.hudAskDetail }),
        ("hudSentDetail", { LuskoWriterStrings.hudSentDetail }),
        ("hudRevertDetail", { LuskoWriterStrings.hudRevertDetail }),
        ("hudUndone", { LuskoWriterStrings.hudUndone }),
        ("hudUndoneDetail", { LuskoWriterStrings.hudUndoneDetail }),
        ("hudManualWorking", { LuskoWriterStrings.hudManualWorking }),
        ("hudManualWorkingDetail", { LuskoWriterStrings.hudManualWorkingDetail }),
        ("hudManualClean", { LuskoWriterStrings.hudManualClean }),
        ("hudManualCleanDetail", { LuskoWriterStrings.hudManualCleanDetail }),
        ("hudManualUndoDetail", { LuskoWriterStrings.hudManualUndoDetail }),
        ("hudManualProblem", { LuskoWriterStrings.hudManualProblem }),
        ("hudPaused", { LuskoWriterStrings.hudPaused }),
        ("hudPausedDetail", { LuskoWriterStrings.hudPausedDetail })
    ]

    /// Strike's words that are the same in both languages: the product name, a technical word, and the English sentence the
    /// appearance page's demo corrects (Strike corrects English, so the typo and its fix stay English).
    private static let strikeSame: Set<String> = ["title", "engineHeader", "pageApps", "rulesPrompt", "windowGroupSystem",
                                                  "rulesTryStrike", "badgeAX", "appearanceSampleLead", "appearanceSampleTypo",
                                                  "appearanceSampleFixed", "appearanceSampleTail"]

    /// The German text of `make` and its English, each read with the app speaking that language.
    private static func pair(_ make: () -> String) -> (en: String, de: String) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .enUS
        let en = make()
        L10n.shared.language = .de
        return (en, make())
    }

    /// `pair` for a value that is not a string (a whole result screen).
    private static func pairOf<T>(_ make: () -> T) -> (en: T, de: T) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .enUS
        let en = make()
        L10n.shared.language = .de
        return (en, make())
    }

    private static func germanPages(_ suite: TestSuite) {
        // Strike's pages
        let strike = strikeWords.map { ($0.name, pair($0.text)) }
        suite.expect(strike.count > 250, "Strike: every plain string is checked (\(strike.count))")
        let same = strike.filter { $0.1.en == $0.1.de }.map(\.0)
        suite.expect(Set(same) == strikeSame, "Strike: only the product name and the demo sentence read the same (got \(same.sorted()))")
        let blank = strike.filter { $0.1.de.isEmpty }.map(\.0)
        suite.expect(blank.isEmpty, "Strike: no German string is empty (\(blank))")

        // The words with a value in them, in their German
        func de(_ make: () -> String) -> String { pair(make).de }
        func en(_ make: () -> String) -> String { pair(make).en }
        suite.expect(de { LuskoWriterStrings.appsSuggestedCount(3) } == "3 Apps" && de { LuskoWriterStrings.appsSuggestedCount(1) } == "1 App"
                        && en { LuskoWriterStrings.appsSuggestedCount(3) } == "3 apps",
                     "Strike: a count of apps")
        suite.expect(de { LuskoWriterStrings.strengthTitle(.light) } == "Leicht" && de { LuskoWriterStrings.strengthTitle(.strong) } == "Stark"
                        && en { LuskoWriterStrings.strengthTitle(.strong) } == "Strong",
                     "Strike: how far a rewrite may go")
        suite.expect(de { LuskoWriterStrings.dictCount(1, 2) } == "1 Wort \u{00B7} 2 Korrekturen"
                        && en { LuskoWriterStrings.dictCount(1, 2) } == "1 word \u{00B7} 2 fixes",
                     "Strike: the dictionary's count")
        suite.expect(de { LuskoWriterStrings.panelAddWord("teh") } == "\u{201E}teh\u{201C} zum W\u{00F6}rterbuch hinzuf\u{00FC}gen"
                        && en { LuskoWriterStrings.panelAddWord("teh") } == "Add \u{201C}teh\u{201D} to dictionary",
                     "Strike: Add a word to the dictionary names the word in German quotes")
        suite.expect(de { LuskoWriterStrings.hudManualFixed(edits: 1) } == "1 Sache korrigiert"
                        && de { LuskoWriterStrings.hudManualFixed(edits: 3) } == "3 Dinge korrigiert"
                        && de { LuskoWriterStrings.hudOfferDetail(key: "\u{2325}\u{21E5}") } == "\u{2325}\u{21E5} zum Annehmen \u{00B7} weitertippen zum Verwerfen"
                        && de { LuskoWriterStrings.hudFixed("Is it done?") } == "Korrigiert: Is it done?",
                     "Strike: the bubbles")
        suite.expect(de { LuskoWriterStrings.appsUnloadChoice(0) } == "Nie" && de { LuskoWriterStrings.appsUnloadChoice(120) } == "2 Min. Leerlauf"
                        && de { LuskoWriterStrings.appsUnloadChoice(45) } == "45 s Leerlauf"
                        && en { LuskoWriterStrings.appsUnloadChoice(120) } == "2 min idle",
                     "Strike: how long before the model unloads")
        suite.expect(de { LuskoWriterStrings.todayFixes(2) } == "Korrekturen heute" && de { LuskoWriterStrings.todayWords(4) } == "4 W\u{00F6}rter"
                        && de { LuskoWriterStrings.todayAllApps(7) } == "Alle 7 Apps"
                        && de { LuskoWriterStrings.panelPausedUntil("14:30") } == "Pausiert bis 14:30"
                        && de { LuskoWriterStrings.panelLocked("") } == "Hier immer aus"
                        && de { LuskoWriterStrings.unreadableTitle("Notes") } == "Strike kann in Notes keinen Text lesen",
                     "Strike: the Today record and the panel")
        suite.expect(de { LuskoWriterStrings.fixKind([.spelling]) ?? "" } == "Rechtschreibung"
                        && de { LuskoWriterStrings.fixKind([.capital]) ?? "" } == "Gro\u{00DF}buchstabe"
                        && en { LuskoWriterStrings.fixKind([.capital]) ?? "" } == "Capital letter",
                     "Strike: the kind of the last fix")
        suite.expect(de { LuskoWriterStrings.modelStatusLine(.remote(title: "Gemma")) ?? "" } == "Gepr\u{00FC}ft wird mit Gemma, in den KI-Modellen gew\u{00E4}hlt."
                        && de { LuskoWriterStrings.modelStatusLine(.rulesOnly) ?? "" }.hasPrefix("F\u{00FC}r Strike ist in den KI-Modellen kein Modell gew\u{00E4}hlt.")
                        && de { LuskoWriterStrings.modelStatusLine(.serverDown(title: "Gemma", fallback: false)) ?? "" }
                            == "Gemma antwortet nicht. Strike verwendet in der Zwischenzeit nur seine Rechtschreibregeln. Strike versucht es gleich noch einmal.",
                     "Strike: the line about the model Strike checks with")
        suite.expect(de { LuskoWriterStrings.appearanceTiming(.standard, opacity: 0.5) }.hasPrefix("Durchlauf ")
                        && de { LuskoWriterStrings.appearanceTiming(.standard, opacity: 0.5) }.contains("Deckkraft 0")
                        && de { LuskoWriterStrings.appearanceTiming(.standard, opacity: 0.5) }.contains(" insgesamt"),
                     "Strike: the appearance page's timing line")
        suite.expect(de { LuskoWriterStrings.customProfileProblem([.emptyInstruction]) ?? "" }.hasPrefix("Nicht gesichert:")
                        && de { LuskoWriterStrings.customProfileProblem([.markup]) ?? "" }.contains("< und >"),
                     "Strike: why a custom profile was not saved")
        suite.expect(de { LuskoWriterRules.Rule.digitRuns.title } == "Zahlen"
                        && de { LuskoWriterRules.Rule.protectedSpans.title } == "Links, Code und Zitate"
                        && de { LuskoWriterRules.Rule.digitRuns.detail } == "Verwirft eine Korrektur, die eine Zahl hinzuf\u{00FC}gt, entfernt oder \u{00E4}ndert."
                        && en { LuskoWriterRules.Rule.digitRuns.title } == "Numbers"
                        && Set(LuskoWriterRules.Rule.allCases.map { rule in de { rule.title } }).count == LuskoWriterRules.Rule.allCases.count
                        && LuskoWriterRules.Rule.allCases.allSatisfy { rule in pair { rule.detail }.en != pair { rule.detail }.de },
                     "Strike: each check on the model's answer has a German name and detail")
        suite.expect(de { LuskoWriterRulesTrial.Note(rule: .digitRuns, old: "", new: "code").change } == "f\u{00FC}gt \u{201E}code\u{201C} hinzu"
                        && de { LuskoWriterRulesTrial.reason(.l2Echo) } == "Die Antwort hat den Text vor dem Satz wiederholt. Diese Sicherheitspr\u{00FC}fung ist immer an.",
                     "Strike: what a check took out, and why it refused an answer")
        let builtIns = LuskoWriterProfile.builtInProfiles()
        suite.expect(builtIns.count == 7 && builtIns.allSatisfy { profile in pair { profile.shownName }.en != pair { profile.shownName }.de }
                        && de { builtIns[0].shownName } == "Verbessern"
                        && de { LuskoWriterProfile.starterCustomProfile().shownName } == "Eigenes",
                     "Strike: the shipped rewrite profiles and the starter Custom are named in German (got \(builtIns.count))")
        var own = LuskoWriterProfile.starterCustomProfile()
        own.name = "Plain"
        suite.expect(de { own.shownName } == "Plain" && own.name == "Plain" && LuskoWriterProfile.builtInProfiles().map(\.name).contains("Plain"),
                     "Strike: a profile the person named keeps their name, and the stored name stays English")

        // Renamer and Disk Usage: How it works
        let renamer = pair { LuskoRenamerStrings.settingsNote }, disk = pair { LuskoDiskUsageStrings.settingsNote }
        suite.expect(renamer.de.hasPrefix("Umbenennen beh\u{00E4}lt Dateiendungen") && renamer.de != renamer.en && renamer.en.hasPrefix("Renamer keeps extensions"),
                     "Renamer: How it works reads German in German and English in English")
        suite.expect(disk.de.hasPrefix("Speicherbelegung liest nur Dateigr\u{00F6}\u{00DF}en") && disk.de != disk.en && disk.en.hasPrefix("Disk Usage only reads"),
                     "Disk Usage: How it works reads German in German and English in English")

        // Filer: what the sync server could not do
        let failures: [(String, () -> FilerSyncFailure)] = [
            ("notSetUp", { .notSetUp }), ("signInNeeded", { .signInNeeded }), ("signInExpired", { .signInExpired }),
            ("unreachable", { .unreachable() }), ("deleted", { .deleted }),
            ("refused", { .refused("this account has no such note") }),
            ("refusedWithValue", { .refused(String(format: LuskoToolWords.text("the file is over the sync server's %d MB limit"), 25)) }),
            ("noRedirect", { .refused("set the sign-in redirect (scheme://host) first") }),
            ("noSession", { .refused("the sign-in service gave no session") }),
            ("signInAddress", { .refused(String(format: LuskoToolWords.text("the sign-in address cannot be used. %@"), "https://x")) }),
        ]
        let failed = failures.filter { item in pair { item.1().words }.en == pair { item.1().words }.de }.map(\.0)
        suite.expect(failed.isEmpty, "Filer: every sync failure reads German in German (still English: \(failed))")
        suite.expect(de { FilerSyncFailure.signInNeeded.words } == "Melde dich zuerst in den Filer-Einstellungen am Sync-Server an."
                        && de { FilerSyncFailure.unreachable("HTTP 502").words } == "Der Sync-Server hat nicht geantwortet, daher wurde nichts erstellt. (HTTP 502)"
                        && de { FilerSyncFailure.refused("this account has no such note").words } == "Der Sync-Server hat es abgelehnt: Dieses Konto hat keine solche Notiz"
                        && en { FilerSyncFailure.refused("this account has no such note").words } == "The sync server refused it: this account has no such note",
                     "Filer: the failure words, with and without a detail")
        suite.expect(de { FilerSyncFailure.unreachable().whenArchiving } == "Der Sync-Server hat nicht geantwortet, daher wurde die Notiz nicht archiviert."
                        && en { FilerSyncFailure.unreachable().whenArchiving } == "The sync server did not answer, so it was not archived."
                        && de { FilerSyncFailure.refused("this account has no such note").whenArchiving } == de { FilerSyncFailure.refused("this account has no such note").words },
                     "Filer: a failure while archiving says the note was not archived")
        suite.expect(de { FilerSyncAuth.statusFailure(401, data: Data()).words } == "Der Sync-Server hat es abgelehnt: Der Anmeldedienst hat abgelehnt (HTTP 401)"
                        && de { FilerSyncAuth.statusFailure(503, data: Data()).words } == "Der Sync-Server hat nicht geantwortet, daher wurde nichts erstellt. (Anmeldedienst, HTTP 503)",
                     "Filer: a refusal and an outage from the sign-in service")

        // Flash: the log lines the app writes for its own steps
        var a = FlashFlowState()
        func refusedImage() -> String {
            var b = a
            b.imageStatus = .failed(FlashCoordinator.describe(FlashSourceError.emptyImage))
            return FlashLogEvents.lines(from: a, to: b).joined(separator: "|")
        }
        suite.expect(de { refusedImage() } == "Flash: nicht verwendbar: Das Abbild ist leer."
                        && en { refusedImage() } == "Flash: not usable: The image is empty.",
                     "Flash log: a refused image")
        a = LuskoFlashFixtures.driveStep(rows: [LuskoFlashFixtures.stick], selected: "disk9")
        var c = a; c.step = .progress; c.tracker = FlashProgressTracker(compressedSource: false, verify: false)
        c.verify = false
        suite.expect(de { FlashLogEvents.lines(from: a, to: c).first ?? "" } == "Flash: gestartet auf SanDisk Ultra, 31.9 GB (disk9), ohne Pr\u{00FC}fung"
                        && en { FlashLogEvents.lines(from: a, to: c).first ?? "" } == "Flash: started on SanDisk Ultra, 31.9 GB (disk9), without validation",
                     "Flash log: a flash starts")

        // The tables hold each English word once
        let tables = [LuskoToolWords.pages, LuskoToolWords.strikeGerman, LuskoToolWords.moreGerman, LuskoToolWords.backupGerman, LuskoToolWords.windowGerman]
            .map { Set($0.keys) }
        var seen = Set<String>(), twice = Set<String>()
        for keys in tables { twice.formUnion(seen.intersection(keys)); seen.formUnion(keys) }
        suite.expect(twice.isEmpty, "tool pages: no English word is in two German tables (\(twice.sorted()))")
        suite.expect(LuskoToolWords.german.count == tables.reduce(0) { $0 + $1.count },
                     "tool pages: the merged table has every word of each")
    }

    // MARK: The windows' sheets, status lines and reasons

    /// Each line is made by the code the views call, so a sentence that stops going through the table fails here.
    private static func windowLines(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        func lines() -> [String] {
            [FilerStrings.addFolder,
             FilerStrings.reads(3, capped: true),
             FilerStrings.confirmCount(1, capped: false, name: "Scans"),
             FilerPanelLook.status(folders: 2, paused: false, problem: nil),
             FilerPanelLook.needLook(1) ?? "",
             FilerReadStatus.reading(left: 1).line() ?? "",
             FilerReadStatus.paused(left: 4).line() ?? "",
             FilerPreviewLook.apply(2),
             FilerPathProblem.hidden.handWords,
             FilerSyncNoteAction.title,
             FilerFileAction.title,
             FilerBenchLook.plural(2, "file"),
             FlashURLStrings.enterValidURL,
             FlashNotices.cloneSource.title,
             LuskoWebFailure.hostUnreachable(host: "a.test").title]
        }
        // What goes to the model or is stored as a read note stays English whatever language the app is in.
        func sent() -> [String] {
            [FilerFileAction.ruleLine(FilerRuleAction(kind: "file", values: ["folder": "Home"])),
             FilerRenameAction.ruleLine(FilerRuleAction(kind: "rename", values: ["example": "a.pdf"])),
             FilerSyncNoteAction.ruleLine(FilerRuleAction(kind: "note", values: ["folder": "Recipes"])),
             FilerSecretCheck.note]
        }
        L10n.shared.language = .de
        suite.expect(sent() == ["File it in Home", "Name it like a.pdf", "Make a synced note in the sync folder Recipes",
                                "Looks like it holds a password or key, so Filer did not send it."],
                     "windows: request lines and stored read notes stay English in German (got \(sent()))")
        suite.expect(LuskoToolWords.text(FilerSecretCheck.note) != FilerSecretCheck.note, "windows: a stored read note has a German to show")
        suite.expect(LuskoAIStrings.message(for: .rateLimited(retryAfter: 7)) == "Der Anbieter begrenzt die Anfragen. Versuche es in 7 Sekunden erneut.",
                     "windows: a provider error reads in German (got \(LuskoAIStrings.message(for: .rateLimited(retryAfter: 7))))")
        L10n.shared.language = .enUS
        suite.expect(LuskoAIStrings.message(for: .rateLimited(retryAfter: 7)) == "The provider is rate limiting requests. Try again in 7 seconds."
                     && LuskoAIStrings.message(for: .rateLimited(retryAfter: nil)) == "The provider is rate limiting requests.",
                     "windows: the provider error's English is as it was")
        L10n.shared.language = .de
        L10n.shared.language = .de
        let german = lines()
        let read = LuskoToolWords.sense("Read", "done"), button = LuskoToolWords.text("Read")
        L10n.shared.language = .enUS
        let english = lines()
        suite.expect(english == ["Add Folder", "Filer will read up to 3 files.", "1 file in Scans, including its subfolders.",
                                 "Watching 2 folders", "1 needs a look", "Still reading: 1 file to go.", "Paused. 4 files not read yet.",
                                 "Apply 2 Files", "That name is hidden (it starts with a dot). Choose a name that does not.",
                                 "synced note", "File", "2 files", "Enter a valid URL.", "The drive being copied", "Could not reach a.test"],
                     "windows: the English is as it was (got \(english))")
        suite.expect(german == ["Ordner hinzufügen", "Filer liest höchstens 3 Dateien.", "1 Datei in Scans, einschließlich Unterordnern.",
                                "Überwacht: 2 Ordner", "1 bitte ansehen", "Wird noch gelesen: noch 1 Datei.", "Pausiert. 4 Dateien noch nicht gelesen.",
                                "2 Dateien anwenden", "Dieser Name ist versteckt (er beginnt mit einem Punkt). Wähle einen, der das nicht tut.",
                                "Sync-Notiz", "Ablegen", "2 Dateien", "Gib eine gültige URL ein.", "Das kopierte Laufwerk", "a.test konnte nicht erreicht werden"],
                     "windows: each reads German after a live switch (got \(german))")
        suite.expect(read == "Gelesen" && button == "Lesen", "windows: a file's state and the Read button are different German words")
        suite.expect(LuskoToolWords.isWritten("Lusko closed before this run finished.", "Lusko closed before this run finished.")
                        && LuskoToolWords.isWritten("Lusko wurde beendet, bevor dieser Durchlauf fertig war.", "Lusko closed before this run finished.")
                        && !LuskoToolWords.isWritten(nil, "Lusko closed before this run finished."),
                     "windows: a stored sentence is known in either language")
    }

    // MARK: Flash's log lines, outcome cards and backup steps

    /// Each case runs through the code that writes it, so a new case in the code gets a check when it is added here.
    private static func flashLog(_ suite: TestSuite) {
        func de(_ make: () -> String) -> String { pair(make).de }
        func en(_ make: () -> String) -> String { pair(make).en }

        // Why a drive was not grown: every reason the helper can give, and a code this build does not know
        let expand = FlashExpandReason.allCases.map { reason in (String(describing: reason), pair { FlashExpandNotices.entry(reason).detail }) }
        let expandEnglish = expand.filter { $0.1.en == $0.1.de }.map(\.0)
        suite.expect(expandEnglish.isEmpty, "Flash log: every reason a drive was not grown reads German (still English: \(expandEnglish))")
        let unknown = pair { FlashExpandNotices.entry(forCode: "expand_nobody").detail }
        suite.expect(unknown.de.hasPrefix("Das Laufwerk wurde geschrieben und geprüft, aber das Vergrößern seiner Partition ist fehlgeschlagen (expand_nobody). ")
                        && unknown.en.hasPrefix("The drive was written and validated, but growing its partition failed (expand_nobody). "),
                     "Flash log: a code this build does not know is named in German")
        suite.expect(de { FlashExpandNotices.entry(.unverified).detail }.hasPrefix("Das Laufwerk wurde geschrieben, aber seine Partition wurde nicht vergrößert, weil das Schreiben nicht geprüft wurde. ")
                        && en { FlashExpandNotices.entry(.unverified).detail }.hasPrefix("The drive was written, but its partition was not grown because the write was not validated. "),
                     "Flash log: an unvalidated write says why the partition was not grown, in both languages")

        // Why an image cannot be used: the messages the image step logs as "not usable"
        let sources: [(String, FlashSourceError)] = [
            ("unsupported", .unsupported("x.foo")), ("encryptedDMG", .encryptedDMG), ("sparseBundle", .sparseBundle),
            ("zipHasNoImage", .zipHasNoImage), ("zipHasSeveralImages", .zipHasSeveralImages(["a.img", "b.img"])),
            ("archiveHasNoImage", .archiveHasNoImage), ("archiveHasSeveralImages", .archiveHasSeveralImages(["a.img", "b.img"])),
            ("encryptedArchive", .encryptedArchive), ("archiveUnsupported", .archiveUnsupported),
            ("damagedBackup", .damagedBackup("bad header")), ("unreadable", .unreadable("permission")),
            ("decoderFailed", .decoderFailed("gzip")), ("emptyImage", .emptyImage), ("cancelled", .cancelled),
        ]
        let sourceEnglish = sources.filter { item in pair { FlashCoordinator.describe(item.1) }.en == pair { FlashCoordinator.describe(item.1) }.de }.map(\.0)
        suite.expect(sourceEnglish.isEmpty, "Flash log: every image message reads German in German (still English: \(sourceEnglish))")

        // What a finished write says, in the outcome card and the log line after it
        func outcome(_ run: FlashRunRecord, _ expected: [String] = []) -> FlashOutcome {
            FlashOutcomes.map(run, driveLabel: "x", driveLabels: ["disk4": "Stick A", "disk5": "Stick B"], expectedDevices: expected)
        }
        var partial = LuskoFlashProgressTests.record(exit: FlashExit.partial.rawValue)
        partial.devices = [FlashDeviceRecord(dev: "disk4", verified: true, completed: true),
                           FlashDeviceRecord(dev: "disk5", failureCode: "io", failureMessage: "gone")]
        var notGrown = LuskoFlashProgressTests.record(exit: FlashExit.notExpanded.rawValue)
        notGrown.devices = [FlashDeviceRecord(dev: "disk4", verified: true, completed: true, notExpandedCode: "expand_nobody")]
        let runs: [(String, FlashRunRecord, [String])] = [
            ("refused boot", LuskoFlashProgressTests.record(exit: FlashExit.refused.rawValue, error: ("boot", "disk4 was refused: boot", 0)), []),
            ("refused, no reason", LuskoFlashProgressTests.record(exit: FlashExit.refused.rawValue), []),
            ("identity changed", LuskoFlashProgressTests.record(exit: FlashExit.identityMismatch.rawValue), []),
            ("drive stopped", LuskoFlashProgressTests.record(exit: FlashExit.ioError.rawValue, error: ("io", "", 0)), []),
            ("drive stopped with a reason", LuskoFlashProgressTests.record(exit: FlashExit.ioError.rawValue, error: ("io", "EIO", 0)), []),
            ("write stopped early", LuskoFlashProgressTests.record(exit: FlashExit.cancelledOrShortInput.rawValue), []),
            ("write stopped early with a reason", LuskoFlashProgressTests.record(exit: FlashExit.cancelledOrShortInput.rawValue, error: ("short", "EOF", 0)), []),
            ("validation failed", LuskoFlashProgressTests.record(exit: FlashExit.verifyMismatch.rawValue), []),
            ("helper rejected its instructions", LuskoFlashProgressTests.record(exit: FlashExit.usage.rawValue, phase: "write"), []),
            ("helper stopped unexpectedly", LuskoFlashProgressTests.record(exit: 99, phase: "write"), []),
            ("helper did not start", LuskoFlashProgressTests.record(exit: 1), []),
            ("image unreadable before the write", LuskoFlashProgressTests.record(exit: 1, source: "disk gone"), []),
            ("account is not an administrator", LuskoFlashProgressTests.record(exit: 1, stderr: "lusko is not in the sudoers file"), []),
            ("cancelled by the person", LuskoFlashProgressTests.record(exit: FlashExit.ok.rawValue, cancel: true), []),
            ("partly written to several drives", partial, ["disk4", "disk5"]),
            ("grown partition not found", notGrown, []),
        ]
        let outcomeEnglish = runs.filter { item in
            pair { outcome(item.1, item.2).detail }.en == pair { outcome(item.1, item.2).detail }.de
        }.map(\.0)
        suite.expect(outcomeEnglish.isEmpty, "Flash log: every outcome card sentence reads German in German (still English: \(outcomeEnglish))")
        let devices = pair { outcome(LuskoFlashProgressTests.record(exit: 0), ["disk4", "disk5"]).devices.map(\.detail).joined(separator: "|") }
        suite.expect(devices.de == "Für dieses Laufwerk wurde kein Ergebnis gemeldet.|Für dieses Laufwerk wurde kein Ergebnis gemeldet." && devices.en != devices.de,
                     "Flash log: each drive of several says what it has to report, in German")
        suite.expect(de { outcome(partial, ["disk4", "disk5"]).detail }.hasPrefix("Stick B ist fehlgeschlagen und nur teilweise geschrieben: Es funktioniert nicht mehr, bis es erneut geschrieben wird. Die anderen Laufwerke wurden geschrieben und geprüft."),
                     "Flash log: a partly written drive names the drive that failed and the others")

        // The backup's steps, in the log and on the progress rows
        let stages: [BackupStage] = [.preflight, .reading, .shrinking, .compressing, .verifying, .finishing]
        let stageEnglish = stages.filter { stage in pair { BackupStageRows.title(stage) }.en == pair { BackupStageRows.title(stage) }.de }.map(\.rawValue)
        suite.expect(stageEnglish.isEmpty, "Backup: every step's title reads German in German (still English: \(stageEnglish))")
        suite.expect(de { BackupStageRows.title(.reading) } == "Laufwerk wird gelesen", "Backup: reading the drive is German")
        let cancelled = pair { BackupCoordinator.logLine(.cancelled(BackupCancellation(stage: .reading, keptImages: ["a.img"]))) }
        suite.expect(cancelled.en == "cancelled during reading, kept 1 image(s)" && cancelled.de == "abgebrochen bei Lesen des Laufwerks, 1 Abbild(er) behalten",
                     "Backup: a cancelled backup's log line reads German, with the step named in German")
        let completed = BackupCompletion(artifactPath: "/Backups/pi.img.xz", artifactBytes: 1, artifactSHA256: "a", imageSHA256: "b", imageBytes: 1,
                                         format: .imgXz, sourceMediaBytes: 1, shrunk: true, shrinkNote: nil, repaired: false,
                                         checksumPath: "c", metaPath: "m", keptImages: [])
        let done = pair { BackupCoordinator.logLine(.completed(completed)) }
        suite.expect(done.en == "complete, pi.img.xz, shrunk true, repaired false" && done.de == "fertig, pi.img.xz, verkleinert ja, repariert nein",
                     "Backup: a finished backup's log line reads German, with yes and no")
        let failed = BackupFailure(stage: .shrinking, reason: .io("disk full"), keptImages: [])
        let failedLine = pair { BackupCoordinator.logLine(.failed(failed)) }
        suite.expect(failedLine.de.hasPrefix("fehlgeschlagen bei Verkleinern der Linux-Partition: ") && failedLine.en.hasPrefix("failed during shrinking: "),
                     "Backup: a failed backup's log line reads German up to the message (a free-text .io message passes through)")

        // The Flash log sheet's own words are checked in `toolPageWords`; its count line is a format
        suite.expect(de { String(format: LuskoToolWords.text("%d lines"), 3) } == "3 Zeilen" && en { String(format: LuskoToolWords.text("%d lines"), 3) } == "3 lines",
                     "Flash log: the line count reads German in German")
    }

    // MARK: The Flash backup screen, the image tools and the Renamer window

    /// The names of the items whose German reads the same as their English (so one that fell through shows up by name).
    private static func stillEnglish(_ items: [(String, () -> String)]) -> [String] {
        items.filter { item in
            let both = pair(item.1)
            return both.en == both.de
        }.map(\.0)
    }

    private static func backupAndTools(_ suite: TestSuite) {
        func de(_ make: () -> String) -> String { pair(make).de }
        func en(_ make: () -> String) -> String { pair(make).en }

        // The name checks and the format menu
        suite.expect(de { BackupNaming.problem("") ?? "" } == "Gib einen Namen für die Sicherung ein."
                        && de { BackupNaming.problem(".hidden") ?? "" } == "Der Name darf nicht mit einem Punkt beginnen."
                        && de { BackupNaming.problem("a/b") ?? "" } == "Der Name darf keinen Schrägstrich enthalten."
                        && en { BackupNaming.problem("a/b") ?? "" } == "The name cannot contain a slash."
                        && BackupNaming.problem("sandisk-2026") == nil,
                     "Backup: each name problem reads German, and a good name has none")
        let formats = BackupFormatMenu.groups.flatMap { $0 }
        suite.expect(formats.count == 11, "Backup: the format menu lists all eleven formats (\(formats.count))")
        let formatEnglish = stillEnglish(formats.map { format in (String(describing: format), { BackupFormatMenu.title(format) }) })
        suite.expect(formatEnglish.isEmpty, "Backup: every format name reads German in German (still English: \(formatEnglish))")
        suite.expect(de { BackupFormatMenu.title(.tarXz) } == "Tar-Archiv, xz (.tar.xz)" && en { BackupFormatMenu.title(.tarXz) } == "Tar archive, xz (.tar.xz)",
                     "Backup: a tar format keeps its extension and names the archive in German")

        // The progress line and the cancel note
        let progress = BackupProgress(stage: .reading, fraction: 0.4, overall: 0.4, bytesDone: 12_400_000_000, bytesTotal: 31_900_000_000, detail: nil)
        var rate = BackupRate()
        rate.add(progress, now: 0)
        var later = progress; later.bytesDone += 850_000_000
        rate.add(later, now: 4)
        let line = pair { BackupStageRows.line(later, rate: rate) }
        suite.expect(line.en.contains(" of ") && line.en.hasSuffix(" remaining") && line.de.contains(" von ") && line.de.contains("noch ") && !line.de.contains("remaining"),
                     "Backup: the progress line reads German (\(line.de))")
        let notes = [("cancel reading", { BackupStageRows.cancelNote(.reading) }), ("cancel later", { BackupStageRows.cancelNote(.compressing) })]
        suite.expect(stillEnglish(notes).isEmpty, "Backup: both cancel notes read German")

        // The space check on the Save as card
        let spaceLines: [(String, () -> String)] = [
            ("room, shrink", { BackupPreflightCopy.line(.proceed(shrink: true), freeBytes: 64_000_000_000, shrinkWanted: true)?.text ?? "" }),
            ("room, plain", { BackupPreflightCopy.line(.proceed(shrink: false), freeBytes: nil, shrinkWanted: false)?.text ?? "" }),
            ("no room to shrink", { BackupPreflightCopy.line(.withoutShrinkOnly(neededWithShrink: 40_000_000_000), freeBytes: nil, shrinkWanted: true)?.text ?? "" }),
            ("refused", { BackupPreflightCopy.line(.refuse(.spaceLow(neededBytes: 40_000_000_000, freeBytes: 1_000_000_000)), freeBytes: nil, shrinkWanted: true)?.text ?? "" }),
        ]
        suite.expect(stillEnglish(spaceLines).isEmpty, "Backup: every space check line reads German (still English: \(stillEnglish(spaceLines)))")
        suite.expect(de { BackupPreflightCopy.line(.proceed(shrink: true), freeBytes: 64_000_000_000, shrinkWanted: true)?.text ?? "" }
                        == "Es ist Platz zum Sichern und Verkleinern. Am Ziel sind 64 GB frei.",
                     "Backup: the space check names the free space in German")

        // Why the preflight, the pipeline and the read refused or failed
        let refusals: [BackupPreflightRefusal] = [.busy, .destinationMissing, .destinationNotWritable, .destinationOnSource,
                                                 .spaceLow(neededBytes: 40_000_000_000, freeBytes: 1_000_000_000), .spaceUnknown, .badName]
        let refusalEnglish = stillEnglish(refusals.map { refusal in (String(describing: refusal), { refusal.message }) })
        suite.expect(refusalEnglish.isEmpty, "Backup: every preflight refusal reads German (still English: \(refusalEnglish))")
        let writer: [BackupRawWriterError] = [.io(ENOSPC), .io(5), .sizeMismatch(expected: 10, got: 9), .toolHashMismatch(app: "a", tool: "b")]
        var reasons: [(String, BackupFailureReason)] = refusals.map { ("preflight \($0)", .preflight($0)) }
        reasons += [("shrinkDoesNotFit", .shrinkDoesNotFit(neededBytes: 40_000_000_000)), ("shrink", .shrink("x")), ("compress", .compress("x")),
                    ("verify", .verify("x")), ("read busy", .read(.tool(code: "busy", message: "helper text", exit: 5))),
                    ("read noResult", .read(.noResult(exit: 1, detail: "d"))), ("read notAuthorised", .read(.notAuthorised)),
                    ("read launch", .read(.launch("x"))), ("read destinationFull", .read(.destinationFull(freeBytes: 1)))]
        reasons += writer.map { ("writer \($0)", .read(.writer($0))) }
        let reasonEnglish = stillEnglish(reasons.map { item in (item.0, { BackupMessages.describe(item.1) }) })
        suite.expect(reasonEnglish.isEmpty, "Backup: every failure message reads German (still English: \(reasonEnglish))")
        suite.expect(de { BackupMessages.describe(.read(.noResult(exit: 9, detail: "d"))) } == "Der Lese-Helfer hat angehalten, ohne fertig zu werden (Exit 9). Das Laufwerk wurde nicht verändert."
                        && de { BackupMessages.describe(.read(.writer(.sizeMismatch(expected: 10, got: 9)))) } == "Das Laufwerk hat 9 Byte geliefert, erwartet waren 10."
                        && en { BackupMessages.describe(.read(.writer(.sizeMismatch(expected: 10, got: 9)))) } == "The drive delivered 9 bytes, expected 10.",
                     "Backup: a failure message keeps its numbers, in both languages")
        let helperText = pair { BackupMessages.describe(.read(.tool(code: "other", message: "the helper said no", exit: 3))) }
        suite.expect(helperText.en == "the helper said no" && helperText.de == "the helper said no",
                     "Backup: the helper's own text is passed on untouched")
        let shrinkFailures: [LuskoFlashShrinkFailure] = [
            .spaceLow(neededBytes: 1_000_000_000), .outputIsInput, .cannotRead("a.img"), .helperMissing("resize2fs"), .fsck(exit: 4),
            .minimumSizeUnreadable, .resize(exit: 1), .resizedSizeWrong(expected: 1, actual: 2), .postCheck(exit: 4),
            .imageSizeWrong(expected: 1, actual: 2), .notLarger]
        let shrinkEnglish = stillEnglish(shrinkFailures.map { failure in (String(describing: failure), { BackupMessages.describe(failure) }) })
        suite.expect(shrinkEnglish.isEmpty, "Backup: every shrink failure reads German (still English: \(shrinkEnglish))")
        let refused: [LuskoFlashShrinkRefusal] = [.noPartitionTable, .hybridMBR, .gptInvalid(.badSignature), .unsupportedSectorSize(4096), .noPartitions,
                                                  .logicalPartitions, .overlappingPartitions, .partitionBeyondImage, .notExt(.btrfs), .rootNotLast,
                                                  .journalDevice, .extLargerThanPartition]
        let refusedEnglish = stillEnglish(refused.map { refusal in (String(describing: refusal), { refusal.words }) })
        suite.expect(refusedEnglish.isEmpty, "Backup: every reason an image cannot be shrunk reads German (still English: \(refusedEnglish))")
        suite.expect(de { LuskoFlashShrinkRefusal.notExt(.btrfs).words } == "Die letzte Partition ist btrfs, und nur ext2, ext3 und ext4 lassen sich verkleinern.",
                     "Backup: a refusal names the filesystem and keeps it as it is")

        // The result screen, through the code that builds it
        func completion(format: BackupArchiveFormat, shrunk: Bool, repaired: Bool = false, note: String? = nil, kept: [String] = []) -> BackupResult {
            .completed(BackupCompletion(artifactPath: "/Backups/pi.img.xz", artifactBytes: 3_100_000_000, artifactSHA256: "ab12", imageSHA256: "cd34",
                                        imageBytes: 5_000_000_000, format: format, sourceMediaBytes: 31_900_000_000, shrunk: shrunk, shrinkNote: note,
                                        repaired: repaired, checksumPath: "c", metaPath: "m", keptImages: kept))
        }
        func texts(_ summary: BackupResultSummary) -> [String] {
            [summary.title, summary.detail] + summary.notices.flatMap { [$0.title, $0.detail] } + summary.facts.filter { !$0.technical }.flatMap { [$0.label, $0.value] }
        }
        let results: [(String, BackupResult)] = [
            ("img shrunk", completion(format: .img, shrunk: true)), ("img whole", completion(format: .img, shrunk: false)),
            ("xz shrunk, repaired, kept", completion(format: .imgXz, shrunk: true, repaired: true, kept: ["/Backups/pi.img"])),
            ("xz whole, not shrunk", completion(format: .imgXz, shrunk: false, note: "skipped")),
            ("cancelled", .cancelled(BackupCancellation(stage: .reading, keptImages: []))),
            ("cancelled, kept", .cancelled(BackupCancellation(stage: .compressing, keptImages: ["/Backups/pi.img"]))),
            ("failed", .failed(BackupFailure(stage: .compressing, reason: .compress("x"), keptImages: ["/Backups/pi.img"]))),
            ("busy", .failed(BackupFailure(stage: .reading, reason: .read(.tool(code: "busy", message: "m", exit: 5)), keptImages: []))),
            ("does not fit", .failed(BackupFailure(stage: .preflight, reason: .shrinkDoesNotFit(neededBytes: 40_000_000_000), keptImages: []))),
            ("not authorised", .failed(BackupFailure(stage: .reading, reason: .read(.notAuthorised), keptImages: []))),
        ]
        var resultEnglish: [String] = []
        for result in results {
            let both = pair { texts(BackupResultSummary.make(result.1)).joined(separator: "|") }
            let english = both.en.components(separatedBy: "|"), german = both.de.components(separatedBy: "|")
            if english.count != german.count { resultEnglish.append("\(result.0): count"); continue }
            for (index, pair) in zip(english, german).enumerated() where pair.0 == pair.1 {
                // The only words that read the same in both languages: a path, a file name and the SHA-256 label.
                if !pair.0.hasPrefix("/") && pair.0 != "pi.img" && pair.0 != "skipped" { resultEnglish.append("\(result.0) #\(index): \(pair.0)") }
            }
        }
        suite.expect(resultEnglish.isEmpty, "Backup: every result screen reads German in German (still English: \(resultEnglish))")
        let complete = pairOf { BackupResultSummary.make(completion(format: .imgXz, shrunk: true)) }
        suite.expect(complete.en.title == "Backup complete" && complete.de.title == "Sicherung abgeschlossen"
                        && complete.de.detail == "Gesichert als pi.img.xz (3.1 GB). Das Abbild darin ist 5 GB groß, verkleinert vom 31.9 GB großen Laufwerk."
                        && complete.en.detail == "Saved as pi.img.xz (3.1 GB). The image inside is 5 GB, shrunk from the 31.9 GB drive."
                        && complete.de.facts.map(\.label) == ["Ordner", "SHA-256", "Prüfsummendateien"],
                     "Backup: a finished backup's title, sentence and fact labels read German (\(complete.de.detail))")
        let toBig = pair { BackupResultSummary.make(results[8].1).title }
        suite.expect(toBig.en == "Not enough room to shrink" && toBig.de == "Nicht genug Platz zum Verkleinern",
                     "Backup: the shrink that does not fit is named in German")
        suite.expect(de { BackupResultSummary.make(results[4].1).detail } == "Das unfertige Abbild wurde gelöscht. Das Laufwerk wurde nicht verändert.",
                     "Backup: a cancelled read says the partial image was deleted, in German")

        // The log: the line of a failed backup now ends in German too, and the step lines name the step
        let failedWithReason = BackupFailure(stage: .compressing, reason: .read(.destinationFull(freeBytes: 1)), keptImages: [])
        let failedLine = pair { BackupCoordinator.logLine(.failed(failedWithReason)) }
        suite.expect(failedLine.de == "fehlgeschlagen bei Komprimieren: Am Ziel ist der Platz ausgegangen, daher wurde die Sicherung gestoppt und das unfertige Abbild gelöscht."
                        && failedLine.en.hasSuffix("the partial image deleted."),
                     "Backup: a failed backup's log line reads German to its end (\(failedLine.de))")
        let rows = [LuskoFlashScreensTests.readRow("disk9", registry: 41)]
        let runner = FakeBackupRunner(result: .failed(BackupFailure(stage: .reading, reason: .read(.destinationFull(freeBytes: 1)), keptImages: [])))
        runner.progress = [BackupProgress(stage: .reading, fraction: 0.5, overall: 0.2, bytesDone: 5, bytesTotal: 10, detail: nil)]
        var logged: [String] = []
        let lock = NSLock()
        let spoken = L10n.shared.language
        defer { L10n.shared.language = spoken }
        L10n.shared.language = .de
        let backup = BackupCoordinator(dependencies: BackupFlowDependencies(
            scanSources: { .drives(rows) }, makeRunner: { runner }, helperPath: "/bin/true", preflight: LuskoFlashScreensTests.environment(),
            shrinkAvailable: true, options: { FlashOptions() }, notifier: nil, today: { Date(timeIntervalSince1970: 1_792_140_000) },
            defaultFolder: "/b", log: { line in lock.lock(); logged.append(line); lock.unlock() }))
        backup.refresh()
        LuskoFlashScreensTests.wait("the drive list", suite) { backup.snapshot.rows.count == 1 }
        backup.select(drive: "disk9")
        backup.continueToSaveAs()
        LuskoFlashScreensTests.wait("the space check", suite) { backup.snapshot.preflight != nil }
        backup.confirm(); backup.start()
        LuskoFlashScreensTests.wait("the backup", suite) { backup.snapshot.step == .result }
        lock.lock(); let lines = logged; lock.unlock()
        suite.expect(lines.count == 3 && lines[1] == "Sicherung: Laufwerk wird gelesen"
                        && lines[2] == "Sicherung: fehlgeschlagen bei Lesen des Laufwerks: Am Ziel ist der Platz ausgegangen, daher wurde die Sicherung gestoppt und das unfertige Abbild gelöscht.",
                     "Backup: the steps and the failure the coordinator logs are German to the end (\(lines))")
        suite.expect(backup.snapshot.result.map { BackupResultSummary.make($0).title } == "Sicherung fehlgeschlagen",
                     "Backup: the result the screen shows is German")
        L10n.shared.language = spoken

        // The image tools: the input check, the typed size, the steps and each result
        suite.expect(de { FlashImageToolMath.inputProblem(path: "/a/pi.img.xz") ?? "" } == "Wähle ein unkomprimiertes Abbild (.img, .raw, .dd, .bin oder .dump). Entpacke eine .xz-, .gz- oder .zip-Datei zuerst."
                        && FlashImageToolMath.inputProblem(path: "/a/pi.img") == nil,
                     "Image tools: a compressed image is refused in German, an .img is not")
        let problems: [FlashImageToolMath.TargetProblem] = [.empty, .notANumber, .notLarger(minimumBytes: 6_000_000_000), .tooLarge]
        let problemEnglish = stillEnglish(problems.map { problem in (String(describing: problem), { problem.message }) })
        suite.expect(problemEnglish.isEmpty, "Image tools: every size problem reads German (still English: \(problemEnglish))")
        var titles: [(String, () -> String)] = []
        for kind in [FlashImageToolKind.shrink, .expand] {
            for phase in LuskoFlashShrinkPhase.allCases { titles.append(("\(kind) \(phase)", { FlashImageToolMath.title(phase, kind: kind) })) }
        }
        suite.expect(titles.count == 14 && stillEnglish(titles).isEmpty, "Image tools: every step title reads German in both tools (still English: \(stillEnglish(titles)))")
        suite.expect(de { FlashImageToolMath.title(.resize, kind: .shrink) } == "Das Dateisystem wird verkleinert"
                        && de { FlashImageToolMath.title(.resize, kind: .expand) } == "Dateisystem wird vergrößert"
                        && de { FlashImageToolMath.title(.readDisk, kind: .shrink) } == "Laufwerk wird gelesen",
                     "Image tools: the steps of the two tools are told apart in German")
        let report = LuskoFlashShrinkReport(inputBytes: 6_000_000_000, outputBytes: 3_000_000_000, blockSize: 4096, blocksBefore: 2, blocksAfter: 1)
        let repairedReport = { () -> LuskoFlashShrinkReport in var r = report; r.repaired = true; return r }()
        let shrinks: [(String, ShrinkImageResult)] = [
            ("shrunk", .shrunk(inputBytes: 6_000_000_000, outputBytes: 3_000_000_000, repaired: false, outputPath: "/a/pi-shrunk.img")),
            ("shrunk, repaired", .shrunk(inputBytes: 6_000_000_000, outputBytes: 3_000_000_000, repaired: true, outputPath: "/a/pi-shrunk.img")),
            ("already minimal", .alreadyMinimal), ("refused", .refused(message: LuskoFlashShrinkRefusal.noPartitions.message)),
            ("failed", .failed(message: "x")), ("cancelled", .cancelled)]
        let expands: [(String, LuskoFlashShrinkOutcome)] = [
            ("shrunk", .shrunk(report)), ("shrunk, repaired", .shrunk(repairedReport)), ("already", .alreadyMinimal),
            ("refused", .refused(.noPartitions)), ("failed", .failed(.notLarger)), ("cancelled", .cancelled)]
        var toolEnglish: [String] = []
        for item in shrinks {
            let both = pair { let r = FlashImageToolMath.result(shrink: item.1); return r.title + "|" + r.detail }
            let a = both.en.components(separatedBy: "|"), b = both.de.components(separatedBy: "|")
            if a.count != 2 || b.count != 2 || a[0] == b[0] || (item.0 != "failed" && a[1] == b[1]) { toolEnglish.append("shrink \(item.0)") }
        }
        for item in expands {
            let both = pair { let r = FlashImageToolMath.result(expand: item.1, output: "/a/pi-expanded.img"); return r.title + "|" + r.detail }
            let a = both.en.components(separatedBy: "|"), b = both.de.components(separatedBy: "|")
            if a.count != 2 || b.count != 2 || a[0] == b[0] || a[1] == b[1] { toolEnglish.append("expand \(item.0)") }
        }
        suite.expect(toolEnglish.isEmpty, "Image tools: every result reads German in German (still English: \(toolEnglish))")
        let shrunk = pairOf { FlashImageToolMath.result(shrink: shrinks[1].1) }
        suite.expect(shrunk.en.title == "Image shrunk" && shrunk.de.title == "Abbild verkleinert"
                        && shrunk.de.detail == "Von 6 GB auf 3 GB verkleinert. Die Originaldatei bleibt unverändert. Das Dateisystem musste zuerst repariert werden, daher können bereits beschädigte Daten verloren sein."
                        && shrunk.en.detail.hasPrefix("Shrunk from 6 GB to 3 GB. The original file is unchanged."),
                     "Image tools: a shrunk image says so in German, with the repair warning (\(shrunk.de.detail))")
        let expanded = pairOf { FlashImageToolMath.result(expand: expands[0].1, output: "/a/o.img") }
        suite.expect(expanded.en.title == "Image expanded" && expanded.de.title == "Abbild vergrößert"
                        && expanded.de.detail.hasPrefix("Von 6 GB auf 3 GB vergrößert. "),
                     "Image tools: an expanded image says so in German")
        suite.expect(pair { FlashImageToolMath.unavailable }.de == "Nicht verfügbar: Die Dateisystem-Werkzeuge sind in dieser Kopie von Lusko nicht enthalten."
                        && pair { FlashImageToolMath.unavailable }.en.hasPrefix("Not available: "),
                     "Image tools: the unavailable note reads German")

        // The coordinator: the result it stores, and the line it logs, while the app speaks German
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        L10n.shared.language = .de
        let fake = FakeImageToolRunner()
        fake.shrinkResult = .shrunk(inputBytes: 6_000_000_000, outputBytes: 3_000_000_000, repaired: false, outputPath: "/a/pi-shrunk.img")
        let tool = FlashImageToolCoordinator(available: true, makeRunner: { fake }, options: { FlashOptions() }, size: { _ in 6_000_000_000 })
        var toolLog: [String] = []
        tool.log = { toolLog.append($0) }
        tool.open(.shrink)
        tool.chooseInput(path: "/a/pi.img")
        tool.start()
        LuskoFlashScreensTests.wait("the shrink", suite) { tool.snapshot.result != nil }
        suite.expect(tool.snapshot.result?.title == "Abbild verkleinert" && tool.snapshot.result?.detail.hasPrefix("Von 6 GB auf 3 GB verkleinert.") == true,
                     "Image tools: the result the Shrink page shows is German")
        suite.expect(toolLog.count == 2 && toolLog[0] == ".img verkleinern: pi.img nach pi-shrunk.img"
                        && toolLog[1].hasPrefix(".img verkleinern: Abbild verkleinert. Von 6 GB auf 3 GB verkleinert."),
                     "Image tools: the Shrink .img log line ends in German (\(toolLog))")
        L10n.shared.language = .enUS
        let english = FlashImageToolCoordinator(available: true, makeRunner: { fake }, options: { FlashOptions() }, size: { _ in 6_000_000_000 })
        english.open(.shrink); english.chooseInput(path: "/a/pi.img"); english.start()
        LuskoFlashScreensTests.wait("the English shrink", suite) { english.snapshot.result != nil }
        suite.expect(english.snapshot.result?.title == "Image shrunk", "Image tools: in English the result is unchanged")
    }

    private static func renamerWindow(_ suite: TestSuite) {
        func de(_ make: () -> String) -> String { pair(make).de }
        func en(_ make: () -> String) -> String { pair(make).en }
        let S = LuskoRenamerStrings.self
        let controls: [(String, () -> String)] = [
            ("addFiles", { S.addFiles }), ("addFolderContents", { S.addFolderContents }), ("addFinderSelection", { S.addFinderSelection }),
            ("clear", { S.clear }), ("remove", { S.remove }), ("rename", { S.rename }), ("undoLast", { S.undoLast }), ("dropHint", { S.dropHint }),
            ("dropHintDetail", { S.dropHintDetail }), ("pickerMessage", { S.pickerMessage }), ("folderPickerMessage", { S.folderPickerMessage }),
            ("finderNothing", { S.finderNothing }), ("finderFailed", { S.finderFailed }), ("colOriginal", { S.colOriginal }), ("colNew", { S.colNew }),
            ("unchangedName", { S.unchangedName }), ("secFind", { S.secFind }), ("findField", { S.findField }), ("replaceField", { S.replaceField }),
            ("regexToggle", { S.regexToggle }), ("matchCaseToggle", { S.matchCaseToggle }), ("secCase", { S.secCase }), ("secAdd", { S.secAdd }),
            ("prefixField", { S.prefixField }), ("suffixField", { S.suffixField }), ("secNumber", { S.secNumber }), ("numberStart", { S.numberStart }),
            ("numberStep", { S.numberStep }), ("numberPadding", { S.numberPadding }), ("numberNote", { S.numberNote }), ("secDate", { S.secDate }),
            ("separator", { S.separator }), ("secOptions", { S.secOptions }), ("includeExtension", { S.includeExtension }),
            ("includeExtensionNote", { S.includeExtensionNote }),
        ]
        suite.expect(controls.count == 35, "Renamer: every control label of the window is checked (\(controls.count))")
        // "Format" is the same word in German; every other label must differ.
        let controlEnglish = stillEnglish(controls)
        suite.expect(controlEnglish.isEmpty, "Renamer: every control reads German in German (still English: \(controlEnglish))")
        var choices: [(String, () -> String)] = []
        for mode in LuskoRenamerCase.allCases { choices.append(("case \(mode)", { S.caseTitle(mode) })) }
        for position in LuskoRenamerPosition.allCases { choices.append(("position \(position)", { S.positionTitle(position) })) }
        for source in LuskoRenamerDateSource.allCases { choices.append(("date \(source)", { S.dateSourceTitle(source) })) }
        suite.expect(stillEnglish(choices).isEmpty, "Renamer: every menu choice reads German in German (still English: \(stillEnglish(choices)))")

        suite.expect(de { S.rename } == "Umbenennen" && en { S.rename } == "Rename"
                        && de { S.includeExtension } == "Dateiendung einbeziehen" && en { S.includeExtension } == "Include the extension",
                     "Renamer: Rename and Include the extension read German in German and stay English in English")
        // How it works names the controls by the labels the window shows
        let note = pair { S.settingsNote }
        suite.expect(note.de.contains("„\(de { S.includeExtension })“") && note.de.contains("„\(de { S.rename })“")
                        && !note.de.contains("Include the extension") && !note.de.contains("Rename"),
                     "Renamer: How it works names the controls by their German labels (\(note.de))")
        suite.expect(note.en.contains("\"\(en { S.includeExtension })\"") && note.en.contains("press \(en { S.rename })"),
                     "Renamer: in English, How it works names the English labels")

        // The messages the window shows
        let counts: [(String, () -> String)] = [
            ("no items", { S.summaryLine(changed: 0, problems: 0, total: 0) }), ("one", { S.summaryLine(changed: 1, problems: 0, total: 2) }),
            ("several, a problem", { S.summaryLine(changed: 3, problems: 1, total: 4) }), ("renamed 1", { S.renamed(1) }), ("renamed 3", { S.renamed(3) }),
            ("undone 1", { S.undone(1) }), ("undone 3", { S.undone(3) }), ("undo 1", { S.undoAvailable(1) }), ("undo 3", { S.undoAvailable(3) }),
            ("bad pattern", { S.badPattern("x") })]
        suite.expect(stillEnglish(counts).isEmpty, "Renamer: every count and message reads German (still English: \(stillEnglish(counts)))")
        suite.expect(de { S.summaryLine(changed: 3, problems: 1, total: 4) } == "3 Objekte werden umbenannt, 1 mit einem Problem"
                        && en { S.summaryLine(changed: 3, problems: 1, total: 4) } == "3 items will be renamed, 1 with a problem"
                        && de { S.renamed(1) } == "1 Objekt umbenannt." && de { S.renamed(3) } == "3 Objekte umbenannt."
                        && de { S.badPattern("(") } == "Das Suchmuster ist ungültig: (",
                     "Renamer: the counts keep their numbers")
        // The window clears its pattern error by this prefix, so it has to hold in both languages
        suite.expect(["en", "de"].allSatisfy { code in
            let text = (code == "en" ? pair { S.badPattern("oops") }.en : pair { S.badPattern("oops") }.de)
            let prefix = (code == "en" ? pair { S.badPattern("") }.en : pair { S.badPattern("") }.de)
            return text.hasPrefix(prefix) && prefix.count > 10
        }, "Renamer: a pattern error starts with the same words however it ends, so the window can tell it from other messages")

        // Why a name cannot be used, and why a run stops
        let problems: [LuskoRenamerProblem] = [.emptyName, .dotName, .badCharacter("/"), .badCharacter("\0"), .tooLong(300), .duplicateInBatch, .alreadyExists, .missing]
        let problemEnglish = stillEnglish(problems.map { problem in (String(describing: problem), { problem.text }) })
        suite.expect(problemEnglish.isEmpty, "Renamer: every name problem reads German (still English: \(problemEnglish))")
        suite.expect(de { LuskoRenamerProblem.badCharacter("/").text } == "Ein Name darf „/“ nicht enthalten"
                        && en { LuskoRenamerProblem.badCharacter("/").text } == "A name cannot contain \"/\""
                        && de { LuskoRenamerProblem.tooLong(300).text } == "Der Name hat 300 Byte; die Grenze liegt bei 255",
                     "Renamer: a name problem names the character and the numbers")
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("lusko-l10n-renamer-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = (dir as NSString).appendingPathComponent("IMG_1.jpg")
        try? "x".write(toFile: path, atomically: true, encoding: .utf8)
        var rules = LuskoRenamerRules()
        rules.findEnabled = true; rules.find = "IMG"; rules.replace = "Photo"
        let disk = LuskoRenamerDisk()
        let plan = LuskoRenamerPlanner.make(items: [LuskoRenamerItem(path: path, isDirectory: false, isPackage: false, created: nil, modified: nil)],
                                            rules: rules, fileSystem: disk)
        let stale = LuskoRenamerPlanner.make(items: [], rules: rules, fileSystem: disk)
        let refused = pair { if case .failed(let failure) = LuskoRenamerRunner.run(stale, fileSystem: disk) { return failure.message } else { return "" } }
        suite.expect(refused.en == "The preview has problems, so nothing was renamed." && refused.de == "Die Vorschau hat Probleme, daher wurde nichts umbenannt.",
                     "Renamer: a run with nothing to do is refused in German")
        try? FileManager.default.removeItem(atPath: path)
        let gone = pair { if case .failed(let failure) = LuskoRenamerRunner.run(plan, fileSystem: disk) { return failure.message } else { return "" } }
        suite.expect(gone.en == "IMG_1.jpg is no longer there. Nothing was renamed." && gone.de == "IMG_1.jpg ist nicht mehr da. Es wurde nichts umbenannt.",
                     "Renamer: a file that vanished before the run is named in German (\(gone.de))")
    }

    /// Words that are not written as one literal in a view: dates, tags, stored names and stored notes.
    private static func assembledWords(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000), earlier = now.addingTimeInterval(-30 * 86_400)
        func words() -> [String] {
            [FilerHistoryLook.dayLabel(earlier, now: now, calendar: calendar),
             FilerRunChange.moved.tag,
             FilerInboxRows.when(now.timeIntervalSince1970, now: now),
             LuskoToolWords.shownName("Default prompt"),
             LuskoToolWords.shownName("Restored version 2"),
             LuskoToolWords.shownName("My prompt"),
             LuskoToolWords.stored("The speech reader stopped (boom), so only the pictures and properties are used."),
             LuskoToolWords.stored(FilerSecretCheck.note + " (found in the name)"),
             LuskoFlashShrinkRefusal.notExt(.btrfs).words,
             FlashDisksPanel.tableName(nil)]
        }
        L10n.shared.language = .de
        let german = words()
        // The template Lusko made is named in the sentence that refuses to read a folder, so it takes its German too.
        var config = FilerConfig()
        config.templates = [FilerTemplate(id: "t1", name: "Default prompt", prompt: FilerTemplate.PromptRef(id: "p_main"), rules: nil)]
        var refusal = ""
        let prompts = FilerPromptStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lusko-locale-unused"))
        if case .failure(let problem) = FilerFolderRun.setup(folder: FilerFolder(id: "f1", path: "/x"), config: config, prompts: prompts) { refusal = problem.words }
        suite.expect(refusal == "Standard-Prompt hat keinen Ort für Dateien. Füge unter Vorlagen einen hinzu.", "assembled: a folder refusal names the default template in German (got \(refusal))")
        L10n.shared.language = .enUS
        let english = words()
        suite.expect(german[0].contains("Dezember") && english[0].contains("December"), "assembled: a date is written in the app's language (\(german[0]) / \(english[0]))")
        suite.expect(Array(german.dropFirst()) == ["VERSCHOBEN", "heute", "Standard-Prompt", "Wiederhergestellte Version 2", "My prompt",
                                                   "Die Spracherkennung wurde abgebrochen (boom), daher werden nur die Bilder und Eigenschaften verwendet.",
                                                   "Sieht aus, als enthielte sie ein Passwort oder einen Schlüssel, daher hat Filer sie nicht gesendet. (gefunden in: name)",
                                                   "Die letzte Partition ist btrfs, und nur ext2, ext3 und ext4 lassen sich verkleinern.", "Keine Partitionstabelle"],
                     "assembled: German (got \(german))")
        suite.expect(Array(english[1...5]) == ["MOVED", "today", "Default prompt", "Restored version 2", "My prompt"] && english[9] == "No partition table",
                     "assembled: the English is as it was (got \(english))")
    }

    /// A literal with words in it, handed straight to something that draws it, is English in every language: the three tools' views must
    /// look their words up. This reads the view sources, so it sees only these shapes, not a word passed on through a variable.
    private static func bareViewWords(_ suite: TestSuite) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Vorssaint/Lusko/Features")
        let shape = try! NSRegularExpression(pattern: #"(?:\b(?:Text|Button|Toggle|Label|TextField|FilerStatusTag)\(\s*(?:text:\s*)?|\.(?:help|accessibilityLabel)\(|\b(?:label|title):\s*)"((?:[^"\\]|\\\([^()]*(?:\([^()]*\))?[^()]*\)|\\.)*)""#)
        // Units, and words that are the same in both languages.
        let same: Set<String> = ["GB", "MB", "Flash", "Filer"]
        var found: [String] = [], read = 0
        for folder in ["Filer/Surface", "Flash/Surface", "WebPortal/Surface"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? [] where name.hasSuffix(".swift") {
                guard let source = try? String(contentsOf: root.appendingPathComponent(folder).appendingPathComponent(name), encoding: .utf8) else { continue }
                read += 1
                for match in shape.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    // This row looks its own words up.
                    let line = source[source.lineRange(for: Range(match.range, in: source)!)]
                    if line.contains("FilerSettingTextRow(") { continue }
                    let literal = String(source[Range(match.range(at: 1), in: source)!])
                    let fixed = literal.replacingOccurrences(of: #"\\\([^()]*(\([^()]*\))?[^()]*\)"#, with: "", options: .regularExpression)
                    if fixed.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil, !same.contains(fixed), !fixed.hasPrefix("https://") { found.append("\(name): \(literal)") }
                }
            }
        }
        suite.expect(read > 20 && found.isEmpty, "views: no bare words (\(read) files read; bare: \(found))")
    }
}
