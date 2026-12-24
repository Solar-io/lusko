// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// WP-W / WPW-3: Strike's feature shell, app rules and settings model (docs/lusko/WPW-WRITER.md §5.1, §7, §8).
// Run with `./build.sh --test-suite=lusko-writer` (called from LuskoWriterTests.run, so no further upstream
// line is needed). Expected values are HARDCODED, never derived from the tables under test.
// Tests/LuskoWriterAppMutations.sh breaks each rule and names the test that must fail.

import Foundation

enum LuskoWriterAppTests {
    static let caseNames = [
        "testDescriptorClaims", "testDefaultsTableMatchesPlan", "testResolutionOrder", "testLockedPasswordManagers",
        "testUserRuleMatching", "testTerminalModes", "testAutoDowngrade", "testEditingUserRules", "testAppRows",
        "testSettingsLoad", "testRegisteredDefaults", "testStrikeNaming",
    ]
    static let expectedCases = 12

    static func run(_ suite: TestSuite) -> Int {
        let t = "LuskoWriterAppTests"
        suite.run("\(t).testDescriptorClaims") { descriptorClaims(suite) }
        suite.run("\(t).testDefaultsTableMatchesPlan") { defaultsTable(suite) }
        suite.run("\(t).testResolutionOrder") { resolutionOrder(suite) }
        suite.run("\(t).testLockedPasswordManagers") { lockedPasswordManagers(suite) }
        suite.run("\(t).testUserRuleMatching") { userRuleMatching(suite) }
        suite.run("\(t).testTerminalModes") { terminalModes(suite) }
        suite.run("\(t).testAutoDowngrade") { autoDowngrade(suite) }
        suite.run("\(t).testEditingUserRules") { editingUserRules(suite) }
        suite.run("\(t).testAppRows") { appRows(suite) }
        suite.run("\(t).testSettingsLoad") { settingsLoad(suite) }
        suite.run("\(t).testRegisteredDefaults") { registeredDefaults(suite) }
        suite.run("\(t).testStrikeNaming") { strikeNaming(suite) }
        return caseNames.count
    }

    private static let own = "com.example.mixer"

    private static func resolve(_ bundleID: String, secure: Bool = false, ownKey: Bool = false, downgraded: Bool = false,
                                rules: [String: LuskoWriterMode] = [:],
                                global: LuskoWriterMode = .automatic) -> LuskoWriterResolution {
        LuskoWriterAppRules.resolve(bundleID: bundleID, secureInput: secure, ownWindowKey: ownKey, autoDowngraded: downgraded,
                                    userRules: rules, globalDefault: global, ownBundleID: own)
    }

    // MARK: acceptance 1: the feature is claimed and reachable

    private static func descriptorClaims(_ suite: TestSuite) {
        let d = LuskoWriterFeature.descriptor
        suite.expect(d.id == "writer" && d.settingsPageID == "writer", "the feature id and the page id are both `writer`")
        suite.expect(d.panelSectionID == "writer", "the panel section is claimed (WPW-8); Surface/LuskoWriterPanelSection.swift makes it good, --config-validate checks the pair")
        suite.expect(d.availableByDefault == false, "ships uninstalled")
        suite.expect(d.permissions == [.accessibility], "Accessibility only; Input Monitoring is not needed")
        suite.expect(d.group == .mouseKeyboard && d.energy == .idle && !d.isInstanced, "group, energy, single instance")
        suite.expect(d.enabledKeys == ["mixer.writer.enabled"], "the master switch is the enable key")
        suite.expect(AppFeature.writer.rawValue == "writer", "the persisted id is `writer`")
        suite.expect(LuskoRegistry.kind(forID: "writer") != nil, "LuskoRegistry.all lists the feature")
        suite.expect(LuskoRegistry.settingsDestination(for: .writer).page == .mixer("writer"),
                     "the hub routes `writer` to its own Lusko page")
        suite.expect(LuskoRegistry.defaults["featureAvailable.writer"] as? Bool == false, "registered as uninstalled by default")
        suite.expect(LuskoRegistry.preferenceDefaults["mixer.writer.ask"] as? String == "whenWordsChange",
                     "Strike's preferences travel with the settings backup")
    }

