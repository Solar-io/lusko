// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, R12 and R13 (docs/lusko/WPR-CLIPBOARD-PANEL.md §7): what the band's ⋯ holds, the two Clears, the shortcut list against the real key table, the Settings tabs and the
// text size. Called from `LuskoClipBrowserTests.run`, so `./build.sh --test-suite=lusko-clip-browser` runs it, on that file's rig. Every expectation is a hand-worked value.

import AppKit
import Carbon.HIToolbox
import Foundation

enum LuskoClipSettingsTests {
    typealias Browser = LuskoClipBrowserTests

    /// Starts every case and returns how many it started, so the browser suite can count them.
    static func run(_ suite: TestSuite) -> Int {
        var ran = 0
        func named(_ name: String, _ body: @escaping () -> Void) { ran += 1; suite.run(name, body) }

        named("ClipPanel.moreMenuHoldsTheOldToolbar") { moreMenuHoldsTheOldToolbar(suite) }
        named("ClipPanel.panelChords") { panelChords(suite) }
        named("ClipPanel.twoClears") { twoClears(suite) }
        named("ClipPanel.aFilteredListOffersNoColumnClear") { aFilteredListOffersNoColumnClear(suite) }
        named("ClipShortcuts.everyLineIsARealKey") { everyLineIsARealKey(suite) }
        named("ClipShortcuts.linesShowTheirKeys") { linesShowTheirKeys(suite) }
        named("ClipSettings.tabsAndAppearance") { tabsAndAppearance(suite) }
        named("ClipCards.textSizeReachesEveryHeight") { textSizeReachesEveryHeight(suite) }
        return ran
    }

    private static func press(_ code: Int, _ mods: NSEvent.ModifierFlags = [], _ key: String? = nil) -> LuskoClipKeyPress {
        LuskoClipKeyPress(keyCode: UInt16(code), modifiers: mods, key: key)
    }

    // MARK: ⋯

    private static func moreMenuHoldsTheOldToolbar(_ suite: TestSuite) {
        typealias Menu = LuskoClipPanelMenu
        suite.expect(Menu.entries(Menu.Facts()) == [.addItems, .newCollection, .separator, .keepOpen(on: false), .separator, .clearHistory, .separator, .shortcuts, .settings, .close],
                     "at rest: the old + and toolbar, less New Snippet, which needs a collection, got \(Menu.entries(Menu.Facts()))")
        let open = Menu.entries(Menu.Facts(collectionOpen: true))
        suite.expect(open.prefix(3) == [.addItems, .newSnippet, .newCollection], "in a collection New Snippet is there, as on the old +, got \(open)")
        let ai = Menu.entries(Menu.Facts(aiOffered: true, aiRunning: true))
        suite.expect(ai.prefix(2) == [.organizeRecent(running: true), .separator], "AI on: Organize comes first and says it is running, got \(ai)")
        let columns = Menu.entries(Menu.Facts(keepOpen: true, historyShowing: false, clearable: .code))
        suite.expect(columns.contains(.keepOpen(on: true)) && columns.contains(.toggleHistory(showing: false)), "the pin's state and History's are the panel's, got \(columns)")
        let clearColumn = columns.firstIndex(of: .clearColumn(.code)), clearAll = columns.firstIndex(of: .clearHistory)
        suite.expect(clearColumn != nil && clearAll != nil && clearColumn! < clearAll!, "the smaller Clear comes first and the whole one stays, got \(columns)")
    }

    // MARK: Keys

