// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The scratchpad docked at the side of the screen: when the pointer at the
// edge opens it (one display and several), where it sits, how its tabs stack,
// what Settings writes, and that none of it touches the notes. Expected values
// are hardcoded.

import Foundation

enum LuskoPadDockTests {
    typealias Watch = LuskoPadEdgeWatch
    typealias Layout = LuskoPadDockLayout

    /// A 1440 by 900 display with the menu bar (25) and the Dock (70) taken off.
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let visible = CGRect(x: 0, y: 70, width: 1440, height: 805)
    /// A larger display to its right, its bottom 200 points lower.
    private static let right = CGRect(x: 1440, y: -200, width: 2560, height: 1440)

    static func run(_ suite: TestSuite) {
        edgeOnOneDisplay(suite)
        edgeOnSeveralDisplays(suite)
        commandWatch(suite)
        hoverWatch(suite)
        layout(suite)
        sliding(suite)
        tabs(suite)
        places(suite)
        padIcon(suite)
        header(suite)
        preferences(suite)
        notesAreUntouched(suite)
    }

    // MARK: The edge

    private static func edgeOnOneDisplay(_ suite: TestSuite) {
        func hits(_ x: CGFloat, _ y: CGFloat, _ side: LuskoPadDock) -> Bool {
            LuskoPadEdge.screen(at: CGPoint(x: x, y: y), side: side, screens: [screen]) == screen
        }
        suite.expect(hits(1439.5, 450, .right) && hits(1440, 450, .right) && hits(1438, 450, .right),
                     "pad edge: the last two points of the right side are the edge, and so is the wall itself")
        suite.expect(!hits(1437, 450, .right) && !hits(1420, 450, .right),
                     "pad edge: three points in, where a scroll bar is, is not the edge")
        suite.expect(hits(0, 450, .left) && hits(2, 450, .left) && !hits(3, 450, .left),
                     "pad edge: the left side works the same way")
        suite.expect(!hits(0, 450, .right) && !hits(1440, 450, .left),
                     "pad edge: only the docked side counts")
        suite.expect(!hits(1440, 450, .off) && !hits(0, 450, .off), "pad edge: an undocked pad has no edge")
        suite.expect(!hits(1440, 899, .right) && !hits(1440, 853, .right) && hits(1440, 852, .right),
                     "pad edge: the top 48 points belong to hot corners and the menu bar")
        suite.expect(!hits(1440, 0, .right) && !hits(1440, 47, .right) && hits(1440, 48, .right),
                     "pad edge: the bottom 48 points belong to hot corners and the Dock")
    }

    private static func edgeOnSeveralDisplays(_ suite: TestSuite) {
        let both = [screen, right]
        func found(_ x: CGFloat, _ y: CGFloat, _ side: LuskoPadDock, _ screens: [CGRect]) -> CGRect? {
            LuskoPadEdge.screen(at: CGPoint(x: x, y: y), side: side, screens: screens)
        }
        suite.expect(found(1439.5, 450, .right, both) == nil && found(1440, 450, .right, both) == nil,
                     "pad edge: crossing from one display to the next never opens the pad docked right")
        suite.expect(found(1440.5, 450, .left, both) == nil && found(1439.5, 450, .left, both) == nil,
                     "pad edge: nor the pad docked left, on the way back")
        suite.expect(found(3999.5, 450, .right, both) == right, "pad edge: the outer right side opens on that display")
        suite.expect(found(0, 450, .left, both) == screen, "pad edge: the outer left side opens on the other one")
        suite.expect(found(1440.5, 1100, .left, both) == right,
                     "pad edge: above the smaller display the larger one's left side is a wall, so it opens there")
        suite.expect(found(1440.5, -100, .left, both) == right, "pad edge: and below it as well")

        let above = CGRect(x: 0, y: 900, width: 1440, height: 900)
        suite.expect(found(1440, 450, .right, [screen, above]) == screen
                        && found(1440, 1350, .right, [screen, above]) == above,
                     "pad edge: stacked displays each open their own")
        let leftOfMain = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        suite.expect(found(-1920, 450, .left, [screen, leftOfMain]) == leftOfMain
                        && found(0, 450, .left, [screen, leftOfMain]) == nil,
                     "pad edge: a display left of the main one, at negative coordinates, has the outer edge")
        suite.expect(found(1440, 450, .right, []) == nil, "pad edge: no displays, no edge")
    }