    // MARK: acceptance 3: §7 table (with solar.io's Q5 override)

    private static func defaultsTable(_ suite: TestSuite) {
        suite.expect(LuskoWriterAppRules.passwordManagers == [
            "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
            "com.bitwarden.desktop", "com.dashlane.dashlanephonefinal", "com.lastpass.lastpassmacdesktop",
            "org.keepassxc.keepassxc", "in.sinew.Enpass-Desktop", "com.apple.Passwords", "com.apple.keychainaccess",
        ], "the password managers the Apps page lists")

        let table = LuskoWriterAppRules.shippedDefaults(ownBundleID: own)
        let off = table.filter { $0.mode == .off }.map(\.pattern)
        let manual = table.filter { $0.mode == .manual }.map(\.pattern)
        suite.expect(Set(off) == [
            // terminals
            "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
            "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
            // code editors and IDEs
            "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
            "dev.zed.Zed-Preview", "com.sublimetext.4", "com.sublimetext.3", "com.apple.dt.Xcode", "com.panic.Nova",
            "org.vim.MacVim", "org.gnu.Emacs", "com.jetbrains.*",
            // remote and VM screens
            "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.parallels.desktop.console", "com.vmware.fusion",
            "com.utmapp.UTM",
            // launcher and search apps (WPW-7 delta, spec 1)
            "com.apple.Spotlight", "com.raycast.macos", "com.runningwithcrayons.Alfred", "at.obdev.LaunchBar", "com.blacktree.Quicksilver",
            // Lusko itself
            own,
        ], "everything §7 lists as Off is Off")
        suite.expect(Set(manual) == ["com.apple.iWork.Numbers", "com.microsoft.Excel"], "spreadsheets are Manual")
        suite.expect(table.count == off.count + manual.count && table.count == 33, "no other shipped rule: got \(table.count)")
        suite.expect(LuskoWriterAppRules.globalDefault == .automatic, "the global default is Automatic (Q5), not the plan's Sentence-end")
        suite.expect(LuskoWriterSettings().defaultMode == .automatic, "a fresh settings value starts Automatic")

        // The table is what resolution uses, end to end.
        suite.expect(resolve("com.apple.Terminal") == LuskoWriterResolution(mode: .off, source: .shippedDefault), "Terminal is Off")
        suite.expect(resolve("com.jetbrains.intellij") == LuskoWriterResolution(mode: .off, source: .shippedDefault), "a JetBrains IDE is Off")
        suite.expect(resolve("com.microsoft.Excel") == LuskoWriterResolution(mode: .manual, source: .shippedDefault), "Excel is Manual")
        suite.expect(resolve(own) == LuskoWriterResolution(mode: .off, source: .shippedDefault), "Lusko itself is Off")
        suite.expect(resolve("com.tinyspeck.slackmacgap") == LuskoWriterResolution(mode: .automatic, source: .globalDefault),
                     "an app on no list gets the global default, Automatic")
    }

    // MARK: acceptance 2: resolution order

