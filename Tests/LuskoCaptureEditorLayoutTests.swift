// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Capture+ editor window: how many tools fit across the title bar and how
// wide the window opens with the backdrop panel. Expected values are hardcoded.

import Foundation

enum LuskoCaptureEditorLayoutTests {
    typealias L = LuskoCaptureEditorLayout

    static func run(_ suite: TestSuite) {
        suite.run("CaptureEditorLayoutTests.testToolsThatFit") { toolsThatFit(suite) }
        suite.run("CaptureEditorLayoutTests.testPanelWidensTheWindow") { panelWidth(suite) }
        suite.run("CaptureEditorLayoutTests.testWarmBackdrops") { warmBackdrops(suite) }
    }

    private static func warmBackdrops(_ suite: TestSuite) {
        let offered = L.backdropPresets.map(\.rawValue)
        suite.expect(offered == ["sand", "terracotta", "amber", "olive", "pine", "cream", "cocoa", "sunset"],
                     "capture editor: the picker offers the warm set, sand first")
        suite.expect(!offered.contains("candy") && !offered.contains("none"),
                     "capture editor: no purple gradient, and None keeps its own swatch")
        suite.expect(L.backdropPresets.allSatisfy { $0.stops.count == 2 },
                     "capture editor: every offered backdrop has its two stops")
        suite.expect(ScreenshotSupport.BackdropID(rawValue: "candy")?.stops.count == 2
                     && ScreenshotSupport.BackdropID(rawValue: "graphite")?.stops.count == 2,
                     "capture editor: a saved purple or graphite backdrop still renders")
    }

    private static func toolsThatFit(_ suite: TestSuite) {
        suite.expect(L.visibleTools(count: 15, width: 15 * 31) == 15,
                     "capture editor: every tool shows when they all fit")
        suite.expect(L.visibleTools(count: 15, width: 1000) == 15,
                     "capture editor: spare room never invents tools")
        suite.expect(L.visibleTools(count: 15, width: 10 * 31) == 9,
                     "capture editor: ten slots hold nine tools and the overflow button")
        suite.expect(L.visibleTools(count: 15, width: 10 * 31 - 1) == 8,
                     "capture editor: a slot short drops one more tool")
        suite.expect(L.visibleTools(count: 15, width: 0) == 1 && L.visibleTools(count: 15, width: -40) == 1,
                     "capture editor: the first tool always shows")
        suite.expect(L.visibleTools(count: 0, width: 500) == 0, "capture editor: no tools, no buttons")
    }

    private static func panelWidth(_ suite: TestSuite) {
        suite.expect(L.contentWidth(base: 900, panelShown: false, maximumWidth: 2000) == 900,
                     "capture editor: a closed panel leaves the width alone")
        suite.expect(L.contentWidth(base: 900, panelShown: true, maximumWidth: 2000) == 1192,
                     "capture editor: the open panel adds its 292 pt")
        suite.expect(L.contentWidth(base: 900, panelShown: true, maximumWidth: 1000) == 1000,
                     "capture editor: the panel never pushes the window past the screen's share")
        suite.expect(L.contentWidth(base: 1200, panelShown: true, maximumWidth: 1000) == 1200,
                     "capture editor: the panel never shrinks a window already at its size")
    }
}
