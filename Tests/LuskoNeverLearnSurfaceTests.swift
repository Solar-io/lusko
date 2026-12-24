// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps", pictures kept on screen or in memory: part of `./build.sh --test-suite=lusko-never-learn`. The window
// previews, Island Watch and Float code, extracted by `generate_sources.py` and run against the doubles below.

import AppKit
import CoreGraphics
import Foundation

private func picture() -> CGImage { LuskoNeverLearnPixelTests.image }

/// Lets queued work run until `done`, or gives up.
@MainActor private func settle(_ seconds: Double = 2, until done: () -> Bool = { false }) async {
    let deadline = Date().addingTimeInterval(seconds)
    while !done() && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
}

enum LuskoNeverLearnSurfaceTests {
    static let vault = "com.1password.1password"

    // MARK: Window previews

    enum Previews {
        typealias SCContentFilter = LuskoNeverLearnPixelTests.SCContentFilter
        typealias SCStreamConfiguration = LuskoNeverLearnPixelTests.SCStreamConfiguration
        typealias SCScreenshotManager = LuskoNeverLearnPixelTests.SCScreenshotManager
        typealias SCShareableContent = LuskoNeverLearnPixelTests.SCShareableContent
        typealias SCWindow = LuskoNeverLearnPixelTests.SCWindow
        struct SwitcherItem {
            var previewWindowID: CGWindowID?
            var windowOwnerPID: pid_t = 1
            var title = "", appName = ""
            var frame = CGRect(x: 0, y: 0, width: 100, height: 80)
            var isMinimized = false
        }
        struct PreviewTarget {
            let id: CGWindowID
            let pid: pid_t
            let title: String
            let appName: String
            let frame: CGRect
            let isMinimized: Bool
        }
        enum Permissions { struct State { let screenRecording = true }; static let shared = State() }
        enum DefaultsKey { static let switcherPreviewExcludedApps = "vorss.tests.never-learn.preview-excluded" }
        enum LuskoCoveredWindows {
            static var covered: Set<CGWindowID> = []
            static func covers(_ id: CGWindowID) -> Bool { covered.contains(id) }
        }
        enum SwitcherSupport {
            static func alphaGrid(of image: CGImage) -> [UInt8]? { nil }
            static func captureLooksTransformed(alphaGrid: [UInt8]) -> Bool { false }
            static func captureCoversWindow(imageWidth: Int, imageHeight: Int, windowSize: CGSize) -> Bool { true }
        }
        struct Captures { func perform<Value>(_ operation: () async -> Value?) async -> Value? { await operation() } }
        enum WindowEnumerator {
            static var windows: [SwitcherItem] = []
            static func snapshot() -> Int { 0 }
            static func listWindows(for pid: pid_t, snapshot: Int) -> [SwitcherItem] { windows }
        }
        class Fixture {
            static let defaultMaxPixelSize: CGFloat = 640
            static let windowServerCaptures = Captures()
            static let warmEnumerationQueue = DispatchQueue(label: "vorss.tests.never-learn.warm")
            /// The window ids the window server was asked for, and the ones it answers.
            static var asked: [CGWindowID] = []
            static var answers = true
            var cache: [CGWindowID: CGImage] = [:]
            var lastTouched: [CGWindowID: TimeInterval] = [:]
            var captureTask: Task<Void, Never>?
            var warmTask: Task<Void, Never>?
            var activationToken: NSObjectProtocol?
            var pendingWarmPid: pid_t?
            var pressureSource: DispatchSourceMemoryPressure?
            var listObserver: NSObjectProtocol?
            static func screenIsInView() -> Bool { true }
            static func captureIsPaused(excludedAppsKey: String) -> Bool { false }
            static func captureViaWindowServer(_ id: CGWindowID, waitingForOtherCaptures: Bool = true) async -> CGImage? {
                asked.append(id)
                return answers ? picture() : nil
            }
            static func bestWindowMatch(for target: PreviewTarget, in windows: [SCWindow]) -> SCWindow? { nil }
            static func rectifiedStripCapture(_ image: CGImage) -> CGImage? { nil }
            static func bitmapCopy(_ image: CGImage, maxPixelSize: CGFloat = 0) -> CGImage { image }
            func pruneCache(keeping active: Set<CGWindowID>) {}
        }
    }

