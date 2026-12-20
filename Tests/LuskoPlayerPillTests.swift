// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: the pill's width. macOS 26 declines to place a status item wider than the menu bar has room
// for, so a long title used to make the item silently disappear. These tests pin the cap, the label
// caps, and the launch path with a long persisted title. Part of `./build.sh --test-suite=lusko-player`.
//
// Every expectation is a hardcoded value.

import AppKit
import Foundation

enum LuskoPlayerPillTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerPillTests.testItemLengthIsHeldInItsRange") { testItemLength(suite) }
        suite.run("PlayerPillTests.testLabelCapsAreFixed") { testLabelCaps(suite) }
        suite.run("PlayerPillTests.testLaunchWithALongPersistedTitleStaysPlaceable") { testLaunchWithLongTitle(suite) }
    }

    private static func testItemLength(_ suite: TestSuite) {
        let name = "PlayerPillTests.testItemLengthIsHeldInItsRange"
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 900) == 220, "\(name): a 900pt pill is capped at 220")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 10) == 48, "\(name): a 10pt pill is raised to 48")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 100) == 100, "\(name): a 100pt pill is unchanged")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 220) == 220, "\(name): exactly 220 is allowed")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: 221) == 220, "\(name): 221 is capped")
    }

    private static func testLabelCaps(_ suite: TestSuite) {
        let name = "PlayerPillTests.testLabelCapsAreFixed"
        suite.expect(LuskoPlayerPillLayout.titleMax == 120, "\(name): the title is capped at 120pt")
        suite.expect(LuskoPlayerPillLayout.artistMax == 90, "\(name): the artist is capped at 90pt")
    }

    /// The architect's case: a live entry whose title is long, persisted, loaded at launch. The pill
    /// measures its labels the way it lays them out, and the item length it asks for must stay placeable.
    private static func testLaunchWithLongTitle(_ suite: TestSuite) {
        let name = "PlayerPillTests.testLaunchWithALongPersistedTitleStaysPlaceable"
        let title = "synthwave radio 🌌 beats to chill/game to 2026-10-27 21:21"
        let artist = "Lofi Girl"
        let entry = LuskoPlayerEntry(uid: "live-1", kind: .stream,
                                     sourceURL: "https://www.youtube.com/watch?v=jfKfPfyJRdk",
                                     title: title, artist: artist, thumbnailURL: nil, duration: nil, originID: nil)
        var snapshot = LuskoPlayerSnapshot()
        snapshot.lane = .live
        snapshot.live = LuskoPlayerQueue.State(items: [entry], currentUID: "live-1")

        let directory = NSTemporaryDirectory() + "lusko-player-pill-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let store = LuskoPlayerStore(path: directory + "/state.json")
        store.save(snapshot)
        let loaded = store.load()
        suite.expect(!loaded.live.items.isEmpty, "\(name): the persisted snapshot comes back non-empty")
        let current = loaded.live.current
        suite.expect(current?.title == title && current?.artist == artist, "\(name): the live entry comes back intact")

        // The pill's natural label widths, at the fonts the pill uses (12pt semibold title, 11pt artist).
        let titleNatural = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width
        let artistNatural = (artist as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
        suite.expect(titleNatural > LuskoPlayerPillLayout.titleMax,
                     "\(name): the title is genuinely wider than its cap (\(Int(titleNatural)) > 120)")
        // Artwork, the spacing, insets and the three buttons are about 120pt together. The labels are
        // capped in the view, so the fitting width they contribute is the capped width.
        let otherParts: CGFloat = 120
        let cappedFitting = otherParts + min(titleNatural, LuskoPlayerPillLayout.titleMax)
            + min(artistNatural, LuskoPlayerPillLayout.artistMax)
        let uncappedFitting = otherParts + titleNatural + artistNatural
        let length = LuskoPlayerPillLayout.itemLength(fitting: cappedFitting)
        suite.expect(length <= 220, "\(name): the item asks for \(length)pt, within the 220pt placeable cap")
        suite.expect(LuskoPlayerPillLayout.itemLength(fitting: uncappedFitting) <= 220,
                     "\(name): even the uncapped fitting width (\(Int(uncappedFitting))) maps inside the cap")
    }
}
