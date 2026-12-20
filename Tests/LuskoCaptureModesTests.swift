// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The Capture+ mode palette lists all four modes; one that is not installed is
// dimmed with Add (solar.io, 2026-12-12). The pure model runs directly. The real key
// handler, the chooser's mode methods and the service's Add and availability
// bodies are compiled from the shipped files (Tests/generate_sources.py) and
// run against the doubles below. Expectations are hard-coded.

import Foundation

/// Doubles for the generated `CaptureModeAdd.swift`. No window, no defaults,
/// no feature is really installed.
enum CaptureModeAddContract {
    struct NSEvent {
        struct ModifierFlags: OptionSet {
            let rawValue: Int
            static let command = Self(rawValue: 1)
            static let control = Self(rawValue: 2)
            static let option = Self(rawValue: 4)
            static let shift = Self(rawValue: 8)
        }
        var modifierFlags: ModifierFlags = []
        var charactersIgnoringModifiers: String?
    }

    final class Options {
        var availableTools: [ScreenCaptureTool]
        let showsCaptureMenu: Bool
        var selectedTool: ScreenCaptureTool
        var onSelectionChange: (() -> Void)?
        var onAddRequested: ((ScreenCaptureTool) -> Void)?
        var addHighlight: ScreenCaptureTool?
        var addHighlightReset: DispatchWorkItem?
        var isInstalled: (AppFeature) -> Bool
        var scopedToRecording = false
        var selectionChanges = 0

        init(availableTools: [ScreenCaptureTool], selectedTool: ScreenCaptureTool,
             showsCaptureMenu: Bool = true, isInstalled: @escaping (AppFeature) -> Bool) {
            self.availableTools = availableTools
            self.selectedTool = selectedTool
            self.showsCaptureMenu = showsCaptureMenu
            self.isInstalled = isInstalled
            onSelectionChange = { [unowned self] in self.selectionChanges += 1 }
        }
    }

    final class Chooser {
        typealias NSEvent = CaptureModeAddContract.NSEvent
        var screenCaptureOptions: Options?
        init(_ options: Options?) { screenCaptureOptions = options }
    }

    final class Service {
        typealias LuskoCaptureModesLive = CaptureModeAddContract.LuskoCaptureModesLive
        var options: Options?
        var countdownTools: [ScreenCaptureTool]?
        var addingTool: ScreenCaptureTool?
        var cancels = 0
        var isInstalled: (AppFeature) -> Bool = { _ in false }
        var isHardwareSupported: (AppFeature) -> Bool = { _ in true }
        func cancelSelection() {
            cancels += 1
            options = nil
            countdownTools = nil
        }
    }

    /// Stands in for the app's installer: it records where Add went, and
    /// `onInstall` plays what installing does there (the feature turns on and
    /// its binding makes the capture service follow the new availability).
    enum LuskoCaptureModesLive {
        static var granted: Set<AppPermission> = []
        static var log: [String] = []
        static var onInstall: ((String) -> Void)?
        static func isGranted(_ permission: AppPermission) -> Bool { granted.contains(permission) }

        final class Installer: LuskoCaptureModeInstalling {
            func install(navItemID: String) {
                LuskoCaptureModesLive.log.append("install:\(navItemID)")
                LuskoCaptureModesLive.onInstall?(navItemID)
            }
            func showInAdditionalApplications(featureID: String) {
                LuskoCaptureModesLive.log.append("page:\(featureID)")
            }
        }
    }
}

enum LuskoCaptureModesTests {
    private typealias Contract = CaptureModeAddContract
    private typealias Live = CaptureModeAddContract.LuskoCaptureModesLive

    static func run(_ suite: TestSuite) {
        suite.run("CaptureModesTests.testPaletteListsAllFourModes") { testPalette(suite) }
        suite.run("CaptureModesTests.testAddRouteFollowsPermissionsAndHardware") { testRoute(suite) }
        suite.run("CaptureModesTests.testAddUsesTheAdditionalApplicationsRow") { testInstallRow(suite) }
        suite.run("CaptureModesTests.testChooserGrowsOnlyByTheAddedMode") { testGrowth(suite) }
        suite.run("CaptureModesTests.testDimmedModeKeySelectsNothing") { testKeys(suite) }
        suite.run("CaptureModesTests.testDimmedModeClickSelectsNothingAndAddAsks") { testClicks(suite) }
        suite.run("CaptureModesTests.testAddInstallsInPlaceAndSwitches") { testAddInPlace(suite) }
        suite.run("CaptureModesTests.testAddOpensAdditionalApplicationsWhenItCannotWorkYet") { testAddToPage(suite) }
        suite.run("CaptureModesTests.testAddStringsInAllThirteenLanguages") { testStrings(suite) }
        Live.granted = []
        Live.log = []
        Live.onInstall = nil
    }

