// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the floating scratchpad remembers: the saved size, including the values
// that must not be trusted, and the pin. Expected values are hardcoded.

import Foundation

enum LuskoPadWindowTests {
    typealias S = LuskoPadWindowSizing

    private static let wide = NSRect(x: 0, y: 0, width: 2560, height: 1440)

    static func run(_ suite: TestSuite) {
        sizing(suite)
        returning(suite)
        tabFit(suite)
        pin(suite)
        backup(suite)
        words(suite)
    }

    private static func sizing(_ suite: TestSuite) {
        suite.expect(S.contentSize(savedWidth: 0, savedHeight: 0, visibleFrame: wide)
                        == NSSize(width: 420, height: 520),
                     "pad window: nothing saved yet starts at 420 by 520, a small page")
        suite.expect(S.contentSize(savedWidth: 612, savedHeight: 455, visibleFrame: wide)
                        == NSSize(width: 612, height: 455),
                     "pad window: a saved size comes back exactly")
        suite.expect(S.contentSize(savedWidth: 280, savedHeight: 220, visibleFrame: wide)
                        == NSSize(width: 280, height: 220),
                     "pad window: the minimum itself is a valid saved size")
        suite.expect(S.contentSize(savedWidth: 279, savedHeight: 455, visibleFrame: wide)
                        == NSSize(width: 420, height: 455),
                     "pad window: a width under the minimum falls back without losing the height")
        suite.expect(S.contentSize(savedWidth: 612, savedHeight: 219, visibleFrame: wide)
                        == NSSize(width: 612, height: 520),
                     "pad window: a height under the minimum falls back without losing the width")
        suite.expect(S.contentSize(savedWidth: .nan, savedHeight: .infinity, visibleFrame: wide)
                        == NSSize(width: 420, height: 520),
                     "pad window: a non-finite saved size falls back")
        let laptop = NSRect(x: 0, y: 0, width: 1440, height: 900)
        suite.expect(S.contentSize(savedWidth: 2000, savedHeight: 1300, visibleFrame: laptop)
                        == NSSize(width: 1408, height: 868),
                     "pad window: a size saved on a bigger display fits the smaller one, 16 pt each side")
        let tiny = NSRect(x: 0, y: 0, width: 300, height: 240)
        suite.expect(S.contentSize(savedWidth: 900, savedHeight: 700, visibleFrame: tiny)
                        == NSSize(width: 280, height: 220),
                     "pad window: a tiny display never takes it under the minimum")
    }

    /// The tabs beside the icon that docks the pad.
    private static func tabFit(_ suite: TestSuite) {
        typealias F = LuskoPadTabFit
        suite.expect(F.width(room: 0) == 140 && F.showsClose(room: 0) && F.width(room: 400) == 140 && F.showsClose(room: 400),
                     "pad window: with room, a tab is as wide as it was, with its close button")
        suite.expect(F.width(room: 91) == 91 && !F.showsClose(room: 91),
                     "pad window: at the narrowest pad a tab ends before the plus and shows its name alone")
        suite.expect(F.width(room: 120) == 120 && F.showsClose(room: 120) && !F.showsClose(room: 119),
                     "pad window: the close button is back as soon as it fits beside a name")
        suite.expect(F.width(room: 12) == 46, "pad window: a tab is never too small to click")
    }

    /// Undocking puts the pad back where it floated.
    private static func returning(_ suite: TestSuite) {
        let laptop = NSRect(x: 0, y: 70, width: 1440, height: 805)
        let floated = NSRect(x: 903, y: 211, width: 333, height: 477)
        suite.expect(S.returnFrame(floatedAt: floated, visibleFrames: [laptop, wide]) == floated,
                     "pad window: undocked, it is back at the size and place it had")
        suite.expect(S.returnFrame(floatedAt: nil, visibleFrames: [laptop]) == nil,
                     "pad window: a pad that has not floated since launch has no place to go back to")
        let unplugged = NSRect(x: 2000, y: 300, width: 333, height: 477)
        suite.expect(S.returnFrame(floatedAt: unplugged, visibleFrames: [laptop]) == nil
                        && S.returnFrame(floatedAt: unplugged, visibleFrames: [laptop, wide]) == unplugged,
                     "pad window: a place on a display that is gone is not one to go back to")
    }

    private static func pin(_ suite: TestSuite) {
        let name = "vorss.tests.pad-window.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "pad window: test defaults open")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        let key = DefaultsKey.scratchpadCloseOnClickOutside

        defaults.set(true, forKey: key)
        suite.expect(LuskoPadPin.toggled(false, in: defaults) == true,
                     "pad window: pinning reports pinned")
        suite.expect(defaults.object(forKey: key) as? Bool == false,
                     "pad window: pinning turns Close when I click outside off, so the next opening is pinned")
        suite.expect(LuskoPadPin.toggled(true, in: defaults) == false,
                     "pad window: unpinning reports unpinned")
        suite.expect(defaults.object(forKey: key) as? Bool == true,
                     "pad window: unpinning turns Close when I click outside back on")
    }

    private static func backup(_ suite: TestSuite) {
        let keys = SettingsBackupSupport.exportKeys()
        suite.expect(!keys.contains(DefaultsKey.luskoScratchpadWidth)
                        && !keys.contains(DefaultsKey.luskoScratchpadHeight),
                     "pad window: the size stays on the display where it was chosen")
        suite.expect(SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.luskoScratchpadWidth)
                        && SettingsBackupSupport.machineStateKeys.contains(DefaultsKey.luskoScratchpadHeight),
                     "pad window: the size is listed as this Mac's own")
        suite.expect(keys.contains(DefaultsKey.scratchpadCloseOnClickOutside),
                     "pad window: the pin travels with the settings backup, as the preference that holds it")
    }

    private static func words(_ suite: TestSuite) {
        suite.expect(LuskoPadWords.count("") == 0 && LuskoPadWords.label("") == "0 words",
                     "pad words: an empty pad has no words")
        suite.expect(LuskoPadWords.label("Groceries") == "1 word", "pad words: one word is singular")
        suite.expect(LuskoPadWords.count("- [x] Ask when the renewal comes\n- [ ] Parking spot") == 7,
                     "pad words: list and task marks are not words")
        suite.expect(LuskoPadWords.count("# Call\n> She wants 60 days’ notice\n1. Plumber Tuesday") == 8,
                     "pad words: headings, quotes and list numbers are not words; numbers in a sentence are")
        suite.expect(LuskoPadWords.count("**bold** and `code`") == 3,
                     "pad words: a word inside marks still counts once")
    }
}
