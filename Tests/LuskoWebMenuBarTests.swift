// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A web app's own menu bar icon: slot selection, icon fallback, click routing,
// the right-click menu and the reconcile application. Foundation-only; the
// AppKit half (`Live/LuskoWebMenuBarLive.swift`) is not linked here and is
// checked in the running app. Expected values are hardcoded.
//
// Run from `LuskoWebPortalTests.run`.

import Foundation

enum LuskoWebMenuBarTests {
    static func run(_ suite: TestSuite) {
        portalSlots(suite)
        iconFallback(suite)
        clickRouting(suite)
        menuModel(suite)
        panelPlacement(suite)
        urlEntry(suite)
        MainActor.assumeIsolated { itemSet(suite) }
    }

    private static func slot(_ feature: String, _ instance: String,
                             symbol: String = "globe") -> LuskoStatusItemSlot {
        LuskoStatusItemSlot(featureID: feature, instanceID: instance,
                            title: instance, symbolName: symbol)
    }

    private static func record(environments: Int) -> LuskoWebAppRecord {
        let all = [("work", "Work"), ("home", "Home"), ("lab", "Lab")].prefix(environments)
        return LuskoWebAppRecord(
            id: "web.x", displayName: "X",
            environments: all.map {
                LuskoWebEnvironment(id: $0.0, name: $0.1,
                                    url: URL(string: "https://example.org/\($0.0)")!)
            })
    }

    // MARK: Panel placement

    private typealias P = LuskoWebPanelPlacement