    // MARK: Island Watch

    enum Watching {
        struct NotchWatchTarget { var windowID: CGWindowID?; var crop = CGRect(x: 0, y: 0, width: 10, height: 10) }
        enum State { case idle, watching, hidden, finished }
        final class RegionCapture {
            var taken = 0
            func image() async -> CGImage? { taken += 1; return picture() }
        }
        struct Tracker { func observe(signature: String?, reading: String, at: Date) -> Int? { nil } }
        struct WindowInfo { let bounds = CGRect(x: 0, y: 0, width: 100, height: 80); let onScreen = true }
        enum WindowPreviewProvider {
            static var capturesArePaused = false
            static var asked: [CGWindowID] = []
            static func captureViaWindowServer(_ id: CGWindowID) async -> CGImage? { asked.append(id); return picture() }
            static func captureViaScreenCaptureKit<Value>(_ operation: () async -> Value?) async -> Value? { await operation() }
        }
        enum ScreenshotCaptureEngine {
            static func captureIndependentWindow(_ id: CGWindowID, scale: CGFloat) async -> CGImage? { nil }
        }
        enum NotchWatchSupport {
            static let rereadInterval: TimeInterval = 0
            static func pixelCrop(_ crop: CGRect, windowSize: CGSize, imageSize: CGSize) -> CGRect? { crop }
            static func fingerprint(_ image: CGImage) -> [UInt8] { [1] }
            static func sameFingerprint(_ a: [UInt8], _ b: [UInt8]?) -> Bool { a == b }
            static func standalone(_ image: CGImage) -> CGImage { image }
            static func headline(from text: String, line: Int?) -> String { text }
            static func signature(text: String, fingerprint: [UInt8]) -> String { text }
        }
        enum MediaSupport { static func recognitionLanguages(for language: String) -> [String] { [] } }
        enum L10n { struct State { let language = AppLanguage.enUS }; static let shared = State() }
        enum ScreenTextService {
            enum Outcome { case text(String), qr, empty }
            static func outcome(for image: CGImage, detectQRCodes: Bool, removeLineBreaks: Bool,
                                fallbackLanguages: [String]) -> Outcome { .text("balance 12") }
        }
        class Fixture {
            /// Answers for successive looks; `coveredNow` once they run out.
            static var looks: [Bool] = []
            static var coveredNow = false
            static var said = 0
            static func isCovered(_ id: CGWindowID) -> Bool { looks.isEmpty ? coveredNow : looks.removeFirst() }
            static func isCovered(over area: CGRect) -> Bool { looks.isEmpty ? coveredNow : looks.removeFirst() }
            static func sayCovered() { said += 1 }
            static func windowInfo(_ id: CGWindowID) -> WindowInfo? { WindowInfo() }
            static func wholeWindow(_ image: CGImage, size: CGSize) -> CGImage? { image }
            static func scaledForRecognition(_ image: CGImage) -> CGImage? { nil }
            func CGPreflightScreenCaptureAccess() -> Bool { true }
            func CGDisplayIsAsleep(_ display: CGDirectDisplayID) -> boolean_t { 0 }
            var target: NotchWatchTarget?
            var state = State.watching
            var preview: CGImage?
            var text = "", headline = ""
            var headlineLine: Int?
            var fingerprint: [UInt8]?
            var signature: String?
            var readAt: Date?
            var regionCapture: RegionCapture?
            var watchedArea = CGRect(x: 1, y: 2, width: 3, height: 4)
            var generation = UUID()
            var permissionMissing = false
            var tracker = Tracker()
            var listObserver: NSObjectProtocol?
            var stops = 0, restarts = 0
            var isActive: Bool { target != nil && (state == .watching || state == .hidden) }
            func stop() { stops += 1; target = nil; preview = nil; text = ""; state = .idle }
            func restartLoop() { restarts += 1; generation = UUID() }
            func finish(_ outcome: NotchWatchOutcome) {}
            func finish(_ outcome: Int) {}
        }
    }

    // MARK: Float

