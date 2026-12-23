// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Paste that fits: the table rules, file paths for a terminal, and everything that has to stay as it was.

import Foundation

enum LuskoPasteFitTests {
    private static let terminal = "com.apple.Terminal"
    private static let numbers = "com.apple.iWork.Numbers"
    private static let excel = "com.microsoft.Excel"
    private static let editor = "com.microsoft.VSCode"
    private static let textEdit = "com.apple.TextEdit"

    static func run(_ suite: TestSuite) {
        markdown(suite)
        csv(suite)
        notTables(suite)
        formulas(suite)
        files(suite)
        destinations(suite)
        setting(suite)
    }

    private static func clip(_ text: String) -> ClipboardHistoryEntry { ClipboardHistoryEntry(text: text) }

    private static func files(_ paths: [String]) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(text: "", kind: .files, filePaths: paths)
    }

    private static func fit(_ clips: [ClipboardHistoryEntry], _ app: String?, formatted: Bool = false) -> String? {
        LuskoPasteFit.text(clips, formatted: formatted, bundleID: app, exists: { !$0.contains("gone") })
    }

    private static func expect(_ suite: TestSuite, _ text: String, _ expected: String?, _ message: String) {
        let found = fit([clip(text)], numbers)
        suite.expect(found == expected, "\(message), found \(String(describing: found))")
    }

    private static func markdown(_ suite: TestSuite) {
        expect(suite, "| Name | Qty |\n|------|----:|\n| Apples | 3 |\n| Pears | 4 |\n",
               "Name\tQty\nApples\t3\nPears\t4", "a Markdown table becomes cells without its rule line")
        expect(suite, "\n\nName | Qty\n:---|:---:\nApples | 3\n\n", "Name\tQty\nApples\t3",
               "outer pipes and blank lines at the ends are optional")
        expect(suite, "| a \\| b | c |\n|---|---|\n| d |  |", "a | b\tc\nd\t", "an escaped bar is text and an empty cell stays")
        expect(suite, "| a | b |\r\n|---|---|\r\n| 1 | 2 |", "a\tb\n1\t2", "Windows line ends")
        expect(suite, "| a | b |\n|---|---|", nil, "a header with no rows is not a table")
        expect(suite, "| a |\n|---|\n| 1 |", nil, "one column is not a table")
        expect(suite, "| a | b |\n|---|---|\n| 1 |", nil, "a short row is not a table")
        expect(suite, "| a | b |\n| 1 | 2 |", nil, "pipes without the rule line are not a table")
    }

    private static func csv(_ suite: TestSuite) {
        expect(suite, "name,qty\napples,3\n", "name\tqty\napples\t3", "a CSV table")
        expect(suite, "name;price\napples;1,50\npears;2,00", "name\tprice\napples\t1,50\npears\t2,00",
               "semicolons with decimal commas")
        expect(suite, "a;b,c\nd;e,f", "a\tb,c\nd\te,f", "semicolon wins when both fit")
        expect(suite, "name,note\n\"Smith, J\",\"said \"\"hi\"\"\"\nb,\"two\nlines\tand tab\"",
               nil, "text holding a tab is left alone, even inside quotes")
        expect(suite, "name,note\n\"Smith, J\",\"said \"\"hi\"\"\"\nb,\"two\nlines\"",
               "name\tnote\nSmith, J\tsaid \"hi\"\nb\ttwo lines", "quoted commas, quotes and line breaks")
        expect(suite, "a, b\n c ,d", "a\t b\n c \td", "cell text is otherwise unchanged")
        expect(suite, "x,y\n1,200", "x\ty\n1\t200", "a header above numbers is a table")
        expect(suite, "Hello, world\nBye, now", "Hello\t world\nBye\t now", "two lines with one comma each count")
    }

    private static func notTables(_ suite: TestSuite) {
        expect(suite, "1,200\n3,400", nil, "a list of numbers")
        expect(suite, "$1,200.50\n-3,400\n12%", nil, "a list of amounts")
        expect(suite, "1,5\n2,25", nil, "a list of decimal commas")
        expect(suite, "a\tb\nc,d\te", nil, "text already in cells")
        expect(suite, "Hello, world", nil, "one line")
        expect(suite, "Dear all, hello\nSee you there.", nil, "prose with uneven commas")
        expect(suite, "a,b\n\nc,d", nil, "a blank line in the middle")
        expect(suite, "a,\"b\nc,d", nil, "an unclosed quote")
        expect(suite, "a,\"b\"c\nd,e", nil, "text after a closing quote")
        expect(suite, "one\ntwo", nil, "one column")
        expect(suite, "", nil, "nothing")
    }

    private static func formulas(_ suite: TestSuite) {
        for value in ["=HYPERLINK(\"http://x\")", "  =1+1", "@SUM(A1)", "+cmd", "-2+3", "-SUM(A1)", "\"\"\"=1\"\"\""] {
            expect(suite, "name,total\nwidgets,\(value)", nil, "a table with the cell \(value) is not split into cells")
        }
        expect(suite, "| name | total |\n|---|---|\n| widgets | =1+1 |", nil, "nor is a Markdown table holding a formula")
        expect(suite, "name,total\nwidgets,-3\ngears,+4.5\nnuts,-$12%", "name\ttotal\nwidgets\t-3\ngears\t+4.5\nnuts\t-$12%",
               "signed numbers are still cells")
    }

    private static func files(_ suite: TestSuite) {
        let paths = ["/tmp/plain-name_1.txt", "/tmp/with space.txt", "/tmp/it's $HOME;.txt", "/tmp/café.txt", "/tmp/gone.txt"]
        let found = fit([files(paths)], terminal)
        suite.expect(found == "/tmp/plain-name_1.txt '/tmp/with space.txt' '/tmp/it'\\''s $HOME;.txt' /tmp/café.txt",
                     "files paste into a terminal as quoted paths, missing ones left out, found \(String(describing: found))")
        suite.expect(fit([files(["/a b"]), files(["/c"])], terminal) == "'/a b' /c", "several file clips join into one line")
        suite.expect(fit([files(["/gone"])], terminal) == nil, "no file left pastes as today")
        suite.expect(fit([files(["/tmp/a\nrm x"])], terminal) == nil, "a name holding a line break is not typed into a shell")
        for app in [numbers, editor, textEdit, "com.example.unknown"] {
            suite.expect(fit([files(["/a b,c", "/d e,f"])], app) == nil, "files paste as today in \(app)")
        }
    }

    private static func destinations(_ suite: TestSuite) {
        let table = "a,b\nc,d"
        for app in [excel, "com.apple.Numbers"] {
            suite.expect(fit([clip(table)], app) == "a\tb\nc\td", "\(app) takes cells")
        }
        for app in [terminal, editor, textEdit, "com.apple.Safari", "com.example.unknown", ""] {
            suite.expect(fit([clip(table)], app) == nil, "a plain table pastes as today in \(app)")
        }
        suite.expect(fit([clip(table)], nil) == nil, "no destination pastes as today")
        for app in [terminal, "com.googlecode.iterm2", editor, "com.jetbrains.intellij"] {
            suite.expect(fit([clip("bold words")], app, formatted: true) == "bold words",
                         "a formatted clip is plain text in \(app)")
        }
        suite.expect(fit([clip("bold words")], textEdit, formatted: true) == nil, "TextEdit keeps the formatting")
        suite.expect(fit([clip("bold words")], numbers, formatted: true) == nil, "a spreadsheet keeps formatted prose")
        suite.expect(fit([clip("a,b"), clip("c,d")], numbers) == "a\tb\nc\td", "several clips are fitted as their combined text")
        let image = ClipboardHistoryEntry(text: "", kind: .image)
        for app in [terminal, numbers] {
            suite.expect(fit([image], app) == nil && fit([clip(table), image], app) == nil,
                         "images paste as today in \(app)")
        }
    }

    private static func setting(_ suite: TestSuite) {
        suite.expect(Defaults.registeredDefaults[DefaultsKey.clipboardPasteFits] as? Bool == false,
                     "paste that fits starts off")
        let before = UserDefaults.standard.object(forKey: DefaultsKey.clipboardPasteFits)
        defer { UserDefaults.standard.set(before, forKey: DefaultsKey.clipboardPasteFits) }
        UserDefaults.standard.set(false, forKey: DefaultsKey.clipboardPasteFits)
        suite.expect(LuskoPasteFit.current([clip("a,b\nc,d")], formatted: false, bundleID: numbers) == nil,
                     "with the setting off every paste is as before")
        UserDefaults.standard.set(true, forKey: DefaultsKey.clipboardPasteFits)
        suite.expect(LuskoPasteFit.current([clip("a,b\nc,d")], formatted: false, bundleID: numbers) == "a\tb\nc\td",
                     "with the setting on the table is fitted")
    }
}
