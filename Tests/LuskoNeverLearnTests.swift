// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps": `./build.sh --test-suite=lusko-never-learn`. The shared rule, the readers that ask it and the saved-item count.

import AppKit
import Foundation

enum LuskoNeverLearnTests {
    // The doubles the generated Strike side doors and the Command Bar's selection reader run against.

    final class Offers {
        struct Tap { func secureInputProbe() -> Bool { false } }
        struct Writer { func isComposing(pid: pid_t, budget: Double) -> Bool? { false } }
        let tap = Tap()
        let writer = Writer()
    }

    /// "Strike could not read this app, turn it off?"
    enum Question {
        static var asked: [String] = []
        static var asking = false
        static let keepTryingKey = "fixture"
        final class Defaults {
            static let standard = Defaults()
            func stringArray(forKey key: String) -> [String]? { nil }
            func dictionary(forKey key: String) -> [String: Any]? { nil }
            func set(_ value: Any?, forKey key: String) {}
        }
        typealias UserDefaults = Defaults
        enum InstalledApps { static func name(for id: String) -> String { id } }
        final class NSAlert {
            var messageText = ""
            var informativeText = ""
            func addButton(withTitle title: String) {}
            func runModal() -> NSApplication.ModalResponse { Question.asked.append(messageText); return .alertSecondButtonReturn }
        }
        enum LuskoWriterFeature { static func sync() {} }
    }

    final class OptIn {
        struct App {
            var bundleIdentifier: String?
            var processIdentifier = ProcessInfo.processInfo.processIdentifier
            var localizedName: String? = "App"
            var executableURL: URL?
        }
        final class Workspace {
            static let shared = Workspace()
            var frontmostApplication: App?
        }
        typealias NSWorkspace = Workspace
        var provider: () -> (strikeOn: Bool, optIns: [String: Bool], rules: [String: LuskoWriterMode]) = { (true, [:], [:]) }
        var flaggedBundles = [Int32: String]()
        var notOurs = Set<Int32>()
        var woken = Set<Int32>()
        var unsupported = Set<String>()
        var switched: [Bool] = []
        static func isElectron(bundleID: String) -> Bool { true }
        func writesWithKeys(bundleID: String) -> Bool { false }
        func wake(pid: Int32) {}
        func isOn(pid: Int32) -> Bool { false }
        func set(pid: Int32, on: Bool) -> LuskoWriterAXOptIn.SetOutcome { switched.append(on); return .accepted }
        func publishActive() {}
        func persist() {}
    }

    enum Selection {
        static let maximumLength = 20_000
        static var reads = 0
        static func AXIsProcessTrusted() -> Bool { true }
        struct App {
            var bundleIdentifier: String?
            var processIdentifier: pid_t = 7
        }
        final class Workspace {
            static let shared = Workspace()
            var frontmostApplication: App?
        }
        typealias NSWorkspace = Workspace
        enum SelectedTextReader {
            static func read(processID: pid_t) -> (text: String, fromTextMarkers: Bool)? {
                Selection.reads += 1
                return ("secret words", false)
            }
        }
    }

    static func run(_ suite: TestSuite) {
        let name = "vorss.tests.never-learn"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        builtIn(suite, defaults)
        personList(suite, defaults)
        copies(suite, defaults)
        frontApps(suite)
        readers(suite, defaults)
        saved(suite, defaults)
        sideDoors(suite)
        settingsPage(suite)
    }

