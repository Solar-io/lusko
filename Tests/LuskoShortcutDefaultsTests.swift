// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Build 4353 evaluation fixes. Runs as `./build.sh --test-suite=lusko-shortcut-defaults`. Expected values are hand-worked.
//   1. No two shipped global shortcut defaults collide (Strike used to share Control-Option-Command-V with Clipboard History),
//      and the Organizer's "could not be registered" line names the Lusko feature that holds the key.
//   2. Where "Open Lusko" on the last setup step leads.

import Foundation

enum LuskoShortcutDefaultsTests {
    static func run(_ suite: TestSuite) {
        suite.run("LuskoShortcutDefaults.noShippedDefaultsCollide") { noCollisions(suite) }
        suite.run("LuskoShortcutDefaults.strikeMovedOffClipboardChord") { strikeMoved(suite) }
        suite.run("LuskoShortcutDefaults.holderNamesTheFeature") { holder(suite) }
        suite.run("LuskoShortcutDefaults.organizerLineNamesTheHolder") { organizerLine(suite) }
        suite.run("LuskoSetupCompletion.target") { setupTarget(suite) }
    }

    private static func noCollisions(_ suite: TestSuite) {
        var seen: [GlobalShortcut: String] = [:]
        var entries: [(String, GlobalShortcut)] = GlobalShortcutRole.allCases.map { ("role \($0)", $0.defaultShortcut) }
        entries += LuskoShortcutOwners.all.map { ($0.title, $0.defaultShortcut) }
        entries.append(("Desk setups", LuskoDeskSetupsDefaults.firstShortcut))
        let layout = WindowLayoutAction.allCases.compactMap { action in action.defaultShortcut.map { ("Window layout \(action)", $0) } }
        suite.expect(layout.count >= 17, "the check covers the Window layout defaults (\(layout.count) entries)")
        entries += layout
        suite.expect(entries.count >= 30, "the check covers every role and every Lusko owner (\(entries.count) entries)")
        for (name, shortcut) in entries {
            if let other = seen[shortcut] {
                suite.expect(false, "\(name) and \(other) ship the same default \(shortcut.storageValue)")
            }
            seen[shortcut] = name
        }
        suite.expect(Set(seen.keys).count == entries.count, "every shipped default is distinct")
    }

    private static func strikeMoved(_ suite: TestSuite) {
        let strike = LuskoWriterDefaults.defaultHotkey
        suite.expect(strike.keyCode == 5 && strike.modifiers == [.control, .option, .command], "Strike's fix default is Control-Option-Command-G")
        suite.expect(strike != GlobalShortcut.clipboardDefault, "Strike no longer shares Clipboard History's chord")
        // A person who recorded a key keeps it: a stored value wins over the default.
        let name = "com.vorssaint.tests.lusko-shortcut-defaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(GlobalShortcut.clipboardDefault.storageValue, forKey: LuskoWriterDefaults.hotkeyKey)
        let kept = LuskoWriterSettings.load(from: defaults, localeIdentifier: "en_US").hotkey
        suite.expect(kept == GlobalShortcut.clipboardDefault.storageValue, "a stored custom Strike key is left alone: \(kept)")
    }

    private static func holder(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.lusko-shortcut-defaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let chord = GlobalShortcut.clipboardDefault
        suite.expect(LuskoShortcutOwners.holder(of: chord, defaults: defaults) == nil, "nothing holds the clipboard chord by default")
        defaults.set(true, forKey: LuskoWriterDefaults.enabledKey)
        defaults.set(chord.storageValue, forKey: LuskoWriterDefaults.hotkeyKey)
        suite.expect(LuskoShortcutOwners.holder(of: chord, defaults: defaults) == "Strike (fix)", "Strike with the chord saved is named")
        defaults.set(false, forKey: LuskoWriterDefaults.enabledKey)
        suite.expect(LuskoShortcutOwners.holder(of: chord, defaults: defaults) == nil, "Strike switched off holds nothing")
    }

    private static func organizerLine(_ suite: TestSuite) {
        suite.expect(LuskoClipStrings.notRegisteredLine(holder: "Strike (fix)")
                        == "The Clipboard History shortcut could not be registered; Strike (fix) already uses it.",
                     "a Lusko holder is named")
        suite.expect(LuskoClipStrings.notRegisteredLine(holder: nil)
                        == "The Clipboard History shortcut could not be registered; another app may hold it.",
                     "no Lusko holder keeps the old wording")
    }

    private static func setupTarget(_ suite: TestSuite) {
        typealias C = LuskoSetupCompletion
        suite.expect(C.target(notchPanelRoutes: false, notchAccepts: false, iconOnScreen: true) == .menuBarPanel, "icon visible: the panel")
        suite.expect(C.target(notchPanelRoutes: false, notchAccepts: false, iconOnScreen: false) == .settings, "icon hidden: Settings")
        suite.expect(C.target(notchPanelRoutes: true, notchAccepts: true, iconOnScreen: false) == .notchPanel, "panel in the notch: the notch panel")
        suite.expect(C.target(notchPanelRoutes: true, notchAccepts: false, iconOnScreen: false) == .settings, "notch not ready, icon hidden: Settings")
    }
}
