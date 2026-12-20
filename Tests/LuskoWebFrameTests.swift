// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// LUSKO: app windows. The web app window's frame (`LuskoWebFrame.swift`): the unread count a rail tile reads from a page title, what a
// tile click does, a tile's letters, and the short address beside the lock. Expected values are hardcoded; the titles are the shapes
// real web apps use ("(3) Inbox" Gmail-style, "[3] ..." and "Inbox (3)").

import Foundation

enum LuskoWebFrameTests {
    static func run(_ suite: TestSuite) {
        unread(suite)
        windowSwitch(suite)
        letters(suite)
        address(suite)
    }

    private static func unread(_ suite: TestSuite) {
        let cases: [(String?, Int?)] = [
            ("(3) thunk", 3),
            ("[12] Inbox", 12),
            ("Inbox (7)", 7),
            ("(99+) Inbox", 99),
            ("  (4) padded  ", 4),
            ("thunk", nil),
            ("(0) Inbox", nil),
            ("Notes (draft)", nil),
            ("(a) Inbox", nil),
            ("(1234567) too long", nil),
            ("", nil),
            (nil, nil),
        ]
        for (title, expected) in cases {
            let got = LuskoWebUnread.count(fromTitle: title)
            suite.expect(got == expected, "unread in \(String(describing: title)) is \(String(describing: expected)): got \(String(describing: got))")
        }
        suite.expect(LuskoWebUnread.badge(3) == "3", "a small count shows as itself")
        suite.expect(LuskoWebUnread.badge(99) == "99", "99 shows as 99")
        suite.expect(LuskoWebUnread.badge(100) == "99+", "anything over 99 shows as 99+")
        suite.expect(LuskoWebStrings.frameTile("thunk", unread: 3) == "thunk, 3 unread", "a tile with unread says so")
        suite.expect(LuskoWebStrings.frameTile("Solve", unread: nil) == "Solve", "a tile without is just the name")
    }

    private static func windowSwitch(_ suite: TestSuite) {
        let open: Set<String> = ["web.thunk", "web.solve"]
        suite.expect(LuskoWebWindowSwitch.plan(showing: "web.thunk", target: "web.thunk", openRecordIDs: open) == .stay,
                     "the tile of the app showing does nothing")
        suite.expect(LuskoWebWindowSwitch.plan(showing: "web.thunk", target: "web.solve", openRecordIDs: open) == .focusItsWindow,
                     "an app with its own window is brought forward there, not shown twice")
        suite.expect(LuskoWebWindowSwitch.plan(showing: "web.thunk", target: "web.tallyx", openRecordIDs: open) == .showHere,
                     "an app with no window is shown in this one")
        suite.expect(LuskoWebWindowSwitch.plan(showing: "web.thunk", target: "web.tallyx", openRecordIDs: []) == .showHere,
                     "the plan does not need this window in the table to show another app here")
    }

    private static func letters(_ suite: TestSuite) {
        let cases: [(String, String)] = [
            ("thunk", "t"),
            ("Solve", "S"),
            ("Tally X", "TX"),
            ("finad-dev", "fd"),
            ("New Web App 2", "NW"),
            ("  ", "?"),
            ("", "?"),
            ("(beta) Notes", "N"),
        ]
        for (name, expected) in cases {
            let got = LuskoWebTileLetters.letters(name)
            suite.expect(got == expected, "letters for \"\(name)\" are \(expected): got \(got)")
        }
    }

    private static func address(_ suite: TestSuite) {
        let cases: [(String, String?)] = [
            ("https://example.test/thunk", "example.test/thunk"),
            ("https://example.test/thunk/", "example.test/thunk"),
            ("https://www.example.com/", "example.com"),
            ("https://solve.example.test/app?token=secret#inbox", "solve.example.test/app"),
            ("http://localhost:5173/", "localhost:5173"),
            ("https://example.org:8443/a%20b", "example.org:8443/a b"),
        ]
        for (text, expected) in cases {
            let got = LuskoWebAddress.short(URL(string: text))
            suite.expect(got == expected, "\(text) shows as \(String(describing: expected)): got \(String(describing: got))")
        }
        suite.expect(LuskoWebAddress.short(nil) == nil, "no address shows nothing")
        suite.expect(LuskoWebAddress.short(URL(string: "about:blank")) == nil, "a page with no host shows nothing")
    }
}