    /// 1440x900 main screen, 24pt menu bar: visible frame ends at y=876.
    private static let mainScreen = P.Screen(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876))
    /// A second screen LEFT of the main one, so its x is negative.
    private static let leftScreen = P.Screen(
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))

    private static func panelPlacement(_ suite: TestSuite) {
        let main = mainScreen, left = leftScreen
        // Normal: centred on the icon, top edge 4pt under the visible frame.
        let normal = P.frame(icon: CGRect(x: 700, y: 880, width: 30, height: 24), screens: [main])
        suite.expect(normal == CGRect(x: 495, y: 272, width: 440, height: 600),
                     "normal placement: \(normal)")

        // The icon's own y is ignored: a wrong y (the macOS 26 symptom) must
        // not move the panel.
        let wrongY = P.frame(icon: CGRect(x: 700, y: -400, width: 30, height: 24), screens: [main])
        suite.expect(wrongY == normal, "a bogus icon y does not move the panel: \(wrongY)")
        suite.expect(normal.maxY == 872, "top edge sits 4pt below visibleFrame.maxY: \(normal.maxY)")

        // Near the right edge: clamped fully inside, 8pt margin.
        let right = P.frame(icon: CGRect(x: 1400, y: 880, width: 30, height: 24), screens: [main])
        suite.expect(right.maxX == 1432 && right.minX == 992,
                     "icon near the right edge clamps the panel inside: \(right)")
        let leftEdge = P.frame(icon: CGRect(x: 2, y: 880, width: 30, height: 24), screens: [main])
        suite.expect(leftEdge.minX == 8, "icon near the left edge clamps to the margin: \(leftEdge)")

        // Missing / empty / off-screen icon: top-right of the main screen.
        let topRight = CGRect(x: 992, y: 272, width: 440, height: 600)
        suite.expect(P.frame(icon: nil, screens: [main]) == topRight, "no icon frame falls back")
        suite.expect(P.frame(icon: .zero, screens: [main]) == topRight, "a zero icon frame falls back")
        suite.expect(P.frame(icon: CGRect(x: 9000, y: 880, width: 30, height: 24), screens: [main])
                        == topRight, "an icon on no screen falls back")
        suite.expect(P.frame(icon: CGRect(x: CGFloat.nan, y: 880, width: 30, height: 24),
                             screens: [main]) == topRight, "a NaN icon frame falls back")

        // Second screen on the left (negative x): the panel follows the icon
        // onto THAT screen, not the main one.
        let two = P.frame(icon: CGRect(x: -500, y: 1060, width: 30, height: 24), screens: [main, left])
        suite.expect(two == CGRect(x: -705, y: 451, width: 440, height: 600),
                     "icon on the left-hand screen places the panel there: \(two)")
        let twoEdge = P.frame(icon: CGRect(x: -1915, y: 1060, width: 30, height: 24),
                              screens: [main, left])
        suite.expect(twoEdge.minX == -1912, "negative-x screen clamps to its own margin: \(twoEdge)")
        suite.expect(P.frame(icon: nil, screens: [main, left]) == topRight,
                     "fallback uses the first (main) screen")

        // Tiny visible frame: the panel shrinks to fit rather than overflowing.
        let tinyScreen = P.Screen(frame: CGRect(x: 0, y: 0, width: 300, height: 260),
                                  visibleFrame: CGRect(x: 0, y: 0, width: 300, height: 236))
        let tiny = P.frame(icon: CGRect(x: 150, y: 240, width: 20, height: 20), screens: [tinyScreen])
        suite.expect(tiny == CGRect(x: 0, y: 0, width: 300, height: 232),
                     "tiny visible frame: panel fits inside it: \(tiny)")
        suite.expect(tinyScreen.visibleFrame.contains(tiny), "and is fully contained")

        // Height is capped to the visible frame.
        let shortScreen = P.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 500),
                                   visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 476))
        let short = P.frame(icon: CGRect(x: 700, y: 480, width: 30, height: 24), screens: [shortScreen])
        suite.expect(short.height == 472 && short.maxY == 472,
                     "height is capped to the visible frame: \(short)")

        suite.expect(P.frame(icon: nil, screens: []).size == P.preferredSize,
                     "no screens at all still yields a sized frame")
    }

    // MARK: URL entry

    private static func urlEntry(_ suite: TestSuite) {
        func norm(_ s: String) -> String? { LuskoWebURLInput.normalized(s)?.absoluteString }
        suite.expect(norm("youtube.com") == "https://youtube.com", "bare host gets https")
        suite.expect(norm("  youtube.com ") == "https://youtube.com", "whitespace trimmed")
        suite.expect(norm("www.youtube.com/watch") == "https://www.youtube.com/watch", "host with path")
        suite.expect(norm("localhost:3000") == "http://localhost:3000", "localhost:port is http")
        suite.expect(norm("localhost") == "http://localhost", "bare localhost is http")
        suite.expect(norm("192.168.1.5:8080/x") == "http://192.168.1.5:8080/x", "IP literal is http")
        suite.expect(norm("example.com:8443/a") == "https://example.com:8443/a", "host:port is https")
        suite.expect(norm("[::1]:8080/") == "http://[::1]:8080/", "IPv6 literal is http")
        // Never rewritten once a scheme is present.
        suite.expect(norm("http://youtube.com") == "http://youtube.com", "http kept")
        suite.expect(norm("https://youtube.com/a") == "https://youtube.com/a", "https kept")
        suite.expect(norm("file:///etc/hosts") == "file:///etc/hosts", "file kept as is")
        suite.expect(norm("javascript:alert(1)") == "javascript:alert(1)", "javascript kept as is")
        suite.expect(norm("data:text/html,hi") == "data:text/html,hi", "data kept as is")
        suite.expect(norm("youtube") == "youtube", "a dotless word is not a host")

        // Decode: the stored bare string now has a host and validates.
        let json = Data(#"{"id":"yt","name":"YT","url":"youtube.com"}"#.utf8)
        let env = try? JSONDecoder().decode(LuskoWebEnvironment.self, from: json)
        suite.expect(env?.url.absoluteString == "https://youtube.com", "decoded url is normalized")
        suite.expect(env?.allowedHosts == ["youtube.com"],
                     "allowedHosts derive from the normalized url: \(String(describing: env?.allowedHosts))")
        let rec = LuskoWebAppRecord(id: "web.yt", displayName: "YT",
                                    environments: env.map { [$0] } ?? [])
        suite.expect(!rec.problems.contains { $0.detail.contains("has no host") },
                     "no 'has no host' problem: \(rec.problems)")
        let bad = Data(#"{"id":"x","url":"javascript:alert(1)"}"#.utf8)
        let badEnv = try? JSONDecoder().decode(LuskoWebEnvironment.self, from: bad)
        suite.expect(badEnv?.url.host() == nil && badEnv?.url.scheme == "javascript",
                     "javascript: still decodes to a hostless url (validation rejects it)")

        // Subdomains of an allowed host are inside it; unrelated hosts are not.
        let allowed = ["youtube.com"]
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("www.youtube.com", in: allowed),
                     "www.youtube.com is inside youtube.com")
        suite.expect(LuskoWebLinkPolicy.isHostAllowed("m.youtube.com", in: allowed),
                     "m.youtube.com is inside youtube.com")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("evilyoutube.com", in: allowed),
                     "no dot-less suffix match")
        suite.expect(!LuskoWebLinkPolicy.isHostAllowed("accounts.google.com", in: allowed),
                     "google sign-in is a different site")
    }

    private static func portalSlots(_ suite: TestSuite) {
        let wanted = [slot("webPortal", "web.thunk"), slot("capturePlus", "x"),
                      slot("webPortal", "web.two")]
        suite.expect(LuskoWebMenuBarModel.portalSlots(wanted).map(\.id)
                        == ["webPortal/web.thunk", "webPortal/web.two"],
                     "only web portal slots are this controller's, in order")
        suite.expect(LuskoWebMenuBarModel.portalSlots([]).isEmpty, "no slots, no items")
    }

    private static func iconFallback(_ suite: TestSuite) {
        let known: (String) -> Bool = { $0 == "note.text" }
        suite.expect(LuskoWebMenuBarModel.symbol(for: "note.text", isValid: known) == "note.text",
                     "a valid symbol is used as written")
        suite.expect(LuskoWebMenuBarModel.symbol(for: " note.text ", isValid: known) == "note.text",
                     "surrounding whitespace is trimmed")
        suite.expect(LuskoWebMenuBarModel.symbol(for: "no.such.symbol", isValid: known) == "globe",
                     "an unknown symbol falls back to the globe")
        suite.expect(LuskoWebMenuBarModel.symbol(for: "", isValid: { _ in true }) == "globe",
                     "an empty symbol falls back even if the validator accepts everything")
    }

    private static func clickRouting(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        suite.expect(M.route(.left, windowIsOpen: false) == .togglePopover,
                     "left click toggles the popover")
        suite.expect(M.route(.left, windowIsOpen: true) == .focusWindow,
                     "left click with the window open focuses the window")
        suite.expect(M.route(.right, windowIsOpen: false) == .showMenu, "right click shows the menu")
        suite.expect(M.route(.controlLeft, windowIsOpen: false) == .showMenu,
                     "control-click shows the menu")
        suite.expect(M.route(.right, windowIsOpen: true) == .showMenu,
                     "right click shows the menu even with the window open")
    }

    private static func menuModel(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        let single = M.menu(for: record(environments: 1), selectedEnvironmentID: "work")
        suite.expect(single == [.reload, .openInWindow, .openInDefaultBrowser, .separator, .quit],
                     "one environment: no environment submenu: got \(single)")
        let multi = M.menu(for: record(environments: 3), selectedEnvironmentID: "home")
        suite.expect(multi == [.reload, .openInWindow,
                               .environments([
                                   .init(id: "work", name: "Work", isSelected: false),
                                   .init(id: "home", name: "Home", isSelected: true),
                                   .init(id: "lab", name: "Lab", isSelected: false)]),
                               .openInDefaultBrowser, .separator, .quit],
                     "several environments: submenu marks the selected one: got \(multi)")
        suite.expect(M.MenuEntry.reload.title == "Reload"
                        && M.MenuEntry.openInWindow.title == "Open in Window"
                        && M.MenuEntry.openInDefaultBrowser.title == "Open in Default Browser"
                        && M.MenuEntry.quit.title == "Quit Lusko"
                        && M.MenuEntry.separator.title == nil,
                     "menu titles")
    }

    @MainActor
    private static func itemSet(_ suite: TestSuite) {
        var log: [String] = []
        let set = LuskoStatusItemSet<String>(
            make: { log.append("make \($0.id)"); return $0.id },
            update: { log.append("update \($1.id)"); _ = $0 },
            remove: { log.append("remove \($0)") })

        set.apply(wanted: [slot("webPortal", "a"), slot("webPortal", "b")])
        suite.expect(log == ["make webPortal/a", "make webPortal/b"], "created: got \(log)")
        suite.expect(set.ids == ["webPortal/a", "webPortal/b"], "both tracked")

        log = []
        set.apply(wanted: [slot("webPortal", "b", symbol: "star"), slot("webPortal", "c")])
        suite.expect(log == ["remove webPortal/a", "make webPortal/c", "update webPortal/b"],
                     "removed, created, kept one updated in place: got \(log)")
        suite.expect(set.ids == ["webPortal/b", "webPortal/c"], "tracking follows the wanted set")

        log = []
        set.removeAll()
        suite.expect(log == ["remove webPortal/b", "remove webPortal/c"] && set.ids.isEmpty,
                     "uninstall: every item removed: got \(log)")

        log = []
        set.apply(wanted: [])
        suite.expect(log.isEmpty, "an empty reconcile on an empty set does nothing")
    }
}