    private static func panelChords(_ suite: TestSuite) {
        let panel = LuskoClipKeys.Context(columnCount: 4)
        let commandK = press(kVK_ANSI_K, .command, "k")
        suite.expect(LuskoClipKeys.command(commandK, panel) == .itemMenu, "⌘K opens the menu")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_K, [.command, .numericPad], "k"), panel) == .itemMenu, "a flag that is not a modifier changes nothing")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_K, [.command, .shift], "k"), panel) == nil && LuskoClipKeys.command(press(kVK_ANSI_K, [.command, .option], "k"), panel) == nil
                     && LuskoClipKeys.command(press(kVK_ANSI_K, [], "k"), panel) == nil, "any other chord does not, so a typed k reaches the search")
        suite.expect(LuskoClipKeys.command(press(kVK_ANSI_J, .command, "j"), panel) == nil, "nor does another key")
        suite.expect(LuskoClipKeys.command(commandK, LuskoClipKeys.Context(formOpen: true, columnCount: 4)) == nil, "a form keeps its keys")
        suite.expect(LuskoClipKeys.command(commandK, LuskoClipKeys.Context(pickerOpen: true, columnCount: 4)) == nil, "and so does the filing picker")

        let keep = press(kVK_ANSI_P, [.command, .option], "p")
        suite.expect(LuskoClipKeys.command(keep, panel) == .keepPanelOpen, "⌥⌘P is the panel's pin")
        let clearColumn = press(kVK_Delete, [.option, .shift])
        suite.expect(LuskoClipKeys.command(clearColumn, panel) == .clearColumn, "⌥⇧⌫ clears a column")
        suite.expect(LuskoClipKeys.command(press(kVK_Delete, [.option, .command]), panel) == .clear, "⌥⌘⌫ stays Clear")
        suite.expect(LuskoClipKeys.claims(.itemMenu, composing: true, isFieldEditor: true, isEditable: true) == false, "a composing input method keeps the key")
    }

    private static func twoClears(_ suite: TestSuite) {
        Browser.withRig { rig in
            try? rig.store.transaction {
                for index in 0..<3 { _ = try? rig.store.upsert(Browser.item("code \(index)", at: Double(index), column: "code", upstream: "u-c\(index)")) }
                for index in 0..<2 { _ = try? rig.store.upsert(Browser.item("text \(index)", at: Double(100 + index), column: "text", upstream: "u-t\(index)")) }
            }
            rig.open()
            rig.model.select(column: .code)
            rig.model.perform(.clearColumn)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation?.column == .code && rig.model.clearConfirmation?.deleted == 3, "⌥⇧⌫ asks about the focused column, got \(String(describing: rig.model.clearConfirmation))")
            rig.model.escape()
            rig.model.perform(.clear)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation != nil && rig.model.clearConfirmation?.column == nil, "⌥⌘⌫ asks about all of History, with Code still focused, got \(String(describing: rig.model.clearConfirmation))")
            rig.model.escape()
            rig.model.select(column: .history)
            rig.model.perform(.clearColumn)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation != nil && rig.model.clearConfirmation?.column == nil, "History's own column clear is the whole Clear, got \(String(describing: rig.model.clearConfirmation))")
        }
    }

    private static func aFilteredListOffersNoColumnClear(_ suite: TestSuite) {
        Browser.withRig { rig in
            try? rig.store.transaction {
                _ = try? rig.store.upsert(Browser.item("code one", at: 1, column: "code", upstream: "u-c"))
                _ = try? rig.store.upsert(Browser.item("text one", at: 2, column: "text", upstream: "u-t"))
            }
            let id = (try? rig.store.createCollection(name: "Kept")) ?? ""
            rig.open()
            rig.model.select(column: .code)
            suite.expect(rig.model.clearableColumn == .code, "control: a whole list can be cleared")
            rig.model.setQuery("one")
            suite.expect(rig.model.clearableColumn == nil, "a search shows part of the column")
            rig.model.perform(.clearColumn)
            rig.model.settle()
            suite.expect(rig.model.clearConfirmation == nil, "so ⌥⇧⌫ asks nothing, got \(String(describing: rig.model.clearConfirmation))")
            rig.model.setQuery("")
            rig.model.settle()
            suite.expect(rig.model.clearableColumn == .code, "the search gone, it can be cleared again")
            rig.model.perform(.focusCollections)
            suite.expect(rig.model.clearableColumn == nil, "the keys on Collections are on no list")
            rig.model.escape()
            rig.model.select(source: .collection(id))
            rig.model.settle()
            suite.expect(rig.model.clearableColumn == nil, "inside a collection a column clear would delete rows nobody can see")
        }
    }

    // MARK: The list of keys

    private static func everyLineIsARealKey(_ suite: TestSuite) {
        let lines = LuskoClipShortcuts.lines
        suite.expect(lines.count == 25, "the list holds 25 lines, got \(lines.count)")
        for line in lines {
            let given = LuskoClipKeys.command(line.press, LuskoClipShortcuts.context)
            suite.expect(given == line.command, "\(line.title): \(LuskoClipShortcuts.glyphs(line.press)) gives \(String(describing: line.command)), got \(String(describing: given))")
        }
        let required: [LuskoClipCommand] = [.escape, .move(1), .nextColumn, .jumpColumn(1), .focusCollections, .activate(plain: false), .activate(plain: true), .pasteNth(1), .copyOnly, .fileSelection,
                                            .toggleSelected, .selectAll, .preview, .pin, .labelPin, .toggleHistoryColumn, .toggleGrid, .itemMenu, .keepPanelOpen, .delete, .clear, .clearColumn,
                                            .newSnippet, .addItems, .edit]
        let listed = lines.map(\.command)
        suite.expect(required.allSatisfy { listed.contains($0) }, "every command of the panel has a line, missing \(required.filter { !listed.contains($0) })")
        suite.expect(LuskoClipShortcuts.hints.map(\.command) == [.activate(plain: false), .activate(plain: true), .copyOnly, .itemMenu, .preview, .pin, .fileSelection],
                     "⋯ keeps the strip's three hints and what R8 and R5 added, got \(LuskoClipShortcuts.hints.map(\.command))")
    }

    private static func linesShowTheirKeys(_ suite: TestSuite) {
        func shown(_ title: String) -> String? { LuskoClipShortcuts.lines.first { $0.title == title }.map(LuskoClipShortcuts.shown) }
        let table: [(String, String)] = [("Paste", "↩"), ("Copy without pasting", "⇧↩"), ("Paste plain text, or the original link", "⌥↩"), ("Item menu", "⌘K"), ("Preview", "Space"),
                                         ("Label a pin", "⌥⌘L"), ("Clear the column", "⌥⇧⌫"), ("Clear history", "⌥⌘⌫"), ("Back out, then close", "Esc"), ("Jump to a column", "⌥1 to ⌥8")]
        for (title, keys) in table { suite.expect(shown(title) == keys, "\(title) reads \(keys), got \(String(describing: shown(title)))") }
    }

    // MARK: Settings

    private static func tabsAndAppearance(_ suite: TestSuite) {
        suite.expect(LuskoClipSettingsTab.allCases.map(\.title) == ["General", "Appearance", "Colors", "History", "Shortcuts", "Exclusions", "Collections", "AI"], "the website's six, then ours")
        suite.expect(LuskoClipAppearance.viewLock(raw: nil) == .automatic && LuskoClipAppearance.viewLock(raw: "tabs") == .tabs && LuskoClipAppearance.viewLock(raw: "nonsense") == .automatic,
                     "a lock that cannot be read is Automatic")
        suite.expect(LuskoClipViewLock.allCases.map(\.title) == ["Automatic", "Columns", "Tabs", "Compact"], "Automatic first, then the three views")
        // R9: the list had missed the panel's own keys, so nothing that read it could have cleared them. Hardcoded, so adding a key means adding it here.
        suite.expect(Set(LuskoClipDefaults.allKeys) == Set(["mixer.clip.opensWithShortcut", "mixer.clip.historyLimit", "mixer.clip.maxImageBytes", "mixer.clip.keepRichText", "mixer.clip.maxRichBytes",
            "mixer.clip.cleanLinks", "mixer.clip.pendingClearBefore", "mixer.clip.keepOpen", "mixer.clip.pasteGap", "mixer.clip.colorFormats", "mixer.clip.panelFrames", "mixer.clip.historyHidden", "mixer.clip.viewModes",
            "mixer.clip.pinsOpen", "mixer.clip.viewLock", "mixer.clip.textScale", "mixer.clip.code.theme", "mixer.clip.code.font", "mixer.clip.code.autoDetect", "mixer.clip.doubleTap.enabled",
            "mixer.clip.doubleTap.modifier", "mixer.clip.excludedURLs"]) && LuskoClipDefaults.allKeys.count == 22, "allKeys names all 22 preferences the Organizer writes")
        suite.expect(LuskoClipAppearance.textScale(raw: 0) == 1 && LuskoClipAppearance.textScale(raw: 40) == 1 && LuskoClipAppearance.textScale(raw: -1) == 1, "an unset or damaged size reads as 100%")
        suite.expect(LuskoClipAppearance.textScale(raw: 1.3) == 1.3 && LuskoClipAppearance.textScale(raw: 0.9) == 0.9, "both ends are steps")
        suite.expect(LuskoClipAppearance.textScale(raw: 1.12) == 1.1 && LuskoClipAppearance.textScale(raw: 1.28) == 1.3, "a slider's value lands on the nearest step")
        let defaults = UserDefaults(suiteName: "com.vorssaint.tests.mixer-clip-settings-\(UUID().uuidString)")!
        suite.expect(LuskoClipAppearance.textScale(defaults) == 1, "nothing stored is 100%")
        defaults.set(1.2, forKey: LuskoClipAppearance.textScaleKey)
        suite.expect(LuskoClipAppearance.textScale(defaults) == 1.2, "the stored step is read back")
    }

    private static func textSizeReachesEveryHeight(_ suite: TestSuite) {
        typealias Metrics = LuskoClipCardMetrics
        suite.expect(Metrics.tileHeight(scale: 1) == 88 && Metrics.tileHeight(scale: 1.3) == 114, "a tile grows with the text, got \(Metrics.tileHeight(scale: 1.3))")
        suite.expect(Metrics.stripHeight(scale: 1) == 30 && Metrics.stripHeight(scale: 1.3) == 39, "and a strip line, got \(Metrics.stripHeight(scale: 1.3))")
        suite.expect(Metrics.tilesPerRow(width: 148, scale: 1) == 2 && Metrics.tilesPerRow(width: 148, scale: 1.3) == 1, "fewer tiles fit a list at a larger size")
        suite.expect(Metrics.stripPerRow(width: 148, scale: 1) == 5 && Metrics.stripPerRow(width: 148, scale: 1.3) == 3, "and fewer pins fit a strip line")
    }
}