    /// solar.io's Mac on 2026-12-12: Screen recording and Copy text not installed.
    private static let samsInstalled: Set<AppFeature> = [.screenshot, .colorPicker]

    // MARK: Pure model

    private static func testPalette(_ suite: TestSuite) {
        let name = "CaptureModesTests.testPaletteListsAllFourModes"
        let entries = LuskoCaptureModes.paletteEntries(offered: [.screenshot, .color],
                                                       isInstalled: { samsInstalled.contains($0) })
        suite.expect(entries.map(\.tool) == [.screenshot, .recording, .text, .color],
                     "\(name): all four, in key order: got \(entries.map(\.tool))")
        suite.expect(entries.map(\.state) == [.ready, .notInstalled, .notInstalled, .ready],
                     "\(name): 2 and 3 dimmed: got \(entries.map(\.state))")
        let all = LuskoCaptureModes.paletteEntries(offered: ScreenCaptureTool.allCases, isInstalled: { _ in true })
        suite.expect(all.map(\.state) == [.ready, .ready, .ready, .ready], "\(name): everything installed, nothing dimmed")
        // A selection over a recording offers only its own tool; installed
        // modes left out there are not Add candidates and are not listed.
        let overRecording = LuskoCaptureModes.paletteEntries(offered: [.screenshot], isInstalled: { _ in true })
        suite.expect(overRecording.map(\.tool) == [.screenshot], "\(name): installed but held back is not listed")
        // Over a recording the chooser is scoped to its own tool: missing modes
        // are not listed either, so Add can never widen it.
        let scoped = LuskoCaptureModes.paletteEntries(offered: [.screenshot], listsNotInstalled: false,
                                                      isInstalled: { samsInstalled.contains($0) })
        suite.expect(scoped.map(\.tool) == [.screenshot], "\(name): a recording-scoped chooser lists no dimmed modes: got \(scoped.map(\.tool))")
        suite.expect(LuskoCaptureModes.isListedNotInstalled(.text, offered: [.screenshot, .color],
                                                            isInstalled: { samsInstalled.contains($0) }),
                     "\(name): text is listed dimmed")
        suite.expect(!LuskoCaptureModes.isListedNotInstalled(.color, offered: [.screenshot, .color],
                                                             isInstalled: { samsInstalled.contains($0) }),
                     "\(name): color is ready, not dimmed")
    }

    private static func testRoute(_ suite: TestSuite) {
        let name = "CaptureModesTests.testAddRouteFollowsPermissionsAndHardware"
        let both: Set<AppPermission> = [.screenRecording, .accessibility]
        let captureOnly: Set<AppPermission> = [.screenRecording]
        func route(_ tool: ScreenCaptureTool, _ granted: Set<AppPermission>, hardware: Bool = true)
            -> LuskoCaptureModes.AddRoute {
            LuskoCaptureModes.addRoute(for: tool, isHardwareSupported: hardware, isGranted: { granted.contains($0) })
        }
        suite.expect(route(.recording, both) == .installHere, "\(name): recording with Accessibility installs here")
        suite.expect(route(.recording, captureOnly) == .openAdditionalApplications,
                     "\(name): recording without Accessibility goes to the page")
        suite.expect(route(.text, captureOnly) == .installHere, "\(name): text needs only screen capture")
        suite.expect(route(.text, []) == .openAdditionalApplications, "\(name): text without screen capture goes to the page")
        suite.expect(route(.color, []) == .installHere, "\(name): color needs nothing")
        suite.expect(route(.text, both, hardware: false) == .openAdditionalApplications,
                     "\(name): a Mac that cannot run it goes to the page")
        suite.expect(LuskoCaptureModes.permissionsToStart(.recording) == [.screenRecording, .accessibility],
                     "\(name): recording starts with capture and Accessibility, not the sound permissions")
    }