    // MARK: The gesture

    private static let atEdge = CGPoint(x: 1440, y: 450)
    private static let inside = CGPoint(x: 1300, y: 450)

    private static func step(_ watch: inout Watch, _ point: CGPoint, _ keys: Watch.Keys, _ now: TimeInterval,
                             dragging: Bool = false, opening: LuskoPadEdgeOpening = .command,
                             side: LuskoPadDock = .right) -> Watch.Step {
        watch.pointer(at: point, keys: keys, isDragging: dragging, now: now, side: side, opening: opening,
                      screens: [screen])
    }

    private static func commandWatch(_ suite: TestSuite) {
        let opens = Watch.Step.fire(screen: screen, byCommand: true)

        var watch = Watch()
        suite.expect(step(&watch, inside, .command, 0) == .none, "pad gesture: Command away from the edge does nothing")
        suite.expect(step(&watch, atEdge, .command, 0.1) == opens, "pad gesture: Command and the edge opens the pad")
        suite.expect(step(&watch, atEdge, .command, 0.2) == .none && step(&watch, atEdge, .command, 5) == .none,
                     "pad gesture: once per visit, however long the pointer stays")
        suite.expect(step(&watch, inside, .command, 6) == .none && step(&watch, atEdge, .command, 6.1) == opens,
                     "pad gesture: leaving the edge and coming back does it again")

        watch = Watch()
        suite.expect(step(&watch, atEdge, .none, 0) == .none && step(&watch, atEdge, .none, 30) == .none,
                     "pad gesture: a bare pointer at the edge does nothing by default, however long it rests")
        suite.expect(step(&watch, atEdge, .command, 31) == .none,
                     "pad gesture: Command pressed at a pointer parked there (Command-C at a scroll bar) does nothing")

        watch = Watch()
        suite.expect(step(&watch, atEdge, .none, 0) == .none && step(&watch, atEdge, .command, 0.4) == opens,
                     "pad gesture: Command a moment late still counts")
        watch = Watch()
        suite.expect(step(&watch, atEdge, .other, 0) == .none && step(&watch, atEdge, .other, 0.3) == .none,
                     "pad gesture: Command with another modifier belongs to another feature")

        watch = Watch()
        suite.expect(step(&watch, atEdge, .command, 0, dragging: true) == .none,
                     "pad gesture: a drag to the edge is window tiling or the Shelf, not this")
        suite.expect(step(&watch, atEdge, .command, 0.1) == .none,
                     "pad gesture: letting go of the drag at the edge does not open it either")
        suite.expect(step(&watch, inside, .none, 0.2) == .none && step(&watch, atEdge, .command, 0.3) == opens,
                     "pad gesture: after the drag has left, the next push works")

        watch = Watch()
        suite.expect(step(&watch, atEdge, .command, 0, opening: .off) == .none
                        && step(&watch, atEdge, .command, 0, side: .off) == .none,
                     "pad gesture: switched off, or not docked, it is silent")
    }