    /// Lusko settings › Never learn from these apps: what finds it in the Settings search, and how the page counts.
    private static func settingsPage(_ suite: TestSuite) {
        let original = L10n.shared.language
        defer { L10n.shared.language = original }
        for (language, title) in [(AppLanguage.enUS, "Never learn from these apps"), (.de, "Nie von diesen Apps lernen")] {
            L10n.shared.language = language
            let page = SettingsPage.mixer("neverLearn")
            let indexed = LuskoSearchTerms.attach([
                SettingsSearchItem(id: .page(page), destination: FeatureSettingsDestination(page),
                                   title: LuskoNeverLearnStrings.current.pageTitle, icon: "hand.raised"),
            ])
            for query in ["exclude", "password", "privacy", "ignore", "never learn", "Passwort", "Datenschutz", title] {
                let found = SettingsSearchSupport.groupedMatchingItems(query: query, items: indexed, isAvailable: { _ in true }).flatMap {
                    ($0.parentMatches ? [$0.pageItem.title] : []) + $0.suggestions.map(\.title)
                }
                suite.expect(found == [title], "never learn: \"\(query)\" finds the page once in \(language) (got \(found))")
            }
        }
        let en = LuskoNeverLearnStrings.for(.enUS), de = LuskoNeverLearnStrings.for(.de)
        suite.expect(en.deleteTitle(1) == "Delete 1 saved item from these apps" && en.deleteTitle(12) == "Delete 12 saved items from these apps"
                        && de.deleteTitle(1) == "1 gespeicherten Eintrag aus diesen Apps löschen"
                        && en.confirmTitle(12) == "Delete 12 saved items?" && en.deletedText(1) == "Deleted 1 saved item.",
                     "never learn: deleting says how many")
    }

    /// The paths that read or write an app's field without going through `resolve`, and the Command Bar's selection.
    private static func sideDoors(_ suite: TestSuite) {
        let covered = "com.bitwarden.desktop", other = "com.apple.mail"
        let offers = Offers()
        suite.expect(offers.offerBlock(bundleID: covered, pid: 1) == LuskoWriterOfferSkip.excludedApp
                        && offers.offerBlock(bundleID: other, pid: 1) == nil, "never learn: Strike offers no change in a covered app")
        suite.expect(Question.appExcluded(covered) && !Question.appExcluded(other), "never learn: Strike types no keys into a covered app")
        Question.asked = []
        Question.askToTurnOff(covered)
        suite.expect(Question.asked.isEmpty, "never learn: Strike asks nothing about a covered app")
        Question.askToTurnOff(other)
        suite.expect(Question.asked.count == 1, "never learn: it still asks about another app")

        let optIn = OptIn()
        OptIn.Workspace.shared.frontmostApplication = .init(bundleIdentifier: covered)
        optIn.apply()
        suite.expect(optIn.switched.isEmpty, "never learn: a covered app's accessibility tree is not switched on")
        OptIn.Workspace.shared.frontmostApplication = .init(bundleIdentifier: "com.example.electron")
        optIn.apply()
        suite.expect(optIn.switched == [true], "never learn: another app's still is")
        optIn.flaggedBundles = [ProcessInfo.processInfo.processIdentifier: covered]
        optIn.switched = []
        OptIn.Workspace.shared.frontmostApplication = nil
        optIn.apply()
        suite.expect(optIn.switched == [false] && optIn.flaggedBundles.isEmpty, "never learn: one switched on before is switched back")

        Selection.reads = 0
        Selection.Workspace.shared.frontmostApplication = .init(bundleIdentifier: covered)
        suite.expect(Selection.readSelection().text.isEmpty && Selection.reads == 0,
                     "never learn: the Command Bar reads no selection from a covered app")
        Selection.Workspace.shared.frontmostApplication = .init(bundleIdentifier: other)
        suite.expect(Selection.readSelection().text == "secret words" && Selection.reads == 1,
                     "never learn: it still reads one from another app")
    }

