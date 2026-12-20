// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-P: an installed Player must reach the user. Covers the sidebar page gate, the sidebar row
// builder, the Lusko settings-page list and the menu bar slot plan, using the same functions the
// app calls. Part of `./build.sh --test-suite=lusko-player`.
//
// Every expectation is a hardcoded value.

import Foundation

enum LuskoPlayerRegistrationTests {
    static func run(_ suite: TestSuite) {
        suite.run("PlayerRegistrationTests.testInstalledPlayerShowsItsSidebarPage") { testSidebarPage(suite) }
        suite.run("PlayerRegistrationTests.testUninstalledPlayerHasNoSidebarRows") { testUninstalled(suite) }
        suite.run("PlayerRegistrationTests.testPlayerIsALuskoSettingsPage") { testSettingsPage(suite) }
        suite.run("PlayerRegistrationTests.testPillIsOffByDefaultAndPlanFollowsAvailability") { testPlan(suite) }
        suite.run("PlayerRegistrationTests.testPillSlotIsRecomputedOnToggle") { testToggle(suite) }
    }

    /// The toggle is the only input that changes the Player's status item, so flipping it must add
    /// the slot on the next reconcile and remove it on the one after. The persisted value drives the
    /// same answer, which is what a relaunch reads.
    private static func testToggle(_ suite: TestSuite) {
        let name = "PlayerRegistrationTests.testPillSlotIsRecomputedOnToggle"
        let installedPlayer: (String) -> Bool = { $0 == "player" }
        func plan(_ pillOn: Bool) -> [LuskoStatusItemSlot] {
            LuskoStatusItemPlan.wanted(in: [LuskoPlayerFeature.self], isAvailable: installedPlayer,
                                       instances: { _ in LuskoPlayerFeature.instances(pillEnabled: pillOn) })
        }
        let off = plan(false)
        let on = plan(true)
        suite.expect(off.isEmpty, "\(name): pill off, installed Player: no slot")
        suite.expect(on.map(\.id) == ["player/main"], "\(name): pill on, installed Player: one slot: \(on.map(\.id))")

        let turnedOn = LuskoStatusItemPlan.reconcile(existing: [], wanted: on)
        suite.expect(turnedOn.create.map(\.id) == ["player/main"] && turnedOn.remove.isEmpty,
                     "\(name): toggling on creates the item")
        let turnedOff = LuskoStatusItemPlan.reconcile(existing: ["player/main"], wanted: off)
        suite.expect(turnedOff.remove == ["player/main"] && turnedOff.create.isEmpty,
                     "\(name): toggling off removes it")

        let domain = UserDefaults(suiteName: "vorss.tests.player-toggle-\(UUID().uuidString)")!
        domain.set(true, forKey: LuskoPlayerDefaults.pillEnabledKey)
        suite.expect(LuskoPlayerFeature.instances(pillEnabled: LuskoPlayerDefaults.pillEnabled(domain)).first?.wantsStatusItem == true,
                     "\(name): a persisted pill-on survives into the instance a relaunch builds")
    }

    private static let installed: (AppFeature) -> Bool = { $0 == .player }
    private static let none: (AppFeature) -> Bool = { _ in false }

    private static func testSidebarPage(_ suite: TestSuite) {
        let name = "PlayerRegistrationTests.testInstalledPlayerShowsItsSidebarPage"
        suite.expect(FeatureVisibilitySupport.features(for: .mixer("player")) == [.player],
                     "\(name): the Player page is kept alive by the Player feature")
        suite.expect(FeatureVisibilitySupport.isPageVisible(.mixer("player"), isAvailable: installed),
                     "\(name): an installed Player makes its page visible")
        let rows = SettingsSidebarSupport.items(page: .mixer("player"), title: "Player", icon: "music.note",
                                                preferredFeatures: [], includePage: true,
                                                isAvailable: installed, featureTitle: { _ in "Player" })
        suite.expect(rows.count == 1 && rows.first?.title == "Player",
                     "\(name): the sidebar gets one Player row: \(rows.map(\.title))")
    }

    private static func testUninstalled(_ suite: TestSuite) {
        let name = "PlayerRegistrationTests.testUninstalledPlayerHasNoSidebarRows"
        suite.expect(!FeatureVisibilitySupport.isPageVisible(.mixer("player"), isAvailable: none),
                     "\(name): an uninstalled Player hides its page")
        let rows = SettingsSidebarSupport.items(page: .mixer("player"), title: "Player", icon: "music.note",
                                                preferredFeatures: [], includePage: true,
                                                isAvailable: none, featureTitle: { _ in "Player" })
        suite.expect(rows.isEmpty, "\(name): and contributes no sidebar row")
    }

    private static func testSettingsPage(_ suite: TestSuite) {
        let name = "PlayerRegistrationTests.testPlayerIsALuskoSettingsPage"
        suite.expect(LuskoRegistry.settingsPages.contains { $0.pageID == "player" },
                     "\(name): the Lusko settings page list names \"player\"")
        suite.expect(LuskoRegistry.features(forSettingsPageID: "player") == [.player],
                     "\(name): the page maps back to the Player feature")
    }

    private static func testPlan(_ suite: TestSuite) {
        let name = "PlayerRegistrationTests.testPillIsOffByDefaultAndPlanFollowsAvailability"
        let planOff = LuskoStatusItemPlan.wanted(in: [LuskoPlayerFeature.self], isAvailable: { $0 == "player" })
        suite.expect(planOff.isEmpty, "\(name): the pill is off by default, so the installed Player wants no status item")
        let planMissing = LuskoStatusItemPlan.wanted(in: [LuskoPlayerFeature.self], isAvailable: { _ in false })
        suite.expect(planMissing.isEmpty, "\(name): an uninstalled Player wants no status item")
    }
}
