// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The command bar's size: the 650 by 650 default, the minimum, what is stored
// and read back, how a screen cuts it down, and what a resize drag does to the
// frame and to what is saved. Expected values are hardcoded.

import Foundation

enum LuskoCommandBarSizeTests {
    typealias S = LuskoCommandBarSize

    private static let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)

    static func run(_ suite: TestSuite) {
        stored(suite)
        persistence(suite)
        fitted(suite)
        resizing(suite)
        storing(suite)
        backup(suite)
    }

    private static func stored(_ suite: TestSuite) {
        suite.expect(S.stored(width: 0, height: 0) == CGSize(width: 650, height: 650),
                     "command bar size: nothing stored opens at 650 by 650")
        suite.expect(S.stored(width: 900, height: 720) == CGSize(width: 900, height: 720),
                     "command bar size: a stored size comes back exactly")
        suite.expect(S.stored(width: 480, height: 360) == CGSize(width: 480, height: 360),
                     "command bar size: the minimum itself is a valid size")
        suite.expect(S.stored(width: 300, height: 200) == CGSize(width: 480, height: 360),
                     "command bar size: a size under the minimum is pulled up to it")
        suite.expect(S.stored(width: .nan, height: .infinity) == CGSize(width: 650, height: 650),
                     "command bar size: a non-finite size falls back to 650 by 650")
        suite.expect(S.stored(width: -5, height: 700) == CGSize(width: 650, height: 700),
                     "command bar size: a bad width falls back without losing the height")
        suite.expect(S.stored(width: 9000, height: 5000) == CGSize(width: 4000, height: 4000),
                     "command bar size: a stored size is capped at 4000 a side")
        suite.expect(S.stored(width: 700.4, height: 655.6) == CGSize(width: 700, height: 656),
                     "command bar size: a stored size is whole points")
        suite.expect(S.clampedSide(300, minimum: 480) == 480
                        && S.clampedSide(655.4, minimum: 480) == 655
                        && S.clampedSide(10000, minimum: 360) == 4000,
                     "command bar size: a number typed in Settings lands inside the range")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.luskoCommandBarWidth] as? Double == 650
                        && Defaults.registeredDefaults[DefaultsKey.luskoCommandBarHeight] as? Double == 650,
                     "command bar size: the registered default is 650 by 650")
    }

    private static func persistence(_ suite: TestSuite) {
        let name = "vorss.tests.command-bar-size.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            suite.expect(false, "command bar size: test defaults open")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }

        // An existing install: the bar was set up before sizes existed, so
        // its other settings are there and no size is.
        defaults.set("40,-80", forKey: DefaultsKey.commandBarPositionOffset)
        defaults.set(true, forKey: DefaultsKey.commandBarCompactMode)
        suite.expect(S.load(from: defaults) == CGSize(width: 650, height: 650),
                     "command bar size: an install from before sizes existed gets 650 by 650")

        S.save(CGSize(width: 900, height: 720), to: defaults)
        suite.expect(defaults.double(forKey: DefaultsKey.luskoCommandBarWidth) == 900
                        && defaults.double(forKey: DefaultsKey.luskoCommandBarHeight) == 720,
                     "command bar size: saving writes the two sides")
        suite.expect(S.load(from: defaults) == CGSize(width: 900, height: 720),
                     "command bar size: a saved size reads back exactly")
        suite.expect(defaults.string(forKey: DefaultsKey.commandBarPositionOffset) == "40,-80",
                     "command bar size: saving a size leaves the bar's position alone")

        S.save(CGSize(width: 300, height: 9000), to: defaults)
        suite.expect(S.load(from: defaults) == CGSize(width: 480, height: 4000)
                        && defaults.double(forKey: DefaultsKey.luskoCommandBarWidth) == 480,
                     "command bar size: an out-of-range size is stored clamped")

        S.reset(in: defaults)
        suite.expect(defaults.object(forKey: DefaultsKey.luskoCommandBarWidth) == nil
                        && defaults.object(forKey: DefaultsKey.luskoCommandBarHeight) == nil,
                     "command bar size: reset removes the stored size")
        suite.expect(S.load(from: defaults) == CGSize(width: 650, height: 650),
                     "command bar size: after a reset the bar is 650 by 650 again")
    }

    private static func fitted(_ suite: TestSuite) {
        suite.expect(S.fitted(CGSize(width: 650, height: 650), in: laptop) == CGSize(width: 650, height: 650),
                     "command bar size: 650 by 650 fits a laptop as it is")
        suite.expect(S.fitted(CGSize(width: 650, height: 650), in: CGRect(x: 0, y: 25, width: 1280, height: 600))
                        == CGSize(width: 650, height: 568),
                     "command bar size: a short screen cuts the height, 16 pt from each edge")
        suite.expect(S.fitted(CGSize(width: 2000, height: 1400), in: CGRect(x: 0, y: 0, width: 1512, height: 944))
                        == CGSize(width: 1480, height: 912),
                     "command bar size: a size picked on a big display fits a smaller one")
        suite.expect(S.fitted(CGSize(width: 650, height: 650), in: CGRect(x: 0, y: 0, width: 400, height: 300))
                        == CGSize(width: 368, height: 268),
                     "command bar size: on a screen smaller than the minimum the screen wins")
    }

    private static func resizing(_ suite: TestSuite) {
        // Centred on a laptop: midX 720, top edge at 850.
        let bar = CGRect(x: 395, y: 200, width: 650, height: 650)
        func resized(_ start: CGRect, _ edge: S.Edge, _ dx: CGFloat, _ dy: CGFloat,
                     locked: Bool = false, in screen: CGRect = laptop) -> CGRect {
            S.resized(start, edge: edge, by: CGSize(width: dx, height: dy), heightLocked: locked, in: screen)
        }

        suite.expect(resized(bar, .right, 50, 0) == CGRect(x: 345, y: 200, width: 750, height: 650),
                     "command bar resize: the right side widens both sides, so the bar stays centred")
        suite.expect(resized(bar, .left, -50, 0) == CGRect(x: 345, y: 200, width: 750, height: 650),
                     "command bar resize: the left side does the same, the other way")
        suite.expect(resized(bar, .left, 400, 0) == CGRect(x: 480, y: 200, width: 480, height: 650),
                     "command bar resize: narrowing stops at the minimum width")
        suite.expect(resized(bar, .right, 1000, 0) == CGRect(x: 16, y: 200, width: 1408, height: 650),
                     "command bar resize: widening stops 16 pt from each side of the screen")
        suite.expect(resized(CGRect(x: 900, y: 200, width: 500, height: 650), .right, 200, 0)
                        == CGRect(x: 524, y: 200, width: 900, height: 650),
                     "command bar resize: a bar moved aside slides inward instead of running off")
        suite.expect(resized(bar, .bottom, 0, -100) == CGRect(x: 395, y: 100, width: 650, height: 750),
                     "command bar resize: dragging the bottom down makes it taller under a field that stays put")
        suite.expect(resized(bar, .bottom, 0, 500) == CGRect(x: 395, y: 490, width: 650, height: 360),
                     "command bar resize: shortening stops at the minimum height")
        suite.expect(resized(bar, .bottom, 0, -1000) == CGRect(x: 395, y: 16, width: 650, height: 834),
                     "command bar resize: the bottom stops 16 pt above the screen's bottom")
        suite.expect(resized(bar, .bottomRight, 25, -40) == CGRect(x: 370, y: 160, width: 700, height: 690),
                     "command bar resize: a bottom corner changes both")
        suite.expect(resized(bar, .left, 0, -300) == bar,
                     "command bar resize: a side never changes the height")

        let strip = CGRect(x: 395, y: 800, width: 650, height: 50)
        suite.expect(resized(strip, .bottom, 0, -200, locked: true) == strip,
                     "command bar resize: the compact strip's height is locked")
        suite.expect(resized(strip, .bottomLeft, -30, -200, locked: true)
                        == CGRect(x: 365, y: 800, width: 710, height: 50),
                     "command bar resize: a corner of the compact strip changes only the width")

        let tiny = CGRect(x: 0, y: 0, width: 400, height: 300)
        let fittedBar = CGRect(x: 16, y: 16, width: 368, height: 268)
        suite.expect(resized(fittedBar, .right, -50, 0, in: tiny) == fittedBar,
                     "command bar resize: a bar a small screen already shrank cannot be shrunk further")
    }

    private static func storing(_ suite: TestSuite) {
        let saved = CGSize(width: 1600, height: 1000)
        suite.expect(S.storing(CGSize(width: 1408, height: 650), edge: .right, heightLocked: false, over: saved)
                        == CGSize(width: 1408, height: 1000),
                     "command bar resize: a side stores the width and keeps the stored height")
        suite.expect(S.storing(CGSize(width: 1408, height: 700), edge: .bottom, heightLocked: false, over: saved)
                        == CGSize(width: 1600, height: 700),
                     "command bar resize: the bottom stores the height and keeps a wider stored width")
        suite.expect(S.storing(CGSize(width: 700, height: 690), edge: .bottomRight, heightLocked: false,
                               over: CGSize(width: 650, height: 650))
                        == CGSize(width: 700, height: 690),
                     "command bar resize: a corner stores both")
        suite.expect(S.storing(CGSize(width: 710, height: 50), edge: .bottomLeft, heightLocked: true,
                               over: CGSize(width: 650, height: 650))
                        == CGSize(width: 710, height: 650),
                     "command bar resize: the compact strip's height never becomes the bar's height")
    }

    private static func backup(_ suite: TestSuite) {
        let keys = SettingsBackupSupport.exportKeys()
        suite.expect(keys.contains(DefaultsKey.luskoCommandBarWidth)
                        && keys.contains(DefaultsKey.luskoCommandBarHeight),
                     "command bar size: the size travels with a settings backup, as the setting it is")
    }
}