    enum Floats {
        struct SCWindow { var frame = CGRect(x: 0, y: 0, width: 300, height: 200) }
        struct LuskoFloatWindowInfo: Identifiable {
            var scWindow = SCWindow()
            let candidate: LuskoFloatCandidate
            let facts: LuskoFloatWindowFacts
            var appName = "App"
            var pid: pid_t = 5
            var isOnScreen = true
            var id: UInt32 { candidate.windowID }
        }
        static func window(_ id: UInt32, _ bundle: String) -> LuskoFloatWindowInfo {
            LuskoFloatWindowInfo(
                candidate: LuskoFloatCandidate(windowID: id, bundleID: bundle, title: "Personal vault",
                                               frame: CGRect(x: 0, y: 0, width: 300, height: 200)),
                facts: LuskoFloatWindowFacts(ownerPID: 5, bundleID: bundle, title: "Personal vault", windowLayer: 0,
                                             size: CGSize(width: 300, height: 200)))
        }
        enum LuskoFloatProbe { static let isSupported = true; static let screenRecordingGranted = true }
        enum LuskoFloatCapture {
            static var listed: [LuskoFloatWindowInfo] = []
            static var pictured = 0
            static func windows(backingScale: (CGRect) -> Int) async throws -> [LuskoFloatWindowInfo] { listed }
            static func still(of window: SCWindow, width: Int, height: Int) async throws -> CGImage {
                pictured += 1
                return picture()
            }
        }
        final class Panel {
            var cleared = 0
            func clearPicture() { cleared += 1 }
            func setSourceAspect(_ size: CGSize?) {}
        }
        final class Model {
            var state = LuskoFloatState.resolving
            var windowTitle = "", appName = ""
            var notice: String?
        }
        @MainActor class ControllerFixture {
            unowned var service: LuskoFloatService!
            var record: LuskoFloatRecord
            let model = Model()
            let panel = Panel()
            var sourceWindow: SCWindow?
            var sourcePID: pid_t = 0
            var sessionWindowID: UInt32?
            var lastFrame: Int?
            var resolving = false
            var boundInfo: LuskoFloatWindowInfo?
            var withheld: LuskoFloatWindowInfo?
            var streams = 0, stopped = 0
            var boundWindowID: UInt32? { sessionWindowID }
            init(record: LuskoFloatRecord) { self.record = record; model.windowTitle = record.windowTitle }
            func apply(_ event: LuskoFloatEvent) { model.state = model.state.advance(event) }
            func showOnActiveSpace() {}
            func startStream() { streams += 1 }
            func stopStream() { stopped += 1 }
            func captureStill() async {}
            func handle(captureError error: Error) {}
            func updateSupervisor() {}
            func disengage(_ reason: LuskoFloatPortal.DisengageReason) {}
            func detachGlue() {}
            func reconcileGlue() {}
            func reconcilePanelSpace() {}
            func persist() {}
            func observeTitleStability(of info: LuskoFloatWindowInfo) {}
        }
        @MainActor class ServiceFixture: NSObject {
            struct PinFailure: Error { var message: String }
            enum PinResult: Equatable { case pinned(String), alreadyPinned(String), failed(String) }
            var controllers: [Controller] = []
            var listObserver: NSObjectProtocol?
            var revision = 0
            var isActive = true
            var allowMirroring = false
            var added: [UInt32] = []
            func windowList() async throws -> [LuskoFloatWindowInfo] { LuskoFloatCapture.listed }
            func addFloat(for info: LuskoFloatWindowInfo) -> String? { added.append(info.id); return "f1" }
            static func placement(of rect: CGRect) -> Int { 0 }
        }
    }

    // MARK: Checks

    static func run(_ suite: TestSuite) {
        var finished = false
        Task { @MainActor in
            await previews(suite)
            await watching(suite)
            await floats(suite)
            finished = true
        }
        let deadline = Date().addingTimeInterval(30)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        suite.expect(finished, "the surface checks finish")
    }

