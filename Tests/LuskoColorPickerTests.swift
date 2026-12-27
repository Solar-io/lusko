// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The color picker: the screen under it shows the colors its loupe reports, the
// loupe covers a readable area on Retina, and picked colors are remembered.
// Expectations are hard-coded.

import Foundation

enum LuskoColorPickerTests {
    static func run(_ suite: TestSuite) {
        screenIsNotDimmed(suite)
        loupeCoversAReadableArea(suite)
        history(suite)
    }

    /// A 22% dim over white reads as grey (206 on a TV profile) while the loupe
    /// says #FFFFFF, which looks like a loupe that stopped seeing the screen.
    private static func screenIsNotDimmed(_ suite: TestSuite) {
        for (notch, frozen, dragging) in [(false, true, false), (false, false, false), (false, true, true), (true, true, false)] {
            let alpha = ScreenshotSupport.selectionDimAlpha(notchControls: notch, isFrozen: frozen,
                                                            isDragging: dragging, isPickingColor: true)
            suite.expect(alpha == 0, "color picker: the screen keeps its true colors, got dim \(alpha)")
        }
        suite.expect(ScreenshotSupport.selectionDimAlpha(notchControls: false, isFrozen: true, isDragging: false) == 0.22,
                     "color picker: screenshot selection still dims")
    }

    private static func loupeCoversAReadableArea(_ suite: TestSuite) {
        let retina = ScreenshotSupport.captureLoupeSampleSide(zoom: 1, pointScale: 2)
        suite.expect(retina == 27, "color picker loupe: 27 pixels (13.5 pt) on a 2x display, got \(retina)")
        let plain = ScreenshotSupport.captureLoupeSampleSide(zoom: 1, pointScale: 1)
        suite.expect(plain == 13, "color picker loupe: 13 pixels on a 1x display, got \(plain)")
        suite.expect(ScreenshotSupport.captureLoupeGridVisible(
            frameSide: ScreenshotSupport.colorPickerLoupeFrameSide, sampleSide: 27),
                     "color picker loupe: single pixels still read apart on Retina")
    }

    private static func history(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.color-history"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "color history: test defaults")
            return
        }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let history = LuskoColorHistory(defaults: defaults)
        suite.expect(history.colors.isEmpty, "color history: starts empty")

        history.record(red: 1, green: 0, blue: 0)
        history.record(red: 0.2, green: 0.4, blue: 0.6)
        history.record(red: 1, green: 0, blue: 0)
        suite.expect(LuskoColorHistory(defaults: defaults).colors == ["#FF0000", "#336699"],
                     "color history: persists, newest first, a repeat moves up, got \(history.colors)")
        suite.expect(LuskoColorHistory.value("#336699", format: .rgb, bareHex: false) == "rgb(51, 102, 153)",
                     "color history: a saved color is written in the format set now")
        suite.expect(LuskoColorHistory.value("#336699", format: .hex, bareHex: true) == "336699",
                     "color history: bare hex is honoured")

        history.remove("#FF0000")
        suite.expect(history.colors == ["#336699"], "color history: remove takes one color")
        history.clear()
        suite.expect(history.colors.isEmpty, "color history: clear empties it")

        for index in 0..<70 { history.record(red: Double(index) / 255, green: 0, blue: 0) }
        suite.expect(history.colors.count == 60 && history.colors.first == "#450000" && history.colors.last == "#0A0000",
                     "color history: keeps the newest 60, got \(history.colors.count)")

        defaults.set(["#12", "red", "#00FF00"], forKey: DefaultsKey.colorPickerHistory)
        suite.expect(history.colors == ["#00FF00"], "color history: unreadable entries are skipped")

        suite.expect(SettingsBackupSupport.exportKeys().contains(DefaultsKey.colorPickerHistory),
                     "color history: travels with the settings backup")
        suite.expect(LuskoNavCatalog.item(forID: "colorPicker")?.isApp == true
                        && LuskoAppOpenPlan.kind(for: "colorPicker") == .ownWindow
                        && LuskoAppWindowRules.rule(for: "colorPicker") != nil,
                     "color picker: opens on its own, in its own window")
    }
}
