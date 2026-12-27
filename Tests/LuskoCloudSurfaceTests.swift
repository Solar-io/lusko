// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-H, slice H5: what the Settings page, the panel section and the Add account sheet
// show (docs/lusko/WPH-CLOUD-MOUNT.md §7.5, §11 H5, §18). Run with
// `./build.sh --test-suite=lusko-cloud-mount`; called from `LuskoCloudMountTests.run`.
//
// Every expected string and number is written out here, never derived from the
// constant it pins. The mutation that turns each test red is listed in §18.

import Foundation

enum LuskoCloudSurfaceTests {
    static func run(_ suite: TestSuite) {
        suite.run("SurfaceTests.testTagPerChip") { testTags(suite) }
        suite.run("SurfaceTests.testRefusedUnmountStaysMounted") { testRefusedUnmount(suite) }
        suite.run("SurfaceTests.testSignedOutBlocksMountingNotUnmounting") { testSignedOut(suite) }
        suite.run("SurfaceTests.testInFlightRowsLockTheSwitch") { testInFlight(suite) }
        suite.run("SurfaceTests.testAvailabilityBanners") { testBanners(suite) }
        suite.run("SurfaceTests.testHeadlineSentences") { testHeadlines(suite) }
        suite.run("SurfaceTests.testOfflineAndReconnecting") { testOffline(suite) }
        suite.run("SurfaceTests.testStorageFullOffersWebsiteOnlyForOAuth") { testStorageFull(suite) }
        suite.run("SurfaceTests.testUsageText") { testUsage(suite) }
        suite.run("SurfaceTests.testRemoveRules") { testRemove(suite) }
        suite.run("SurfaceTests.testPanelTagAndQuitCount") { testPanelAndQuit(suite) }
        suite.run("SurfaceTests.testEveryFixtureRenders") { testFixtures(suite) }

        suite.run("SetupScreenTests.testPhasesMapToScreens") { testScreens(suite) }
        suite.run("SetupScreenTests.testEveryRunningPhaseCanBeCancelled") { testCancelAlways(suite) }
        suite.run("SetupScreenTests.testFieldCopyAndIssues") { testFieldCopy(suite) }

        suite.run("ConfigUpdateTests.testUpdateKeepsIdentityAndResolvesNames") { testConfigUpdate(suite) }
    }

    private typealias F = LuskoCloudMountFixtures

    private static func row(_ facts: LuskoCloudSurfaceFacts, _ index: Int = 0) -> LuskoCloudAccountRow? {
        let rows = LuskoCloudSurface.page(facts).rows
        return rows.indices.contains(index) ? rows[index] : nil
    }

    // MARK: Surface

    private static func testTags(_ suite: TestSuite) {
        let cases: [(LuskoCloudChip, String, LuskoCloudTone)] = [
            (.mounted, "Mounted", .positive),
            (.notMounted, "Not mounted", .neutral),
            (.uploading(3), "Uploading 3", .progress),
            (.finishingUploads(2), "Finishing 2", .progress),
            (.offline, "Offline", .caution),
            (.signedOut, "Signed out", .critical),
            (.storageFull, "Storage full", .critical),
            (.rateLimited, "Slowed down", .caution),
            (.stopped, "Stopped", .critical),
        ]
        for (chip, text, tone) in cases {
            let tag = LuskoCloudSurface.tag(for: chip)
            suite.expect(tag.text == text && tag.tone == tone,
                         "tag for \(chip): got \(tag.text) \(tag.tone.rawValue)")
        }
    }