    private static func hoverWatch(_ suite: TestSuite) {
        var watch = Watch()
        suite.expect(step(&watch, atEdge, .none, 10, opening: .hover) == .wait(0.4),
                     "pad hover: arriving asks to be checked again, since a resting pointer sends nothing")
        suite.expect(step(&watch, atEdge, .none, 10.2, opening: .hover) == .none,
                     "pad hover: moving along the edge does not ask twice")
        suite.expect(step(&watch, atEdge, .none, 10.4, opening: .hover) == .fire(screen: screen, byCommand: false),
                     "pad hover: it opens after 0.4 seconds, and says it was not Command")
        suite.expect(step(&watch, atEdge, .none, 12, opening: .hover) == .none, "pad hover: once per visit")

        watch = Watch()
        _ = step(&watch, atEdge, .none, 0, opening: .hover)
        _ = step(&watch, inside, .none, 0.2, opening: .hover)
        suite.expect(step(&watch, atEdge, .none, 0.5, opening: .hover) == .wait(0.4),
                     "pad hover: brushing the edge and leaving starts the wait over")
        watch = Watch()
        suite.expect(step(&watch, atEdge, .command, 0, opening: .hover) == .fire(screen: screen, byCommand: true),
                     "pad hover: with Command there is no wait")
    }

    // MARK: Where it sits

    private static func layout(_ suite: TestSuite) {
        suite.expect(Layout.frame(side: .right, width: 360, visibleFrame: visible)
                        == CGRect(x: 1080, y: 86, width: 360, height: 773),
                     "pad dock: right, flush with the side, 16 points clear of the menu bar and the Dock")
        suite.expect(Layout.frame(side: .left, width: 360, visibleFrame: visible)
                        == CGRect(x: 0, y: 86, width: 360, height: 773),
                     "pad dock: left, the same")
        let besideDock = CGRect(x: 80, y: 0, width: 1360, height: 875)
        suite.expect(Layout.frame(side: .left, width: 300, visibleFrame: besideDock)
                        == CGRect(x: 80, y: 16, width: 300, height: 843),
                     "pad dock: with the system Dock on that side it stands beside it")

        suite.expect(Layout.width(saved: 0, visibleFrame: visible) == 360, "pad width: nothing saved yet is 360")
        suite.expect(Layout.width(saved: 280, visibleFrame: visible) == 280
                        && Layout.width(saved: 412, visibleFrame: visible) == 412
                        && Layout.width(saved: 560, visibleFrame: visible) == 560,
                     "pad width: a saved width comes back exactly")
        suite.expect(Layout.width(saved: 279, visibleFrame: visible) == 360
                        && Layout.width(saved: -50, visibleFrame: visible) == 360
                        && Layout.width(saved: .nan, visibleFrame: visible) == 360
                        && Layout.width(saved: .infinity, visibleFrame: visible) == 360,
                     "pad width: a value that cannot be right falls back")
        suite.expect(Layout.width(saved: 9000, visibleFrame: visible) == 560, "pad width: 560 at the most")
        suite.expect(Layout.width(saved: 560, visibleFrame: CGRect(x: 0, y: 0, width: 500, height: 800)) == 468,
                     "pad width: a small display wins over a wide pad")

        func dragged(_ side: LuskoPadDock, _ delta: CGFloat) -> CGFloat {
            Layout.draggedWidth(side: side, startWidth: 360, pointerDelta: delta, visibleFrame: visible)
        }
        suite.expect(dragged(.right, -100) == 460 && dragged(.right, 40) == 320,
                     "pad width: docked right, dragging left widens it")
        suite.expect(dragged(.left, 100) == 460 && dragged(.left, -40) == 320,
                     "pad width: docked left, dragging right widens it")
        suite.expect(dragged(.right, 900) == 280 && dragged(.right, -900) == 560,
                     "pad width: the drag stops at 280 and 560")
    }

    private static func sliding(_ suite: TestSuite) {
        let shownRight = CGRect(x: 1080, y: 86, width: 360, height: 773)
        let shownLeft = CGRect(x: 0, y: 86, width: 360, height: 773)
        suite.expect(Layout.hiddenFrame(side: .right, shown: shownRight, screen: screen, screens: [screen])
                        == CGRect(x: 1440, y: 86, width: 360, height: 773)
                        && Layout.hiddenFrame(side: .left, shown: shownLeft, screen: screen, screens: [screen])
                        == CGRect(x: -360, y: 86, width: 360, height: 773),
                     "pad slide: it leaves just past the side of the screen")
        suite.expect(Layout.hiddenFrame(side: .right, shown: shownRight, screen: screen, screens: [screen, right]) == nil,
                     "pad slide: with a display beyond, it fades instead of crossing that screen")
        suite.expect(Layout.hiddenFrame(side: .left, shown: shownLeft, screen: screen, screens: [screen, right])
                        == CGRect(x: -360, y: 86, width: 360, height: 773),
                     "pad slide: the free side still slides")
    }