    private static func builtIn(_ suite: TestSuite, _ defaults: UserDefaults) {
        for id in ["com.nordsec.nordpass", "com.NordSec.NordPass", "com.sibersystems.RoboFormMac", "COM.SIBERSYSTEMS.ROBOFORMMAC",
                   "in.sinew.Enpass-Desktop", "IN.SINEW.ENPASS-DESKTOP", "com.1password.1password", "com.agilebits.onepassword7",
                   "com.bitwarden.desktop", "com.lastpass.LastPass", "com.lastpass.lastpassmacdesktop", "org.keepassxc.keepassxc",
                   "org.keepassx.keepassxc", "me.proton.pass.electron", "com.hicknhacksoftware.MacPass", "com.apple.Passwords",
                   "com.apple.keychainaccess", "com.markmcguill.strongbox.mac", "com.dashlane.Dashlane", "com.enpass.Enpass",
                   // Helpers.
                   "com.bitwarden.desktop.helper", "com.apple.Passwords.MenuBarExtra"] {
            suite.expect(LuskoNeverLearn.covers(id, in: defaults) && LuskoNeverLearn.isPasswordManager(id), "never learn: \(id) is built in")
        }
        for id in ["com.apple.TextEdit", "com.bitwarden.desktopx", "com.apple.PasswordsX", "com.google.Chrome"] {
            suite.expect(!LuskoNeverLearn.covers(id, in: defaults), "never learn: \(id) is not covered")
        }
        suite.expect(!LuskoNeverLearn.covers(nil, in: defaults) && !LuskoNeverLearn.covers("", in: defaults),
                     "never learn: no name is not covered")
        suite.expect(LuskoNeverLearn.refusesSending(nil, in: defaults) && LuskoNeverLearn.refusesSending("", in: defaults)
                        && !LuskoNeverLearn.refusesSending("com.apple.TextEdit", in: defaults),
                     "never learn: an app with no name is never sent from")
        suite.expect(LuskoNeverLearn.installedPasswordManagers(scanned: ["com.apple.TextEdit", "com.bitwarden.desktop"],
                                                               isInstalled: { $0 == "com.apple.keychainaccess" || $0 == "com.bitwarden.desktop" })
                        == ["com.bitwarden.desktop", "com.apple.keychainaccess"],
                     "never learn: the installed password managers, each once")
    }