    private static func testInstallRow(_ suite: TestSuite) {
        let name = "CaptureModesTests.testAddUsesTheAdditionalApplicationsRow"
        let expected: [(ScreenCaptureTool, String)] = [
            (.screenshot, "screenshot"), (.recording, "screenRecorder"), (.text, "screenOCR"), (.color, "colorPicker"),
        ]
        for (tool, id) in expected {
            suite.expect(LuskoCaptureModes.navItemID(for: tool) == id,
                         "\(name): \(tool) is the \(id) row: got \(LuskoCaptureModes.navItemID(for: tool))")
            // That row's Install installs exactly this mode's feature.
            guard let item = LuskoNavCatalog.item(forID: id) else {
                suite.expect(false, "\(name): no \(id) row"); continue
            }
            suite.expect(LuskoNavModel.installFeatures(for: item, isBeta: { _ in false }) == [tool.feature.rawValue],
                         "\(name): the \(id) row installs \(tool.feature.rawValue)")
            Live.log = []
            LuskoCaptureModes.add(tool, route: .installHere, to: Live.Installer())
            suite.expect(Live.log == ["install:\(id)"], "\(name): Add on \(tool) installs \(id): got \(Live.log)")
            Live.log = []
            LuskoCaptureModes.add(tool, route: .openAdditionalApplications, to: Live.Installer())
            suite.expect(Live.log == ["page:\(tool.feature.rawValue)"],
                         "\(name): the page opens on \(tool.feature.rawValue): got \(Live.log)")
        }
    }

    private static func testGrowth(_ suite: TestSuite) {
        let name = "CaptureModesTests.testChooserGrowsOnlyByTheAddedMode"
        let active: [ScreenCaptureTool] = [.screenshot, .color]
        suite.expect(LuskoCaptureModes.toolsAfterAdding(.recording, active: active,
                                                        available: [.screenshot, .recording, .color])
                     == [.screenshot, .recording, .color], "\(name): the added mode joins in key order")
        suite.expect(LuskoCaptureModes.toolsAfterAdding(.recording, active: active,
                                                        available: [.screenshot, .recording, .text, .color]) == nil,
                     "\(name): more than the one asked for closes the chooser")
        suite.expect(LuskoCaptureModes.toolsAfterAdding(.recording, active: active,
                                                        available: [.screenshot, .recording]) == nil,
                     "\(name): a mode gone closes the chooser")
        suite.expect(LuskoCaptureModes.toolsAfterAdding(.recording, active: active, available: active) == nil,
                     "\(name): nothing added, nothing to grow")
        suite.expect(LuskoCaptureModes.toolsAfterAdding(.color, active: active,
                                                        available: [.screenshot, .recording, .color]) == nil,
                     "\(name): adding a mode already offered is not growth")
    }

    // MARK: Shipped bodies

    private static func options(_ installed: Set<AppFeature> = samsInstalled,
                                selected: ScreenCaptureTool = .screenshot,
                                showsMenu: Bool = true) -> Contract.Options {
        Contract.Options(availableTools: ScreenCaptureTool.available(isAvailable: { installed.contains($0) }),
                         selectedTool: selected, showsCaptureMenu: showsMenu,
                         isInstalled: { installed.contains($0) })
    }

    private static func key(_ character: String, _ flags: Contract.NSEvent.ModifierFlags = []) -> Contract.NSEvent {
        Contract.NSEvent(modifierFlags: flags, charactersIgnoringModifiers: character)
    }

    private static func testKeys(_ suite: TestSuite) {
        let name = "CaptureModesTests.testDimmedModeKeySelectsNothing"
        let opts = options()
        let chooser = Contract.Chooser(opts)
        suite.expect(chooser.selectCaptureTool(for: key("2")), "\(name): 2 is taken, not passed on")
        suite.expect(opts.selectedTool == .screenshot && opts.selectionChanges == 0,
                     "\(name): 2 does not select Screen recording: on \(opts.selectedTool)")
        suite.expect(opts.addHighlight == .recording, "\(name): 2 points at Screen recording's Add")
        suite.expect(chooser.selectCaptureTool(for: key("3")) && opts.selectedTool == .screenshot,
                     "\(name): 3 does not select Copy text")
        suite.expect(opts.addHighlight == .text, "\(name): 3 points at Copy text's Add")
        suite.expect(chooser.selectCaptureTool(for: key("4")) && opts.selectedTool == .color
                     && opts.selectionChanges == 1, "\(name): 4 still selects Color picker")
        suite.expect(chooser.selectCaptureTool(for: key("1")) && opts.selectedTool == .screenshot,
                     "\(name): 1 still selects Screenshot")
        opts.addHighlight = nil
        suite.expect(!chooser.selectCaptureTool(for: key("2", .command)) && opts.addHighlight == nil,
                     "\(name): Command-2 is not a mode key")
        // Palette hidden: nothing is shown dimmed, so the key falls through as before.
        let hidden = options(showsMenu: false)
        suite.expect(!Contract.Chooser(hidden).selectCaptureTool(for: key("2")) && hidden.addHighlight == nil
                     && hidden.selectedTool == .screenshot, "\(name): palette hidden, 2 does nothing")
        // A selection over a recording holds installed modes back; their keys stay inert.
        let overRecording = Contract.Options(availableTools: [.screenshot], selectedTool: .screenshot,
                                             showsCaptureMenu: false, isInstalled: { _ in true })
        suite.expect(!Contract.Chooser(overRecording).selectCaptureTool(for: key("2"))
                     && overRecording.selectedTool == .screenshot, "\(name): held-back mode is not selected")
    }

