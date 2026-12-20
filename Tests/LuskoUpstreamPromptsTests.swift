// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Upstream-project prompts are hidden in Lusko (solar.io, 2026-10-11;
// docs/lusko/BRANDING.md §7). Run from LuskoConfigTests, so
// `./build.sh --test-suite=lusko-adapter` includes it with no edit to
// upstream's runner.
//
// The Settings checks drive upstream's REAL navigation code
// (FeatureVisibilitySupport, SettingsSidebarSupport, SettingsSearchSupport),
// which the sidebar, Settings search, the Command Bar and Back/Forward all ask.
// Losing the one `LUSKO:` line in `isPageVisible` makes them fail. Expected
// values are hardcoded, never derived from LuskoUpstreamPrompts' own sets.

import Foundation

enum LuskoUpstreamPromptsTests {
    static func run(_ suite: TestSuite) {
        supportPageHidden(suite)
        neighbourPagesStillShown(suite)
        supportIntroWindowSuppressed(suite)
        upstreamUpdateNotificationUnreachable(suite)
        luskoSectionIDIsUnique(suite)
    }

    /// The Lusko section is appended after upstream's six (index 6), the id the
    /// featured "Sound" section also uses; the duplicate id hid every Lusko row.
    private static func luskoSectionIDIsUnique(_ suite: TestSuite) {
        let upstream = (0..<6).map { SettingsSidebarSupport.sectionID(index: $0, title: "Upstream \($0)") }
        suite.expect(upstream == [0, 1, 2, 3, 4, 5], "upstream section ids changed: \(upstream)")
        let mixer = SettingsSidebarSupport.sectionID(index: 6, title: "Lusko")
        suite.expect(!(0...8).contains(mixer),
                     "the Lusko sidebar section id \(mixer) collides with an upstream/featured section id")
    }

    private static let everythingOn: (AppFeature) -> Bool = { _ in true }
    private static let everythingOff: (AppFeature) -> Bool = { _ in false }

    private static func supportPageHidden(_ suite: TestSuite) {
        for (label, isAvailable) in [("all features on", everythingOn), ("all features off", everythingOff)] {
            suite.expect(!FeatureVisibilitySupport.isPageVisible(.support, isAvailable: isAvailable),
                         "Settings > Support (donate / star / Discord / X) is presentable again (\(label))")
            let rows = SettingsSidebarSupport.items(page: .support, title: "Support", icon: "heart.fill",
                                                    preferredFeatures: [], includePage: true,
                                                    isAvailable: isAvailable, featureTitle: { _ in "" })
            suite.expect(rows.isEmpty, "the Settings sidebar has a Support row again (\(label)): \(rows.map(\.title))")
        }

        // Settings search and the Command Bar: the page's keywords are the
        // donate/star/Discord/follow buttons. Searching for one must not
        // surface the page, and routing to it must land elsewhere.
        let item = SettingsSearchItem(id: .page(.support),
                                      destination: FeatureSettingsDestination(.support),
                                      title: "Support", icon: "heart.fill",
                                      keywords: ["Buy me a coffee", "Star on GitHub", "Join Discord", "Follow on X"])
        let groups = SettingsSearchSupport.groupedMatchingItems(query: "Discord", items: [item],
                                                                isAvailable: everythingOn)
        suite.expect(groups.isEmpty, "Settings search finds the Support page again for \"Discord\"")
        let routed = SettingsSearchSupport.route(for: item, isAvailable: everythingOn)
        suite.expect(routed.destination.page != .support,
                     "a search result or Command Bar entry can still open Settings > Support")
    }

    /// The gate hides the Support page only. A gate that hid everything (or
    /// every page without a feature) would also pass the checks above.
    private static func neighbourPagesStillShown(_ suite: TestSuite) {
        for page in [SettingsPage.general, .about, .releaseNotes, .advanced, .shortcuts] {
            suite.expect(FeatureVisibilitySupport.isPageVisible(page, isAvailable: everythingOff),
                         "hiding Support also hid \(page)")
        }
        suite.expect(FeatureVisibilitySupport.isPageVisible(.homebrew, isAvailable: everythingOn)
                     && !FeatureVisibilitySupport.isPageVisible(.homebrew, isAvailable: everythingOff),
                     "the Support gate broke the feature gate on other pages")
    }

    /// `AppDelegate.showSupportUpdateIntro` and the update showcase's support
    /// step. Both are AppKit/SwiftUI and are not compiled into this binary;
    /// what their one-line call sites do is decided here.
    private static func supportIntroWindowSuppressed(_ suite: TestSuite) {
        suite.expect(LuskoUpstreamPrompts.supportIntroAction(isReview: false) == .markSeenAndContinue,
                     "the post-update support window (coffee / star) opens again at launch")
        suite.expect(LuskoUpstreamPrompts.supportIntroAction(isReview: true) == .skip,
                     "About > Review highlights opens the support window again after the tour")
        suite.expect(!LuskoUpstreamPrompts.showcaseSupportStepShown,
                     "the update showcase's Continue button leads to the support step again")
    }

    /// `updateNotifyTitle` ("Vorssaint update") is posted from exactly two
    /// places, both in upstream's updater: a new upstream GitHub release in
    /// `UpdateService.check`, and a failed self-install in
    /// `consumeInstallResult`. Both sit behind `LuskoBuild.selfUpdateDisabled`
    /// (`check` returns at its first line; `consumeInstallResult` is only
    /// called after `startAutomaticChecks` has returned).
    private static func upstreamUpdateNotificationUnreachable(_ suite: TestSuite) {
        suite.expect(LuskoBuild.selfUpdateDisabled,
                     "upstream's updater is live again, and with it the \"Vorssaint update\" notification")
    }
}