    @MainActor private static func previews(_ suite: TestSuite) async {
        typealias Provider = Previews.Provider
        let items = [Previews.SwitcherItem(previewWindowID: 1), Previews.SwitcherItem(previewWindowID: 2)]
        Previews.LuskoCoveredWindows.covered = [1]

        Provider.asked = []
        Provider.answers = true
        let refreshed = Provider()
        var shown: [CGWindowID] = []
        refreshed.refreshPreviews(for: items, excludedAppsKey: "vorss.tests.never-learn.preview") { id, _ in shown.append(id) }
        await refreshed.captureTask?.value
        suite.expect(Provider.asked == [2] && shown == [2], "a refresh asks for no picture of a covered window: \(Provider.asked)")

        // The private route gives nothing, and the window the fallback finds is the password manager's by its own account.
        Previews.LuskoCoveredWindows.covered = []
        Previews.SCShareableContent.every = .init(windows: [
            .init(windowID: 1, owningApplication: .init(processID: 900_001, bundleIdentifier: vault)),
            .init(windowID: 2, owningApplication: .init(processID: 900_002, bundleIdentifier: "com.apple.Safari")),
            .init(windowID: 3, owningApplication: nil),
        ])
        Previews.SCScreenshotManager.taken = []
        Provider.answers = false
        let fallback = Provider()
        fallback.refreshPreviews(for: items + [.init(previewWindowID: 3)],
                                 excludedAppsKey: "vorss.tests.never-learn.preview") { _, _ in }
        await fallback.captureTask?.value
        suite.expect(Previews.SCScreenshotManager.taken == [2],
                     "the ScreenCaptureKit fallback checks the window itself: \(Previews.SCScreenshotManager.taken)")

        Previews.LuskoCoveredWindows.covered = [1]
        Previews.WindowEnumerator.windows = items
        Provider.asked = []
        Provider.answers = true
        let warming = Provider()
        warming.activationToken = NSObject()
        warming.scheduleWarm(pid: 1)
        await settle(3) { warming.cache[2] != nil }
        await warming.warmTask?.value
        suite.expect(Provider.asked == [2], "warming asks for no picture of a covered window: \(Provider.asked)")

        suite.expect(warming.cache[2] != nil, "there is a preview to drop")
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle { warming.cache.isEmpty }
        suite.expect(warming.cache.isEmpty && warming.lastTouched.isEmpty, "a list change drops every cached preview")
    }

    @MainActor private static func watching(_ suite: TestSuite) async {
        typealias Service = Watching.Service
        func watch(window: CGWindowID?) -> Service {
            let service = Service()
            service.target = .init(windowID: window)
            service.regionCapture = .init()
            Service.looks = []
            Service.coveredNow = false
            Service.said = 0
            Watching.WindowPreviewProvider.asked = []
            return service
        }
        let clear = watch(window: nil)
        await clear.read()
        suite.expect(clear.text == "balance 12" && clear.preview != nil && clear.regionCapture?.taken == 1,
                     "an ordinary area is read")

        let before = watch(window: nil)
        Service.coveredNow = true
        await before.read()
        suite.expect(before.regionCapture?.taken == 0, "no picture is taken of a covered area")
        let beforeWindow = watch(window: 7)
        Service.coveredNow = true
        await beforeWindow.read()
        suite.expect(Watching.WindowPreviewProvider.asked.isEmpty && beforeWindow.stops == 1,
                     "nor of a covered window: \(Watching.WindowPreviewProvider.asked)")

        let during = watch(window: nil)
        Service.looks = [false, true]
        await during.read()
        suite.expect(during.regionCapture?.taken == 1 && during.preview == nil && during.text.isEmpty,
                     "a picture a covered window arrived in is not read or kept")

        // The list changes under a finished watch, which keeps its picture and text.
        let listed = watch(window: 7)
        listed.state = .finished
        listed.preview = picture()
        listed.text = "secret"
        Service.coveredNow = true
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle { listed.stops == 1 }
        suite.expect(listed.stops == 1 && listed.preview == nil && listed.text.isEmpty && Service.said >= 1,
                     "adding the watched app ends the watch and drops what was read")

        let area = watch(window: nil)
        area.preview = picture()
        area.text = "secret"
        area.headline = "secret"
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle { area.restarts == 1 }
        suite.expect(area.preview == nil && area.text.isEmpty && area.headline.isEmpty && area.stops == 0 && area.restarts == 1,
                     "an area's last reading is dropped and read again")

        let other = watch(window: 7)
        other.text = "kept"
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle(0.05)
        suite.expect(other.stops == 0 && other.text == "kept", "a watch on another app carries on")
    }