    private static func testClicks(_ suite: TestSuite) {
        let name = "CaptureModesTests.testDimmedModeClickSelectsNothingAndAddAsks"
        let opts = options()
        var asked: [ScreenCaptureTool] = []
        opts.onAddRequested = { asked.append($0) }
        opts.select(.recording)
        suite.expect(opts.selectedTool == .screenshot && opts.selectionChanges == 0,
                     "\(name): a dimmed mode cannot be selected")
        opts.requestAdd(.recording)
        opts.requestAdd(.text)
        opts.requestAdd(.color)
        suite.expect(asked == [.recording, .text], "\(name): Add asks for dimmed modes only: got \(asked)")
        // A chooser opened over a recording is scoped to its own tool: no dimmed
        // modes, so Add can never widen it.
        let scoped = options()
        scoped.scopedToRecording = true
        var scopedAsked: [ScreenCaptureTool] = []
        scoped.onAddRequested = { scopedAsked.append($0) }
        scoped.requestAdd(.recording)
        scoped.requestAdd(.text)
        suite.expect(scopedAsked.isEmpty && !scoped.listsNotInstalled(.text),
                     "\(name): a recording-scoped chooser offers no Add: got \(scopedAsked)")
        opts.offer([.screenshot, .recording, .color])
        suite.expect(opts.availableTools == [.screenshot, .recording, .color], "\(name): offer adds the mode")
        opts.offer([.recording, .color])
        suite.expect(opts.availableTools == [.screenshot, .recording, .color],
                     "\(name): offer never drops the selected mode")
    }

    /// Plays installing in the app: the row's feature turns on and the capture
    /// service follows the new availability, as the feature's binding does.
    private final class Installed {
        var features: Set<AppFeature>
        init(_ features: Set<AppFeature>) { self.features = features }
    }

    private static func installs(into installed: Installed, service: Contract.Service) {
        Live.onInstall = { id in
            guard let item = LuskoNavCatalog.item(forID: id) else { return }
            for raw in LuskoNavModel.installFeatures(for: item, isBeta: { _ in false }) {
                if let feature = AppFeature(rawValue: raw) { installed.features.insert(feature) }
            }
            service.followAvailability(ScreenCaptureTool.available(isAvailable: { installed.features.contains($0) }))
        }
    }