    private static func personList(_ suite: TestSuite, _ defaults: UserDefaults) {
        var posted = 0
        let observer = NotificationCenter.default.addObserver(forName: LuskoNeverLearn.didChangeNotification, object: nil, queue: nil) { _ in posted += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        LuskoNeverLearn.add("com.google.Chrome", in: defaults)
        LuskoNeverLearn.add("com.google.chrome", in: defaults)
        LuskoNeverLearn.add("com.bitwarden.desktop", in: defaults)
        suite.expect(LuskoNeverLearn.apps(in: defaults) == ["com.google.Chrome"] && posted == 1,
                     "never learn: an app is added once, a built-in not at all")
        suite.expect(LuskoNeverLearn.covers("COM.GOOGLE.CHROME", in: defaults)
                        && !LuskoNeverLearn.covers("com.google.Chrome.app.abc", in: defaults),
                     "never learn: a listed app is matched exactly, ignoring case")
        LuskoNeverLearn.remove("COM.google.Chrome", in: defaults)
        suite.expect(LuskoNeverLearn.apps(in: defaults).isEmpty && !LuskoNeverLearn.covers("com.google.Chrome", in: defaults) && posted == 2,
                     "never learn: a removed app is no longer covered")
        defaults.set("com.apple.TextEdit", forKey: LuskoNeverLearn.appsKey)
        suite.expect(LuskoNeverLearn.apps(in: defaults).isEmpty && LuskoNeverLearn.covers("com.bitwarden.desktop", in: defaults),
                     "never learn: a malformed list leaves the built-ins")
        defaults.set([7, "", "  ", "com.apple.TextEdit"] as [Any], forKey: LuskoNeverLearn.appsKey)
        suite.expect(LuskoNeverLearn.apps(in: defaults) == ["com.apple.TextEdit"], "never learn: bad entries are ignored")
        defaults.removeObject(forKey: LuskoNeverLearn.appsKey)
    }

    private static func copies(_ suite: TestSuite, _ defaults: UserDefaults) {
        func refuses(_ source: String? = nil, _ front: Set<String> = [], _ url: String? = nil) -> Bool {
            LuskoNeverLearn.refusesCopy(declaredSource: source, frontApps: front, sourceURL: url, in: defaults)
        }
        suite.expect(refuses(" com.bitwarden.desktop "), "never learn: a copy that names a covered app is refused")
        suite.expect(refuses(nil, ["com.apple.TextEdit", "org.keepassxc.keepassxc"]), "never learn: one covered app in front refuses the copy")
        suite.expect(!refuses("com.apple.TextEdit", ["com.apple.TextEdit"], "https://example.com/a"), "never learn: any other copy is kept")
        for url in ["chrome-extension://abcdef/popup.html", "https://vault.bitwarden.com/#/vault", "https://vault.bitwarden.eu/",
                    "https://my.1password.com/app", "https://lastpass.com/vault", "https://app.dashlane.com/x", "https://pass.proton.me/u/0",
                    "https://app.nordpass.com", "https://keepersecurity.com/vault"] {
            suite.expect(refuses(nil, [], url), "never learn: a copy from \(url) is refused")
        }
        for url in ["https://bitwarden.com/help", "https://not1password.com", "https://lastpass.com.example.org"] {
            suite.expect(!refuses(nil, [], url), "never learn: a copy from \(url) is kept")
        }
    }

    private static func frontApps(_ suite: TestSuite) {
        var log = LuskoFrontAppLog()
        log.note("a", at: 0)
        log.note("b", at: 10)
        log.note("c", at: 11)
        suite.expect(log.apps(at: 12) == ["a", "b", "c"], "never learn: every app in front over the last three seconds")
        suite.expect(log.apps(at: 13.5) == ["b", "c"], "never learn: one left before the window opened is dropped")
        suite.expect(log.apps(at: 100) == ["c"], "never learn: the app still in front stays")
    }

    private static func readers(_ suite: TestSuite, _ defaults: UserDefaults) {
        LuskoNeverLearn.add("com.apple.TextEdit", in: defaults)
        defer { defaults.removeObject(forKey: LuskoNeverLearn.appsKey) }
        func mayRead(_ types: [String] = [], _ source: String? = nil, _ front: Set<String> = []) -> Bool {
            LuskoDLClipboardPolicy.mayRead(types: types, declaredSource: source, frontApps: front, sourceURL: nil, defaults: defaults)
        }
        suite.expect(mayRead(["public.utf8-plain-text"], nil, ["com.apple.Safari"]), "never learn: the Downloader reads an ordinary copy")
        suite.expect(!mayRead([], "org.keepassxc.keepassxc") && !mayRead([], nil, ["com.apple.TextEdit"])
                        && !mayRead(["org.nspasteboard.ConcealedType"]) && !mayRead(["org.nspasteboard.TransientType"]),
                     "never learn: the Downloader leaves covered, concealed and transient copies alone")
        func banner(_ app: String) -> NotchSystemNotification {
            NotchSystemNotification(id: UUID(), content: .init(app: app, title: "t", subtitle: "", body: "b"), received: Date(), canOpen: false)
        }
        let kept = NotchNotificationSupport.mirrored([banner("Bitwarden"), banner("Mail"), banner("Unknown")],
                                                     sources: ["Bitwarden": "com.bitwarden.desktop", "Mail": "com.apple.mail"], defaults: defaults)
        suite.expect(kept.map(\.content.app) == ["Mail", "Unknown"], "never learn: the island drops a covered app's banner")
        let monitor = LuskoDeskMonitor(id: "m", name: "M", frame: LuskoDeskRect(x: 0, y: 0, width: 1000, height: 800),
                                       usable: LuskoDeskRect(x: 0, y: 0, width: 1000, height: 800))
        func window(_ app: String, _ id: CGWindowID) -> LuskoDeskLiveWindow {
            LuskoDeskLiveWindow(key: WindowLayoutWindowKey(processID: 1, processLaunchTime: 0, windowID: id), app: app, appName: app,
                                title: "Vault", frame: LuskoDeskRect(x: 10, y: 10, width: 200, height: 200), isFullScreen: false)
        }
        let saved = LuskoDeskPlacement.capture([window("com.bitwarden.desktop", 1), window("com.apple.mail", 2)],
                                                     monitors: [monitor], neverLearn: defaults)
        suite.expect(saved.map(\.title) == ["", "Vault"], "never learn: a desk setup keeps no title of a covered app")
        let rules = LuskoWriterAppRules.self
        let resolved = rules.resolve(bundleID: "com.apple.TextEdit", secureInput: false, ownWindowKey: false, autoDowngraded: false,
                                     userRules: ["com.apple.TextEdit": .automatic], globalDefault: .automatic, ownBundleID: "x",
                                     neverLearn: defaults)
        suite.expect(resolved == LuskoWriterResolution(mode: .off, source: .lockedPasswordManager),
                     "never learn: the shared list beats an explicit Strike rule")
        suite.expect(rules.isLocked("", in: defaults) && !rules.isLocked("com.apple.mail", in: defaults),
                     "never learn: Strike refuses an app with no name")
        let rows = rules.rows(userRules: ["com.apple.TextEdit": .automatic], ownBundleID: "x", neverLearn: defaults)
        suite.expect(rows.filter { $0.pattern == "com.apple.TextEdit" } == [.init(pattern: "com.apple.TextEdit", mode: .off, origin: .locked)],
                     "never learn: the Apps page shows a listed app locked")
        suite.expect(LuskoNoticedRules.isExcluded("com.apple.TextEdit", added: [], ownBundleID: nil, defaults: defaults)
                        && LuskoNoticedRules.isExcluded("com.nordsec.nordpass", added: [], ownBundleID: nil, defaults: defaults)
                        && !LuskoNoticedRules.isExcluded("com.apple.mail", added: [], ownBundleID: nil, defaults: defaults),
                     "never learn: Lusko noticed skips covered apps")
        let filters = LuskoClipImport.Filters.current(defaults)
        func entry(_ source: String) -> ClipboardHistoryEntry {
            var made = ClipboardHistoryEntry(text: "hello there")
            made.sourceBundleID = source
            return made
        }
        suite.expect(filters.skips(entry("com.apple.textedit")) && filters.skips(entry("com.sibersystems.RoboFormMac"))
                        && !filters.skips(entry("com.apple.mail")), "never learn: the Organizer imports nothing from covered apps")
        var clip = LuskoClipPrivacy.Candidate(id: "1", column: "text", kindIsText: true, body: "hello there", cleanURL: nil,
                                              sourceBundleID: "com.apple.TextEdit", aiNever: false, inExcludedCollection: false)
        suite.expect(LuskoClipPrivacy.exclusion(for: clip, excludedApps: [], defaults: defaults) == .excludedApp,
                     "never learn: a saved clip of an app listed later is not sent to AI filing")
        clip.sourceBundleID = "com.nordsec.nordpass"
        suite.expect(LuskoClipPrivacy.exclusion(for: clip, excludedApps: [], defaults: defaults) == .passwordManager,
                     "never learn: a password manager's clip is not sent")
        clip.sourceBundleID = "com.apple.mail"
        suite.expect(LuskoClipPrivacy.exclusion(for: clip, excludedApps: [], defaults: defaults) == nil, "never learn: other clips are sent")
    }

    private static func saved(_ suite: TestSuite, _ defaults: UserDefaults) {
        let count = LuskoNeverLearn.savedItemCount(
            history: [("a", "com.bitwarden.desktop"), ("b", "com.apple.mail"), ("c", nil)],
            organizer: ["a", "d"], captures: ["org.keepassxc.keepassxc", nil, "com.apple.mail"], in: defaults)
        suite.expect(count == 3, "never learn: a clip held twice counts once, plus captures")
        organizer(suite, defaults)
    }

    private static func organizer(_ suite: TestSuite, _ defaults: UserDefaults) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vorss-never-learn-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let store = try? LuskoClipStore(directory: folder) else {
            suite.expect(false, "never learn: a store opens in a new temporary folder")
            return
        }
        defer { store.close() }
        for (body, source) in [("from the vault", "com.bitwarden.desktop"), ("from the mail", "com.apple.mail")] {
            var item = LuskoClipNewItem(origin: .capture, kind: .text, column: "text", classifierVersion: 1,
                                        contentHash: LuskoClipStore.contentHash(text: body), body: body, preview: body,
                                        copiedAt: Date(), upstreamID: "upstream-" + source, inUpstream: true)
            item.sourceBundleID = source
            item.pinnedAt = Date()
            _ = try? store.upsert(item)
        }
        let found = (try? store.itemsFromNeverLearnApps(in: defaults)) ?? []
        suite.expect(found.map(\.key) == ["upstream-com.bitwarden.desktop"], "never learn: the Organizer finds a covered app's rows")
        suite.expect((try? store.deleteNeverLearnItems(in: defaults)) == 1 && (try? store.itemsFromNeverLearnApps(in: defaults))?.isEmpty == true,
                     "never learn: and deletes them, pinned ones too")
        LuskoNeverLearn.add("com.apple.mail", in: defaults)
        defer { defaults.removeObject(forKey: LuskoNeverLearn.appsKey) }
        suite.expect((try? store.deleteNeverLearnItems(in: defaults)) == 1, "never learn: the other row was still there")
    }
}
