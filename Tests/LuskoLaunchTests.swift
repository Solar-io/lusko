// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-L1 pure core: `mixer://open` parser, rate gate, host router, module addresses, the Raycast row and the
// launcher-app upgrade cleanup. `./build.sh --test-suite=lusko-launch`. Every expectation is a hardcoded value, never derived
// from the constant it pins.

import Foundation

enum LuskoLaunchTests {
    static func run(_ suite: TestSuite) {
        suite.run("OpenLink.testWellFormedLinksParse") { testParses(suite) }
        suite.run("OpenLink.testQueryIsRefused") { testQuery(suite) }
        suite.run("OpenLink.testFragmentIsRefused") { testFragment(suite) }
        suite.run("OpenLink.testPortAndUserinfoAreRefused") { testPortUserinfo(suite) }
        suite.run("OpenLink.testWrongSegmentCountIsRefused") { testSegments(suite) }
        suite.run("OpenLink.testBadCharsetAndDotIDsAreRefused") { testCharset(suite) }
        suite.run("OpenLink.testEncodedPathIsRefused") { testEncoded(suite) }
        suite.run("OpenLink.testLengthLimits") { testLengths(suite) }
        suite.run("OpenLink.testOtherActionsAndKindsAreRefused") { testActions(suite) }
        suite.run("Gate.testSameModuleIsLimitedToOnePerSecond") { testGateModule(suite) }
        suite.run("Gate.testFiftyLinksInOneSecondOpenAtMostTen") { testGateBurst(suite) }
        suite.run("Gate.testWindowSlidesAndDropsDoNotCount") { testGateWindow(suite) }
        suite.run("Router.testHostsRouteToTheirHandler") { testRouter(suite) }
        suite.run("Address.testRoundTripAndValidation") { testAddress(suite) }
        suite.run("Address.testAllAddressableUsesLiveAvailability") { testAddressable(suite) }
        suite.run("Address.testModulesReplyHasNoURLs") { testReply(suite) }
        suite.run("Route.testUninstalledAppIsRefused") { testUninstalledApp(suite) }
        suite.run("Route.testUserOnlyItemIsNeverLaunched") { testUserOnlyRoute(suite) }
        suite.run("CommandBar.testEveryModuleHasAnOpenRow") { testCommandBarRows(suite) }
        suite.run("CommandBar.testHiddenModulesShowNoRow") { testCommandBarAvailability(suite) }
        suite.run("CommandBar.testRowTitlesFollowTheAppLanguage") { testCommandBarRowsAreLocalized(suite) }
        suite.run("CommandBar.testRowsRouteToTheRightAction") { testCommandBarRouting(suite) }
        suite.run("Toggles.testOnlyKeepAwakeAndMicMuteAreAllowed") { testToggles(suite) }
        suite.run("RaycastRow.testStatusToControls") { testRaycastRow(suite) }
        suite.run("LauncherCleanup.testOnlyMarkedLuskoBundlesAreTrashed") { testCleanupOwnership(suite) }
        suite.run("LauncherCleanup.testRunsOnceAndDropsRetiredDefaults") { testCleanupOnce(suite) }
    }

    // MARK: Launcher cleanup

    private static let release = "cloud.noet.lusko"
    private static let developer = "cloud.noet.lusko.dev"