    private static func resolutionOrder(_ suite: TestSuite) {
        // 1 secure input beats everything, including an explicit user rule for the app.
        suite.expect(resolve("com.tinyspeck.slackmacgap", secure: true, rules: ["com.tinyspeck.slackmacgap": .automatic])
                        == LuskoWriterResolution(mode: .off, source: .secureInput), "secure input is Off whatever the user said")
        // 2 Strike's own window beats a user rule.
        suite.expect(resolve("com.tinyspeck.slackmacgap", ownKey: true, rules: ["com.tinyspeck.slackmacgap": .automatic])
                        == LuskoWriterResolution(mode: .off, source: .ownWindow), "Lusko's own key window is Off")
        // 4 user beats 5 shipped.
        suite.expect(resolve("com.microsoft.VSCode", rules: ["com.microsoft.VSCode": .sentenceEnd])
                        == LuskoWriterResolution(mode: .sentenceEnd, source: .userRule), "a user rule beats the shipped default")
        // 5 shipped beats 7 global.
        suite.expect(resolve("com.microsoft.Excel", global: .sentenceEnd)
                        == LuskoWriterResolution(mode: .manual, source: .shippedDefault), "a shipped default beats the global default")
        // 4 user beats 7 global.
        suite.expect(resolve("com.tinyspeck.slackmacgap", rules: ["com.tinyspeck.slackmacgap": .manual], global: .sentenceEnd)
                        == LuskoWriterResolution(mode: .manual, source: .userRule), "a user rule beats the global default")
        // 7 global follows the setting.
        suite.expect(resolve("com.tinyspeck.slackmacgap", global: .sentenceEnd)
                        == LuskoWriterResolution(mode: .sentenceEnd, source: .globalDefault), "the global default is whatever is set")
        suite.expect(resolve("com.tinyspeck.slackmacgap", global: .off)
                        == LuskoWriterResolution(mode: .off, source: .globalDefault), "a global Off is honoured")
        // The master switch is the first gate of the settings value.
        var s = LuskoWriterSettings()
        s.enabled = false
        suite.expect(s.resolve(bundleID: "com.tinyspeck.slackmacgap", secureInput: false, ownWindowKey: false,
                               autoDowngraded: false, ownBundleID: own) == LuskoWriterResolution(mode: .off, source: .masterOff),
                     "master switch off is Off everywhere")
        s.enabled = true
        suite.expect(s.resolve(bundleID: "com.tinyspeck.slackmacgap", secureInput: false, ownWindowKey: false,
                               autoDowngraded: false, ownBundleID: own).mode == .automatic, "master switch on resolves normally")
    }

    private static func lockedPasswordManagers(_ suite: TestSuite) {
        let rules: [String: LuskoWriterMode] = [
            "com.1password.1password": .automatic, "com.apple.*": .automatic, "com.bitwarden.*": .sentenceEnd, "*": .manual,
        ]
        for id in LuskoWriterAppRules.passwordManagers.sorted() {
            suite.expect(resolve(id, rules: rules, global: .automatic) == LuskoWriterResolution(mode: .off, source: .lockedPasswordManager),
                         "\(id) stays Off, locked, against an exact rule, a prefix rule and the global default")
            suite.expect(resolve(id.uppercased(), rules: rules) == LuskoWriterResolution(mode: .off, source: .lockedPasswordManager),
                         "\(id) is matched without regard to case")
            suite.expect(LuskoWriterAppRules.allowedModes(forPattern: id) == [.off], "\(id) offers only Off")
            suite.expect(LuskoWriterAppRules.setting(.automatic, forPattern: id, in: [:]) == nil, "\(id) cannot be given a rule")
            suite.expect(LuskoWriterAppRules.setting(.off, forPattern: id, in: [:]) == nil, "\(id) cannot be given any rule, not even Off")
        }
        // The shared rule locks more than the page lists, and nothing else.
        for id in ["com.1password.other", "com.nordsec.nordpass", "com.sibersystems.RoboFormMac", "me.proton.pass.electron"] {
            suite.expect(resolve(id, rules: [id: .automatic]).source == .lockedPasswordManager, "\(id) is locked")
        }
        suite.expect(resolve("com.example.other", rules: ["com.example.other": .manual]).mode == .manual, "another app keeps its rule")
        // Secure input and Strike's own window still report their own reason first.
        suite.expect(resolve("com.1password.1password", secure: true).source == .secureInput, "secure input is checked before the lock")
    }