    @MainActor private static func floats(_ suite: TestSuite) async {
        typealias Service = Floats.LuskoFloatService
        let allowKey = LuskoFloatKeys.allowedSensitiveApps
        let kept = (UserDefaults.standard.object(forKey: allowKey), UserDefaults.standard.object(forKey: LuskoNeverLearn.appsKey))
        UserDefaults.standard.removeObject(forKey: allowKey)
        UserDefaults.standard.removeObject(forKey: LuskoNeverLearn.appsKey)
        defer {
            UserDefaults.standard.set(kept.0, forKey: allowKey)
            UserDefaults.standard.set(kept.1, forKey: LuskoNeverLearn.appsKey)
        }
        let locked = Floats.window(1, vault)
        let plain = Floats.window(2, "com.apple.Safari")
        Floats.LuskoFloatCapture.listed = [locked, plain]

        let service = Service()
        func restore(_ info: Floats.LuskoFloatWindowInfo, mode: LuskoFloatMode = .live) async -> Floats.Controller {
            var record = LuskoFloatRecord(id: "f\(info.id)", bundleID: info.candidate.bundleID,
                                          windowTitle: info.candidate.title, titleIsStable: true, displayID: 0)
            record.mode = mode
            let controller = Floats.Controller(record: record)
            controller.service = service
            service.controllers.append(controller)
            controller.beginResolution(using: nil)
            await settle { controller.model.state != .resolving || controller.streams > 0 }
            return controller
        }
        let ordinary = await restore(plain)
        suite.expect(ordinary.streams == 1 && ordinary.sessionWindowID == 2, "an ordinary float is restored")
        let restored = await restore(locked)
        suite.expect(restored.streams == 0 && restored.sessionWindowID == nil && restored.model.state == .unresolved,
                     "a password manager floated before is not streamed with its switch off")
        suite.expect(restored.model.windowTitle.isEmpty
                        && restored.model.notice == LuskoFloatStrings.scriptRefused(.sensitiveApp),
                     "it shows the reason and no title")

        service.setSensitiveApp(vault, allowed: true)
        await settle { restored.streams == 1 }
        suite.expect(restored.streams == 1 && restored.sessionWindowID == 1 && restored.model.notice == nil,
                     "switching the allow switch on brings it back")
        let stops = restored.stopped
        service.setSensitiveApp(vault, allowed: false)
        suite.expect(restored.sessionWindowID == nil && restored.stopped == stops + 1 && restored.panel.cleared >= 1
                        && restored.model.state == .unresolved, "switching it off ends the stream and drops the picture")
        suite.expect(ordinary.sessionWindowID == 2 && ordinary.panel.cleared == 0, "another float is left alone")

        // A frozen float holds its picture; the list change reaches it too, through the service's own observer.
        service.setSensitiveApp(vault, allowed: true)
        await settle { restored.sessionWindowID == 1 }
        restored.model.state = .frozen
        UserDefaults.standard.removeObject(forKey: allowKey)
        let cleared = restored.panel.cleared
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle { restored.panel.cleared > cleared }
        suite.expect(restored.panel.cleared == cleared + 1 && restored.model.state == .unresolved,
                     "a list change re-asks the policy, frozen floats included")

        // A listed app is still the person's to float.
        UserDefaults.standard.set(["com.apple.Safari"], forKey: LuskoNeverLearn.appsKey)
        NotificationCenter.default.post(name: LuskoNeverLearn.didChangeNotification, object: nil)
        await settle(0.05)
        suite.expect(ordinary.sessionWindowID == 2, "a listed app may still be floated")

        // The picker and scripts.
        Floats.LuskoFloatCapture.pictured = 0
        let hidden = await service.thumbnail(for: locked)
        let shown = await service.thumbnail(for: plain)
        suite.expect(hidden == nil && shown != nil && Floats.LuskoFloatCapture.pictured == 1,
                     "the picker takes no thumbnail of a password manager")
        service.controllers = []
        let refusedPin = service.pin(locked)
        suite.expect(refusedPin == .failed(LuskoFloatStrings.scriptRefused(.sensitiveApp)) && service.added.isEmpty,
                     "a script cannot pin it")
        if case .success(let entries) = await service.pinnableWindows() {
            suite.expect(entries.map(\.windowID) == [2], "nor see it in the list")
        } else {
            suite.expect(false, "the script list is read")
        }
    }
}
