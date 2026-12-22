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
        iconChoice(suite)
        panelPlacement(suite)
        panelSizes(suite)
        keepOnTop(suite)
        pinnedPanels(suite)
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

    // MARK: Panel sizes (solar.io, 2026-12-21)

    private static func panelSizes(_ suite: TestSuite) {
        typealias S = LuskoWebPanelSize
        suite.expect(S.allCases == [.compact, .medium, .large, .wide], "four sizes, smallest first: \(S.allCases)")
        suite.expect(S.compact.size == CGSize(width: 420, height: 640)
                        && S.medium.size == CGSize(width: 800, height: 600)
                        && S.large.size == CGSize(width: 1024, height: 768)
                        && S.wide.size == CGSize(width: 1280, height: 800),
                     "the presets are 420x640, 800x600, 1024x768 and 1280x800")
        suite.expect(S.default == .compact, "a site with no size gets Compact, the nearest to the old 440x600 panel")

        let icon = CGRect(x: 700, y: 880, width: 30, height: 24)
        func frame(_ size: S, on screen: P.Screen) -> CGRect {
            P.frame(icon: icon, screens: [screen], size: size.size)
        }

        // 1440x900 (24 pt menu bar, visible to y=876): every preset fits at its own size, top edge 4 pt under the bar.
        let main = mainScreen
        suite.expect(frame(.compact, on: main) == CGRect(x: 505, y: 232, width: 420, height: 640),
                     "Compact on 1440x900: \(frame(.compact, on: main))")
        suite.expect(frame(.medium, on: main) == CGRect(x: 315, y: 272, width: 800, height: 600),
                     "Medium on 1440x900: \(frame(.medium, on: main))")
        suite.expect(frame(.large, on: main) == CGRect(x: 203, y: 104, width: 1024, height: 768),
                     "Large on 1440x900: \(frame(.large, on: main))")
        // Wide, centred on an icon at x 715, would start at 75 and end at 1355: inside, so it stays centred.
        suite.expect(frame(.wide, on: main) == CGRect(x: 75, y: 72, width: 1280, height: 800),
                     "Wide on 1440x900: \(frame(.wide, on: main))")

        // 1280x800 (visible 1280x775): Wide is cut to the screen's width and to the room under the menu bar.
        let laptop = P.Screen(frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                              visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 775))
        let wideOnLaptop = frame(.wide, on: laptop)
        suite.expect(wideOnLaptop == CGRect(x: 0, y: 0, width: 1280, height: 771),
                     "Wide on 1280x800 shrinks to 1280x771: \(wideOnLaptop)")
        suite.expect(laptop.visibleFrame.contains(wideOnLaptop), "and stays on the screen")
        suite.expect(frame(.large, on: laptop).size == CGSize(width: 1024, height: 768),
                     "Large still fits 1280x800 whole: \(frame(.large, on: laptop))")

        // 1024x768, the test VM's screen (visible 1024x743): Large and Wide both become the whole visible width and the
        // room under the bar; Medium and Compact are untouched.
        let small = P.Screen(frame: CGRect(x: 0, y: 0, width: 1024, height: 768),
                             visibleFrame: CGRect(x: 0, y: 0, width: 1024, height: 743))
        for size in [S.large, .wide] {
            let placed = P.frame(icon: CGRect(x: 600, y: 745, width: 30, height: 22), screens: [small], size: size.size)
            suite.expect(placed == CGRect(x: 0, y: 0, width: 1024, height: 739),
                         "\(size) on 1024x768 shrinks to 1024x739: \(placed)")
            suite.expect(small.visibleFrame.contains(placed), "\(size) stays on the 1024x768 screen")
        }
        let mediumSmall = P.frame(icon: CGRect(x: 600, y: 745, width: 30, height: 22), screens: [small],
                                  size: S.medium.size)
        suite.expect(mediumSmall.size == CGSize(width: 800, height: 600) && small.visibleFrame.contains(mediumSmall),
                     "Medium fits 1024x768 whole: \(mediumSmall)")
    }

    // MARK: Keep on top (solar.io, 2026-12-21)

    private static func keepOnTop(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        // Clicking away: an unpinned panel closes, a pinned one stays.
        suite.expect(M.closesWithoutKey(isPinned: false, hasSheet: false, isHeld: false),
                     "unpinned, a panel closes when you click away")
        suite.expect(!M.closesWithoutKey(isPinned: true, hasSheet: false, isHeld: false),
                     "pinned, it stays when you click away")
        suite.expect(!M.closesWithoutKey(isPinned: false, hasSheet: true, isHeld: false)
                        && !M.closesWithoutKey(isPinned: false, hasSheet: false, isHeld: true),
                     "a sign-in sheet or a held panel still stays, as before")

        // Its layer: a drop-down unpinned, floating above other apps' windows when pinned.
        suite.expect(M.layer(isPinned: false) == .dropDown && M.layer(isPinned: true) == .floating,
                     "pinned floats; unpinned is a drop-down")

        // The icon click: a pinned panel that is showing closes, even while another app has the keyboard.
        suite.expect(M.panelState(isVisible: true, isKey: false, isPinned: true) == .front,
                     "a pinned panel without the keyboard counts as in front")
        suite.expect(M.route(.left, panel: M.panelState(isVisible: true, isKey: false, isPinned: true)) == .hide,
                     "so a click on its icon hides it")
        suite.expect(M.panelState(isVisible: true, isKey: false, isPinned: false) == .behind
                        && M.panelState(isVisible: true, isKey: true, isPinned: false) == .front
                        && M.panelState(isVisible: false, isKey: false, isPinned: true) == .closed,
                     "unpinned panels keep today's states; a hidden panel is closed whatever its pin")
    }

    // MARK: Pinned panels: dragging and reopening at launch

    private static func pinnedPanels(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        let main = mainScreen   // 1440x900, visible 0,0 to 1440x876
        let icon = CGRect(x: 700, y: 880, width: 30, height: 24)
        let medium = LuskoWebPanelSize.medium.size
        let anchored = P.frame(icon: icon, screens: [main], size: medium)

        // Dragged: a pinned panel opens where it was left, top-left on the saved point.
        let high = P.pinnedFrame(savedTopLeft: CGPoint(x: 300, y: 860), icon: icon, screens: [main], size: medium)
        suite.expect(high == CGRect(x: 300, y: 260, width: 800, height: 600),
                     "a saved spot with room keeps the whole size, top edge on the saved y: \(high)")
        let low = P.pinnedFrame(savedTopLeft: CGPoint(x: 100, y: 500), icon: icon, screens: [main], size: medium)
        suite.expect(low == CGRect(x: 100, y: 0, width: 800, height: 500),
                     "near the bottom the height shrinks to the room left: \(low)")
        suite.expect(P.pinnedFrame(savedTopLeft: nil, icon: icon, screens: [main], size: medium) == anchored,
                     "no saved position: the default anchored frame")

        // Off-screen positions fall back to the default, which is inside the visible frame.
        for (name, point) in [("far right", CGPoint(x: 5000, y: 700)), ("far left", CGPoint(x: -4000, y: 700)),
                              ("above the menu bar", CGPoint(x: 300, y: 2000)),
                              ("below the screen", CGPoint(x: 300, y: -50)),
                              ("hanging off the right edge", CGPoint(x: 1300, y: 700)),
                              ("top bar under the menu bar", CGPoint(x: 300, y: 890))] {
            let placed = P.pinnedFrame(savedTopLeft: point, icon: icon, screens: [main], size: medium)
            suite.expect(placed == anchored && main.visibleFrame.contains(placed),
                         "\(name): back to the default, inside the visible frame: \(placed)")
        }
        let nan = P.pinnedFrame(savedTopLeft: CGPoint(x: Double.nan, y: 700), icon: icon, screens: [main], size: medium)
        suite.expect(nan == anchored, "a non-finite position is ignored")

        // A second screen unplugged: a position that was on it falls back; while it is attached it stays.
        let second = P.Screen(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                              visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1056))
        let onSecond = P.pinnedFrame(savedTopLeft: CGPoint(x: 1600, y: 900), icon: icon,
                                     screens: [main, second], size: medium)
        suite.expect(onSecond == CGRect(x: 1600, y: 300, width: 800, height: 600),
                     "on the second screen while it is attached: kept: \(onSecond)")
        let gone = P.pinnedFrame(savedTopLeft: CGPoint(x: 1600, y: 900), icon: icon, screens: [main], size: medium)
        suite.expect(gone == anchored, "the same position once that screen is gone: default on the main screen: \(gone)")
        let tiny = P.Screen(frame: CGRect(x: 0, y: 0, width: 700, height: 500),
                            visibleFrame: CGRect(x: 0, y: 0, width: 700, height: 476))
        let shrunk = P.pinnedFrame(savedTopLeft: CGPoint(x: 0, y: 400), icon: nil, screens: [tiny], size: medium)
        suite.expect(shrunk == CGRect(x: 0, y: 0, width: 700, height: 400),
                     "wider than its screen: shrunk to the width, top kept: \(shrunk)")

        // The record decides which rule applies: an unpinned panel ignores a saved position.
        func site(_ id: String, pinned: Bool, open: Bool, at point: LuskoWebPanelPoint? = nil) -> LuskoWebAppRecord {
            LuskoWebAppRecord(id: id, displayName: id,
                              environments: [LuskoWebEnvironment(id: "d", name: "D",
                                                                 url: URL(string: "https://\(id).example")!)],
                              panelSize: .medium, keepOnTop: pinned, panelTopLeft: point, panelOpen: open)
        }
        let spot = LuskoWebPanelPoint(x: 300, y: 860)
        suite.expect(M.openFrame(for: site("web.a", pinned: true, open: true, at: spot), icon: icon, screens: [main])
                        == CGRect(x: 300, y: 260, width: 800, height: 600),
                     "pinned: opens at the saved position")
        suite.expect(M.openFrame(for: site("web.a", pinned: false, open: true, at: spot), icon: icon, screens: [main])
                        == anchored,
                     "unpinned: anchored under its icon as before, whatever is saved")
        let offScreen = LuskoWebPanelPoint(x: 9000, y: 9000)
        suite.expect(M.openFrame(for: site("web.a", pinned: true, open: true, at: offScreen), icon: icon, screens: [main])
                        == anchored,
                     "pinned with an off-screen position: the default anchored frame")

        // Reopen at launch: pinned and open only.
        let all = [site("web.a", pinned: true, open: true), site("web.b", pinned: true, open: false),
                   site("web.c", pinned: false, open: true), site("web.d", pinned: false, open: false),
                   site("web.e", pinned: true, open: true)]
        suite.expect(M.reopenAtLaunch(all) == ["web.a", "web.e"],
                     "only pinned-and-open sites reopen, in file order: \(M.reopenAtLaunch(all))")
        suite.expect(M.reopenAtLaunch([]).isEmpty, "no sites, nothing to reopen")
        suite.expect(M.reopensAtLaunch(site("web.a", pinned: true, open: true))
                        && !M.reopensAtLaunch(site("web.a", pinned: true, open: false))
                        && !M.reopensAtLaunch(site("web.a", pinned: false, open: true)),
                     "reopen needs both the pin and the open flag")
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
        suite.expect(env?.allowedHosts == ["*.youtube.com"],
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

    /// WEB-PORTAL-REDESIGN §0: a site opens only in the panel under its icon. Left click toggles it; right click and
    /// Control-click show the menu whatever the panel is doing.
    private static func clickRouting(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        suite.expect(M.route(.left, panel: .closed) == .open, "left click with no panel opens it")
        suite.expect(M.route(.left, panel: .behind) == .bringForward, "left click on a panel behind brings it forward")
        suite.expect(M.route(.left, panel: .front) == .hide, "left click on the panel in front hides it")
        for state in [M.PanelState.closed, .behind, .front] {
            suite.expect(M.route(.right, panel: state) == .showMenu, "right click shows the menu (\(state))")
            suite.expect(M.route(.controlLeft, panel: state) == .showMenu, "control-click shows the menu (\(state))")
        }
    }

    /// §6.7: Open, Reload, Open in Browser, the Address submenu only for 2+ addresses, then Edit in Settings.
    /// No "Open in Window" and no "Quit".
    private static func menuModel(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        let single = M.menu(for: record(environments: 1), selectedEnvironmentID: "work")
        suite.expect(single == [.open, .reload, .openInBrowser, .separator, .editInSettings],
                     "one address: no submenu: got \(single)")
        let multi = M.menu(for: record(environments: 3), selectedEnvironmentID: "home")
        suite.expect(multi == [.open, .reload, .openInBrowser,
                               .environments([
                                   .init(id: "work", name: "Work", isSelected: false),
                                   .init(id: "home", name: "Home", isSelected: true),
                                   .init(id: "lab", name: "Lab", isSelected: false)]),
                               .separator, .editInSettings],
                     "several addresses: the submenu marks the selected one: got \(multi)")
        suite.expect(M.MenuEntry.open.title(siteName: "ABC") == "Open ABC"
                        && M.MenuEntry.reload.title(siteName: "ABC") == "Reload"
                        && M.MenuEntry.openInBrowser.title(siteName: "ABC") == "Open in Browser"
                        && M.MenuEntry.editInSettings.title(siteName: "ABC") == "Edit ABC in Settings…"
                        && M.MenuEntry.separator.title(siteName: "ABC") == nil,
                     "menu titles name the site")
    }

    /// §6.4/§6.7: a config symbol wins, then the logo when there is one and the row asks for it, else a letter.
    private static func iconChoice(_ suite: TestSuite) {
        typealias M = LuskoWebMenuBarModel
        var site = record(environments: 1)
        site.displayName = "Tally X"
        let anySymbol: (String) -> Bool = { _ in true }
        suite.expect(M.icon(for: site, hasLogo: true, isValidSymbol: anySymbol) == .logo, "a logo shows when there is one")
        suite.expect(M.icon(for: site, hasLogo: false, isValidSymbol: anySymbol) == .letter("TX"),
                     "no logo yet: the letters")
        site.iconStyle = .letter
        suite.expect(M.icon(for: site, hasLogo: true, isValidSymbol: anySymbol) == .letter("TX"),
                     "Letter is used even when a logo exists")
        site.symbolName = "note.text"
        suite.expect(M.icon(for: site, hasLogo: true, isValidSymbol: anySymbol) == .symbol("note.text"),
                     "a symbol named in the config file wins")
        suite.expect(M.icon(for: site, hasLogo: true, isValidSymbol: { _ in false }) == .letter("TX"),
                     "an unknown symbol is ignored")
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
