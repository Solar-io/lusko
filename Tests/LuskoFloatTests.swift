// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The pure half of Float (docs/lusko/WPF-FLOAT.md §7.1, M1 to M12).
//
// Run with `./build.sh --test-suite=lusko-float`. Every expectation is a
// hardcoded value, never derived from the constant it pins. The test names are
// the doc's; the mutation each one answers for is in the doc's table and was
// run, one at a time, before this file was handed over.

import AppKit
import CoreGraphics
import Foundation

enum LuskoFloatTests {
    static func run(_ suite: TestSuite) {
        suite.run("ScaleTests.testFlipRoundTrip") { testFlipRoundTrip(suite) }
        suite.run("ScaleTests.testRetinaPixels") { testRetinaPixels(suite) }
        suite.run("ScaleTests.testFitWidth") { testFitWidth(suite) }
        suite.run("ScaleTests.testOtherModes") { testOtherModes(suite) }
        suite.run("IdentityTests.testSameBundleDifferentTitleDoesNotMatch") { testSameBundleDifferentTitle(suite) }
        suite.run("IdentityTests.testUnstableTitleIsNotGuessed") { testUnstableTitleIsNotGuessed(suite) }
        suite.run("IdentityTests.testClosestFrameWins") { testClosestFrameWins(suite) }
        suite.run("StateTests.testProtectedIsNotFrozen") { testProtectedIsNotFrozen(suite) }
        suite.run("StateTests.testOffSpaceIsNotLive") { testOffSpaceIsNotLive(suite) }
        suite.run("StateTests.testStreamStopIsNotSilent") { testStreamStopIsNotSilent(suite) }
        suite.run("StateTests.testFrozenIgnoresSourceEvents") { testFrozenIgnoresSource(suite) }
        suite.run("PolicyTests.testNeverFloatsOurself") { testNeverFloatsOurself(suite) }
        suite.run("PolicyTests.testSensitiveAppNeedsOptIn") { testSensitiveAppNeedsOptIn(suite) }
        suite.run("PolicyTests.testPickerRevealsNothingOfRefusedWindows") { testPickerReveals(suite) }
        suite.run("FramePolicyTests.testHiddenPanelDropsFrames") { testHiddenPanelDropsFrames(suite) }
        suite.run("FramePolicyTests.testRates") { testRates(suite) }
        suite.run("FramePolicyTests.testProtectedStreak") { testProtectedStreak(suite) }
        suite.run("ConfigFloatTests.testFloatsRoundTrip") { testFloatsRoundTrip(suite) }
        suite.run("DragTests.testSmallTravelIsAClick") { testSmallTravelIsAClick(suite) }
        suite.run("DragTests.testDragUpMovesUp") { testDragUpMovesUp(suite) }
        suite.run("DragTests.testCannotDragStripOffScreen") { testCannotDragStripOffScreen(suite) }
        suite.run("HitRegionTests.testStripBackgroundDrags") { testStripBackgroundDrags(suite) }
        suite.run("HitRegionTests.testErrorBannerDragsOutsideButtons") { testErrorBannerDragsOutsideButtons(suite) }
        suite.run("PanelTraitsTests.testFloatIsSpaceLocal") { testFloatIsSpaceLocal(suite) }
        suite.run("SpacePolicyTests.testNeverCreatesOffSpace") { testNeverCreatesOffSpace(suite) }
        suite.run("SpacePolicyTests.testRehomesWhenSourceMoved") { testRehomesWhenSourceMoved(suite) }
        suite.run("AXMatchTests.testSameTitlePicksByFrame") { testSameTitlePicksByFrame(suite) }
        suite.run("AXMatchTests.testFrameTieBreakAndFallback") { testFrameTieBreakAndFallback(suite) }
        suite.run("GlueTests.testFrameIsCGTopLeft") { testFrameIsCGTopLeft(suite) }
        suite.run("GlueTests.testNoFeedbackLoop") { testNoFeedbackLoop(suite) }
        suite.run("GlueTests.testRefusedResizeAdoptsSourceFrame") { testRefusedResizeAdoptsSourceFrame(suite) }
        suite.run("GlueTests.testWindowWinsAtStart") { testWindowWinsAtStart(suite) }
        suite.run("GlueTests.testMidDragDefersJudgment") { testMidDragDefersJudgment(suite) }
        suite.run("GlueTests.testRefusedAxisIsClampedNotFought") { testRefusedAxisIsClamped(suite) }
        suite.run("PortalTests.testEngageRefusalsHaveOwnReasons") { testEngageRefusals(suite) }
        suite.run("PortalTests.testSensitiveNeverEngages") { testSensitiveNeverEngages(suite) }
        suite.run("PortalTests.testOwnActivationKeepsEngaged") { testOwnActivationKeepsEngaged(suite) }
        suite.run("PortalTests.testSourceChangesDisengage") { testSourceChangesDisengage(suite) }
        suite.run("PortalTests.testReplaySkippedWhenSourceNotTopmost") { testReplaySkippedWhenSourceNotTopmost(suite) }
        suite.run("PortalTests.testReplayWindowAndCursor") { testReplayWindowAndCursor(suite) }
        suite.run("ConfigFloatTests.testV1FileLoadsInteractive") { testV1FileLoadsInteractive(suite) }
        suite.run("InputMapTests.testUnlistedAppNotForwarded") { testUnlistedAppNotForwarded(suite) }
        suite.run("InputMapTests.testScaledPointMaps") { testScaledPointMaps(suite) }
        suite.run("LuskoRegistryIntegrity.testFloatSurfaces") { testFloatSurfaces(suite) }
        LuskoFloatControlTests.run(suite)
        LuskoRaycastInstallTests.run(suite)
    }

    // MARK: M1 to M3

    private static func testFlipRoundTrip(_ suite: TestSuite) {
        let name = "ScaleTests.testFlipRoundTrip"
        let cg = CGRect(x: 100, y: 50, width: 400, height: 300)
        // Hardcoded: a 1000-high primary display. Top edge y=50 in CG space is
        // 950 from the bottom; the rect's bottom edge (y=350 in CG) is at 650.
        let appKit = LuskoFloatScale.appKitRect(fromCG: cg, primaryHeight: 1000)
        suite.expect(appKit == CGRect(x: 100, y: 650, width: 400, height: 300),
                     "\(name): CG (100,50,400,300) on a 1000pt display is AppKit (100,650,400,300): got \(appKit)")
        let back = LuskoFloatScale.cgRect(fromAppKit: appKit, primaryHeight: 1000)
        suite.expect(back == cg, "\(name): the round trip returns the original: got \(back)")
        // And the other direction pinned on its own, so a flip missing from only
        // one direction cannot hide behind a round trip.
        let direct = LuskoFloatScale.cgRect(fromAppKit: CGRect(x: 0, y: 0, width: 10, height: 20),
                                            primaryHeight: 800)
        suite.expect(direct == CGRect(x: 0, y: 780, width: 10, height: 20),
                     "\(name): AppKit (0,0,10,20) on an 800pt display is CG (0,780,10,20): got \(direct)")
    }

    private static func testRetinaPixels(_ suite: TestSuite) {
        let name = "ScaleTests.testRetinaPixels"
        let retina = LuskoFloatScale.captureSize(pointSize: CGSize(width: 960, height: 540), backingScale: 2)
        suite.expect(retina.width == 1920 && retina.height == 1080,
                     "\(name): 960x540 points on a 2x display is 1920x1080 pixels: got \(retina)")
        let plain = LuskoFloatScale.captureSize(pointSize: CGSize(width: 960, height: 540), backingScale: 1)
        suite.expect(plain.width == 960 && plain.height == 540,
                     "\(name): and 960x540 on a 1x display: got \(plain)")
        let odd = LuskoFloatScale.captureSize(pointSize: CGSize(width: 100.4, height: 50.6), backingScale: 2)
        suite.expect(odd.width == 201 && odd.height == 101,
                     "\(name): fractional points round to whole pixels: got \(odd)")
        let bad = LuskoFloatScale.captureSize(pointSize: CGSize(width: 0, height: CGFloat.nan), backingScale: 0)
        suite.expect(bad.width == 1 && bad.height == 1,
                     "\(name): a degenerate source never yields a zero-size capture: got \(bad)")
    }