    /// A stub bundle in `directory`; `plist` is its whole Info.plist (nil = no Info.plist at all).
    private static func makeBundle(_ name: String, in directory: URL, plist: [String: Any]?) throws {
        let contents = directory.appendingPathComponent(name).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        if let plist {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
    }

    private static func marker(owner: String, schema: Int = 1) -> [String: Any] {
        ["CFBundleName": "x", "MixerLauncher": ["schema": schema, "address": "web/web.solve", "owner": owner, "fingerprint": "f"]]
    }

    private static func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-launch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Moves to a scratch "trash" folder, so the test never touches the real Trash.
    private static func fakeTrash(into trash: URL) -> (URL) throws -> Void {
        { url in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
    }

    private static func testCleanupOwnership(_ suite: TestSuite) {
        let n = "LauncherCleanup.testOnlyMarkedLuskoBundlesAreTrashed"
        do {
            let root = try scratch()
            defer { try? FileManager.default.removeItem(at: root) }
            let folder = root.appendingPathComponent("Mixer Apps")
            try makeBundle("Solve (Lusko).app", in: folder, plist: marker(owner: release))
            try makeBundle("Bar (Lusko Dev).app", in: folder, plist: marker(owner: developer))
            try makeBundle("Foo.app", in: folder, plist: ["CFBundleName": "Foo"])
            try makeBundle("NoPlist.app", in: folder, plist: nil)
            try makeBundle("OtherOwner.app", in: folder, plist: marker(owner: "com.example.other"))
            try makeBundle("OldSchema (Lusko).app", in: folder, plist: marker(owner: release, schema: 2))
            try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))

            let trash = root.appendingPathComponent("trash")
            let result = LuskoLauncherCleanup.removeOwned(in: [folder], owners: [release, developer], trash: fakeTrash(into: trash))
            suite.expect(result.removed == ["Bar (Lusko Dev).app", "Solve (Lusko).app"] && result.failures.isEmpty,
                         "\(n): removed exactly the two marked bundles: \(result)")
            let left = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            suite.expect(left == ["Foo.app", "NoPlist.app", "OldSchema (Lusko).app", "OtherOwner.app", "notes.txt"],
                         "\(n): foreign Foo.app and every other unmarked item survive: \(left)")
            let trashed = ((try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? []).sorted()
            suite.expect(trashed == ["Bar (Lusko Dev).app", "Solve (Lusko).app"], "\(n): the two went to the trash: \(trashed)")
            suite.expect(LuskoLauncherCleanup.ownedBundles(in: root.appendingPathComponent("missing"), owners: [release]).isEmpty,
                         "\(n): a missing folder is not an error")
        } catch {
            suite.expect(false, "\(n): setup failed: \(error)")
        }
    }

    private static func testCleanupOnce(_ suite: TestSuite) {
        let n = "LauncherCleanup.testRunsOnceAndDropsRetiredDefaults"
        let domain = "com.vorssaint.tests.mixer-launch.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else { suite.expect(false, "\(n): no scratch suite"); return }
        defer { defaults.removePersistentDomain(forName: domain) }
        do {
            let home = try scratch()
            defer { try? FileManager.default.removeItem(at: home) }
            let apps = home.appendingPathComponent("Applications")
            let release = apps.appendingPathComponent("Mixer Apps")
            let dev = apps.appendingPathComponent("Mixer Dev Apps")
            let custom = home.appendingPathComponent("Custom")
            try makeBundle("A (Lusko).app", in: release, plist: marker(owner: Self.release))
            try makeBundle("B (Lusko Dev).app", in: dev, plist: marker(owner: developer))
            try makeBundle("C (Lusko).app", in: custom, plist: marker(owner: Self.release))
            try makeBundle("Foo.app", in: custom, plist: ["CFBundleName": "Foo"])
            defaults.set(true, forKey: "mixer.launchers.enabled")
            defaults.set(custom.path, forKey: "mixer.launchers.directory")
            defaults.set(["web"], forKey: "mixer.launchers.kinds")
            defaults.set(["a"], forKey: "mixer.launchers.included")
            defaults.set(["b"], forKey: "mixer.launchers.excluded")

            let trash = home.appendingPathComponent("trash")
            let first = LuskoLauncherCleanup.runOnce(defaults: defaults, home: home.path, owners: [Self.release, developer],
                                                     trash: fakeTrash(into: trash))
            suite.expect(first?.removed.sorted() == ["A (Lusko).app", "B (Lusko Dev).app", "C (Lusko).app"],
                         "\(n): both default folders and the configured folder are cleaned: \(String(describing: first))")
            suite.expect(FileManager.default.fileExists(atPath: custom.appendingPathComponent("Foo.app").path),
                         "\(n): foreign Foo.app next to a launcher survives")
            for key in ["enabled", "directory", "kinds", "included", "excluded"] {
                suite.expect(defaults.object(forKey: "mixer.launchers.\(key)") == nil, "\(n): mixer.launchers.\(key) removed")
            }
            suite.expect(LuskoLauncherCleanup.runOnce(defaults: defaults, home: home.path, owners: [Self.release, developer],
                                                      trash: fakeTrash(into: trash)) == nil, "\(n): second launch does nothing")

            // A failed trash must not set the flag or drop the defaults, so the next launch retries.
            let defaults2Domain = "com.vorssaint.tests.mixer-launch.\(UUID().uuidString)"
            guard let retry = UserDefaults(suiteName: defaults2Domain) else { suite.expect(false, "\(n): no suite 2"); return }
            defer { retry.removePersistentDomain(forName: defaults2Domain) }
            try makeBundle("D (Lusko).app", in: release, plist: marker(owner: Self.release))
            retry.set(true, forKey: "mixer.launchers.enabled")
            struct Boom: Error {}
            let failed = LuskoLauncherCleanup.runOnce(defaults: retry, home: home.path, owners: [Self.release, developer]) { _ in throw Boom() }
            suite.expect(failed?.failures.count == 1 && retry.bool(forKey: "mixer.launcherCleanup.done") == false
                         && retry.bool(forKey: "mixer.launchers.enabled"), "\(n): a failure keeps the flag unset and the defaults: \(String(describing: failed))")
        } catch {
            suite.expect(false, "\(n): setup failed: \(error)")
        }
    }

    /// AppleScript `open module` and the command bar rows reach `LuskoOpenRoute` without the link
    /// parser, so the route itself must refuse dictation before anything is launched.
    private static func testUserOnlyRoute(_ suite: TestSuite) {
        var launched: [String] = []
        let route = LuskoOpenRoute.resolve(addr("tool/dictation"),
                                           launchApp: { launched.append($0); return true },
                                           modules: { [module("tool/dictation")] })
        suite.expect(route == .unknown, "tool/dictation is refused by the route")
        suite.expect(launched.isEmpty, "the launcher is never called for dictation")
        let otp = LuskoOpenRoute.resolve(addr("tool/otp"), launchApp: { launched.append($0); return true },
                                         modules: { [module("tool/otp")] })
        suite.expect(otp == .unknown && launched.isEmpty, "tool/otp is refused by the route")
        let other = LuskoOpenRoute.resolve(addr("tool/measure"), launchApp: { _ in true }, modules: { [] })
        suite.expect(other == .app, "an ordinary tool still launches")
    }

    // MARK: Helpers

    private static func ok(_ text: String) -> LuskoModuleAddress? {
        if case .success(let a) = LuskoOpenLink.parse(text) { return a }
        return nil
    }

    private static func refusal(_ text: String) -> LuskoOpenLinkRejection? {
        if case .failure(let r) = LuskoOpenLink.parse(text) { return r }
        return nil
    }

    private static func addr(_ text: String) -> LuskoModuleAddress { LuskoModuleAddress(text: text)! }

    private static func module(_ text: String, _ title: String = "T", _ symbol: String = "globe") -> LuskoModule {
        LuskoModule(address: addr(text), title: title, symbolName: symbol)
    }

    // MARK: Parser

    private static func testParses(_ suite: TestSuite) {
        suite.expect(ok("mixer://open/web/web.solve")?.text == "web/web.solve", "web")
        suite.expect(ok("mixer://open/tool/scratchpad")?.text == "tool/scratchpad", "tool")
        suite.expect(ok("mixer://open/settings/webPortal")?.text == "settings/webPortal", "settings")
        suite.expect(ok("MIXER://Open/web/web.solve")?.text == "web/web.solve", "scheme and host are case-insensitive")
        suite.expect(ok("mixer://open/web/web.solve")?.url == "lusko://open/web/web.solve", "a legacy link is parsed and the address renders as lusko://")
        suite.expect(ok("lusko://open/web/web.solve")?.url == "lusko://open/web/web.solve", "url round trip")
        suite.expect(ok("LUSKO://Open/tool/scratchpad")?.text == "tool/scratchpad", "the lusko scheme is case-insensitive")
        suite.expect(refusal("lusko://open/web/web.solve?url=https://evil.example") == .query, "the same strictness on the new scheme")
        suite.expect(refusal("lusko://pair?token=x") == .unknownHost, "and on its hosts")
        suite.expect(refusal("lusk://open/web/web.solve") == .notLuskoLink, "a near miss is not accepted")
        suite.expect(LuskoURLRoute.classify(URL(string: "lusko://download?url=x")!) == .download
                     && LuskoURLRoute.classify(URL(string: "mixer://download?url=x")!) == .download
                     && LuskoURLRoute.classify(URL(string: "lusko://open/web/web.solve")!) == .open
                     && LuskoURLRoute.classify(URL(string: "mixer://open/web/web.solve")!) == .open
                     && LuskoURLRoute.classify(URL(string: "https://open/x")!) == .unknown, "both schemes route")
    }

    private static func testQuery(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open/web/web.solve?url=https://evil.example") == .query, "query refused")
        suite.expect(refusal("mixer://open/web/web.solve?") == .query, "empty query refused")
        suite.expect(refusal("mixer://open/web/web.solve?env=dev") == .query, "env parameter refused")
    }

    private static func testFragment(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open/web/web.solve#x") == .fragment, "fragment refused")
        suite.expect(refusal("mixer://open/web/web.solve#") == .fragment, "empty fragment refused")
    }

    private static func testPortUserinfo(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open:80/web/web.solve") == .port, "port refused")
        suite.expect(refusal("mixer://user@open/web/web.solve") == .userinfo, "userinfo refused")
        suite.expect(refusal("mixer://user:pw@open/web/web.solve") == .userinfo, "user and password refused")
    }

    private static func testSegments(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open/web/web.solve/extra") == .badPath, "three segments refused")
        suite.expect(refusal("mixer://open/web/web.solve/") == .badPath, "trailing slash refused")
        suite.expect(refusal("mixer://open/web") == .badPath, "one segment refused")
        suite.expect(refusal("mixer://open/") == .badPath, "no segments refused")
        suite.expect(refusal("mixer://open") == .badPath, "no path refused")
        suite.expect(refusal("mixer://open/web//web.solve") == .badPath, "empty middle segment refused")
    }

    private static func testCharset(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open/web/a@b") == .badID, "@ refused")
        suite.expect(refusal("mixer://open/web/a:b") == .badID, "colon refused")
        suite.expect(refusal("mixer://open/web/..") == .badID, "dot-dot id refused")
        suite.expect(refusal("mixer://open/web/.") == .badID, "dot id refused")
        suite.expect(refusal("mixer://open/web/../x") == .badPath, "traversal is three segments")
        suite.expect(ok("mixer://open/web/a\u{00E9}") == nil, "non-ascii refused (URLComponents encodes it first)")
        suite.expect(LuskoModuleAddress(kind: .web, id: "a\u{00E9}") == nil, "non-ascii id refused at the address")
    }

    private static func testEncoded(_ suite: TestSuite) {
        suite.expect(refusal("mixer://open/web/%2e%2e") == .encodedPath, "encoded dots refused, not decoded")
        suite.expect(refusal("mixer://open/web%2Fweb.solve") == .encodedPath, "encoded slash refused")
        suite.expect(refusal("mixer://open/web/web%2esolve") == .encodedPath, "any percent refused")
    }

    private static func testLengths(_ suite: TestSuite) {
        let id64 = String(repeating: "a", count: 64)
        let id65 = String(repeating: "a", count: 65)
        suite.expect(ok("mixer://open/web/\(id64)") != nil, "64-char id accepted")
        suite.expect(refusal("mixer://open/web/\(id65)") == .badID, "65-char id refused")
        let long = "mixer://open/web/" + String(repeating: "a", count: 257 - "mixer://open/web/".utf8.count)
        suite.expect(long.utf8.count == 257, "fixture is 257 bytes")
        suite.expect(refusal(long) == .tooLong, "257-byte link refused")
    }

    private static func testActions(_ suite: TestSuite) {
        suite.expect(refusal("mixer://pair?token=abc") == .unknownHost, "mixer://pair is not an open link")
        suite.expect(refusal("mixer://download?url=https%3A%2F%2Fa.example") == .unknownHost, "download is not open")
        suite.expect(refusal("mixer://open/launch/web.solve") == .unknownKind, "unknown kind")
        suite.expect(refusal("mixer://open/Web/web.solve") == .unknownKind, "kind is case-sensitive")
        suite.expect(refusal("https://open/web/web.solve") == .notLuskoLink, "other scheme")
        suite.expect(refusal("not a url") == .notLuskoLink, "garbage")
        // Dictation starts the microphone: no link may start it, under either scheme or any kind.
        suite.expect(refusal("lusko://open/tool/dictation") == .userOnly, "a link cannot start dictation")
        suite.expect(refusal("mixer://open/tool/dictation") == .userOnly, "the old scheme cannot either")
        suite.expect(ok("lusko://open/settings/dictation") != nil, "its settings page stays linkable")
        // One-time codes asks for Touch ID when its panel opens: a page that could open it could prompt at will.
        suite.expect(refusal("lusko://open/tool/otp") == .userOnly, "a link cannot open the one-time codes panel")
        suite.expect(refusal("lusko://open/web/otp") == .userOnly, "nor through another kind")
        suite.expect(ok("lusko://open/settings/otp")?.id == "otp", "its settings page stays linkable")
        // Meeting Notes records the call: opening it toggles a recording, so only the person may.
        suite.expect(refusal("lusko://open/tool/meetingNotes") == .userOnly, "a link cannot start a meeting recording")
        suite.expect(refusal("mixer://open/tool/meetingNotes") == .userOnly, "nor under the old scheme")
        suite.expect(refusal("lusko://open/web/meetingNotes") == .userOnly, "nor through another kind")
        suite.expect(refusal("lusko://open/app/meetingNotes") == .unknownKind, "there is no app kind to slip through")
        var launched: [String] = []
        let routed = LuskoOpenRoute.resolve(addr("tool/meetingNotes"), launchApp: { launched.append($0); return true }, modules: { [] })
        suite.expect(routed == .unknown && launched.isEmpty, "a scripted open cannot start it either")
        suite.expect(ok("lusko://open/settings/meetingNotes") != nil, "its settings page stays linkable")
    }

    // MARK: Gate

    private static let t0 = Date(timeIntervalSince1970: 1_000_000)

    private static func testGateModule(_ suite: TestSuite) {
        var gate = LuskoOpenGate()
        let solve = addr("web/web.solve")
        suite.expect(gate.evaluate(solve, at: t0) == .allow, "first open allowed")
        suite.expect(gate.evaluate(solve, at: t0.addingTimeInterval(0.5)) == .dropped(.moduleTooSoon), "0.5 s later dropped")
        suite.expect(gate.evaluate(addr("web/web.thunk"), at: t0.addingTimeInterval(0.5)) == .allow, "another module is independent")
        suite.expect(gate.evaluate(solve, at: t0.addingTimeInterval(1.0)) == .allow, "1 s later allowed")
    }

    private static func testGateBurst(_ suite: TestSuite) {
        var gate = LuskoOpenGate()
        var allowed = 0
        var dropped = 0
        for index in 0..<50 {
            let decision = gate.evaluate(addr("web/m\(index)"), at: t0.addingTimeInterval(Double(index) * 0.02))
            if decision == .allow { allowed += 1 } else { dropped += 1 }
        }
        suite.expect(allowed == 10, "exactly 10 of 50 distinct links in one second open, got \(allowed)")
        suite.expect(dropped == 40, "40 dropped, got \(dropped)")
        suite.expect(gate.evaluate(addr("web/late"), at: t0.addingTimeInterval(1)) == .dropped(.tooManyOverall),
                     "the 51st is dropped for the overall limit")
    }

    private static func testGateWindow(_ suite: TestSuite) {
        var gate = LuskoOpenGate()
        for index in 0..<10 { _ = gate.evaluate(addr("web/m\(index)"), at: t0.addingTimeInterval(Double(index))) }
        suite.expect(gate.evaluate(addr("web/x"), at: t0.addingTimeInterval(30)) == .dropped(.tooManyOverall), "full inside the minute")
        suite.expect(gate.evaluate(addr("web/x"), at: t0.addingTimeInterval(60.5)) == .allow, "the first opens have aged out")
        // A drop must not consume budget: hammer one module, then open a different one.
        var fresh = LuskoOpenGate()
        _ = fresh.evaluate(addr("web/a"), at: t0)
        for _ in 0..<100 { _ = fresh.evaluate(addr("web/a"), at: t0.addingTimeInterval(0.1)) }
        var allowed = 1
        for index in 0..<20 where fresh.evaluate(addr("web/n\(index)"), at: t0.addingTimeInterval(0.2)) == .allow { allowed += 1 }
        suite.expect(allowed == 10, "dropped repeats did not count toward the overall limit, got \(allowed)")
    }

    // MARK: Router

    private static func testRouter(_ suite: TestSuite) {
        suite.expect(LuskoURLRoute.classify(URL(string: "mixer://download?url=x")!) == .download, "download")
        suite.expect(LuskoURLRoute.classify(URL(string: "MIXER://Download?url=x")!) == .download, "download, any case")
        suite.expect(LuskoURLRoute.classify(URL(string: "mixer://open/web/web.solve")!) == .open, "open")
        suite.expect(LuskoURLRoute.classify(URL(string: "mixer://pair")!) == .unknown, "pair goes nowhere")
        suite.expect(LuskoURLRoute.classify(URL(string: "https://open/web/x")!) == .unknown, "other scheme")
    }

    // MARK: Addresses

    private static func testAddress(_ suite: TestSuite) {
        suite.expect(LuskoModuleAddress(kind: .web, id: "web.solve")?.text == "web/web.solve", "text")
        suite.expect(LuskoModuleAddress(text: "tool/scratchpad")?.kind == .tool, "parse text")
        suite.expect(LuskoModuleAddress(text: "web/a/b") == nil, "extra slash")
        suite.expect(LuskoModuleAddress(text: "nope/a") == nil, "unknown kind")
        suite.expect(LuskoModuleAddress(kind: .web, id: "") == nil, "empty id")
        suite.expect(LuskoModuleAddress(kind: .web, id: "a b") == nil, "space")
        suite.expect(LuskoModuleAddress(kind: .web, id: "...") == nil, "dots only")
    }

    private static func testAddressable(_ suite: TestSuite) {
        let tools = LuskoMenuBarTools.catalog(sections: [
            LuskoPanelSection(featureID: "float", panelSectionID: "float", title: "Float", summary: "", symbolName: "pin"),
            LuskoPanelSection(featureID: "flash", panelSectionID: "flash", title: "Flash", summary: "", symbolName: "bolt"),
        ])
        let pages = [
            LuskoModules.SettingsPage(pageID: "float", featureID: "float", title: "Float", symbolName: "pin"),
            LuskoModules.SettingsPage(pageID: "flash", featureID: "flash", title: "Flash", symbolName: "bolt"),
        ]
        let web = [
            LuskoModules.WebApp(id: "web.solve", title: "Solve", symbolName: "function"),
            LuskoModules.WebApp(id: "bad id", title: "Bad", symbolName: "x"),
            LuskoModules.WebApp(id: "web.solve", title: "Dup", symbolName: "x"),
        ]
        let modules = LuskoModules.allAddressable(webApps: web, tools: tools, settingsPages: pages,
                                                  isFeatureAvailable: { $0 == "float" || $0 == "scratchpad" })
        let texts = modules.map(\.address.text)
        suite.expect(texts == ["web/web.solve", "tool/scratchpad", "tool/float", "settings/float"],
                     "web (valid, deduped), then tools and pages of available features only: \(texts)")
        suite.expect(modules.first { $0.address.text == "settings/float" }?.title == "Float",
                     "the settings page keeps its own title")
        suite.expect(LuskoModules.module(for: addr("tool/flash"), in: modules) == nil, "unavailable feature is not openable")
    }

    /// `mixer://open/tool/<an app that is not installed>`: the route is `.unknown` and the app's action
    /// never runs. The gate is `LuskoAppLaunch.open` -> `isAvailable`; take that check out and the first
    /// expectation sees the action run.
    private static func testUninstalledApp(_ suite: TestSuite) {
        let id = "capturePlus"
        defer { LuskoAppLaunch.unregister(id) }
        var installed = false
        var opened = 0
        LuskoAppLaunch.register(id, .init(isAvailable: { installed }, perform: { opened += 1 }))
        let address = addr("tool/\(id)")
        let route = LuskoOpenRoute.resolve(address, launchApp: LuskoAppLaunch.open, modules: { [] })
        suite.expect(route == .unknown && opened == 0,
                     "an uninstalled app's link resolves to unknown and performs nothing (route \(route), ran \(opened))")
        installed = true
        let live = LuskoOpenRoute.resolve(address, launchApp: LuskoAppLaunch.open, modules: { [] })
        suite.expect(live == .app && opened == 1, "the same link opens once the app is installed (route \(live), ran \(opened))")
        suite.expect(LuskoOpenRoute.resolve(addr("tool/noSuchApp"), launchApp: LuskoAppLaunch.open, modules: { [] }) == .unknown,
                     "an id nothing registered is unknown too")
    }

    private static func testReply(_ suite: TestSuite) {
        let text = LuskoModulesReply.list([module("web/web.solve", "Solve", "function")])
        suite.expect(text == "[{\"address\":\"web/web.solve\",\"id\":\"web.solve\",\"kind\":\"web\",\"symbol\":\"function\",\"title\":\"Solve\"}]",
                     "reply: \(text)")
        suite.expect(!text.contains("http"), "no URLs in the reply")
        suite.expect(LuskoModulesReply.list([]) == "[]", "empty list")
    }

    // MARK: Command Bar open rows

    private static let expectedBarRows = [
        "action.module.clipboardOrganizer", "action.module.writer", "action.module.folderRules",
        "action.module.flash", "action.module.renamer", "action.module.diskUsage", "action.module.downloader", "action.module.player",
        "action.module.editFile", "action.module.mediaTools", "action.module.capturePlus", "action.module.measure",
        "action.module.systemMonitor", "action.module.appUpdates", "action.module.homebrew",
        "action.module.uninstaller", "action.module.cleaner", "action.module.jotCalc",
        "action.module.cloudMount", "action.module.cameraMic", "action.module.processes",
    ]

    private static func barRows(apps: Set<String>? = nil, tools: Set<String>? = nil,
                                overlays: Set<String> = ["measure", "capturePlus"],
                                language: AppLanguage = .enUS) -> [LuskoModuleCommandBar.Row] {
        LuskoModuleCommandBar.rows(
            language: language,
            canOpenApp: { apps?.contains($0) ?? true },
            opening: { overlays.contains($0) ? .overlay : .window },
            isToolAvailable: { tools?.contains($0) ?? true })
    }

    private static func testCommandBarRows(_ suite: TestSuite) {
        let rows = barRows()
        suite.expect(rows.map(\.id) == expectedBarRows, "every module has one open row, in order (got \(rows.map(\.id)))")
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        suite.expect(byID["action.module.measure"]?.title == "Start Measure", "Measure starts, it does not just open")
        suite.expect(byID["action.module.capturePlus"]?.title == "Start Capture+", "Capture+ starts a capture")
        suite.expect(byID["action.module.player"]?.title == "Open Player", "a window app opens")
        suite.expect(byID["action.module.cloudMount"]?.title == "Open Cloud Mount", "Cloud Mount has a row")
        suite.expect(byID["action.module.cameraMic"]?.title == "Open Camera & Mic", "Camera & Mic has a row")
        suite.expect(byID["action.module.processes"]?.title == "Open Processes", "Processes has a row")
        for covered in ["float", "clipboardHistory", "scratchpad"] {
            suite.expect(byID["action.module.\(covered)"] == nil, "\(covered) keeps its existing start row, no duplicate")
        }
    }

    /// The verbs follow the app language through the bar's own string table; the module names stay as the
    /// sidebar has them. Expected titles are written out per language.
    private static func testCommandBarRowsAreLocalized(_ suite: TestSuite) {
        let expected: [(AppLanguage, open: String, start: String, tool: String)] = [
            (.enUS, "Open Player", "Start Measure", "Open Cloud Mount"),
            (.ptBR, "Abrir Player", "Iniciar Measure", "Abrir Cloud Mount"),
            (.ru, "Открыть Player", "Запустить Measure", "Открыть Cloud Mount"),
            (.es, "Abrir Player", "Iniciar Measure", "Abrir Cloud Mount"),
            (.de, "Player öffnen", "Measure starten", "Cloud Mount öffnen"),
            (.fr, "Ouvrir Player", "Lancer Measure", "Ouvrir Cloud Mount"),
            (.it, "Apri Player", "Avvia Measure", "Apri Cloud Mount"),
            (.ja, "Playerを開く", "Measureを開始", "Cloud Mountを開く"),
            (.ko, "Player 열기", "Measure 시작", "Cloud Mount 열기"),
            (.zhHans, "打开“Player”", "启动“Measure”", "打开“Cloud Mount”"),
            (.zhTW, "打開Player", "啟動Measure", "打開Cloud Mount"),
            (.zhHK, "打開Player", "啟動Measure", "打開Cloud Mount"),
            (.uk, "Відкрити Player", "Запустити Measure", "Відкрити Cloud Mount"),
        ]
        suite.expect(Set(expected.map(\.0)) == Set(AppLanguage.allCases),
                     "every shipped language has expected titles (\(expected.count) of \(AppLanguage.allCases.count))")
        for (language, open, start, tool) in expected {
            let byID = Dictionary(uniqueKeysWithValues: barRows(language: language).map { ($0.id, $0) })
            suite.expect(byID["action.module.player"]?.title == open,
                         "\(language): a window app's row reads \(open) (got \(byID["action.module.player"]?.title ?? "nil"))")
            suite.expect(byID["action.module.measure"]?.title == start,
                         "\(language): an overlay's row reads \(start) (got \(byID["action.module.measure"]?.title ?? "nil"))")
            suite.expect(byID["action.module.cloudMount"]?.title == tool,
                         "\(language): a tool's row reads \(tool) (got \(byID["action.module.cloudMount"]?.title ?? "nil"))")
            suite.expect(byID["action.module.player"]?.keywords.contains("open") == true
                         && byID["action.module.measure"]?.keywords.contains("start") == true,
                         "\(language): English verbs stay searchable")
        }
    }

    private static func testCommandBarAvailability(_ suite: TestSuite) {
        let rows = barRows(apps: ["measure", "flash"], tools: ["processes"])
        suite.expect(rows.map(\.id) == ["action.module.flash", "action.module.measure", "action.module.processes"],
                     "only available modules get a row (got \(rows.map(\.id)))")
        suite.expect(barRows(apps: [], tools: []).isEmpty, "nothing available, no rows")
    }

    private static func testCommandBarRouting(_ suite: TestSuite) {
        let rows = barRows()
        var openedApps: [String] = []
        var openedTools: [String] = []
        for row in rows {
            _ = LuskoModuleCommandBar.perform(row.route, openApp: { openedApps.append($0); return true },
                                              openTool: { openedTools.append($0) })
        }
        suite.expect(openedTools == ["cloudMount", "cameraMic", "processes"], "tool rows open their tool (got \(openedTools))")
        suite.expect(openedApps == ["clipboardOrganizer", "writer", "folderRules", "flash", "renamer", "diskUsage", "downloader", "player",
                                    "editFile", "mediaTools", "capturePlus", "measure", "systemMonitor", "appUpdates",
                                    "homebrew", "uninstaller", "cleaner", "jotCalc"],
                     "app rows open their own item (got \(openedApps))")
        // Through the real registry: a row's route runs the registered action once, and an unavailable item is refused.
        let id = "measure"
        defer { LuskoAppLaunch.unregister(id) }
        var ran = 0
        var installed = true
        LuskoAppLaunch.register(id, .init(opening: .overlay, isAvailable: { installed }, perform: { ran += 1 }))
        let started = LuskoModuleCommandBar.perform(.app(id), openApp: LuskoAppLaunch.open, openTool: { _ in })
        suite.expect(started && ran == 1, "the Measure row runs the registered Measure action (ran \(ran))")
        installed = false
        let refused = LuskoModuleCommandBar.perform(.app(id), openApp: LuskoAppLaunch.open, openTool: { _ in })
        suite.expect(!refused && ran == 1, "an unavailable module's route does nothing (ran \(ran))")
    }

    private static func testToggles(_ suite: TestSuite) {
        suite.expect(LuskoToggleFeature(name: "keepAwake") == .keepAwake, "keepAwake")
        suite.expect(LuskoToggleFeature(name: " micMute ") == .micMute, "micMute, trimmed")
        for bad in ["", "brightness", "KEEPAWAKE", "keepAwake;rm", "web/web.solve", "cleaner"] {
            suite.expect(LuskoToggleFeature(name: bad) == nil, "refused: \(bad)")
        }
        suite.expect(LuskoToggleFeature.allCases.count == 2, "the allowlist is exactly two")
        suite.expect(LuskoToggleFeature.keepAwake.reply(requestedOn: true) == "on", "keep awake on")
        suite.expect(LuskoToggleFeature.keepAwake.reply(requestedOn: false) == "off", "keep awake off")
        suite.expect(LuskoToggleFeature.micMute.reply(requestedOn: true) == "muted", "mic muted")
        suite.expect(LuskoToggleFeature.micMute.reply(requestedOn: false) == "unmuted", "mic unmuted")
        suite.expect(LuskoToggleFeature.micMute.appFeatureID == "micMute", "installed-check id")
    }

    private static func testRaycastRow(_ suite: TestSuite) {
        let n = "RaycastRow.testStatusToControls"
        let notInstalled = LuskoRaycastRowModel(.notInstalled)
        suite.expect(notInstalled.installTitle == "Install Raycast extension" && notInstalled.installEnabled
                     && !notInstalled.showsRemove && notInstalled.severity == .normal, "\(n): notInstalled")
        let installed = LuskoRaycastRowModel(.installed(path: "/p"))
        suite.expect(installed.installTitle == "Reinstall" && installed.installEnabled
                     && installed.showsRemove && installed.severity == .normal, "\(n): installed")
        let installing = LuskoRaycastRowModel(.installing("x"))
        suite.expect(installing.installTitle == "Install Raycast extension" && !installing.installEnabled
                     && !installing.showsRemove, "\(n): installing")
        let failed = LuskoRaycastRowModel(.failed("no"))
        suite.expect(failed.installEnabled && !failed.showsRemove && failed.severity == .error, "\(n): failed")
        let noRay = LuskoRaycastRowModel(.raycastNotFound)
        suite.expect(!noRay.installEnabled && noRay.severity == .warning, "\(n): raycastNotFound")
        let noNode = LuskoRaycastRowModel(.nodeNotFound)
        suite.expect(!noNode.installEnabled && noNode.severity == .warning && !noNode.showsRemove, "\(n): nodeNotFound")
    }
}
