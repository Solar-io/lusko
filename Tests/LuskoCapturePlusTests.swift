// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G0: registration and the config model
// (docs/lusko/WPG-SHOTTR.md §9, M22, M23).
//
// Run with `./build.sh --test-suite=lusko-capture-plus`. Every expectation is a
// hardcoded value, never derived from the constant it pins.

import Foundation

enum LuskoCapturePlusTests {
    static func run(_ suite: TestSuite) {
        suite.run("RegistrationTests.testCapturePlusIsRegisteredAndStable") { testRegistered(suite) }
        suite.run("RegistrationTests.testBindingArmPresent") { testBindingArm(suite) }
        suite.run("RegistrationTests.testShipsUninstalledAndClaimsOnlyASettingsPage") { testDescriptorShape(suite) }
        suite.run("RegistrationTests.testInstallingCapturePlusSwitchesTheScreenshotToolOn") { testScreenshotDependency(suite) }
        suite.run("StartTests.testStartWithoutScreenshotOffersItAndNeverGoesQuiet") { testStart(suite) }
        suite.run("StartTests.testPermissionGuideSaysOnlyWhatHappened") { testPermissionGuide(suite) }
        suite.run("ConfigTests.testDefaultsWhenAbsent") { testDefaultsWhenAbsent(suite) }
        suite.run("ConfigTests.testRoundTripKeepsDestinationsUnknownKindsAndExtras") { testRoundTrip(suite) }
        suite.run("ConfigTests.testWrongTypesDegradeAndAreReported") { testWrongTypes(suite) }
        suite.run("ConfigTests.testEncodedConfigHasNoSecretShapedKey") { testNoSecretKey(suite) }
        suite.run("ConfigTests.testValidateRejectsMissingFolderRelativePathDuplicateAndDanglingDefault") {
            testValidate(suite)
        }
        suite.run("ConfigTests.testEffectiveDefault") { testEffectiveDefault(suite) }
        suite.run("ConfigTests.testStoresIntoDocumentWithoutTouchingOtherKeys") { testStoreIntoDocument(suite) }
        LuskoCapturePlusSendTests.run(suite)
        LuskoCapturePlusMegaTests.run(suite)
        LuskoMegaAccountTests.run(suite)   // WP-H M1
        LuskoMegaWebDavTests.run(suite)    // WP-H M2
        LuskoCapturePlusColorTests.run(suite)
        LuskoCapturePlusRulerTests.run(suite)
        LuskoCapturePlusAutomationTests.run(suite)
        LuskoCapturePlusOutputTests.run(suite)
        LuskoCapturePlusCaptureTests.run(suite)
        LuskoCapturePlusScrollTests.run(suite)
        LuskoCapturePlusAnnotationTests.run(suite)
        LuskoCapturePlusExtrasTests.run(suite)
        LuskoCaptureEditorPolishTests.run(suite)  // shape fill, Shift-Return in text, hover tips
        LuskoCaptureFocusTests.run(suite)
        LuskoCaptureTimerTests.run(suite)  // hint-bar chips are buttons, timed capture state machine
        LuskoCaptureModesTests.run(suite)  // the palette shows all four modes; Add installs a dimmed one
        LuskoCaptureEditorLayoutTests.run(suite)  // the editor window: tools across the title bar, backdrop panel
    }

    // MARK: Registration (M23)

    private static func testRegistered(_ suite: TestSuite) {
        let name = "RegistrationTests.testCapturePlusIsRegisteredAndStable"
        suite.expect(LuskoRegistry.claimedIDs.contains("capturePlus"),
                     "\(name): the registry claims capturePlus: got \(LuskoRegistry.claimedIDs.sorted())")
        guard let feature = AppFeature(rawValue: "capturePlus") else {
            suite.expect(false, "\(name): AppFeature has a capturePlus case (U1): it does not")
            return
        }
        suite.expect(feature.rawValue == "capturePlus", "\(name): raw value is persisted identity: got \(feature.rawValue)")
        suite.expect(feature.availabilityKey == "featureAvailable.capturePlus",
                     "\(name): install flag spelled upstream's way: got \(feature.availabilityKey)")
        suite.expect(feature.group == .tools, "\(name): hub section is Tools: got \(feature.group)")
        suite.expect(feature.symbolName == "camera.viewfinder",
                     "\(name): symbol resolves through the registry: got \(feature.symbolName)")
        suite.expect(feature.enabledKeys.isEmpty, "\(name): no enable key in G0/G1: got \(feature.enabledKeys)")
        suite.expect(feature.permissions.isEmpty, "\(name): no permission of its own: got \(feature.permissions)")
    }