    private static func testAddInPlace(_ suite: TestSuite) {
        let name = "CaptureModesTests.testAddInstallsInPlaceAndSwitches"
        for (tool, row) in [(ScreenCaptureTool.recording, "screenRecorder"), (.text, "screenOCR")] {
            let installed = Installed(samsInstalled)
            let service = Contract.Service()
            service.isInstalled = { installed.features.contains($0) }
            let opts = options()
            opts.isInstalled = { installed.features.contains($0) }
            service.options = opts
            Live.granted = [.screenRecording, .accessibility]
            Live.log = []
            installs(into: installed, service: service)
            service.addCaptureMode(tool)
            suite.expect(Live.log == ["install:\(row)"], "\(name): \(tool) installs the \(row) row: got \(Live.log)")
            suite.expect(installed.features.contains(tool.feature), "\(name): \(tool.feature) is installed")
            suite.expect(service.cancels == 0 && service.options === opts, "\(name): \(tool): the chooser stays open")
            suite.expect(opts.availableTools.contains(tool) && opts.availableTools.count == 3,
                         "\(name): \(tool) joins the chooser: got \(opts.availableTools)")
            suite.expect(opts.selectedTool == tool, "\(name): switched to \(tool): on \(opts.selectedTool)")
            suite.expect(service.addingTool == nil, "\(name): \(tool): nothing left marked as adding")
            Live.log = []
            service.addCaptureMode(tool)
            suite.expect(Live.log.isEmpty, "\(name): \(tool): a second Add does nothing once installed")
        }

        // Installing that moves more than the one mode closes the chooser, as before.
        let installed = Installed(samsInstalled)
        let service = Contract.Service()
        service.isInstalled = { installed.features.contains($0) }
        let opts = options()
        service.options = opts
        Live.log = []
        Live.onInstall = { _ in
            installed.features.formUnion([.screenRecorder, .screenOCR])
            service.followAvailability(ScreenCaptureTool.available(isAvailable: { installed.features.contains($0) }))
        }
        service.addCaptureMode(.recording)
        suite.expect(service.cancels == 1 && service.options == nil && opts.selectedTool == .screenshot,
                     "\(name): two modes arriving at once close the chooser")
        // Palette hidden: Add is not on screen, so nothing happens.
        let hiddenService = Contract.Service()
        hiddenService.options = options(showsMenu: false)
        Live.log = []
        hiddenService.addCaptureMode(.recording)
        suite.expect(Live.log.isEmpty && hiddenService.cancels == 0, "\(name): no Add without the palette")
    }

    private static func testAddToPage(_ suite: TestSuite) {
        let name = "CaptureModesTests.testAddOpensAdditionalApplicationsWhenItCannotWorkYet"
        // Recording without Accessibility: closes, opens the page, installs nothing.
        var service = Contract.Service()
        var opts = options()
        service.options = opts
        Live.granted = [.screenRecording]
        Live.log = []
        Live.onInstall = { _ in suite.expect(false, "\(name): nothing may install") }
        service.addCaptureMode(.recording)
        suite.expect(Live.log == ["page:screenRecorder"], "\(name): the page opens on the recorder: got \(Live.log)")
        suite.expect(service.cancels == 1 && service.options == nil, "\(name): the chooser closes")
        suite.expect(opts.selectedTool == .screenshot, "\(name): no switch")

        // A Mac that cannot run it.
        service = Contract.Service()
        opts = options()
        service.options = opts
        service.isHardwareSupported = { _ in false }
        Live.granted = [.screenRecording, .accessibility]
        Live.log = []
        service.addCaptureMode(.text)
        suite.expect(Live.log == ["page:screenOCR"] && service.cancels == 1,
                     "\(name): unsupported hardware goes to the page: got \(Live.log)")

        // The install was refused: the page says why.
        service = Contract.Service()
        opts = options()
        service.options = opts
        service.isInstalled = { samsInstalled.contains($0) }
        Live.log = []
        Live.onInstall = { _ in }
        service.addCaptureMode(.text)
        suite.expect(Live.log == ["install:screenOCR", "page:screenOCR"] && service.cancels == 1,
                     "\(name): a refused install falls back to the page: got \(Live.log)")
        Live.onInstall = nil
    }

    // MARK: Strings

    private static func testStrings(_ suite: TestSuite) {
        let name = "CaptureModesTests.testAddStringsInAllThirteenLanguages"
        let english = FeatureStrings.screenshot(.enUS)
        suite.expect(english.modeAddButton == "Add", "\(name): English says Add")
        suite.expect(AppLanguage.allCases.count == 13, "\(name): thirteen languages")
        for language in AppLanguage.allCases {
            let s = FeatureStrings.screenshot(language)
            suite.expect(!s.modeAddButton.trimmingCharacters(in: .whitespaces).isEmpty,
                         "\(name): \(language.rawValue) names Add")
            suite.expect(s.modeAddHelpFormat.components(separatedBy: "%@").count == 2
                         && s.modeNotInstalledFormat.components(separatedBy: "%@").count == 2,
                         "\(name): \(language.rawValue) formats carry the mode name once")
            if language != .enUS {
                suite.expect(s.modeAddButton != english.modeAddButton
                             && s.modeAddHelpFormat != english.modeAddHelpFormat
                             && s.modeNotInstalledFormat != english.modeNotInstalledFormat,
                             "\(name): \(language.rawValue) is translated, not English")
            }
        }
    }
}