    private static func testFitWidth(_ suite: TestSuite) {
        let name = "ScaleTests.testFitWidth"
        let size = LuskoFloatScale.panelSize(sourcePoints: CGSize(width: 1920, height: 1080),
                                             sourceScale: 2, panelScale: 2,
                                             mode: .fitWidth, currentWidth: 480)
        suite.expectClose(Double(size.width), 480, "\(name) width")
        suite.expectClose(Double(size.height), 270, "\(name) height keeps 16:9")
        let portrait = LuskoFloatScale.panelSize(sourcePoints: CGSize(width: 600, height: 900),
                                                 sourceScale: 2, panelScale: 2,
                                                 mode: .fitWidth, currentWidth: 300)
        suite.expectClose(Double(portrait.height), 450, "\(name) portrait source")
    }

    private static func testOtherModes(_ suite: TestSuite) {
        let name = "ScaleTests.testOtherModes"
        let src = CGSize(width: 800, height: 600)
        let half = LuskoFloatScale.panelSize(sourcePoints: src, sourceScale: 2, panelScale: 2,
                                             mode: .percent50, currentWidth: 999)
        suite.expect(half == CGSize(width: 400, height: 300), "\(name): 50%: got \(half)")
        let full = LuskoFloatScale.panelSize(sourcePoints: src, sourceScale: 2, panelScale: 2,
                                             mode: .percent100, currentWidth: 999)
        suite.expect(full == CGSize(width: 800, height: 600), "\(name): 100%: got \(full)")
        // Source on a 2x display, panel on a 1x display: one captured pixel per
        // physical pixel means the panel is twice as many points across.
        let actual = LuskoFloatScale.panelSize(sourcePoints: src, sourceScale: 2, panelScale: 1,
                                               mode: .actualSize, currentWidth: 999)
        suite.expect(actual == CGSize(width: 1600, height: 1200), "\(name): actual size across scales: got \(actual)")
        let tiny = LuskoFloatScale.panelSize(sourcePoints: CGSize(width: 10, height: 10),
                                             sourceScale: 2, panelScale: 2,
                                             mode: .percent50, currentWidth: 0)
        suite.expect(tiny == CGSize(width: 60, height: 60), "\(name): never below the minimum edge: got \(tiny)")
        let none = LuskoFloatScale.panelSize(sourcePoints: .zero, sourceScale: 2, panelScale: 2,
                                             mode: .fitWidth, currentWidth: 480)
        suite.expect(none == CGSize(width: 60, height: 60), "\(name): an empty source is the minimum, not NaN: got \(none)")
    }

    // MARK: M4, M5

    private static func candidate(_ id: UInt32, _ bundle: String, _ title: String,
                                  x: CGFloat = 0) -> LuskoFloatCandidate {
        LuskoFloatCandidate(windowID: id, bundleID: bundle, title: title,
                            frame: CGRect(x: x, y: 0, width: 800, height: 600))
    }