    // MARK: Tabs

    private static func tabs(_ suite: TestSuite) {
        typealias T = LuskoPadTabStack
        suite.expect(T.height(count: 1, padHeight: 773) == 32 && T.height(count: 5, padHeight: 773) == 160,
                     "pad tabs: every note has a full row while they fit")
        suite.expect(T.height(count: 9, padHeight: 773) == 288, "pad tabs: nine rows fit in 40 percent of a laptop's height")
        suite.expect(T.height(count: 10, padHeight: 773) == 272 && T.height(count: 12, padHeight: 773) == 272,
                     "pad tabs: past that, eight and a half, so the cut row shows there are more")
        suite.expect(T.height(count: 12, padHeight: 1408) == 384, "pad tabs: a tall display shows all twelve")
        suite.expect(T.height(count: 12, padHeight: 220) == 80 && T.height(count: 3, padHeight: 220) == 96,
                     "pad tabs: the shortest pad keeps two and a half rows, and does not scroll three")
        suite.expect(T.height(count: 12, padHeight: 0) == 80, "pad tabs: a height not known yet is not zero rows")
        suite.expect(ScratchpadDocument.maximumPadCount == 12, "pad tabs: the counts above cover the most notes there can be")

        suite.expect(T.opening(of: "") == "" && T.opening(of: "\n\n   \n") == "", "pad tabs: an empty note says nothing")
        suite.expect(T.opening(of: "\n# **Call** the plumber\nTuesday") == "Call the plumber",
                     "pad tabs: the first line with words, without its Markdown marks")
        suite.expect(T.opening(of: "---\nAfter the rule") == "After the rule", "pad tabs: a divider is not words")
    }

    // MARK: Settings

    /// What the Scratchpad's page header says for each place.
    private static func header(_ suite: TestSuite) {
        typealias P = LuskoPadPlace
        func opens(_ place: P, _ language: AppLanguage) -> String { place.openingSentence(language: language) }
        suite.expect(opens(.window, .enUS) == "Opens in its own window. Double-click it in the sidebar to open it.",
                     "pad header: a floating pad keeps the sentence every windowed tool has (got \(opens(.window, .enUS)))")
        suite.expect(opens(.left, .enUS)
                        == "Opens at the left edge. Double-click it in the sidebar to open it."
                        && opens(.right, .enUS)
                        == "Opens at the right edge. Double-click it in the sidebar to open it.",
                     "pad header: a docked pad names its edge")
        suite.expect(opens(.island, .enUS)
                        == "Opens in the Dynamic Island. Double-click it in the sidebar.",
                     "pad header: the island")
        suite.expect(opens(.left, .de)
                        == "Öffnet sich am linken Rand. Doppelklicke es in der Seitenleiste, um es zu öffnen."
                        && opens(.right, .de)
                        == "Öffnet sich am rechten Rand. Doppelklicke es in der Seitenleiste, um es zu öffnen.",
                     "pad header: the edges in German")

        let strings = FeatureStrings.scratchpad(.enUS)
        suite.expect(P.window.summary(strings) == "Floating pads for short-lived notes",
                     "pad header: only the window calls them floating pads")
        suite.expect([P.island, .left, .right].map { $0.summary(strings) }
                        == Array(repeating: "Quick notes in separate tabs", count: 3),
                     "pad header: docked or in the island, the description says nothing about floating")
        suite.expect([P.window, .island, .left, .right].map(\.symbolName)
                        == ["macwindow", "rectangle.topthird.inset.filled", "sidebar.left", "sidebar.right"],
                     "pad header: each place has its own symbol")
    }