    private static func testRefusedUnmount(_ suite: TestSuite) {
        guard let busy = row(F.single(F.dropbox, F.snapshot("dropbox", .failed(.busy)))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(busy.isOn, "a refused unmount leaves the switch ON (the volume is still mounted)")
        suite.expect(busy.canShowInFinder, "a busy volume can still be shown in Finder")
        suite.expect(busy.tag.text == "In use" && busy.tag.tone == .caution, "busy tag: got \(busy.tag.text)")
        suite.expect(busy.action == .unmountAnyway, "busy offers Unmount anyway: got \(String(describing: busy.action))")
        suite.expect(busy.detail == "Files on this account are in use, so it was not unmounted.",
                     "busy detail: got \(busy.detail ?? "nil")")
        suite.expect(!busy.canRemove, "a mounted account cannot be removed")

        guard let timedOut = row(F.single(F.dropbox, F.snapshot("dropbox", .failed(.unmountTimedOut)))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(timedOut.isOn && timedOut.action == .unmountAnyway,
                     "an unmount that timed out is still mounted and offers Unmount anyway")
        suite.expect(timedOut.detail == "Unmounting took too long and was stopped.",
                     "timed-out detail: got \(timedOut.detail ?? "nil")")

        guard let mountFailed = row(F.single(F.dropbox, F.snapshot("dropbox", .failed(.mountTimedOut)))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(!mountFailed.isOn && mountFailed.action == nil && mountFailed.switchEnabled,
                     "a failed MOUNT is off, offers no unmount, and can be tried again")
        suite.expect(mountFailed.tag.text == "Not mounted" && mountFailed.detailTone == .critical
                        && mountFailed.detail == "Mounting took too long and was stopped.",
                     "failed mount: got \(mountFailed.tag.text) / \(mountFailed.detail ?? "nil")")
        suite.expect(mountFailed.needsAttention, "a failed mount needs the owner")
    }

    private static func testSignedOut(_ suite: TestSuite) {
        guard let off = row(F.single(F.onedrive, F.snapshot("onedrive-work", .unmounted, login: .authExpired))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(off.tag.text == "Signed out" && off.action == .signInAgain,
                     "signed out offers Sign in again: got \(off.tag.text)")
        suite.expect(off.detail == "Signed out of OneDrive.", "signed-out detail: got \(off.detail ?? "nil")")
        suite.expect(!off.switchEnabled, "a signed-out account cannot be mounted until it signs in again")
        suite.expect(off.subtitle == "OneDrive  ·  ~/Cloud/OneDrive Work", "subtitle names the provider: got \(off.subtitle)")
        let plain = row(F.single(F.dropbox, F.snapshot("dropbox", .unmounted)))
        suite.expect(plain?.subtitle == "~/Cloud/Dropbox",
                     "an account named after its provider does not repeat it: got \(plain?.subtitle ?? "nil")")

        guard let on = row(F.single(F.onedrive, F.snapshot("onedrive-work", .mounted, login: .authExpired))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(on.isOn && on.switchEnabled, "a signed-out account that is MOUNTED can still be unmounted")
    }

    private static func testInFlight(_ suite: TestSuite) {
        guard let mounting = row(F.single(F.dropbox, F.snapshot("dropbox", .mounting))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(mounting.isOn && !mounting.switchEnabled && mounting.isBusy,
                     "mounting: switch on, locked, busy")
        suite.expect(mounting.tag.text == "Mounting" && mounting.detail == nil,
                     "mounting: the tag and spinner say it: got \(mounting.tag.text)")
        let mountingPage = LuskoCloudSurface.page(F.single(F.dropbox, F.snapshot("dropbox", .mounting)))
        suite.expect(mountingPage.headline == "Your account is not mounted.",
                     "a mount in flight is not counted as mounted yet: got \(mountingPage.headline)")
        suite.expect(!mounting.canRename && !mounting.canRemove, "no rename or remove while mounting")

        guard let unmounting = row(F.single(F.dropbox, F.snapshot("dropbox", .unmounting))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(!unmounting.switchEnabled && unmounting.isBusy && !unmounting.canShowInFinder,
                     "unmounting: locked, busy, not revealed in Finder")
        suite.expect(unmounting.tag.text == "Unmounting", "unmounting tag: got \(unmounting.tag.text)")

        guard let idle = row(F.single(F.dropbox, F.snapshot("dropbox", .unmounted))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(!idle.isOn && idle.switchEnabled && idle.canRename && !idle.canShowInFinder,
                     "an idle account: off, can mount, can rename, nothing to reveal")
        suite.expect(idle.detail == nil && idle.action == nil, "an idle account shows no message")
    }

    private static func testBanners(_ suite: TestSuite) {
        let missing = LuskoCloudSurface.page(F.helperMissing)
        suite.expect(missing.banner?.title == "Cloud Mount is not available in this build",
                     "helper missing banner: got \(missing.banner?.title ?? "nil")")
        suite.expect(missing.banner?.action == nil, "helper missing has no action")
        suite.expect(missing.rows.count == 2 && missing.rows.allSatisfy { !$0.switchEnabled },
                     "with no helper every switch is disabled")
        suite.expect(missing.rows.allSatisfy { $0.tag.text == "Unavailable" }, "rows read Unavailable")
        suite.expect(!missing.canAddAccount, "no helper, no Add account")
        var emptyMissing = LuskoCloudSurfaceFacts()
        emptyMissing.availability = .helperMissing
        suite.expect(!LuskoCloudSurface.page(emptyMissing).showsFirstUseExplainer,
                     "no first-use explainer for a feature that cannot run")

        let parked = LuskoCloudSurface.page(F.parked)
        suite.expect(parked.banner?.action == .restart && parked.banner?.tone == .critical,
                     "parked banner offers Restart")
        suite.expect(parked.rows.first?.tag.text == "Stopped", "parked rows read Stopped: got \(parked.rows.first?.tag.text ?? "nil")")
        suite.expect(parked.rows.allSatisfy { !$0.switchEnabled }, "parked: every switch disabled")

        let unencrypted = LuskoCloudSurface.page(F.unencrypted)
        suite.expect(unencrypted.banner?.action == .showConfigInFinder,
                     "unencrypted config offers Show in Finder")

        let ready = LuskoCloudSurface.page(F.everyday)
        suite.expect(ready.banner == nil && ready.canAddAccount, "a healthy page has no banner and can add")
    }

    private static func testHeadlines(_ suite: TestSuite) {
        let empty = LuskoCloudSurface.page(LuskoCloudSurfaceFacts())
        suite.expect(empty.headline == "No cloud accounts yet.", "empty: got \(empty.headline)")
        suite.expect(empty.showsFirstUseExplainer, "the first-use explainer shows before any account exists")
        suite.expect(!LuskoCloudSurface.page(F.everyday).showsFirstUseExplainer, "and not after")

        let everyday = LuskoCloudSurface.page(F.everyday)
        suite.expect(everyday.headline == "2 of 3 accounts are mounted. 3 files are uploading.",
                     "everyday: got \(everyday.headline)")

        let one = LuskoCloudSurface.page(F.single(F.dropbox, F.snapshot("dropbox", .mounted)))
        suite.expect(one.headline == "Your account is mounted.", "one mounted: got \(one.headline)")

        let signedOut = LuskoCloudSurface.page(F.single(F.onedrive, F.snapshot("onedrive-work", .unmounted, login: .authExpired)))
        suite.expect(signedOut.headline == "OneDrive (Work) needs you.", "attention: got \(signedOut.headline)")

        var two = F.everyday
        two.snapshots[F.dropbox.id] = F.snapshot(F.dropbox.id, .mounted, login: .authExpired)
        two.snapshots[F.drive.id] = F.snapshot(F.drive.id, .failed(.busy))
        let twoPage = LuskoCloudSurface.page(two)
        suite.expect(twoPage.headline == "2 accounts need you.", "two attention: got \(twoPage.headline)")

        let missing = LuskoCloudSurface.page(F.helperMissing)
        suite.expect(missing.headline.isEmpty, "the banner speaks; no second headline: got \(missing.headline)")

        suite.expect(everyday.panelNote == "Keep Lusko running until uploads finish.",
                     "panel note while uploading: got \(everyday.panelNote ?? "nil")")
        suite.expect(signedOut.panelNote == "OneDrive (Work) needs you.", "panel note on attention")
        suite.expect(one.panelNote == nil, "a calm panel says nothing above the rows")
    }

    private static func testOffline(_ suite: TestSuite) {
        guard let offline = row(F.offline) else { return suite.expect(false, "no row") }
        suite.expect(offline.tag.text == "Offline" && offline.detail == "Offline: cached files only.",
                     "offline: got \(offline.tag.text) / \(offline.detail ?? "nil")")
        suite.expect(offline.isOn && offline.canShowInFinder, "offline mounts stay usable")

        guard let reconnecting = row(F.single(F.dropbox, F.snapshot("dropbox", .reconnecting))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(reconnecting.tag.text == "Offline"
                        && reconnecting.detail == "Reconnecting to the provider. Cached files still open.",
                     "reconnecting: got \(reconnecting.detail ?? "nil")")
        suite.expect(reconnecting.isOn && !reconnecting.canShowInFinder,
                     "reconnecting: still mounted, but Finder is not sent into it")
    }

    private static func testStorageFull(_ suite: TestSuite) {
        guard let dropbox = row(F.single(F.dropbox, F.snapshot("dropbox", .mounted, outOfSpace: true))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(dropbox.action == .openProvider(URL(string: "https://www.dropbox.com/")!),
                     "Dropbox full opens dropbox.com: got \(String(describing: dropbox.action))")
        suite.expect(dropbox.detail == "Dropbox storage is full. Uploads are paused.",
                     "full detail: got \(dropbox.detail ?? "nil")")
        guard let s3 = row(F.single(F.photos, F.snapshot("photo-archive", .mounted, outOfSpace: true))) else {
            return suite.expect(false, "no row")
        }
        suite.expect(s3.action == nil && s3.tag.text == "Storage full",
                     "an S3 bucket has no website to open")
    }

    private static func testUsage(_ suite: TestSuite) {
        let facts = F.single(F.dropbox, F.snapshot("dropbox", .mounted),
                             usage: LuskoCloudUsage(usedBytes: 41_200_000_000, totalBytes: 2_000_000_000_000))
        guard let usage = row(facts) else { return suite.expect(false, "no row") }
        suite.expect(usage.usageText == "41.2 GB of 2 TB used", "usage text: got \(usage.usageText ?? "nil")")
        suite.expect(abs((usage.usageFraction ?? -1) - 0.0206) < 0.0001,
                     "usage fraction: got \(usage.usageFraction ?? -1)")
        let none = row(F.single(F.dropbox, F.snapshot("dropbox", .mounted)))
        suite.expect(none?.usageText == nil && none?.usageFraction == nil, "no usage: hidden")
        let noTotal = row(F.single(F.dropbox, F.snapshot("dropbox", .mounted),
                                   usage: LuskoCloudUsage(usedBytes: 1_500_000, totalBytes: nil)))
        suite.expect(noTotal?.usageText == "1.5 MB used" && noTotal?.usageFraction == nil,
                     "used only: got \(noTotal?.usageText ?? "nil")")
        let bytes: [(Int64, String)] = [(999, "999 bytes"), (1_000, "1 KB"), (150_000_000_000, "150 GB"),
                                        (12_700_000_000, "12.7 GB")]
        for (value, text) in bytes {
            suite.expect(LuskoCloudSurface.byteText(value) == text,
                         "byteText(\(value)): got \(LuskoCloudSurface.byteText(value))")
        }
    }

    private static func testRemove(_ suite: TestSuite) {
        let mounted = row(F.single(F.dropbox, F.snapshot("dropbox", .mounted)))
        suite.expect(mounted?.canRemove == false
                        && mounted?.removeBlockedReason == "Unmount the account before removing it.",
                     "mounted: remove refused")
        let finishing = row(F.single(F.dropbox, F.snapshot("dropbox", .finishingUploads(3), pending: 3)))
        suite.expect(finishing?.canRemove == false
                        && finishing?.removeBlockedReason == "3 files are still uploading. Remove the account after they finish.",
                     "dirty: remove refused: got \(finishing?.removeBlockedReason ?? "nil")")
        let idle = row(F.single(F.dropbox, F.snapshot("dropbox", .unmounted)))
        suite.expect(idle?.canRemove == true && idle?.removeBlockedReason == nil, "idle: remove allowed")
    }

    private static func testPanelAndQuit(_ suite: TestSuite) {
        let everyday = LuskoCloudSurface.page(F.everyday)
        suite.expect(everyday.panelTag == LuskoCloudTag(text: "Uploading 3", tone: .progress),
                     "panel header: got \(everyday.panelTag?.text ?? "nil")")
        suite.expect(LuskoCloudSurface.page(F.single(F.dropbox, F.snapshot("dropbox", .mounted))).panelTag == nil,
                     "no uploads, no header tag")
        let snapshots = [F.snapshot("a", .mounted, pending: 2),
                         F.snapshot("b", .finishingUploads(3)),
                         F.snapshot("c", .unmounted)]
        suite.expect(LuskoCloudQuitGate.pending(in: snapshots) == 5,
                     "quit counts queues and drains: got \(LuskoCloudQuitGate.pending(in: snapshots))")
        suite.expect(LuskoCloudQuitGate.pending(in: [F.snapshot("c", .unmounted)]) == 0, "idle: zero")
    }

    private static func testFixtures(_ suite: TestSuite) {
        suite.expect(F.pages.count == 18, "every §7.5 state has a page fixture: got \(F.pages.count)")
        suite.expect(F.sheets.count == 10, "sheet fixtures: got \(F.sheets.count)")
        var tags = Set<String>()
        for (name, facts) in F.pages {
            let page = LuskoCloudSurface.page(facts)
            suite.expect(page.rows.count == facts.accounts.count, "\(name): one row per account")
            page.rows.forEach { tags.insert($0.tag.text) }
        }
        let required: Set<String> = ["Mounted", "Not mounted", "Mounting", "Uploading 3", "Finishing 3",
                                     "Offline", "Signed out", "Storage full", "Slowed down", "Stopped",
                                     "In use", "Unavailable", "Upload failing"]
        suite.expect(required.isSubset(of: tags),
                     "fixtures cover every tag: missing \(required.subtracting(tags).sorted())")
        let names = Set(F.pages.map(\.name) + F.sheets.map(\.name))
        suite.expect(names.count == 28, "fixture names are unique (they are file names): got \(names.count)")
    }

    // MARK: Setup sheet

    private static func screen(_ step: LuskoCloudSetupStep, _ kind: LuskoCloudProviderKind?,
                               mode: LuskoCloudSetupMode = .add) -> LuskoCloudSetupScreen {
        LuskoCloudSetupScreens.screen(step: step, kind: kind, mode: mode, label: "Dropbox",
                                      location: "~/Cloud/Dropbox")
    }

    private static func testScreens(_ suite: TestSuite) {
        let waiting = screen(.session(.waitingForSignIn), .dropbox)
        suite.expect(waiting.title == "Waiting for your browser" && waiting.showsSpinner
                        && waiting.secondary == .cancel && waiting.primary == nil,
                     "waiting for the browser: got \(waiting.title)")
        suite.expect(waiting.detail == "Finish signing in to Dropbox in your browser. This window moves on by itself when you are done.",
                     "waiting detail: got \(waiting.detail ?? "nil")")

        let busy = screen(.session(.failed(.portBusy)), .drive)
        suite.expect(busy.title == "Another app is signing in" && busy.primary == .tryAgain && busy.tone == .caution,
                     "port busy: got \(busy.title)")

        let testing = screen(.session(.testing), .webdav)
        suite.expect(testing.title == "Checking the connection" && testing.showsSpinner, "testing: got \(testing.title)")

        let refused = screen(.session(.failed(.refused(.badCredentials))), .webdav)
        suite.expect(refused.title == "Could not connect"
                        && refused.detail == "The provider refused these details. Nothing was saved"
                        && refused.primary == .tryAgain,
                     "refused: got \(refused.detail ?? "nil")")

        let invalid = screen(.session(.failed(.invalidInput([.labelMissing]))), .s3)
        suite.expect(invalid.showsForm && invalid.formEditable, "invalid input keeps the form open")
        suite.expect(!refused.showsForm, "a refusal shows the message, not the form")

        let doneAdd = screen(.session(.done), .dropbox)
        suite.expect(doneAdd.title == "Dropbox is connected" && doneAdd.primary == .mountNow && doneAdd.secondary == .done,
                     "connected: got \(doneAdd.title)")
        let doneAgain = screen(.session(.done), .dropbox, mode: .reconnect(label: "Dropbox"))
        suite.expect(doneAgain.primary == .done && doneAgain.secondary == nil, "reconnected: just Done")

        let oauth = screen(.details, .dropbox)
        suite.expect(oauth.primary == .continueInBrowser && oauth.leading == .back && oauth.showsNetworkNotice,
                     "OAuth details: Continue in Browser, Back, notice")
        let form = screen(.details, .s3)
        suite.expect(form.primary == .connect, "form details: Connect")
        let again = screen(.details, .onedrive, mode: .reconnect(label: "OneDrive (Work)"))
        suite.expect(again.title == "Sign in to OneDrive (Work) again" && again.leading == nil,
                     "reconnect: got \(again.title)")
        let choose = screen(.chooseProvider, nil)
        suite.expect(choose.title == "Add a cloud account" && choose.showsNetworkNotice && choose.primary == nil,
                     "choose: got \(choose.title)")
    }

    private static func testCancelAlways(_ suite: TestSuite) {
        let running: [LuskoCloudSetupPhase] = [.checkingPort, .creating, .awaitingBrowser, .waitingForSignIn, .testing]
        for phase in running {
            let s = screen(.session(phase), .dropbox)
            suite.expect(s.secondary == .cancel && s.showsSpinner && !s.formEditable,
                         "\(phase): spinner and Cancel, form locked")
        }
    }

    private static func testFieldCopy(_ suite: TestSuite) {
        for provider in LuskoCloudProviders.all {
            guard case .form(let fields) = provider.auth else { continue }
            for field in fields {
                let copy = LuskoCloudSetupCopy.field(field.key, kind: provider.kind)
                suite.expect(copy.label != field.key, "\(provider.kind.rawValue).\(field.key) has a label")
            }
        }
        suite.expect(LuskoCloudSetupCopy.issue(.fieldMissing("secret_access_key"), kind: .s3)
                        == "Secret access key is required.",
                     "missing field sentence")
        suite.expect(LuskoCloudSetupCopy.issue(.tooManyAccounts, kind: .dropbox)
                        == "Lusko can hold 32 cloud accounts. Remove one to add another.",
                     "cap sentence")
        suite.expect(LuskoCloudSetupCopy.field("vendor", kind: .webdav).choices
                        == ["nextcloud", "owncloud", "sharepoint", "fastmail", "other"],
                     "WebDAV server types")
    }

    // MARK: Config

    private static func testConfigUpdate(_ suite: TestSuite) {
        var config = LuskoCloudMountConfig()
        _ = try? config.add(F.dropbox)
        _ = try? config.add(F.drive)
        let renamed = config.update(id: "google-drive") { $0.mountName = "dropbox" }
        suite.expect(renamed && config.account(id: "google-drive")?.mountName == "dropbox 2",
                     "a taken name gets a number: got \(config.account(id: "google-drive")?.mountName ?? "nil")")
        config.update(id: "google-drive") { $0.cacheMaxGB = 0; $0.readOnly = true; $0.cacheMode = .stream }
        let low = config.account(id: "google-drive")
        suite.expect(low?.cacheMaxGB == 1 && low?.readOnly == true && low?.cacheMode == .stream,
                     "cache limit clamps up to 1; options stick")
        config.update(id: "google-drive") { $0.cacheMaxGB = 5000 }
        suite.expect(config.account(id: "google-drive")?.cacheMaxGB == 1024, "cache limit clamps down to 1024")
        let kept = config.account(id: "google-drive")
        suite.expect(kept?.label == "Google Drive" && kept?.type == .drive && kept?.createdAt == "2026-10-13T18:00:00Z",
                     "identity is untouched")
        config.update(id: "google-drive") { $0.mountName = "Drive" }
        config.update(id: "google-drive") { $0.mountName = "drive" }
        suite.expect(config.account(id: "google-drive")?.mountName == "drive",
                     "an account never collides with its own old name: got \(config.account(id: "google-drive")?.mountName ?? "nil")")
        config.update(id: "dropbox") { $0.mountName = "Dropbox" }
        suite.expect(config.account(id: "dropbox")?.mountName == "Dropbox", "an unchanged name stays")
        suite.expect(!config.update(id: "nope") { $0.readOnly = true }, "unknown id: false")
        var newer = LuskoCloudMountConfig()
        _ = try? newer.add(F.dropbox)
        newer.isNewerVersion = true
        suite.expect(!newer.update(id: "dropbox") { $0.readOnly = true }
                        && newer.account(id: "dropbox")?.readOnly == false,
                     "a newer-version section is never rewritten")
    }
}