    private static func identity(title: String, stable: Bool) -> LuskoFloatIdentity {
        LuskoFloatIdentity(bundleID: "com.example.chat", windowTitle: title, titleIsStable: stable,
                           displayID: 1, frameAtCapture: CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    private static func testSameBundleDifferentTitle(_ suite: TestSuite) {
        let name = "IdentityTests.testSameBundleDifferentTitleDoesNotMatch"
        let id = identity(title: "Team - #general", stable: true)
        suite.expect(id.matches(candidate(1, "com.example.chat", "Team - #general")),
                     "\(name): the same app and the same stable title match")
        suite.expect(!id.matches(candidate(2, "com.example.chat", "Team - #random")),
                     "\(name): the same app with a different title does not")
        suite.expect(!id.matches(candidate(3, "com.example.other", "Team - #general")),
                     "\(name): a different app with the same title does not")
        let resolved = id.resolve(in: [candidate(2, "com.example.chat", "Team - #random")])
        suite.expect(resolved == .unresolved(.noMatch),
                     "\(name): resolving against only the wrong window is unresolved: got \(resolved)")
    }

    private static func testUnstableTitleIsNotGuessed(_ suite: TestSuite) {
        let name = "IdentityTests.testUnstableTitleIsNotGuessed"
        let id = identity(title: "Inbox (3)", stable: false)
        let pool = [candidate(10, "com.example.chat", "Inbox (3)"),
                    candidate(11, "com.example.chat", "Inbox (4)")]
        let result = id.resolve(in: pool)
        suite.expect(result == .unresolved(.unstableTitle),
                     "\(name): an unstable title never picks a candidate, even an exact text match: got \(result)")
        // The in-session fast path is still allowed: the window id is exact.
        let fast = id.resolve(in: pool, sessionWindowID: 11)
        suite.expect(fast == .matched(1),
                     "\(name): within one launch the recorded window id is trusted: got \(fast)")
        // But only for the same app: an id reused by another app is not ours.
        let reused = id.resolve(in: [candidate(11, "com.example.other", "x")], sessionWindowID: 11)
        suite.expect(reused == .unresolved(.unstableTitle),
                     "\(name): a window id owned by a different app is not trusted: got \(reused)")
        suite.expect(!LuskoFloatIdentity.titleLooksStable(observations: ["a"]),
                     "\(name): one observation proves nothing")
        suite.expect(LuskoFloatIdentity.titleLooksStable(observations: ["a", "a", "a"]),
                     "\(name): three equal observations are stable")
        suite.expect(!LuskoFloatIdentity.titleLooksStable(observations: ["a", "a", "b"]),
                     "\(name): a change between observations is unstable")
    }

    private static func testClosestFrameWins(_ suite: TestSuite) {
        let name = "IdentityTests.testClosestFrameWins"
        let id = identity(title: "Notes", stable: true)
        let pool = [candidate(1, "com.example.chat", "Notes", x: 2000),
                    candidate(2, "com.example.chat", "Notes", x: 40),
                    candidate(3, "com.example.chat", "Notes", x: 900)]
        suite.expect(id.resolve(in: pool) == .matched(1),
                     "\(name): of three same-titled windows the one nearest the recorded frame wins")
    }

    // MARK: M6, M6b, M7

    private static func testProtectedIsNotFrozen(_ suite: TestSuite) {
        let name = "StateTests.testProtectedIsNotFrozen"
        let state = LuskoFloatState.live.advance(.frame(protectedContent: true))
        suite.expect(state == .protected, "\(name): a ProtectedContent frame moves live to protected: got \(state)")
        suite.expect(state != .frozen && !state.looksLive,
                     "\(name): and a protected float never looks live")
        let recovered = LuskoFloatState.protected.advance(.frame(protectedContent: false))
        suite.expect(recovered == .live, "\(name): an unprotected frame recovers it: got \(recovered)")
        let first = LuskoFloatState.resolving.advance(.frame(protectedContent: false))
        suite.expect(first == .live, "\(name): the first good frame makes a resolving float live: got \(first)")
    }

    private static func testOffSpaceIsNotLive(_ suite: TestSuite) {
        let name = "StateTests.testOffSpaceIsNotLive"
        var state = LuskoFloatState.live.advance(.leftActiveSpace)
        suite.expect(state == .offSpace, "\(name): leaving the active Space moves live to offSpace: got \(state)")
        // The whole point: frames keep arriving tagged complete. They must not
        // talk the float back into looking live.
        for _ in 0..<5 { state = state.advance(.frame(protectedContent: false)) }
        suite.expect(state == .offSpace,
                     "\(name): five complete frames later it is still offSpace: got \(state)")
        suite.expect(!state.looksLive, "\(name): and it does not look live")
        let back = state.advance(.spaceReturned)
        suite.expect(back == .resolving, "\(name): only the window list returns it, via resolving: got \(back)")
        let gone = LuskoFloatState.offSpace.advance(.sourceClosed)
        suite.expect(gone == .sourceGone, "\(name): a closed source beats offSpace: got \(gone)")
    }

    private static func testStreamStopIsNotSilent(_ suite: TestSuite) {
        let name = "StateTests.testStreamStopIsNotSilent"
        let stopped = LuskoFloatState.live.advance(.streamStopped)
        suite.expect(stopped == .suspended, "\(name): a stopped stream is suspended, not live: got \(stopped)")
        suite.expect(!stopped.looksLive, "\(name): and suspended does not look live")
        let frameWhileSuspended = stopped.advance(.frame(protectedContent: false))
        suite.expect(frameWhileSuspended == .suspended,
                     "\(name): a stray frame does not un-suspend it: got \(frameWhileSuspended)")
        let resumed = stopped.advance(.streamResumed)
        suite.expect(resumed == .resolving, "\(name): resume goes through resolving: got \(resumed)")
        let denied = LuskoFloatState.live.advance(.permissionDenied)
        suite.expect(denied == .permissionRequired, "\(name): revoked permission is a named state: got \(denied)")
        let granted = denied.advance(.permissionGranted)
        suite.expect(granted == .resolving, "\(name): granting it restarts: got \(granted)")
        let minimized = LuskoFloatState.live.advance(.sourceMinimized)
        suite.expect(minimized == .sourceMinimized, "\(name): minimized is named: got \(minimized)")
        suite.expect(minimized.advance(.sourceRestored) == .resolving, "\(name): restoring re-resolves")
        suite.expect(LuskoFloatState.live.advance(.sourceClosed) == .sourceGone, "\(name): closing is named")
        suite.expect(LuskoFloatState.resolving.advance(.resolveFailed) == .unresolved, "\(name): failed resolve is unresolved")
    }

    private static func testFrozenIgnoresSource(_ suite: TestSuite) {
        let name = "StateTests.testFrozenIgnoresSourceEvents"
        let frozen = LuskoFloatState.live.advance(.userFroze)
        suite.expect(frozen == .frozen, "\(name): the user can freeze a live float: got \(frozen)")
        for event in [LuskoFloatEvent.sourceClosed, .sourceMinimized, .leftActiveSpace,
                      .streamStopped, .frame(protectedContent: true), .permissionDenied] {
            suite.expect(frozen.advance(event) == .frozen,
                         "\(name): a held picture is not changed by \(event)")
        }
        suite.expect(frozen.advance(.userResumed) == .resolving,
                     "\(name): only the user resumes it, via resolving")
        suite.expect(LuskoFloatState.protected.needsStream && !LuskoFloatState.frozen.needsStream,
                     "\(name): a frozen float needs no stream")
    }

    // MARK: M8, M9

    private static func facts(pid: Int32 = 500, bundle: String? = "com.example.chat",
                              title: String = "Doc", layer: Int = 0,
                              mirroring: Bool = false) -> LuskoFloatWindowFacts {
        LuskoFloatWindowFacts(ownerPID: pid, bundleID: bundle, title: title, windowLayer: layer,
                              size: CGSize(width: 800, height: 600), displayIsMirroring: mirroring)
    }

    private static func testNeverFloatsOurself(_ suite: TestSuite) {
        let name = "PolicyTests.testNeverFloatsOurself"
        let own = facts(pid: 77, bundle: "cloud.noet.lusko")
        let byPID = LuskoFloatPolicy.mayFloat(own, ownBundleID: "cloud.noet.lusko", ownPID: 77)
        suite.expect(byPID == .refused(.ownWindow), "\(name): our own window is refused: got \(byPID)")
        // Not overridable: allow-listing our own bundle changes nothing.
        let allowed = LuskoFloatPolicy.mayFloat(own, ownBundleID: "cloud.noet.lusko", ownPID: 77,
                                                allowedSensitiveBundleIDs: ["cloud.noet.lusko"],
                                                allowMirroringDisplays: true)
        suite.expect(allowed == .refused(.ownWindow), "\(name): and no allow list overrides that: got \(allowed)")
        let byBundle = LuskoFloatPolicy.mayFloat(facts(pid: 999, bundle: "cloud.noet.lusko"),
                                                 ownBundleID: "cloud.noet.lusko", ownPID: 77)
        suite.expect(byBundle == .refused(.ownWindow), "\(name): a helper process of ours is refused by bundle: got \(byBundle)")
        suite.expect(LuskoFloatPolicy.mayFloat(facts(), ownBundleID: "cloud.noet.lusko", ownPID: 77) == .allowed,
                     "\(name): an ordinary window is allowed")
        suite.expect(LuskoFloatPolicy.mayFloat(facts(layer: 25), ownBundleID: "cloud.noet.lusko", ownPID: 77)
                        == .refused(.notCapturable), "\(name): a menu-bar-level window is not capturable")
        suite.expect(LuskoFloatPolicy.mayFloat(facts(bundle: nil, title: ""), ownBundleID: "cloud.noet.lusko", ownPID: 77)
                        == .refused(.anonymous), "\(name): no app and no title is anonymous")
    }

    private static func testSensitiveAppNeedsOptIn(_ suite: TestSuite) {
        let name = "PolicyTests.testSensitiveAppNeedsOptIn"
        let vault = facts(bundle: "com.1password.1password", title: "Vault")
        let denied = LuskoFloatPolicy.mayFloat(vault, ownBundleID: "cloud.noet.lusko", ownPID: 77)
        suite.expect(denied == .refused(.sensitiveApp), "\(name): a password manager is refused by default: got \(denied)")
        let wrongList = LuskoFloatPolicy.mayFloat(vault, ownBundleID: "cloud.noet.lusko", ownPID: 77,
                                                  allowedSensitiveBundleIDs: ["com.bitwarden.desktop"])
        suite.expect(wrongList == .refused(.sensitiveApp), "\(name): allowing a different app does not help: got \(wrongList)")
        let helper = LuskoFloatPolicy.mayFloat(facts(bundle: "com.1password.1password.helper"), ownBundleID: "cloud.noet.lusko", ownPID: 77)
        suite.expect(helper == .refused(.sensitiveApp), "\(name): a password manager's helper is refused too: got \(helper)")
        let listed = LuskoFloatPolicy.mayFloat(facts(bundle: "com.example.bank"), ownBundleID: "cloud.noet.lusko", ownPID: 77)
        suite.expect(listed == .allowed, "\(name): an app the person listed can still be floated: got \(listed)")
        let allowed = LuskoFloatPolicy.mayFloat(vault, ownBundleID: "cloud.noet.lusko", ownPID: 77,
                                                allowedSensitiveBundleIDs: ["com.1password.1password"])
        suite.expect(allowed == .allowed, "\(name): the user's allow list lets it through: got \(allowed)")
        let mirrored = facts(mirroring: true)
        suite.expect(LuskoFloatPolicy.mayFloat(mirrored, ownBundleID: "x", ownPID: 1) == .refused(.mirroringDisplay),
                     "\(name): a mirrored display is refused by default")
        suite.expect(LuskoFloatPolicy.mayFloat(mirrored, ownBundleID: "x", ownPID: 1, allowMirroringDisplays: true) == .allowed,
                     "\(name): and allowed on opt-in")
    }

    private static func testPickerReveals(_ suite: TestSuite) {
        let name = "PolicyTests.testPickerRevealsNothingOfRefusedWindows"
        let vault = LuskoFloatPolicy.mayFloat(facts(bundle: "com.1password.1password", title: "Personal vault"),
                                              ownBundleID: "x", ownPID: 1)
        let shown = LuskoFloatPolicy.pickerPresentation(for: vault)
        suite.expect(shown == .init(listed: true, showsTitle: false, showsThumbnail: false),
                     "\(name): a default-denied app is listed by name only, no title, no thumbnail: got \(shown)")
        let own = LuskoFloatPolicy.mayFloat(facts(pid: 1, bundle: "x"), ownBundleID: "x", ownPID: 1)
        suite.expect(LuskoFloatPolicy.pickerPresentation(for: own).listed == false,
                     "\(name): our own windows are not listed at all")
        let allowed = LuskoFloatPolicy.mayFloat(facts(bundle: "com.1password.1password"), ownBundleID: "x", ownPID: 1,
                                                allowedSensitiveBundleIDs: ["com.1password.1password"])
        suite.expect(LuskoFloatPolicy.pickerPresentation(for: allowed) == .init(listed: true, showsTitle: true, showsThumbnail: true),
                     "\(name): once allow-listed it is shown in full")
        let mirrored = LuskoFloatPolicy.mayFloat(facts(mirroring: true), ownBundleID: "x", ownPID: 1)
        suite.expect(LuskoFloatPolicy.pickerPresentation(for: mirrored).showsThumbnail == false,
                     "\(name): any refusal withholds the thumbnail")
    }

    // MARK: M10

    private static func testHiddenPanelDropsFrames(_ suite: TestSuite) {
        let name = "FramePolicyTests.testHiddenPanelDropsFrames"
        suite.expect(!LuskoFloatFramePolicy.shouldDeliver(panelVisible: false, state: .live),
                     "\(name): a hidden panel drops a live frame")
        suite.expect(LuskoFloatFramePolicy.shouldDeliver(panelVisible: true, state: .live),
                     "\(name): a visible live panel paints")
        suite.expect(LuskoFloatFramePolicy.shouldDeliver(panelVisible: true, state: .resolving),
                     "\(name): the first frame paints while resolving")
        suite.expect(!LuskoFloatFramePolicy.shouldDeliver(panelVisible: true, state: .offSpace),
                     "\(name): frames for an off-Space window are not painted over the dimmed last frame")
        suite.expect(!LuskoFloatFramePolicy.shouldDeliver(panelVisible: true, state: .frozen),
                     "\(name): a frozen panel never repaints")
    }

    private static func testRates(_ suite: TestSuite) {
        let name = "FramePolicyTests.testRates"
        suite.expect(LuskoFloatRate.economy.framesPerSecond == 10, "\(name): economy is 10")
        suite.expect(LuskoFloatRate.standard.framesPerSecond == 30, "\(name): standard is 30")
        suite.expect(LuskoFloatRate.smooth.framesPerSecond == 60, "\(name): smooth is 60")
        suite.expect(LuskoFloatRate.default == .standard, "\(name): the default is Standard (owner decision Q2)")
        suite.expectClose(LuskoFloatRate.smooth.minimumFrameInterval, 1.0 / 60.0, "\(name) 60 fps interval")
    }

    private static func testProtectedStreak(_ suite: TestSuite) {
        let name = "FramePolicyTests.testProtectedStreak"
        var streak = LuskoFloatFramePolicy.ProtectedStreak()
        suite.expect(!streak.observe(protectedContent: true), "\(name): one blanked frame is not a verdict")
        suite.expect(!streak.observe(protectedContent: true), "\(name): nor are two")
        suite.expect(streak.observe(protectedContent: true), "\(name): the third consecutive one is")
        suite.expect(!streak.observe(protectedContent: false), "\(name): an unprotected frame recovers at once")
        suite.expect(!streak.observe(protectedContent: true), "\(name): and the count restarted from zero")
    }

    // MARK: M11

    private static func testFloatsRoundTrip(_ suite: TestSuite) {
        let name = "ConfigFloatTests.testFloatsRoundTrip"
        let json = """
        {"schemaVersion":1,"somebodyElse":{"keep":true},
         "floats":[{"id":"f1","bundleID":"com.example.chat","windowTitle":"Team","titleIsStable":true,
         "displayID":1,"frame":[320,180,480,300],"scaleMode":"fitWidth","mode":"live","rate":"standard",
         "opacity":0.85,"clickThrough":true,"level":"statusBar"}]}
        """
        guard let document = try? LuskoConfigDocument(serialized: Data(json.utf8)) else {
            suite.expect(false, "\(name): the document with a floats array loads")
            return
        }
        suite.expect(document.floats.count == 1, "\(name): one float read: got \(document.floats.count)")
        let record = document.floats.first
        suite.expect(record?.id == "f1" && record?.bundleID == "com.example.chat"
                        && record?.frame == [320, 180, 480, 300] && record?.opacity == 0.85
                        && record?.clickThrough == true && record?.level == .statusBar
                        && record?.rate == .standard && record?.mode == .live,
                     "\(name): every field survives decoding: got \(String(describing: record))")
        suite.expect(document.extras["somebodyElse"] != nil,
                     "\(name): an unknown key survives in extras")
        guard let data = try? document.serialized(),
              let again = try? LuskoConfigDocument(serialized: data) else {
            suite.expect(false, "\(name): the document serializes and reloads")
            return
        }
        suite.expect(again.floats == document.floats, "\(name): floats round-trip unchanged")
        suite.expect(again.extras["somebodyElse"] != nil, "\(name): and the unknown key survives the write")
        suite.expect(String(decoding: data, as: UTF8.self).contains("\"floats\""),
                     "\(name): the floats key is written")
        let empty = LuskoConfigDocument()
        suite.expect(!String(decoding: (try? empty.serialized()) ?? Data(), as: UTF8.self).contains("floats"),
                     "\(name): an untouched config stays short: no empty floats key")
        suite.expect(LuskoConfigDocument.knownKeys.contains("floats"), "\(name): floats is a first-class key")
        suite.expect(!String(decoding: data, as: UTF8.self).contains("windowID"),
                     "\(name): session-only state is never written")

        let notArray = try? LuskoConfigDocument(serialized: Data(#"{"floats":{}}"#.utf8))
        suite.expect(notArray == nil, "\(name): a non-array floats value is refused, not dropped")

        var bad = LuskoFloatRecord(id: "f1", bundleID: "", windowTitle: "t", titleIsStable: true,
                                   frame: [1, 2], opacity: 4)
        suite.expect(bad.problems.count == 3, "\(name): frame, opacity and bundle problems are named: got \(bad.problems.count)")
        bad.id = ""
        suite.expect(bad.problems.contains { $0.severity == .error }, "\(name): an empty id is an error")
        let dup = LuskoConfigDocument(floats: [
            LuskoFloatRecord(id: "f1", bundleID: "a", windowTitle: "a", titleIsStable: true),
            LuskoFloatRecord(id: "f1", bundleID: "b", windowTitle: "b", titleIsStable: true)])
        suite.expect(dup.problems.contains { $0.detail.contains("share the id") },
                     "\(name): duplicate float ids are reported")
        suite.expect(LuskoFloatRecord.nextID(avoiding: ["f1", "f2", "f4"]) == "f3",
                     "\(name): ids fill the first gap")
    }

    // MARK: M12

    private static func testFloatSurfaces(_ suite: TestSuite) {
        let name = "LuskoRegistryIntegrity.testFloatSurfaces"
        let d = LuskoFloatFeature.descriptor
        suite.expect(d.id == "float" && AppFeature(rawValue: "float") == AppFeature.float,
                     "\(name): the registered id is the AppFeature raw value")
        suite.expect(d.settingsPageID == "float", "\(name): the settings page claim is the feature id")
        suite.expect(d.panelSectionID == "float", "\(name): the panel section claim is declared")
        suite.expect(LuskoRegistry.settingsPages.contains { $0.pageID == "float" },
                     "\(name): the registry lists the Float settings page")
        suite.expect(LuskoPanelSections.sectionIDs.contains("mixer.panel/float"),
                     "\(name): the panel registry lists the Float section")
        suite.expect(!d.availableByDefault, "\(name): ships uninstalled")
        suite.expect(AppFeature.float.permissions == [.screenRecording],
                     "\(name): Screen Recording is the declared permission: got \(AppFeature.float.permissions)")
        suite.expect(AppFeature.float.enabledKeys == ["mixer.float.enabled"],
                     "\(name): one enable key keeps upstream's on-demand Screen Recording set unchanged")
        suite.expect(LuskoRegistry.defaults["featureAvailable.float"] as? Bool == false,
                     "\(name): featureAvailable.float defaults to false: got \(String(describing: LuskoRegistry.defaults["featureAvailable.float"]))")
        suite.expect(LuskoRegistry.bindings[.float] != nil, "\(name): the registry builds the FeatureRuntime binding")
        suite.expect(!LuskoRegistry.firstRunInstalled.contains(.float), "\(name): a clean install does not include Float")
    }

    // MARK: W1 (drag, hit regions, panel traits)

    private static func testSmallTravelIsAClick(_ suite: TestSuite) {
        let name = "DragTests.testSmallTravelIsAClick"
        let down = CGPoint(x: 500, y: 400)
        for travel in [0.0, 2.0, 3.0] {
            suite.expect(!LuskoFloatDrag.isDrag(cursorStart: down, cursorNow: CGPoint(x: 500 + travel, y: 400)),
                         "\(name): \(travel) pt of travel is still a click")
        }
        suite.expect(LuskoFloatDrag.isDrag(cursorStart: down, cursorNow: CGPoint(x: 504, y: 400)),
                     "\(name): 4 pt of travel is a drag")
        // Diagonal: (2,2) is 2.83 pt (click), (3,3) is 4.24 pt (drag).
        suite.expect(!LuskoFloatDrag.isDrag(cursorStart: down, cursorNow: CGPoint(x: 502, y: 402)),
                     "\(name): 2.83 pt diagonal is a click")
        suite.expect(LuskoFloatDrag.isDrag(cursorStart: down, cursorNow: CGPoint(x: 497, y: 403)),
                     "\(name): 4.24 pt diagonal is a drag")
    }

    private static let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    private static func testDragUpMovesUp(_ suite: TestSuite) {
        let name = "DragTests.testDragUpMovesUp"
        // AppKit space: y grows upward, so a cursor 50 pt higher moves the panel 50 pt higher.
        let up = LuskoFloatDrag.origin(start: CGPoint(x: 100, y: 100), size: CGSize(width: 300, height: 200),
                                       cursorStart: CGPoint(x: 150, y: 300), cursorNow: CGPoint(x: 170, y: 350),
                                       visibleFrames: [screen])
        suite.expect(up == CGPoint(x: 120, y: 150), "\(name): +20 x, +50 y moves (100,100) to (120,150): got \(up)")
        let down = LuskoFloatDrag.origin(start: CGPoint(x: 100, y: 100), size: CGSize(width: 300, height: 200),
                                         cursorStart: CGPoint(x: 150, y: 300), cursorNow: CGPoint(x: 130, y: 280),
                                         visibleFrames: [screen])
        suite.expect(down == CGPoint(x: 80, y: 80), "\(name): -20 x, -20 y moves (100,100) to (80,80): got \(down)")
    }

    private static func testCannotDragStripOffScreen(_ suite: TestSuite) {
        let name = "DragTests.testCannotDragStripOffScreen"
        let size = CGSize(width: 300, height: 200)
        func drag(by dx: CGFloat, _ dy: CGFloat, frames: [CGRect] = [screen]) -> CGPoint {
            LuskoFloatDrag.origin(start: CGPoint(x: 100, y: 100), size: size, cursorStart: .zero,
                                  cursorNow: CGPoint(x: dx, y: dy), visibleFrames: frames)
        }
        // Far right: only 24 pt of width stays on a 1000 pt screen -> x = 976.
        suite.expect(drag(by: 5000, 0).x == 976, "\(name): dragged far right keeps 24 pt: got \(drag(by: 5000, 0))")
        // Far left: right edge may reach 24 pt in -> x = 24 - 300 = -276.
        suite.expect(drag(by: -5000, 0).x == -276, "\(name): dragged far left keeps 24 pt: got \(drag(by: -5000, 0))")
        // Far up: strip top may not pass the visible top (800) -> y = 800 - 200 = 600.
        suite.expect(drag(by: 0, 5000).y == 600, "\(name): dragged far up keeps the strip in view: got \(drag(by: 0, 5000))")
        // Far down: strip (top 24 pt) stays above the bottom -> y = 24 - 200 = -176.
        suite.expect(drag(by: 0, -5000).y == -176, "\(name): dragged far down keeps the strip in view: got \(drag(by: 0, -5000))")
        // Two screens side by side: a position on the second is valid, not pulled back.
        let second = CGRect(x: 1000, y: 0, width: 1000, height: 800)
        let across = drag(by: 1100, 0, frames: [screen, second])
        suite.expect(across == CGPoint(x: 1200, y: 100), "\(name): a drag onto the second screen is allowed: got \(across)")
    }

    private static let bannerSize = CGSize(width: 300, height: 200)

    private static func testStripBackgroundDrags(_ suite: TestSuite) {
        let name = "HitRegionTests.testStripBackgroundDrags"
        // Top-left space. Close button sits at x 270...290, y 5...19 inside the strip.
        let close = CGRect(x: 270, y: 5, width: 20, height: 14)
        let title = LuskoFloatHitRegion.classify(point: CGPoint(x: 100, y: 12), size: bannerSize, buttonRects: [close])
        suite.expect(title == .dragOrClick, "\(name): the strip background drags: got \(title)")
        let button = LuskoFloatHitRegion.classify(point: CGPoint(x: 280, y: 12), size: bannerSize, buttonRects: [close])
        suite.expect(button == .button, "\(name): the strip's close button is a button: got \(button)")
        let body = LuskoFloatHitRegion.classify(point: CGPoint(x: 150, y: 120), size: bannerSize, buttonRects: [close])
        suite.expect(body == .dragOrClick, "\(name): the picture drags: got \(body)")
        let edge = LuskoFloatHitRegion.classify(point: CGPoint(x: 1, y: 120), size: bannerSize, buttonRects: [close])
        suite.expect(edge == .resizeEdge, "\(name): the border is left to window resize: got \(edge)")
        suite.expect(LuskoFloatHitRegion.isInStrip(point: CGPoint(x: 100, y: 23)) && !LuskoFloatHitRegion.isInStrip(point: CGPoint(x: 100, y: 24)),
                     "\(name): the strip is the top 24 pt")
    }

    private static func testErrorBannerDragsOutsideButtons(_ suite: TestSuite) {
        let name = "HitRegionTests.testErrorBannerDragsOutsideButtons"
        // permissionRequired: two buttons centred in the banner.
        let buttons = [CGRect(x: 60, y: 140, width: 110, height: 20), CGRect(x: 175, y: 140, width: 60, height: 20)]
        for (label, point) in [("banner text", CGPoint(x: 150, y: 90)), ("banner icon", CGPoint(x: 150, y: 50)),
                               ("gap between buttons", CGPoint(x: 172, y: 150)), ("below the buttons", CGPoint(x: 100, y: 180))] {
            let region = LuskoFloatHitRegion.classify(point: point, size: bannerSize, buttonRects: buttons)
            suite.expect(region == .dragOrClick, "\(name): \(label) drags: got \(region)")
        }
        let first = LuskoFloatHitRegion.classify(point: CGPoint(x: 100, y: 150), size: bannerSize, buttonRects: buttons)
        let second = LuskoFloatHitRegion.classify(point: CGPoint(x: 200, y: 150), size: bannerSize, buttonRects: buttons)
        suite.expect(first == .button && second == .button, "\(name): each banner button still clicks: got \(first), \(second)")
    }

    private static func testFloatIsSpaceLocal(_ suite: TestSuite) {
        let name = "PanelTraitsTests.testFloatIsSpaceLocal"
        let behavior = LuskoFloatPanelTraits.collectionBehavior
        suite.expect(!behavior.contains(.canJoinAllSpaces), "\(name): the float never joins every Space")
        suite.expect(!behavior.contains(.moveToActiveSpace), "\(name): the steady-state traits do not follow the user")
        suite.expect(behavior.contains(.managed), "\(name): the float is pinned to one Space (.managed)")
        suite.expect(behavior.contains(.fullScreenAuxiliary), "\(name): the float may live with a full-screen source")
        suite.expect(behavior.contains(.ignoresCycle), "\(name): the float stays out of window cycling")
        let rehome = LuskoFloatPanelTraits.rehomingBehavior
        suite.expect(rehome.contains(.moveToActiveSpace) && !rehome.contains(.canJoinAllSpaces),
                     "\(name): re-homing moves once and never joins every Space: got \(rehome)")
        suite.expect(LuskoFloatPanelTraits.maximumLevel.rawValue <= 25, "\(name): never above the status bar (25): got \(LuskoFloatPanelTraits.maximumLevel.rawValue)")
    }

    private static func testNeverCreatesOffSpace(_ suite: TestSuite) {
        let name = "SpacePolicyTests.testNeverCreatesOffSpace"
        for panelOnActive in [false, true] {
            let action = LuskoFloatSpacePolicy.action(sourceOnActive: false, panelOnActive: panelOnActive, panelExists: false)
            suite.expect(action == .keep, "\(name): source off-Space and no panel stays without one: got \(action)")
        }
        let hide = LuskoFloatSpacePolicy.action(sourceOnActive: false, panelOnActive: true, panelExists: true)
        suite.expect(hide == .hide, "\(name): source left, panel here comes down: got \(hide)")
        let hideElsewhere = LuskoFloatSpacePolicy.action(sourceOnActive: false, panelOnActive: false, panelExists: true)
        suite.expect(hideElsewhere == .hide, "\(name): source off-Space, panel on a third Space comes down: got \(hideElsewhere)")
    }

    private static func testRehomesWhenSourceMoved(_ suite: TestSuite) {
        let name = "SpacePolicyTests.testRehomesWhenSourceMoved"
        let rehome = LuskoFloatSpacePolicy.action(sourceOnActive: true, panelOnActive: false, panelExists: true)
        suite.expect(rehome == .rehome, "\(name): source here, panel elsewhere moves the panel: got \(rehome)")
        let create = LuskoFloatSpacePolicy.action(sourceOnActive: true, panelOnActive: false, panelExists: false)
        suite.expect(create == .create, "\(name): source here, no panel yet creates it: got \(create)")
        let keep = LuskoFloatSpacePolicy.action(sourceOnActive: true, panelOnActive: true, panelExists: true)
        suite.expect(keep == .keep, "\(name): both here changes nothing: got \(keep)")
    }

    private static let axFrame = CGRect(x: 100, y: 100, width: 800, height: 600)

    private static func testSameTitlePicksByFrame(_ suite: TestSuite) {
        let name = "AXMatchTests.testSameTitlePicksByFrame"
        let candidates = [
            LuskoFloatAXMatch.Candidate(frame: CGRect(x: 900, y: 100, width: 800, height: 600), title: "Inbox"),
            LuskoFloatAXMatch.Candidate(frame: axFrame, title: "Inbox"),
        ]
        let pick = LuskoFloatAXMatch.pick(frame: axFrame, title: "Inbox", candidates: candidates)
        suite.expect(pick == 1, "\(name): same title, the one at the source frame wins: got \(String(describing: pick))")
        // Within 2 pt on every edge is the same window; 3 pt is not.
        let near = LuskoFloatAXMatch.pick(
            frame: axFrame, title: "Inbox",
            candidates: [LuskoFloatAXMatch.Candidate(frame: CGRect(x: 102, y: 98, width: 802, height: 598), title: "x"),
                         LuskoFloatAXMatch.Candidate(frame: CGRect(x: 103, y: 100, width: 800, height: 600), title: "Inbox")])
        suite.expect(near == 0, "\(name): 2 pt off matches, the title is not needed: got \(String(describing: near))")
        // Same origin, different size is a different window (a tiled pair).
        let sized = LuskoFloatAXMatch.pick(
            frame: axFrame, title: "Inbox",
            candidates: [LuskoFloatAXMatch.Candidate(frame: CGRect(x: 100, y: 100, width: 400, height: 600), title: "Inbox"),
                         LuskoFloatAXMatch.Candidate(frame: CGRect(x: 100, y: 100, width: 800, height: 300), title: "Inbox"),
                         LuskoFloatAXMatch.Candidate(frame: axFrame, title: "Inbox")])
        suite.expect(sized == 2, "\(name): size is part of the frame: got \(String(describing: sized))")
    }

    private static func testFrameTieBreakAndFallback(_ suite: TestSuite) {
        let name = "AXMatchTests.testFrameTieBreakAndFallback"
        // Identical frames: the title decides; no title match refuses to guess.
        let twins = [LuskoFloatAXMatch.Candidate(frame: axFrame, title: "A"),
                     LuskoFloatAXMatch.Candidate(frame: axFrame, title: "B")]
        let tie = LuskoFloatAXMatch.pick(frame: axFrame, title: "B", candidates: twins)
        suite.expect(tie == 1, "\(name): equal frames fall to the title: got \(String(describing: tie))")
        let none = LuskoFloatAXMatch.pick(frame: axFrame, title: "C", candidates: twins)
        suite.expect(none == nil, "\(name): equal frames and no title match is nil: got \(String(describing: none))")
        // The window moved since the frame was read: a unique title still finds it.
        let moved = [LuskoFloatAXMatch.Candidate(frame: CGRect(x: 5, y: 5, width: 300, height: 300), title: "A"),
                     LuskoFloatAXMatch.Candidate(frame: CGRect(x: 9, y: 9, width: 300, height: 300), title: "B")]
        let byTitle = LuskoFloatAXMatch.pick(frame: axFrame, title: "B", candidates: moved)
        suite.expect(byTitle == 1, "\(name): no frame match, unique title wins: got \(String(describing: byTitle))")
        // ...but a duplicated title is never guessed.
        let dup = [LuskoFloatAXMatch.Candidate(frame: nil, title: "A"), LuskoFloatAXMatch.Candidate(frame: nil, title: "A")]
        let ambiguous = LuskoFloatAXMatch.pick(frame: axFrame, title: "A", candidates: dup)
        suite.expect(ambiguous == nil, "\(name): duplicated title with no frame evidence is nil: got \(String(describing: ambiguous))")
        suite.expect(LuskoFloatAXMatch.pick(frame: axFrame, title: "A", candidates: []) == nil, "\(name): nothing to pick from is nil")
    }

    // MARK: W3 (glue)

    private static let w0 = CGRect(x: 100, y: 100, width: 800, height: 600)

    private static func testFrameIsCGTopLeft(_ suite: TestSuite) {
        let name = "GlueTests.testFrameIsCGTopLeft"
        // Primary display is 900 pt tall. A float on a second display ABOVE it
        // (AppKit y 1000...1600) is at NEGATIVE y in CG top-left space.
        let above = LuskoFloatGlue.cgFrame(forAppKit: CGRect(x: -1440, y: 1000, width: 800, height: 600),
                                           primaryHeight: 900)
        suite.expect(above == CGRect(x: -1440, y: -700, width: 800, height: 600),
                     "\(name): a float above the primary display is at y -700: got \(above)")
        // On the primary display: AppKit bottom 100, top 700 -> CG top = 900 - 700 = 200.
        let primary = LuskoFloatGlue.cgFrame(forAppKit: CGRect(x: 50, y: 100, width: 400, height: 600),
                                             primaryHeight: 900)
        suite.expect(primary == CGRect(x: 50, y: 200, width: 400, height: 600),
                     "\(name): a float on the primary display flips about its height: got \(primary)")
        let back = LuskoFloatGlue.appKitFrame(forCG: CGRect(x: 50, y: 200, width: 400, height: 600), primaryHeight: 900)
        suite.expect(back == CGRect(x: 50, y: 100, width: 400, height: 600), "\(name): and flips back: got \(back)")
    }

    private static func testWindowWinsAtStart(_ suite: TestSuite) {
        let name = "GlueTests.testWindowWinsAtStart"
        var sync = LuskoFloatGlue.Sync()
        let action = sync.begin(windowFrame: w0)
        suite.expect(action == .moveFloat(w0), "\(name): attaching moves the float to the window, never the reverse: got \(action)")
        suite.expect(sync.agreed == w0, "\(name): the window's frame is the agreed one")
    }

    private static func testNoFeedbackLoop(_ suite: TestSuite) {
        let name = "GlueTests.testNoFeedbackLoop"
        var sync = LuskoFloatGlue.Sync()
        _ = sync.begin(windowFrame: w0)
        // The user drags the float 50 pt right: the window is driven there.
        let moved = CGRect(x: 150, y: 100, width: 800, height: 600)
        let drive = sync.floatChanged(moved)
        suite.expect(drive == .driveWindow(moved), "\(name): a float drag drives the window: got \(drive)")
        // The window reports the move we just made (read back 1 pt off): an echo.
        let echo = sync.windowChanged(CGRect(x: 151, y: 100, width: 800, height: 600))
        suite.expect(echo == .none, "\(name): the window's echo of our own write is ignored: got \(echo)")
        // The user drags the REAL window to (300, 200): the float follows.
        let dragged = CGRect(x: 300, y: 200, width: 800, height: 600)
        let follow = sync.windowChanged(dragged)
        suite.expect(follow == .moveFloat(dragged), "\(name): a real-window move moves the float: got \(follow)")
        // Moving the float raises its own move notification (AppKit rounds): an echo.
        let floatEcho = sync.floatChanged(CGRect(x: 299, y: 201, width: 800, height: 600))
        suite.expect(floatEcho == .none, "\(name): the float's echo of our own write is ignored: got \(floatEcho)")
        // 3 pt is a real move, not an echo.
        let real = sync.windowChanged(CGRect(x: 303, y: 200, width: 800, height: 600))
        suite.expect(real == .moveFloat(CGRect(x: 303, y: 200, width: 800, height: 600)),
                     "\(name): 3 pt off the agreed frame is a real move: got \(real)")
    }

    private static func testRefusedResizeAdoptsSourceFrame(_ suite: TestSuite) {
        let name = "GlueTests.testRefusedResizeAdoptsSourceFrame"
        var sync = LuskoFloatGlue.Sync()
        _ = sync.begin(windowFrame: w0)
        let asked = CGRect(x: 100, y: 100, width: 500, height: 300)
        _ = sync.floatChanged(asked)
        // The window kept its size: read back 800 x 600.
        let kept = sync.readBack(requested: asked, actual: w0)
        suite.expect(kept == .moveFloat(w0), "\(name): the float adopts the window's frame, not ours: got \(kept)")
        suite.expect(sync.agreed == w0, "\(name): and the agreed frame is the window's")
        // Within 2 pt is obedience, not refusal.
        var obedient = LuskoFloatGlue.Sync()
        _ = obedient.begin(windowFrame: w0)
        _ = obedient.floatChanged(asked)
        let near = obedient.readBack(requested: asked, actual: CGRect(x: 101, y: 99, width: 502, height: 298))
        suite.expect(near == .none, "\(name): a read-back within 2 pt is accepted: got \(near)")
        // Three misses in a row call the axis refused, and say which.
        var stubborn = LuskoFloatGlue.Sync()
        _ = stubborn.begin(windowFrame: w0)
        for width in [500.0, 480.0, 460.0] {
            let request = CGRect(x: 100, y: 100, width: width, height: 300)
            _ = stubborn.floatChanged(request)
            _ = stubborn.readBack(requested: request, actual: w0)
        }
        suite.expect(stubborn.refusal == .size, "\(name): three refusals name the size axis: got \(String(describing: stubborn.refusal))")
        suite.expect(sync.refusal == nil, "\(name): one refusal is not yet a verdict")
    }

    private static func testMidDragDefersJudgment(_ suite: TestSuite) {
        let name = "GlueTests.testMidDragDefersJudgment"
        var sync = LuskoFloatGlue.Sync()
        _ = sync.begin(windowFrame: w0)
        sync.beginUserDrive()
        let target = CGRect(x: 200, y: 100, width: 800, height: 600)
        _ = sync.floatChanged(target)
        // A slow app has not applied the write yet: do not yank the float.
        let stale = sync.readBack(requested: target, actual: w0)
        suite.expect(stale == .none, "\(name): a stale read-back mid-drag does not move the float: got \(stale)")
        // And the window's own notifications are the follower, not the leader.
        let lag = sync.windowChanged(w0)
        suite.expect(lag == .none, "\(name): window events are ignored while the float is being dragged: got \(lag)")
        // At the end the window has caught up.
        let end = sync.endUserDrive(actual: target)
        suite.expect(end == .none, "\(name): a caught-up window ends the drag quietly: got \(end)")
        // ...or it never did, and then the float adopts it.
        var refused = LuskoFloatGlue.Sync()
        _ = refused.begin(windowFrame: w0)
        refused.beginUserDrive()
        _ = refused.floatChanged(target)
        let adopt = refused.endUserDrive(actual: w0)
        suite.expect(adopt == .moveFloat(w0), "\(name): a window that never moved is adopted at the end: got \(adopt)")
    }

    private static func testRefusedAxisIsClamped(_ suite: TestSuite) {
        let name = "GlueTests.testRefusedAxisIsClampedNotFought"
        var sync = LuskoFloatGlue.Sync()
        _ = sync.begin(windowFrame: w0)
        sync.declareUnsettable(position: false, size: true)
        suite.expect(sync.refusal == .size, "\(name): an unsettable size starts refused: got \(String(describing: sync.refusal))")
        // Moving AND resizing: the move goes through, the size is held.
        let both = sync.floatChanged(CGRect(x: 150, y: 120, width: 500, height: 300))
        let clamped = CGRect(x: 150, y: 120, width: 800, height: 600)
        suite.expect(both == .both(window: clamped, float: clamped),
                     "\(name): the window gets the move, the float keeps the old size: got \(both)")
        // Resizing only: nothing the window will take, so the float snaps back.
        let only = sync.floatChanged(CGRect(x: 150, y: 120, width: 400, height: 200))
        suite.expect(only == .moveFloat(clamped), "\(name): a resize alone puts the float back: got \(only)")
        // A clean read-back does not un-refuse a refused axis.
        _ = sync.readBack(requested: clamped, actual: clamped)
        suite.expect(sync.refusal == .size, "\(name): a refused axis stays refused: got \(String(describing: sync.refusal))")
    }

    // MARK: W4 and W5 (portal)

    private static func goContext() -> LuskoFloatPortal.Context {
        LuskoFloatPortal.Context(pictureOnly: false, sourceBundleID: "com.example.chat", sourceFullScreen: false,
                                 sourceMinimized: false, sourceOnActiveSpace: true,
                                 accessibilityGranted: true, glued: true)
    }

    private static func testEngageRefusals(_ suite: TestSuite) {
        let name = "PortalTests.testEngageRefusalsHaveOwnReasons"
        suite.expect(LuskoFloatPortal.engagePlan(goContext()) == .go, "\(name): the ordinary case engages")
        var c = goContext(); c.pictureOnly = true
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.pictureOnly), "\(name): picture only refuses")
        c = goContext(); c.sourceFullScreen = true
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.fullScreen), "\(name): full screen refuses")
        c = goContext(); c.sourceMinimized = true
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.minimized), "\(name): minimized refuses")
        c = goContext(); c.sourceOnActiveSpace = false
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.offSpace), "\(name): off-Space refuses")
        c = goContext(); c.accessibilityGranted = false
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.noAccessibility), "\(name): no Accessibility refuses")
        c = goContext(); c.glued = false
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.notGlued), "\(name): an unreachable window refuses")
    }

    private static func testSensitiveNeverEngages(_ suite: TestSuite) {
        let name = "PortalTests.testSensitiveNeverEngages"
        var c = goContext()
        c.sourceBundleID = "com.1password.1password"
        suite.expect(LuskoFloatPortal.engagePlan(c) == .refuse(.sensitive),
                     "\(name): a credential app is never engaged, even when everything else allows it: got \(LuskoFloatPortal.engagePlan(c))")
        suite.expect(LuskoFloatPortal.isSensitive("com.1password.1password"), "\(name): the deny list is the policy's")
        suite.expect(!LuskoFloatPortal.isSensitive("com.example.chat"), "\(name): an ordinary app is not sensitive")
    }

    private static func testOwnActivationKeepsEngaged(_ suite: TestSuite) {
        let name = "PortalTests.testOwnActivationKeepsEngaged"
        suite.expect(!LuskoFloatPortal.shouldDisengage(activatedPID: 500, sourcePID: 500, ownPID: 100),
                     "\(name): the source activating keeps it engaged")
        suite.expect(!LuskoFloatPortal.shouldDisengage(activatedPID: 100, sourcePID: 500, ownPID: 100),
                     "\(name): Lusko's own activation (the handoff on the way in) keeps it engaged")
        suite.expect(LuskoFloatPortal.shouldDisengage(activatedPID: 777, sourcePID: 500, ownPID: 100),
                     "\(name): any other app activating returns the float to a picture")
    }

    private static func testSourceChangesDisengage(_ suite: TestSuite) {
        let name = "PortalTests.testSourceChangesDisengage"
        func reason(exists: Bool = true, minimized: Bool = false, fullScreen: Bool = false, onSpace: Bool = true)
            -> LuskoFloatPortal.DisengageReason? {
            LuskoFloatPortal.disengageReason(sourceExists: exists, minimized: minimized,
                                             fullScreen: fullScreen, onActiveSpace: onSpace)
        }
        suite.expect(reason() == nil, "\(name): a healthy source keeps it engaged")
        suite.expect(reason(exists: false) == .sourceClosed, "\(name): closing disengages")
        suite.expect(reason(minimized: true) == .sourceMinimized, "\(name): minimizing disengages")
        suite.expect(reason(fullScreen: true) == .sourceFullScreen, "\(name): full screen disengages")
        suite.expect(reason(onSpace: false) == .sourceLeftSpace, "\(name): leaving the Space disengages")
    }

    private static func testReplaySkippedWhenSourceNotTopmost(_ suite: TestSuite) {
        let name = "PortalTests.testReplaySkippedWhenSourceNotTopmost"
        let point = CGPoint(x: 400, y: 300)
        let sourceBounds = CGRect(x: 100, y: 100, width: 800, height: 600)
        // Front to back: our own click-through panel, another app's window, then the source.
        let stack = [
            LuskoFloatPortal.WindowEntry(id: 90, pid: 100, bounds: sourceBounds, layer: 3),
            LuskoFloatPortal.WindowEntry(id: 70, pid: 700, bounds: CGRect(x: 300, y: 200, width: 400, height: 300)),
            LuskoFloatPortal.WindowEntry(id: 50, pid: 500, bounds: sourceBounds),
        ]
        let covered = LuskoFloatPortal.topmostWindowID(at: point, frontToBack: stack, ignoringPID: 100)
        suite.expect(covered == 70, "\(name): our own panel is skipped, another app's window is on top: got \(String(describing: covered))")
        suite.expect(!LuskoFloatPortal.shouldReplay(topmost: covered, source: 50),
                     "\(name): a covered source is not clicked")
        let decision = LuskoFloatPortal.replayDecision(clickPoint: point, cursorNow: point, elapsed: 0.1,
                                                       topmost: covered, source: 50)
        suite.expect(decision == .skip(.sourceNotOnTop), "\(name): the decision names why: got \(decision)")
        // Off the other window the source is on top.
        let clear = LuskoFloatPortal.topmostWindowID(at: CGPoint(x: 150, y: 150), frontToBack: stack, ignoringPID: 100)
        suite.expect(clear == 50, "\(name): where nothing covers it, the source is topmost: got \(String(describing: clear))")
        suite.expect(LuskoFloatPortal.shouldReplay(topmost: clear, source: 50), "\(name): and the click is replayed")
        // A fully transparent window does not take the click.
        let ghost = [LuskoFloatPortal.WindowEntry(id: 60, pid: 800, bounds: sourceBounds, alpha: 0)] + stack
        let seen = LuskoFloatPortal.topmostWindowID(at: CGPoint(x: 150, y: 150), frontToBack: ghost, ignoringPID: 100)
        suite.expect(seen == 50, "\(name): an invisible window is not on top: got \(String(describing: seen))")
        suite.expect(!LuskoFloatPortal.shouldReplay(topmost: nil, source: 50), "\(name): no window at the point is not the source")
    }

    private static func testReplayWindowAndCursor(_ suite: TestSuite) {
        let name = "PortalTests.testReplayWindowAndCursor"
        let point = CGPoint(x: 400, y: 300)
        let late = LuskoFloatPortal.replayDecision(clickPoint: point, cursorNow: point, elapsed: 0.7, topmost: 50, source: 50)
        suite.expect(late == .skip(.tooLate), "\(name): a click older than 0.6 s is not replayed: got \(late)")
        let moved = LuskoFloatPortal.replayDecision(clickPoint: point, cursorNow: CGPoint(x: 408, y: 300),
                                                    elapsed: 0.1, topmost: 50, source: 50)
        suite.expect(moved == .skip(.cursorMoved), "\(name): a cursor 8 pt away is a different gesture: got \(moved)")
        let near = LuskoFloatPortal.replayDecision(clickPoint: point, cursorNow: CGPoint(x: 404, y: 303),
                                                   elapsed: 0.1, topmost: 50, source: 50)
        suite.expect(near == .post, "\(name): 5 pt of drift still posts: got \(near)")
    }

    // MARK: T10 and W6

    private static func testV1FileLoadsInteractive(_ suite: TestSuite) {
        let name = "ConfigFloatTests.testV1FileLoadsInteractive"
        let v1 = """
        {"schemaVersion":1,"floats":[{"id":"f1","bundleID":"com.example.chat","windowTitle":"Team","titleIsStable":true,
         "displayID":1,"frame":[320,180,480,300],"scaleMode":"fitWidth","mode":"live","rate":"standard",
         "opacity":0.85,"clickThrough":false,"level":"floating"}]}
        """
        let loaded = try? LuskoConfigDocument(serialized: Data(v1.utf8))
        suite.expect(loaded?.floats.count == 1, "\(name): a V1 file with no V2 keys still loads")
        suite.expect(loaded?.floats.first?.pictureOnly == false, "\(name): and is glued and interactive, not picture only")
        suite.expect(loaded?.floats.first?.forwardScroll == false, "\(name): and forwards no scroll")
        let v2 = """
        {"schemaVersion":1,"floats":[{"id":"f1","bundleID":"com.example.chat","windowTitle":"Team","titleIsStable":true,
         "displayID":1,"frame":[320,180,480,300],"scaleMode":"fitWidth","mode":"live","rate":"standard",
         "opacity":0.85,"clickThrough":false,"level":"floating","pictureOnly":true,"forwardScroll":true}]}
        """
        guard let document = try? LuskoConfigDocument(serialized: Data(v2.utf8)),
              let data = try? document.serialized(),
              let again = try? LuskoConfigDocument(serialized: data) else {
            suite.expect(false, "\(name): a V2 file loads and round-trips")
            return
        }
        suite.expect(again.floats.first?.pictureOnly == true && again.floats.first?.forwardScroll == true,
                     "\(name): pictureOnly and forwardScroll round-trip")
        suite.expect(String(decoding: data, as: UTF8.self).contains("\"pictureOnly\""), "\(name): the key is written")
    }

    private static func testUnlistedAppNotForwarded(_ suite: TestSuite) {
        let name = "InputMapTests.testUnlistedAppNotForwarded"
        suite.expect(!LuskoFloatInputMap.allowsScrollForwarding(bundleID: "com.example.chat", floatSwitchOn: false),
                     "\(name): by default nothing is forwarded")
        suite.expect(LuskoFloatInputMap.defaultAllowList.isEmpty,
                     "\(name): the shipped allow list is empty until spike S10 is measured")
        suite.expect(LuskoFloatInputMap.allowsScrollForwarding(bundleID: "com.example.chat", floatSwitchOn: true),
                     "\(name): the float's own switch turns it on")
        suite.expect(LuskoFloatInputMap.allowsScrollForwarding(bundleID: "com.example.listed", floatSwitchOn: false,
                                                               allowList: ["com.example.listed"]),
                     "\(name): a listed app is forwarded with the switch off")
        suite.expect(!LuskoFloatInputMap.allowsScrollForwarding(bundleID: "com.example.other", floatSwitchOn: false,
                                                                allowList: ["com.example.listed"]),
                     "\(name): an unlisted app is not")
    }

    private static func testScaledPointMaps(_ suite: TestSuite) {
        let name = "InputMapTests.testScaledPointMaps"
        let source = CGSize(width: 800, height: 600)
        let glued = LuskoFloatInputMap.sourcePoint(panelPoint: CGPoint(x: 120, y: 80), panelSize: source, sourceSize: source)
        suite.expect(glued == CGPoint(x: 120, y: 80), "\(name): at scale 1 the point is unchanged: got \(String(describing: glued))")
        // Half size, same aspect: panel 400 x 300, so (100, 50) is (200, 100).
        let half = LuskoFloatInputMap.sourcePoint(panelPoint: CGPoint(x: 100, y: 50),
                                                  panelSize: CGSize(width: 400, height: 300), sourceSize: source)
        suite.expect(half == CGPoint(x: 200, y: 100), "\(name): a half-size panel doubles the point: got \(String(describing: half))")
        // Letterboxed: panel 400 x 400 shows the 4:3 picture as 400 x 300 starting at y 50.
        let box = LuskoFloatInputMap.sourcePoint(panelPoint: CGPoint(x: 100, y: 100),
                                                 panelSize: CGSize(width: 400, height: 400), sourceSize: source)
        suite.expect(box == CGPoint(x: 200, y: 100), "\(name): letterbox bars are skipped before scaling: got \(String(describing: box))")
        let bar = LuskoFloatInputMap.sourcePoint(panelPoint: CGPoint(x: 100, y: 20),
                                                 panelSize: CGSize(width: 400, height: 400), sourceSize: source)
        suite.expect(bar == nil, "\(name): a point on a bar is not the window: got \(String(describing: bar))")
        let global = LuskoFloatInputMap.globalPoint(panelPoint: CGPoint(x: 100, y: 50),
                                                    panelSize: CGSize(width: 400, height: 300),
                                                    sourceFrame: CGRect(x: 1000, y: 200, width: 800, height: 600))
        suite.expect(global == CGPoint(x: 1200, y: 300), "\(name): the destination is in the window's global frame: got \(String(describing: global))")
    }
}