    private static func testBindingArm(_ suite: TestSuite) {
        let name = "RegistrationTests.testBindingArmPresent"
        suite.expect(LuskoRegistry.bindings[.capturePlus] != nil,
                     "\(name): capturePlus has a FeatureRuntime binding (uninstall must reach sync())")
    }

    private static func testScreenshotDependency(_ suite: TestSuite) {
        let name = "RegistrationTests.testInstallingCapturePlusSwitchesTheScreenshotToolOn"
        suite.expect(LuskoRegistry.needsScreenshotTool(capturePlusInstalled: true, screenshotInstalled: false),
                     "\(name): Capture+ installed, tool off: the tool is installed")
        suite.expect(!LuskoRegistry.needsScreenshotTool(capturePlusInstalled: false, screenshotInstalled: false),
                     "\(name): Capture+ not installed: the tool is left alone")
        suite.expect(!LuskoRegistry.needsScreenshotTool(capturePlusInstalled: true, screenshotInstalled: true),
                     "\(name): already installed: nothing to do")
    }

    /// Bug 5719frrhhaja: Start on a clean Essentials install (no Screenshot tool) did nothing at all.
    private static func testStart(_ suite: TestSuite) {
        let name = "StartTests.testStartWithoutScreenshotOffersItAndNeverGoesQuiet"
        suite.expect(LuskoCaptureStart.plan(screenshotInstalled: false) == .offerScreenshot,
                     "\(name): no Screenshot tool: Start offers to add it, it does not go quiet")
        suite.expect(LuskoCaptureStart.plan(screenshotInstalled: true) == .capture,
                     "\(name): Screenshot installed: Start captures")
        suite.expect(LuskoCaptureStart.addButton == "Add Screenshot",
                     "\(name): the offer is worded Add Screenshot")
        suite.expect(LuskoAppLaunch.openingSentence(.overlay)
                        == "Starts on screen, with no window of its own. Press Start, or double-click it in the sidebar.",
                     "\(name): an overlay app does not promise a window")
        suite.expect(!LuskoAppLaunch.openingSentence(.overlay).contains("own window.")
                        && LuskoAppLaunch.openingSentence(.window).hasPrefix("Opens in its own window"),
                     "\(name): only a window app promises one")
    }

