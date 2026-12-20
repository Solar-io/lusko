// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Capture focus: the pixels of an area selection are grabbed BEFORE the overlay
// appears whenever another app is in front, so a transient popover is
// photographed open. Expectations are hard-coded, never read from the code.

import Foundation

enum LuskoCaptureFocusTests {
    static func run(_ suite: TestSuite) {
        suite.run("CaptureFocusTests.testOtherAppInFrontForcesGrabBeforeOverlay") { testForces(suite) }
        suite.run("CaptureFocusTests.testGeometrySessionsStayLive") { testGeometry(suite) }
        suite.run("CaptureFocusTests.testOwnAppInFrontOrOptOutKeepsPreference") { testKeepsPreference(suite) }
        suite.run("CaptureFocusTests.testFreezePreferenceAlwaysWins") { testFreezeWins(suite) }
        suite.run("CaptureFocusTests.testDefaultsKey") { testDefaults(suite) }
    }

    private static func decide(freeze: Bool, image: Bool, other: Bool, keep: Bool) -> Bool {
        LuskoCaptureFocus.shouldGrabBeforeOverlay(freezePreference: freeze, isImageSelection: image,
                                                  otherAppIsFrontmost: other, keepFocusedAppOpen: keep)
    }

    private static func testForces(_ suite: TestSuite) {
        let name = "CaptureFocusTests.testOtherAppInFrontForcesGrabBeforeOverlay"
        suite.expect(decide(freeze: false, image: true, other: true, keep: true),
                     "\(name): live mode with another app in front must grab first")
    }

    private static func testGeometry(_ suite: TestSuite) {
        let name = "CaptureFocusTests.testGeometrySessionsStayLive"
        suite.expect(!decide(freeze: false, image: false, other: true, keep: true),
                     "\(name): scrolling/recording selection keeps the live screen")
    }

    private static func testKeepsPreference(_ suite: TestSuite) {
        let name = "CaptureFocusTests.testOwnAppInFrontOrOptOutKeepsPreference"
        suite.expect(!decide(freeze: false, image: true, other: false, keep: true),
                     "\(name): Lusko in front, live mode stays live")
        suite.expect(!decide(freeze: false, image: true, other: true, keep: false),
                     "\(name): opted out, live mode stays live")
    }

    private static func testFreezeWins(_ suite: TestSuite) {
        let name = "CaptureFocusTests.testFreezePreferenceAlwaysWins"
        suite.expect(decide(freeze: true, image: true, other: false, keep: false), "\(name): image")
        suite.expect(decide(freeze: true, image: false, other: false, keep: false), "\(name): geometry")
    }

    private static func testDefaults(_ suite: TestSuite) {
        let name = "CaptureFocusTests.testDefaultsKey"
        guard let defaults = UserDefaults(suiteName: "vorss.tests.capturefocus") else {
            suite.expect(false, "\(name): suite defaults unavailable"); return
        }
        defaults.removePersistentDomain(forName: "vorss.tests.capturefocus")
        suite.expect(LuskoCaptureFocus.keepFocusedAppOpen(defaults: defaults), "\(name): on by default")
        defaults.set(false, forKey: "mixer.capturePlus.keepFocusedAppOpen")
        suite.expect(!LuskoCaptureFocus.keepFocusedAppOpen(defaults: defaults), "\(name): the literal key switches it off")
        defaults.removePersistentDomain(forName: "vorss.tests.capturefocus")
    }
}