    private static func userRuleMatching(_ suite: TestSuite) {
        let rules: [String: LuskoWriterMode] = ["com.acme.*": .manual, "com.acme.tool.*": .sentenceEnd, "com.acme.tool.pro": .off]
        suite.expect(resolve("com.acme.tool.pro", rules: rules).mode == .off, "an exact rule beats every prefix rule")
        suite.expect(resolve("com.acme.tool.lite", rules: rules).mode == .sentenceEnd, "the longest prefix rule wins")
        suite.expect(resolve("com.acme.other", rules: rules).mode == .manual, "a shorter prefix still matches")
        suite.expect(resolve("com.acmeish.app", rules: rules).source == .globalDefault, "a prefix needs its dot boundary as written")
        suite.expect(resolve("COM.ACME.TOOL.PRO", rules: rules).mode == .off, "matching ignores case")
        suite.expect(LuskoWriterAppRules.isValidPattern("com.jetbrains.*") && LuskoWriterAppRules.isValidPattern("com.a.b"), "valid patterns")
        suite.expect(!LuskoWriterAppRules.isValidPattern("") && !LuskoWriterAppRules.isValidPattern("*")
                        && !LuskoWriterAppRules.isValidPattern("com.*.x") && !LuskoWriterAppRules.isValidPattern("a b")
                        && !LuskoWriterAppRules.isValidPattern(" com.a") && !LuskoWriterAppRules.isValidPattern("com.**"),
                     "empty, bare star, middle star, spaces and double stars are not patterns")
        let parsed = LuskoWriterAppRules.parseUserRules(["com.a.b": "off", "com.c.d": "bogus", "bad pattern": "off", "com.e.f": 3])
        suite.expect(parsed == ["com.a.b": .off], "garbage entries are dropped: got \(parsed)")
        suite.expect(LuskoWriterAppRules.parseUserRules(nil).isEmpty, "no stored rules is an empty set")
    }

    private static func terminalModes(_ suite: TestSuite) {
        suite.expect(LuskoWriterAppRules.allowedModes(forPattern: "com.apple.Terminal") == [.off, .endingOnly],
                     "a terminal offers Off and Ending only")
        suite.expect(LuskoWriterAppRules.allowedModes(forPattern: "com.tinyspeck.slackmacgap") == [.automatic, .sentenceEnd, .manual, .off],
                     "an ordinary app offers the four modes and never Ending only")
        suite.expect(resolve("com.apple.Terminal", rules: ["com.apple.Terminal": .endingOnly])
                        == LuskoWriterResolution(mode: .endingOnly, source: .userRule), "the user may opt a terminal into Ending only")
        suite.expect(resolve("com.apple.Terminal", rules: ["com.apple.Terminal": .automatic])
                        == LuskoWriterResolution(mode: .off, source: .shippedDefault),
                     "a stored Automatic for a terminal is ignored: no spelling, no Automatic there")
        suite.expect(resolve("com.googlecode.iterm2", rules: ["com.googlecode.*": .manual]).mode == .off, "nor Manual (its paste path refuses terminals)")
        suite.expect(resolve("com.tinyspeck.slackmacgap", rules: ["com.tinyspeck.slackmacgap": .endingOnly]).source == .globalDefault,
                     "Ending only is meaningless outside a terminal and is ignored")
        suite.expect(LuskoWriterAppRules.setting(.automatic, forPattern: "com.apple.Terminal", in: [:]) == nil, "the page cannot store it either")
        suite.expect(LuskoWriterAppRules.setting(.endingOnly, forPattern: "com.apple.Terminal", in: [:]) == ["com.apple.Terminal": "endingOnly"],
                     "but can store Ending only")
    }

    private static func autoDowngrade(_ suite: TestSuite) {
        suite.expect(resolve("com.tinyspeck.slackmacgap", downgraded: true) == LuskoWriterResolution(mode: .manual, source: .autoDowngrade),
                     "an unwritable app drops from the global Automatic to Manual")
        suite.expect(resolve("com.tinyspeck.slackmacgap", downgraded: true, rules: ["com.tinyspeck.slackmacgap": .sentenceEnd]).mode == .manual,
                     "and from a user's Sentence-end")
        suite.expect(resolve("com.apple.Terminal", downgraded: true, rules: ["com.apple.Terminal": .endingOnly]).mode == .manual,
                     "and from Ending only")
        suite.expect(resolve("com.microsoft.VSCode", downgraded: true).mode == .off, "Off stays Off")
        suite.expect(resolve("com.microsoft.Excel", downgraded: true) == LuskoWriterResolution(mode: .manual, source: .shippedDefault),
                     "Manual stays Manual and keeps its own reason")
        suite.expect(resolve("com.tinyspeck.slackmacgap", downgraded: false).mode == .automatic, "no downgrade, no cap")
    }