    /// macOS 27.3 moved Accessibility to "System & App Protection Override": the card said to switch Lusko
    /// on in a list that was empty, and lay over the sheet's button.
    private static func testOverrideGuide(_ suite: TestSuite) {
        let name = "StartTests.testPermissionGuideOverride"
        typealias G = PermissionGuideSupport
        func uses(_ major: Int, _ minor: Int) -> Bool {
            G.usesProtectionOverride(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
        }
        suite.expect(!uses(26, 4) && !uses(27, 2) && uses(27, 3) && uses(28, 0),
                     "\(name): the override steps start at macOS 27.3")

        let english = FeatureStrings.permissionGuide(.enUS)
        suite.expect(english.overrideAdd.contains("System & App Protection Override") && english.overrideAdd.contains("+")
                        && english.overrideButton.contains("Override System Protections")
                        && english.overrideConfirm.contains("all five")
                        && english.overrideWarning.contains("red warning screen")
                        && english.overrideSignIn.contains("password"),
                     "\(name): the page, the steps and Apple's red screen are all named")
        suite.expect(english.overrideRecover == "Pressed “Choose Apps” by mistake? Select Lusko in the list, press −, enter your password, then start again at step 1.",
                     "\(name): the way out of Choose Apps is on the card")
        for language in AppLanguage.allCases {
            let guide = FeatureStrings.permissionGuide(language)
            let texts = [guide.overrideAdd, guide.overridePick, guide.overrideButton, guide.overrideWarning,
                         guide.overrideConfirm, guide.overrideSignIn, guide.overrideRecover]
            suite.expect(texts.allSatisfy { !$0.isEmpty && !$0.contains("Vorssaint") },
                         "\(name): \(language) has every step, under our name")
        }

        suite.expect(english.fdaList.contains("Full Disk Access") && english.fdaAdd.contains("+")
                        && english.fdaBypass.contains("Bypass System Protections") && english.fdaBypass.contains("Choose Folders")
                        && english.fdaConfirm.contains("Turn On Full Disk Access") && english.fdaSignIn.contains("password"),
                     "\(name): Full Disk Access names the row, both buttons of the sheet and the password")
        for language in AppLanguage.allCases {
            let guide = FeatureStrings.permissionGuide(language)
            let texts = [guide.fdaList, guide.fdaAdd, guide.fdaBypass, guide.fdaConfirm, guide.fdaSignIn, guide.fdaRecover]
            suite.expect(texts.allSatisfy { !$0.isEmpty && !$0.contains("Vorssaint") },
                         "\(name): \(language) has every Full Disk Access step, under our name")
        }

        // The same title heads cards with three and with five steps, so it counts nothing.
        suite.expect(english.title == "Allow access" && FeatureStrings.permissionGuide(.fr).title == "Autoriser l’accès"
                        && FeatureStrings.permissionGuide(.de).title == "Zugriff erlauben",
                     "\(name): the card's title promises no number of steps")

        // Measured on a 27.3 VM with a 1024x768 screen, converted to AppKit's bottom-left origin.
        let visible = CGRect(x: 0, y: 70, width: 1024, height: 668)
        let settings = CGRect(x: 143, y: 87, width: 738, height: 624)
        let buttons = [CGRect(x: 396, y: 500, width: 20, height: 20),   // +
                       CGRect(x: 262, y: 248, width: 200, height: 28),  // Override System Protections
                       CGRect(x: 262, y: 90, width: 268, height: 28),   // Allow
                       CGRect(x: 680, y: 90, width: 70, height: 500)]   // the OKs and Cancel
        let size = CGSize(width: G.overrideCardWidth, height: 440)
        let card = CGRect(origin: G.overrideCardOrigin(card: size, visible: visible, settings: settings), size: size)
        suite.expect(visible.contains(card) && !buttons.contains { $0.intersects(card) },
                     "\(name): on a small screen the card covers none of the buttons (\(card))")
        let leftish = settings.offsetBy(dx: 100, dy: 0)
        let other = CGRect(origin: G.overrideCardOrigin(card: size, visible: visible, settings: leftish), size: size)
        suite.expect(visible.contains(other) && other.maxX <= leftish.midX - G.sheetHalfWidth,
                     "\(name): a window pushed right sends the card to the left edge (\(other))")
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let middle = CGRect(x: 800, y: 300, width: 738, height: 624)
        let beside = G.overrideCardOrigin(card: size, visible: wide, settings: middle)
        suite.expect(!CGRect(origin: beside, size: size).intersects(middle),
                     "\(name): with room, the card sits off the window")
    }

    /// Bug ewh243dcahbn: the helper claimed Settings had opened over the macOS prompt, and after Deny
    /// waited for ever with stale-entry advice.
    private static func testPermissionGuide(_ suite: TestSuite) {
        let name = "StartTests.testPermissionGuideSaysOnlyWhatHappened"
        typealias G = PermissionGuideSupport
        testOverrideGuide(suite)
        suite.expect(G.phase(granted: false, settingsRunning: false) == .awaitingAnswer,
                     "\(name): Settings not running: the steps (which say it opened) are not shown")
        suite.expect(G.phase(granted: false, settingsRunning: true) == .inSettings,
                     "\(name): Settings running: the steps are true")
        suite.expect(G.phase(granted: true, settingsRunning: false) == .granted,
                     "\(name): granted wins")
        suite.expect(!G.showsStaleHint(phase: .awaitingAnswer, secondsInSettings: 100),
                     "\(name): no stale-entry advice for someone who never opened Settings")
        suite.expect(!G.showsStaleHint(phase: .inSettings, secondsInSettings: 5)
                        && G.showsStaleHint(phase: .inSettings, secondsInSettings: 12),
                     "\(name): stale advice after 12 s in Settings")
        suite.expect(!G.shouldGiveUp(phase: .awaitingAnswer, secondsAwaiting: 29)
                        && G.shouldGiveUp(phase: .awaitingAnswer, secondsAwaiting: 30)
                        && !G.shouldGiveUp(phase: .inSettings, secondsAwaiting: 300),
                     "\(name): a refusal (30 s, Settings never opened) ends the card")
        // A 1024x768 screen: the Settings window fills the middle and leaves no room for the card on either side.
        let card = CGSize(width: 320, height: 200), small = CGRect(x: 0, y: 70, width: 1_024, height: 673)
        let window = CGRect(x: 155, y: 90, width: 715, height: 625)
        suite.expect(G.cardOrigin(card: card, visible: small, settings: nil) == CGPoint(x: 684, y: 523),
                     "\(name): top right while Settings is not on screen")
        suite.expect(G.cardOrigin(card: card, visible: small, settings: window) == CGPoint(x: 20, y: 150),
                     "\(name): on a small screen the card sits over the sidebar, not the switches")
        let wide = CGRect(x: 0, y: 0, width: 1_920, height: 1_050)
        suite.expect(G.cardOrigin(card: card, visible: wide, settings: CGRect(x: 600, y: 200, width: 715, height: 625))
                        == CGPoint(x: 1_580, y: 830), "\(name): a window clear of the corner leaves the card there")
        suite.expect(G.cardOrigin(card: card, visible: wide, settings: CGRect(x: 1_100, y: 400, width: 715, height: 625))
                        == CGPoint(x: 768, y: 830), "\(name): a window under the corner sends the card beside it")
    }

    private static func testDescriptorShape(_ suite: TestSuite) {
        let name = "RegistrationTests.testShipsUninstalledAndClaimsOnlyASettingsPage"
        let d = LuskoCapturePlusFeature.descriptor
        suite.expect(d.availableByDefault == false, "\(name): ships uninstalled (owner rule): got \(d.availableByDefault)")
        suite.expect(d.settingsPageID == "capturePlus", "\(name): page id equals feature id: got \(String(describing: d.settingsPageID))")
        suite.expect(d.panelSectionID == nil, "\(name): no panel section in G0/G1: got \(String(describing: d.panelSectionID))")
        suite.expect(d.isInstanced == false, "\(name): not instanced")
        suite.expect(!LuskoRegistry.firstRunInstalled.contains(.capturePlus),
                     "\(name): a clean install does not install it: got \(LuskoRegistry.firstRunInstalled)")
    }

    // MARK: Config (M22)

    private static func testDefaultsWhenAbsent(_ suite: TestSuite) {
        let name = "ConfigTests.testDefaultsWhenAbsent"
        let config = LuskoCapturePlusConfig(json: nil)
        suite.expect(config.destinations.isEmpty, "\(name): no destinations")
        suite.expect(config.defaultDestination == nil, "\(name): no default")
        suite.expect(config.hideUpstreamShare == true, "\(name): hiding the cloud share defaults ON (owner decision)")
        suite.expect(config.shareGate == nil, "\(name): nothing remembered")
        suite.expect(config.problems(resolves: { _ in true }).isEmpty, "\(name): an empty config has no problems")
    }

    private static let sampleJSON: LuskoJSONValue = .object([
        "destinations": .array([
            .object(["id": .string("local-1"), "kind": .string("local"),
                     "label": .string("Shots"), "path": .string("/Users/x/Shots"),
                     "bookmark": .string(Data([1, 2, 3, 250]).base64EncodedString()),
                     "note": .string("kept")]),
            .object(["id": .string("future-1"), "kind": .string("onedrive"),
                     "remoteFolder": .string("/Mixer/Screenshots")]),
        ]),
        "defaultDestination": .string("local-1"),
        "hideUpstreamShare": .bool(false),
        "shareGate": .object(["screenshot": .bool(true), "recorder": .bool(false)]),
        "format": .string("png"),
    ])

    private static func testRoundTrip(_ suite: TestSuite) {
        let name = "ConfigTests.testRoundTripKeepsDestinationsUnknownKindsAndExtras"
        let config = LuskoCapturePlusConfig(json: sampleJSON)
        suite.expect(config.destinations.count == 1, "\(name): one known destination: got \(config.destinations.count)")
        suite.expect(config.unknownDestinations.count == 1, "\(name): the unknown-kind entry is kept, not dropped")
        suite.expect(config.defaultDestination == "local-1", "\(name): default id")
        suite.expect(config.hideUpstreamShare == false, "\(name): an explicit false is honoured")
        suite.expect(config.shareGate == LuskoShareGateMemory(screenshot: true, recorder: false),
                     "\(name): remembered share values: got \(String(describing: config.shareGate))")
        if case .local(let local)? = config.destinations.first {
            suite.expect(local.path == "/Users/x/Shots" && local.label == "Shots", "\(name): path and label")
            suite.expect(local.bookmark == Data([1, 2, 3, 250]), "\(name): bookmark bytes survive base64: got \(String(describing: local.bookmark))")
            suite.expect(local.extras["note"]?.stringValue == "kept", "\(name): unknown destination key survives")
        } else {
            suite.expect(false, "\(name): first destination is local")
        }
        let again = LuskoCapturePlusConfig(json: config.json)
        suite.expect(again == config, "\(name): decode(encode(x)) == x")
        suite.expect(config.json.objectValue?["format"]?.stringValue == "png", "\(name): unknown top-level key survives")
        let kinds = config.json.objectValue?["destinations"]?.arrayValue?.compactMap { $0.objectValue?["kind"]?.stringValue }
        suite.expect(kinds == ["local", "onedrive"], "\(name): encoded kinds in order: got \(String(describing: kinds))")
    }

    private static func testWrongTypes(_ suite: TestSuite) {
        let name = "ConfigTests.testWrongTypesDegradeAndAreReported"
        let config = LuskoCapturePlusConfig(json: .object([
            "destinations": .string("nope"),
            "hideUpstreamShare": .string("yes"),
            "defaultDestination": .int(3),
            "shareGate": .object(["screenshot": .string("x")]),
        ]))
        suite.expect(config.destinations.isEmpty, "\(name): bad destinations degrade to none")
        suite.expect(config.hideUpstreamShare == true, "\(name): bad hideUpstreamShare degrades to the default (on)")
        suite.expect(config.defaultDestination == nil, "\(name): bad default degrades to nil")
        suite.expect(config.shareGate == nil, "\(name): half a gate memory is no memory")
        let fields = Set(config.problems(resolves: { _ in true }).map(\.scope))
        suite.expect(fields == ["capturePlus.destinations", "capturePlus.hideUpstreamShare",
                                "capturePlus.defaultDestination", "capturePlus.shareGate"],
                     "\(name): each wrong field is reported: got \(fields.sorted())")
        // A destination object missing its path is unreadable, not silently a
        // destination with an empty path.
        let broken = LuskoCapturePlusConfig(json: .object([
            "destinations": .array([.object(["id": .string("a"), "kind": .string("local")])]),
        ]))
        suite.expect(broken.destinations.isEmpty, "\(name): a local destination without a path is dropped, not defaulted")
    }

    private static func testNoSecretKey(_ suite: TestSuite) {
        let name = "ConfigTests.testEncodedConfigHasNoSecretShapedKey"
        var config = LuskoCapturePlusConfig(json: sampleJSON)
        config.destinations.append(.local(LuskoLocalDestination(
            id: "local-2", label: "Two", path: "/tmp/two", bookmark: Data([9]))))
        var keys: [String] = []
        func walk(_ value: LuskoJSONValue) {
            switch value {
            case .object(let object):
                for (key, inner) in object { keys.append(key); walk(inner) }
            case .array(let items): items.forEach(walk)
            default: break
            }
        }
        walk(config.json)
        suite.expect(keys.count >= 10, "\(name): the walk saw the keys (vacuity guard): got \(keys.count)")
        let bad = keys.filter { key in
            let lower = key.lowercased()
            return ["pass", "secret", "session", "token", "code"].contains { lower.contains($0) }
        }
        suite.expect(bad.isEmpty, "\(name): no secret-shaped key in the encoded config: got \(bad)")
    }

    private static func testValidate(_ suite: TestSuite) {
        let name = "ConfigTests.testValidateRejectsMissingFolderRelativePathDuplicateAndDanglingDefault"
        let config = LuskoCapturePlusConfig(json: .object([
            "destinations": .array([
                .object(["id": .string("a"), "kind": .string("local"), "label": .string("Gone"), "path": .string("/nope/gone")]),
                .object(["id": .string("b"), "kind": .string("local"), "label": .string("Rel"), "path": .string("Pictures/x")]),
                .object(["id": .string("a"), "kind": .string("local"), "label": .string("Dup"), "path": .string("/ok")]),
                .object(["id": .string("m"), "kind": .string("onedrive")]),
            ]),
            "defaultDestination": .string("zzz"),
        ]))
        let problems = config.problems(resolves: { $0.path == "/ok" })
        func has(_ severity: LuskoConfigProblem.Severity, _ scope: String, _ needle: String) -> Bool {
            problems.contains { $0.severity == severity && $0.scope == scope && $0.detail.contains(needle) }
        }
        suite.expect(has(.warning, "capturePlus.destinations[a]", "not a folder any more"),
                     "\(name): a destination whose folder cannot be found is reported")
        suite.expect(has(.error, "capturePlus.destinations[b]", "not absolute"),
                     "\(name): a relative path is an error")
        suite.expect(has(.error, "capturePlus.destinations", "share the id \"a\""),
                     "\(name): a duplicate id is an error")
        suite.expect(has(.warning, "capturePlus.destinations", "\"onedrive\""),
                     "\(name): an unsupported kind is reported, not hidden")
        suite.expect(has(.warning, "capturePlus.defaultDestination", "\"zzz\""),
                     "\(name): a dangling default is reported")
        suite.expect(problems.count == 5, "\(name): exactly those five: got \(problems.count): \(problems.map(\.line))")
    }

    private static func testEffectiveDefault(_ suite: TestSuite) {
        let name = "ConfigTests.testEffectiveDefault"
        func local(_ id: String) -> LuskoDestination {
            .local(LuskoLocalDestination(id: id, label: id, path: "/\(id)", bookmark: nil))
        }
        var config = LuskoCapturePlusConfig()
        suite.expect(config.effectiveDefault == nil, "\(name): none when empty")
        config.destinations = [local("a")]
        suite.expect(config.effectiveDefault?.id == "a", "\(name): a lone destination is the default")
        config.destinations = [local("a"), local("b")]
        suite.expect(config.effectiveDefault == nil, "\(name): two destinations and no default means none")
        config.defaultDestination = "b"
        suite.expect(config.effectiveDefault?.id == "b", "\(name): the named default")
        config.defaultDestination = "gone"
        suite.expect(config.effectiveDefault == nil, "\(name): a dangling default is not guessed")
    }

    private static func testStoreIntoDocument(_ suite: TestSuite) {
        let name = "ConfigTests.testStoresIntoDocumentWithoutTouchingOtherKeys"
        var document = LuskoConfigDocument()
        document.extras["cameraMic"] = .object(["keep": .bool(true)])
        var config = LuskoCapturePlusConfig()
        config.defaultDestination = "x"
        config.store(into: &document)
        suite.expect(document.extras["cameraMic"] == .object(["keep": .bool(true)]), "\(name): other features' extras untouched")
        let back = LuskoCapturePlusConfig(document: document)
        suite.expect(back.defaultDestination == "x", "\(name): reads back from the document")
        let reloaded = try? LuskoConfigDocument(serialized: (try? document.serialized()) ?? Data())
        suite.expect(reloaded.map { LuskoCapturePlusConfig(document: $0).defaultDestination } == "x",
                     "\(name): survives serialisation to config.json bytes")
    }
}