    private static func places(_ suite: TestSuite) {
        typealias P = LuskoPadPlace
        suite.expect(P.choices(islandShowsPad: true) == [.island, .window, .left, .right]
                        && P.choices(islandShowsPad: false) == [.window, .left, .right],
                     "pad place: the island is offered only while it can show the pad")
        suite.expect(P.current(dock: .off, standalone: false, islandShowsPad: true) == .island
                        && P.current(dock: .off, standalone: true, islandShowsPad: true) == .window
                        && P.current(dock: .off, standalone: false, islandShowsPad: false) == .window,
                     "pad place: an existing user sees the choice they already had")
        suite.expect(P.current(dock: .left, standalone: false, islandShowsPad: true) == .left
                        && P.current(dock: .right, standalone: true, islandShowsPad: false) == .right,
                     "pad place: docked wins over the island and the window")

        let name = "com.vorssaint.tests.lusko-pad-dock"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "pad place: a test defaults suite opens")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        func stored() -> String {
            let standalone = (defaults.object(forKey: "mixerScratchpadStandalone") as? Bool).map(String.init) ?? "unset"
            let shortcut = (defaults.object(forKey: "scratchpadShortcutEnabled") as? Bool).map(String.init) ?? "unset"
            return "\(defaults.string(forKey: "luskoScratchpadDock") ?? "unset") \(standalone) \(shortcut)"
        }
        P.window.store(islandShowsPad: false, in: defaults)
        suite.expect(stored() == "off unset unset", "pad place: Window with the island off leaves the rest alone")
        P.window.store(islandShowsPad: true, in: defaults)
        suite.expect(stored() == "off true unset", "pad place: Window with the island on keeps the pad out of it")
        P.right.store(islandShowsPad: true, in: defaults)
        suite.expect(stored() == "right true true", "pad place: docking switches the shortcut on")
        defaults.set(false, forKey: "scratchpadShortcutEnabled")
        P.left.store(islandShowsPad: true, in: defaults)
        suite.expect(stored() == "left true false", "pad place: changing sides leaves a shortcut the user switched off")
        P.island.store(islandShowsPad: true, in: defaults)
        suite.expect(stored() == "off false false", "pad place: back to the island undocks it")
    }

    // MARK: The icon on the pad

    private static func padIcon(_ suite: TestSuite) {
        typealias P = LuskoPadPlace
        suite.expect(P.onThePad == [.left, .window, .right],
                     "pad icon: the choices lie as the places do on the screen")
        suite.expect(P.onThePad.map { $0.title(language: .enUS) } == ["Left edge", "Window", "Right edge"]
                        && P.onThePad.map { $0.title(language: .de) } == ["Linker Rand", "Fenster", "Rechter Rand"],
                     "pad icon: each choice has the name Settings gives it")
        suite.expect([P.window, .left, .right].map(\.padIconName) == ["sidebar.left", "sidebar.left", "sidebar.right"],
                     "pad icon: docked, the drawing is on the pad's own side")
        suite.expect(P.window.padIconLabel(language: .enUS) == "Dock at the side of the screen"
                        && P.left.padIconLabel(language: .enUS) == "Undock or change sides"
                        && P.right.padIconLabel(language: .enUS) == "Undock or change sides"
                        && P.window.padIconLabel(language: .de) == "Am Bildschirmrand andocken"
                        && P.right.padIconLabel(language: .de) == "Lösen oder Seite wechseln",
                     "pad icon: the tooltip says what the click leads to, in both languages")

        let name = "com.vorssaint.tests.lusko-pad-icon"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "pad icon: a test defaults suite opens")
            return
        }
        // Floating, left, right and back, for a pad that opens in the island
        // and for one that has none: after each click the pad stands where it
        // was sent and Settings marks that same place.
        for islandShowsPad in [true, false] {
            defaults.removePersistentDomain(forName: name)
            var seen: [String] = []
            for choice in [P.left, .right, .window] {
                choice.store(islandShowsPad: islandShowsPad, in: defaults)
                let dock = LuskoPadDock.current(in: defaults)
                let settings = P.current(dock: dock, standalone: defaults.bool(forKey: "mixerScratchpadStandalone"),
                                         islandShowsPad: islandShowsPad)
                seen.append("\(dock.rawValue) \(P.standing(at: dock)) \(settings)")
            }
            suite.expect(seen == ["left left left", "right right right", "off window window"],
                         "pad icon: Settings follows every switch, island \(islandShowsPad) (got \(seen))")
        }
        defaults.removePersistentDomain(forName: name)
        suite.expect(P.current(dock: .off, standalone: false, islandShowsPad: true) == .island
                        && P.standing(at: .off) == .window,
                     "pad icon: a pad moved out of the island is standing in a window")
    }

    private static func preferences(_ suite: TestSuite) {
        suite.expect(Defaults.registeredDefaults["luskoScratchpadDock"] as? String == "off"
                        && Defaults.registeredDefaults["luskoScratchpadDockEdge"] as? String == "command",
                     "pad dock: off until chosen, and then only Command opens it at the edge")
        suite.expect(LuskoPadDock.sanitized(nil) == .off && LuskoPadDock.sanitized("top") == .off
                        && LuskoPadDock.sanitized("left") == .left && LuskoPadDock.sanitized("right") == .right,
                     "pad dock: an unknown side is not docked")
        suite.expect(LuskoPadEdgeOpening.sanitized(nil) == .command && LuskoPadEdgeOpening.sanitized("click") == .command
                        && LuskoPadEdgeOpening.sanitized("hover") == .hover && LuskoPadEdgeOpening.sanitized("off") == .off,
                     "pad dock: an unknown gesture is the careful one")
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect(exported.contains("luskoScratchpadDock") && exported.contains("luskoScratchpadDockEdge")
                        && !exported.contains("luskoScratchpadDockWidth"),
                     "pad dock: the side and the gesture travel in a backup, the width stays with this Mac's screen")

        typealias R = LuskoScratchpadRouting
        suite.expect(!R.triesIsland(callerAllows: true, opensStandalone: false, isDocked: true),
                     "pad dock: a docked pad does not open in the island")
        suite.expect(R.triesIsland(callerAllows: true, opensStandalone: false, isDocked: false),
                     "pad dock: undocked, the island opens as before")
    }

    // MARK: Notes

    /// A notes file as it was written before the pad could dock, with rich text
    /// and a field from some newer build. It reads, and writes back, the same.
    private static let savedNotes = """
    {"pads":[
      {"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","name":"Quarterly planning notes for the garden",
       "text":"# Beds\\n- [x] Mulch\\n- [ ] Compost","modifiedAt":787000000},
      {"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FE","name":"Scratchpad 2",
       "text":"**Paint** colours: `#C8841A`","rich":{"fromLater":[1,2]}}],
     "selectedID":"6F9619FF-8B86-4D01-B42D-00CF4FC964FE"}
    """

    private static func notesAreUntouched(_ suite: TestSuite) {
        guard let before = (try? JSONSerialization.jsonObject(with: Data(savedNotes.utf8))) as? NSDictionary,
              let document = ScratchpadDocument.decoded(Data(savedNotes.utf8), defaultName: "Scratchpad"),
              document.pads.count == 2 else {
            suite.expect(false, "pad notes: a file from before docking opens")
            return
        }
        // What a docked tab shows of each note.
        suite.expect(document.pads[0].name == "Quarterly planning notes for the garden"
                        && LuskoPadTabStack.opening(of: document.pads[0].text) == "Beds"
                        && LuskoPadTabStack.opening(of: document.pads[1].text) == "Paint colours: #C8841A",
                     "pad notes: a tab has the note's whole name and its opening words")
        let after = document.encoded().flatMap { try? JSONSerialization.jsonObject(with: $0) }
        suite.expect((after as? NSDictionary) == before,
                     "pad notes: it is written back field for field, with nothing about docking in it")
    }
}