    private static func editingUserRules(_ suite: TestSuite) {
        let one = LuskoWriterAppRules.setting(.manual, forPattern: "com.acme.App", in: [:])
        suite.expect(one == ["com.acme.App": "manual"], "a rule is stored as its raw value")
        let replaced = LuskoWriterAppRules.setting(.off, forPattern: "COM.ACME.APP", in: one ?? [:])
        suite.expect(replaced == ["COM.ACME.APP": "off"], "setting replaces an existing rule for the same app, ignoring case: got \(String(describing: replaced))")
        suite.expect(LuskoWriterAppRules.setting(.manual, forPattern: "bad pattern", in: [:]) == nil, "an invalid pattern is refused")
        suite.expect(LuskoWriterAppRules.removing("com.acme.app", from: ["com.acme.App": "manual", "x.y": "off"]) == ["x.y": "off"],
                     "removing ignores case and leaves the others")
    }

    private static func appRows(_ suite: TestSuite) {
        let rows = LuskoWriterAppRules.rows(userRules: [:], ownBundleID: own)
        suite.expect(rows.count == 10 + 33, "ten locked rows then the 33 shipped rules: got \(rows.count)")
        suite.expect(rows.prefix(10).allSatisfy { $0.origin == .locked && $0.mode == .off && $0.allowedModes == [.off] },
                     "password managers lead and are locked")
        suite.expect(rows.dropFirst(10).allSatisfy { $0.origin == .shipped }, "the rest are shipped")
        let user: [String: LuskoWriterMode] = [
            "com.microsoft.VSCode": .sentenceEnd, "com.acme.App": .manual, "com.1password.1password": .automatic,
            "com.apple.Terminal": .automatic,
        ]
        let changed = LuskoWriterAppRules.rows(userRules: user, ownBundleID: own)
        let code = changed.first { $0.pattern == "com.microsoft.VSCode" }
        suite.expect(code?.origin == .shippedChanged && code?.mode == .sentenceEnd, "a changed shipped rule shows the user's mode")
        let terminal = changed.first { $0.pattern == "com.apple.Terminal" }
        suite.expect(terminal?.origin == .shipped && terminal?.mode == .off, "a mode the app may not have is not shown")
        suite.expect(changed.last == LuskoWriterAppRules.Row(pattern: "com.acme.App", mode: .manual, origin: .custom), "the user's own app comes last")
        suite.expect(changed.filter { $0.pattern == "com.1password.1password" }.count == 1
                        && changed.first { $0.pattern == "com.1password.1password" }?.origin == .locked,
                     "a rule stored for a locked app is not shown and does not unlock it")
        suite.expect(changed.count == rows.count + 1, "one extra row, for the custom app")
    }

    // MARK: settings model

    private static func settingsLoad(_ suite: TestSuite) {
        // The harness sweeps this namespace's plists after a run (build.sh).
        let name = "com.vorssaint.tests.mixer-writer-app.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        let fresh = LuskoWriterSettings.load(from: defaults, localeIdentifier: "en_US")
        suite.expect(fresh == LuskoWriterSettings(), "an empty store loads the defaults")
        suite.expect(fresh.ask == .whenWordsChange && fresh.t2Enabled && fresh.hud && fresh.enabled, "default switches")
        suite.expect(fresh.t3Pause == 1.2, "the T3 pause defaults to 1.2 s")
        suite.expect(GlobalShortcut(storageValue: fresh.hotkey)?.keyCode == 5
                        && GlobalShortcut(storageValue: fresh.hotkey)?.modifiers == [.control, .option, .command],
                     "the Manual hotkey defaults to Control-Option-Command-G (G is key code 5; V, 9, is Clipboard History's)")

        defaults.set("never", forKey: LuskoWriterDefaults.askKey)
        defaults.set("manual", forKey: LuskoWriterDefaults.defaultModeKey)
        defaults.set(false, forKey: LuskoWriterDefaults.t2EnabledKey)
        defaults.set(2.5, forKey: LuskoWriterDefaults.t3PauseKey)
        defaults.set("en_GB", forKey: LuskoWriterDefaults.dialectKey)
        defaults.set(["com.acme.App": "off"], forKey: LuskoWriterDefaults.appRulesKey)
        let set = LuskoWriterSettings.load(from: defaults, localeIdentifier: "en_US")
        suite.expect(set.ask == .never && set.defaultMode == .manual && !set.t2Enabled && set.t3Pause == 2.5
                        && set.dialect == .enGB && set.userRules == ["com.acme.App": .off], "stored values load")

        defaults.set("sometimes", forKey: LuskoWriterDefaults.askKey)
        defaults.set("endingOnly", forKey: LuskoWriterDefaults.defaultModeKey)   // not a valid GLOBAL default
        defaults.set(99.0, forKey: LuskoWriterDefaults.t3PauseKey)
        defaults.set("klingon", forKey: LuskoWriterDefaults.dialectKey)
        defaults.set("not a shortcut", forKey: LuskoWriterDefaults.hotkeyKey)
        defaults.set("oops", forKey: LuskoWriterDefaults.appRulesKey)
        let bad = LuskoWriterSettings.load(from: defaults, localeIdentifier: "en_GB")
        suite.expect(bad.ask == .whenWordsChange, "garbage ask falls back")
        suite.expect(bad.defaultMode == .automatic, "Ending only is not a global default and falls back to Automatic")
        suite.expect(bad.t3Pause == 5.0, "an out-of-range pause is clamped to the upper bound: got \(bad.t3Pause)")
        suite.expect(bad.dialect == .enGB, "garbage dialect falls back to the one for the locale")
        suite.expect(bad.hotkey == LuskoWriterDefaults.defaultHotkey.storageValue, "garbage hotkey falls back")
        suite.expect(bad.userRules.isEmpty, "garbage rules load as no rules")
        defaults.set(0.01, forKey: LuskoWriterDefaults.t3PauseKey)
        suite.expect(LuskoWriterSettings.load(from: defaults).t3Pause == 0.6, "a tiny pause is clamped to the lower bound")
    }

    private static func registeredDefaults(_ suite: TestSuite) {
        let r = LuskoWriterDefaults.registered(localeIdentifier: "en_GB")
        suite.expect(r["mixer.writer.enabled"] as? Bool == true && r["mixer.writer.defaultMode"] as? String == "automatic"
                        && r["mixer.writer.ask"] as? String == "whenWordsChange" && r["mixer.writer.t2Enabled"] as? Bool == true
                        && r["mixer.writer.t3PauseSeconds"] as? Double == 1.2 && r["mixer.writer.hud"] as? Bool == true,
                     "registered defaults, spelled out")
        suite.expect(r["mixer.writer.dialect"] as? String == "en_GB", "the dialect default follows the locale")
        suite.expect(LuskoWriterDefaults.registered(localeIdentifier: "en_US")["mixer.writer.dialect"] as? String == "en_US", "en_US stays US")
        suite.expect(LuskoWriterDialect.systemDefault(localeIdentifier: "de_DE") == .enUS, "a non-English locale defaults to US")
        suite.expect(Set(r.keys) == Set(LuskoWriterDefaults.allKeys) && r.count == 22, "every key is registered, none extra")
        suite.expect(r["mixer.writer.review.writeWhileTyping"] as? Bool == true, "A2: Fix while you keep typing is on by default")
        let wwt = UserDefaults(suiteName: "vorss.tests.writer.wwt")!
        wwt.removePersistentDomain(forName: "vorss.tests.writer.wwt")
        suite.expect(LuskoWriterSettings.load(from: wwt).writeWhileTyping, "A2: and loads on from an empty store")
        wwt.set(false, forKey: LuskoWriterDefaults.writeWhileTypingKey)
        suite.expect(!LuskoWriterSettings.load(from: wwt).writeWhileTyping, "A2: and off when the person switches it off")
        wwt.removePersistentDomain(forName: "vorss.tests.writer.wwt")
        suite.expect((r["mixer.writer.appRules"] as? [String: String])?.isEmpty == true, "no user rules by default")
        suite.expect(r["mixer.writer.unloadAfterSeconds"] as? Int == 900, "the model unloads after 15 minutes idle by default (was 120 s; the model is loaded at launch and while typing)")
        suite.expect(r["mixer.writer.modelID"] as? String == "qwen3-4b-instruct-2507-q4_k_m" && r["mixer.writer.line"] as? Bool == true
                        && r["mixer.writer.commas"] as? Bool == false, "Qwen3 4B is the default model, the red line is on and commas are off (WPW-8)")
    }

    // MARK: naming

    private static func strikeNaming(_ suite: TestSuite) {
        suite.expect(LuskoWriterStrings.title == "Strike", "the feature is called Strike")
        let strings: [String] = [
            LuskoWriterStrings.title, LuskoWriterStrings.summary, LuskoWriterStrings.masterToggle, LuskoWriterStrings.masterDetail,
            LuskoWriterStrings.defaultModeHeader, LuskoWriterStrings.defaultModeLabel, LuskoWriterStrings.modeHelpAutomatic,
            LuskoWriterStrings.askHeader, LuskoWriterStrings.askLabel, LuskoWriterStrings.askDetail, LuskoWriterStrings.triggersHeader,
            LuskoWriterStrings.triggerT2, LuskoWriterStrings.triggerT2Detail, LuskoWriterStrings.triggerT3Label,
            LuskoWriterStrings.triggerT3Detail, LuskoWriterStrings.hotkeyHeader, LuskoWriterStrings.hotkeyDetail,
            LuskoWriterStrings.dialectHeader, LuskoWriterStrings.hudToggle, LuskoWriterStrings.hudDetail,
            LuskoWriterStrings.modelHeader, LuskoWriterStrings.modelNote, LuskoWriterStrings.modelNotDownloaded,
            LuskoWriterStrings.engineRulesOnly, LuskoWriterStrings.engineNoModel, LuskoWriterStrings.engineNotLoaded,
            LuskoWriterStrings.pageApps, LuskoWriterStrings.appsDetail, LuskoWriterStrings.appsLockedHelp,
            LuskoWriterStrings.appsAddLockedRefused, LuskoWriterStrings.appsRestoreConfirmBody,
            LuskoFeatureDescriptorTitle.title, LuskoFeatureDescriptorTitle.summary,
            LuskoWriterDownloadError.unreachable(host: "huggingface.co").message,
            LuskoWriterDownloadError.io("disk").message,
        ]
        suite.expect(strings.count == 35, "the string list is the one this test means to cover: got \(strings.count)")
        for text in strings {
            suite.expect(!text.contains("Writer"), "a user-visible string still says Writer: \(text.prefix(60))")
        }
        suite.expect(LuskoWriterStrings.masterDetail.contains("Strike") && LuskoWriterStrings.modelNote.contains("Strike"),
                     "the long strings name the feature")
        suite.expect(LuskoWriterDownloadError.unreachable(host: "huggingface.co").message.hasPrefix("Strike could not reach"),
                     "WPW-2's download errors were renamed too")
    }

    /// The hub reads these through the descriptor.
    private enum LuskoFeatureDescriptorTitle {
        static let title = LuskoWriterFeature.descriptor.title
        static let summary = LuskoWriterFeature.descriptor.summary
    }
}
