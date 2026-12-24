// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// "Never learn from these apps", pictures: part of `./build.sh --test-suite=lusko-never-learn`. The production window-picking code of the
// screenshot engine, the recorder and Island Watch, extracted by `generate_sources.py` and run against the ScreenCaptureKit doubles below.

import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

private typealias RealCoveredWindows = LuskoCoveredWindows

enum LuskoNeverLearnPixelTests {
    struct SCRunningApplication { let processID: pid_t; let bundleIdentifier: String }
    struct SCWindow {
        let windowID: CGWindowID
        let owningApplication: SCRunningApplication?
        var frame = CGRect(x: 0, y: 0, width: 100, height: 80)
    }
    struct SCDisplay {
        let displayID: CGDirectDisplayID
        var width = 1000, height = 800
        var frame = CGRect(x: 2000, y: 0, width: 1000, height: 800)
    }
    struct SCShareableContent {
        var windows: [SCWindow] = []
        var applications: [SCRunningApplication] = []
        var displays: [SCDisplay] = [SCDisplay(displayID: 1)]
        static var onScreen = SCShareableContent()
        static var every = SCShareableContent()
        static func excludingDesktopWindows(_ desktop: Bool, onScreenWindowsOnly: Bool) async throws -> SCShareableContent {
            onScreenWindowsOnly ? onScreen : every
        }
    }
    final class SCContentFilter {
        enum Style { case window, display }
        var style = Style.display
        var window: CGWindowID?
        var leftOutApps: [String] = []
        var exceptedWindows: [CGWindowID] = []
        init(desktopIndependentWindow: SCWindow) { window = desktopIndependentWindow.windowID; style = .window }
        init(display: SCDisplay, excludingWindows: [SCWindow]) {}
        init(display: SCDisplay, excludingApplications: [SCRunningApplication], exceptingWindows: [SCWindow]) {
            leftOutApps = excludingApplications.map(\.bundleIdentifier)
            exceptedWindows = exceptingWindows.map(\.windowID)
        }
    }
    final class SCStream {
        var filters: [SCContentFilter] = []
        var onUpdate: () -> Void = {}
        var rejects = false
        var stopped = 0
        var synchronizationClock: CMClock? = CMClockGetHostTimeClock()
        func updateContentFilter(_ filter: SCContentFilter) async throws {
            filters.append(filter); onUpdate()
            if rejects { throw CocoaError(.featureUnsupported) }
        }
        static var last: SCStream?
        init() {}
        init(filter: SCContentFilter, configuration: SCStreamConfiguration, delegate: AnyObject) { SCStream.last = self }
        func addStreamOutput(_ output: AnyObject, type: Output, sampleHandlerQueue: DispatchQueue) throws {}
        func startCapture() async throws {}
        func stopCapture() async throws { stopped += 1 }
        enum Output { case screen, audio, microphone }
    }
    final class SCStreamConfiguration {
        enum Resolution { case best }
        var width = 0, height = 0
        var captureResolution = Resolution.best
        var showsCursor = false
        var colorSpaceName = CGColorSpace.sRGB
        var minimumFrameInterval = CMTime.zero
        var pixelFormat: OSType = 0
        var sourceRect = CGRect.zero
        var scalesToFit = false, preservesAspectRatio = false, shouldBeOpaque = false
        var ignoreShadowsDisplay = false, ignoreShadowsSingleWindow = false
        var capturesAudio = false, excludesCurrentProcessAudio = false
        var sampleRate = 0, channelCount = 0
    }
    enum SCScreenshotManager {
        static var taken: [CGWindowID] = []
        static func captureImage(contentFilter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
            taken.append(contentFilter.window ?? 0)
            return image
        }
    }
    static let image = CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!

    /// The screenshot engine's display filter list and one-window captures.
    enum Screenshot {
        typealias SCShareableContent = LuskoNeverLearnPixelTests.SCShareableContent
        typealias SCWindow = LuskoNeverLearnPixelTests.SCWindow
        typealias SCDisplay = LuskoNeverLearnPixelTests.SCDisplay
        static var image: CGImage { LuskoNeverLearnPixelTests.image }
        enum NotchSupport { static func isEnabled() -> Bool { false } }
        final class NotchService { static let shared = NotchService(); var captureVisibleWindowIDs: Set<CGWindowID> = [] }
        enum LuskoCoveredWindows {
            static var covered: Set<CGWindowID> = []
            static func covers(_ id: CGWindowID) -> Bool { covered.contains(id) }
            /// Answers for successive looks at the area; clear once they run out.
            static var looks: [Bool] = []
            static var asked: [(area: CGRect, except: Set<CGWindowID>)] = []
            static func onScreen(over area: CGRect, except: Set<CGWindowID>) -> Bool {
                asked.append((area, except))
                return looks.isEmpty ? false : looks.removeFirst()
            }
        }
        typealias SCContentFilter = LuskoNeverLearnPixelTests.SCContentFilter
        typealias SCStreamConfiguration = LuskoNeverLearnPixelTests.SCStreamConfiguration
        typealias SCScreenshotManager = LuskoNeverLearnPixelTests.SCScreenshotManager
        static func screenScale(for display: CGDirectDisplayID) -> CGFloat { 2 }
        static var reached: [String] = []
        enum LuskoWindowShadowHook {
            static func capture(_ id: CGWindowID, scale: CGFloat) async -> (image: CGImage, scale: CGFloat)? {
                reached.append("shadow"); return nil
            }
        }
        enum WindowPreviewProvider {
            static func captureViaWindowServer(_ id: CGWindowID) async -> CGImage? { reached.append("server"); return image }
        }
        struct Permissions { static let shared = Permissions(); let accessibility = false }
        static func onScreenWindows() -> [ScreenshotCapturePolicy.CaptureWindow] { reached.append("list"); return [] }
        static func accessibilityAttachedWindowIDs(targetWindowID: CGWindowID, ownerPID: pid_t,
                                                   candidateWindowIDs: [CGWindowID]) -> Set<CGWindowID>? { nil }
        static func captureAttached(_ plan: ScreenshotCapturePolicy.AttachedCapturePlan) async -> (image: CGImage, scale: CGFloat)? { nil }
        static func composeAttached(_ plan: ScreenshotCapturePolicy.AttachedCapturePlan,
                                    frames: [CGWindowID: CGRect]) async -> (image: CGImage, scale: CGFloat)? { nil }
        static func windowBounds(_ id: CGWindowID) -> CGRect? { nil }
        static func captureIndependentWindow(_ id: CGWindowID, scale: CGFloat) async -> CGImage? { nil }
    }

    enum Independent {
        typealias SCShareableContent = LuskoNeverLearnPixelTests.SCShareableContent
        typealias SCContentFilter = LuskoNeverLearnPixelTests.SCContentFilter
        typealias SCStreamConfiguration = LuskoNeverLearnPixelTests.SCStreamConfiguration
        typealias SCScreenshotManager = LuskoNeverLearnPixelTests.SCScreenshotManager
    }

    final class Recorder: @unchecked Sendable {
        typealias SCShareableContent = LuskoNeverLearnPixelTests.SCShareableContent
        typealias SCContentFilter = LuskoNeverLearnPixelTests.SCContentFilter
        typealias SCStream = LuskoNeverLearnPixelTests.SCStream
        typealias SCRunningApplication = LuskoNeverLearnPixelTests.SCRunningApplication
        enum LuskoCoveredWindows {
            static var running: Set<pid_t> = []
            static func runningProcesses() -> Set<pid_t> { running }
            static func processes(among apps: [(pid: pid_t, bundleID: String?)]) -> Set<pid_t> {
                RealCoveredWindows.processes(among: apps)
            }
        }
        typealias SCStreamConfiguration = LuskoNeverLearnPixelTests.SCStreamConfiguration
        let lifecycleLock = NSLock()
        var lifecycle = RecorderCaptureLifecycle()
        var stream: SCStream?
        let queue = DispatchQueue(label: "vorss.tests.never-learn.recorder")
        static func failure(for error: Error) -> RecorderFailure { .streamFailed }
        final class Delegate {
            var failures: [RecorderFailure] = []
            func captureEngine(_ engine: Recorder, didStopWith failure: RecorderFailure) { failures.append(failure) }
            var frames: [Kind] = []
            func captureEngine(_ engine: Recorder, didOutput sampleBuffer: CMSampleBuffer, of kind: Kind) { frames.append(kind) }
        }
        var delegate: Delegate?
        enum Kind { case video, systemAudio, microphone }
        typealias SCStreamOutputType = SCStream.Output
        static func carriesPixels(_ sampleBuffer: CMSampleBuffer) -> Bool { true }
        /// Stands for the real gate, which has checks of its own.
        final class LuskoRecordingGate {
            var area: CGRect?
            var owner: String?
            var leftOut: Set<pid_t> = []
            var replaced: [Set<pid_t>] = []
            var holds = false
            init(area: CGRect, leftOut: Set<pid_t>) { self.area = area; self.leftOut = leftOut }
            init(windowOwner: String) { owner = windowOwner }
            func filterReplaced(leftOut: Set<pid_t>, at time: CMTime) { replaced.append(leftOut) }
            func withholds(frameAt time: CMTime) -> Bool { holds }
        }
        var gate: LuskoRecordingGate?
    }

    final class Service {
        struct Strings { let audioDeviceChangedHUD = "device changed" }
        let strings = Strings()
    }

    final class Watch {
        static var coveredWindows: Set<CGWindowID> = []
        static var coveredArea = false
        static var said = 0
        static func isCovered(_ id: CGWindowID) -> Bool { coveredWindows.contains(id) }
        static func isCovered(over area: CGRect) -> Bool { coveredArea && area == CGRect(x: 1, y: 2, width: 3, height: 4) }
        static func sayCovered() { said += 1 }
        struct Target { var windowID: CGWindowID? }
        typealias NotchWatchTarget = Target
        var watchedArea = CGRect(x: 1, y: 2, width: 3, height: 4)
        var stops = 0
        func stop() { stops += 1 }
    }

    static func run(_ suite: TestSuite) {
        var finished = false
        Task { @MainActor in await checks(suite); finished = true }
        let deadline = Date().addingTimeInterval(10)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        suite.expect(finished, "the picture checks finish")
    }

    static let ownPID = NSRunningApplication.current.processIdentifier
    static let vault = SCRunningApplication(processID: 900_001, bundleIdentifier: "com.1password.1password")
    static let safari = SCRunningApplication(processID: 900_002, bundleIdentifier: "com.apple.Safari")

    @MainActor private static func checks(_ suite: TestSuite) async {
        windowRule(suite)
        await screenshots(suite)
        await recording(suite)
        await starting(suite)
        await frames(suite)
        await rejected(suite)
        frameGate(suite)
        written(suite)
        await oneWindow(suite)
        await appearing(suite)
        unreadable(suite)
        watching(suite)
    }

    private static func windowRule(_ suite: TestSuite) {
        let name = "vorss.tests.never-learn-pixels"
        guard let defaults = UserDefaults(suiteName: name) else { return suite.expect(false, "defaults suite") }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["com.example.bank"], forKey: "mixer.neverLearn.apps")
        func entry(pid: pid_t, x: CGFloat, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: ["X": x, "Y": CGFloat(0), "Width": CGFloat(100), "Height": CGFloat(100)]]
        }
        let owners: [pid_t: String] = [1: "com.apple.Safari", 2: "com.1password.1password", 3: "com.example.bank"]
        func windows(_ info: [[String: Any]]) -> [LuskoCoveredWindows.Window] {
            LuskoCoveredWindows.windows(from: info, app: { pid in owners[pid].map { .init(bundleID: $0) } })
        }
        let area = CGRect(x: 0, y: 0, width: 50, height: 50)
        func blocked(_ info: [[String: Any]]) -> Bool {
            LuskoCoveredWindows.overlaps(area, windows: windows(info), defaults: defaults)
        }
        suite.expect(!blocked([entry(pid: 1, x: 0)]), "an ordinary window over the area is read")
        suite.expect(blocked([entry(pid: 1, x: 0), entry(pid: 2, x: 40)]), "a password manager over part of it stops the reading")
        suite.expect(blocked([entry(pid: 3, x: 0)]), "so does a listed app")
        suite.expect(!blocked([entry(pid: 2, x: 60)]), "one beside the area does not")
        suite.expect(!blocked([entry(pid: 2, x: 0, alpha: 0)]), "nor an invisible one")
        suite.expect(LuskoCoveredWindows.processes(among: [(1, "com.apple.Safari"), (2, "com.1password.1password"),
                                                           (3, "com.example.bank"), (4, nil)], defaults: defaults) == [2, 3],
                     "only covered apps are left out of a recording")
    }

    @MainActor private static func screenshots(_ suite: TestSuite) async {
        let content = SCShareableContent(windows: [SCWindow(windowID: 1, owningApplication: vault),
                                                   SCWindow(windowID: 2, owningApplication: safari),
                                                   SCWindow(windowID: 3, owningApplication: nil)])
        let left = Screenshot.excludedOwnWindows(in: content, hideVorssaintWindows: false, protectedWindowIDs: [])
        suite.expect(left.map(\.windowID) == [1], "a display capture leaves out exactly the password manager's window")

        Screenshot.LuskoCoveredWindows.covered = [1]
        Screenshot.reached = []
        let refused = await Screenshot.captureWindow(1, scale: 2)
        suite.expect(refused == nil && Screenshot.reached.isEmpty, "a covered window is refused before any route is tried")
        let taken = await Screenshot.captureWindow(2, scale: 2)
        suite.expect(taken != nil && Screenshot.reached == ["shadow", "list", "server"], "an ordinary window is taken as before")

        SCShareableContent.onScreen = content
        SCScreenshotManager.taken = []
        let hidden = await Independent.captureIndependentWindow(1, scale: 2)
        let shown = await Independent.captureIndependentWindow(2, scale: 2)
        let nobody = await Independent.captureIndependentWindow(3, scale: 2)
        suite.expect(nobody == nil, "a window with no owner to ask is not pictured")
        suite.expect(hidden == nil && shown != nil && SCScreenshotManager.taken == [2],
                     "the ScreenCaptureKit window route pictures only the ordinary window")
    }

    @MainActor private static func recording(_ suite: TestSuite) async {
        let own = SCRunningApplication(processID: ownPID, bundleIdentifier: "cloud.noet.lusko")
        let content = SCShareableContent(windows: [SCWindow(windowID: 1, owningApplication: vault),
                                                   SCWindow(windowID: 2, owningApplication: safari),
                                                   SCWindow(windowID: 9, owningApplication: own)],
                                         applications: [own])
        func region(_ window: CGWindowID?) -> RecorderSupport.Region {
            RecorderSupport.Region(displayID: 1, windowID: window, pixelRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                                   anchorRect: .zero, scale: 2)
        }
        // The password manager is running with no window on screen: only the every-app list names it.
        let apps = [own, safari, vault]
        let display = Recorder.filter(for: region(nil), in: content, applications: apps, excluding: [])
        suite.expect(display?.leftOutApps == ["cloud.noet.lusko", "com.1password.1password"] && display?.exceptedWindows == [9],
                     "a display recording leaves out the password manager, and keeps Lusko's ordinary windows as before")
        suite.expect(Recorder.filter(for: region(1), in: content, applications: apps, excluding: []) == nil,
                     "recording a covered window is refused")
        suite.expect(Recorder.filter(for: region(2), in: content, applications: apps, excluding: [])?.window == 2,
                     "an ordinary window is recorded")

        // A password manager launched during the recording is added to the running stream's filter.
        let recorder = Recorder()
        let stream = SCStream()
        recorder.stream = stream
        let gate = Recorder.LuskoRecordingGate(area: .zero, leftOut: [])
        recorder.gate = gate
        stream.onUpdate = { recorder.lifecycleLock.withLock { recorder.stream = nil } }
        SCShareableContent.onScreen = content
        SCShareableContent.every = SCShareableContent(applications: apps)
        Recorder.LuskoCoveredWindows.running = [vault.processID]
        let watching = Task { await recorder.keepCoveredAppsOut(of: stream, region: region(nil), excluding: [], applied: []) }
        try? await Task.sleep(for: .milliseconds(200))
        recorder.lifecycleLock.withLock { recorder.stream = nil }
        await watching.value
        suite.expect(stream.filters.map(\.leftOutApps) == [["cloud.noet.lusko", "com.1password.1password"]],
                     "the filter is replaced, once")
        suite.expect(gate.replaced == [[vault.processID]], "and the frame check is told what it now leaves out")

        let quiet = SCStream()
        recorder.stream = quiet
        let idle = Task { await recorder.keepCoveredAppsOut(of: quiet, region: region(nil), excluding: [],
                                                            applied: [vault.processID]) }
        try? await Task.sleep(for: .milliseconds(100))
        recorder.lifecycleLock.withLock { recorder.stream = nil }
        await idle.value
        suite.expect(quiet.filters.isEmpty, "nothing new running changes nothing")
    }

    /// The watch for covered apps follows the filter that was built, not the region asked for.
    @MainActor private static func starting(_ suite: TestSuite) async {
        let own = SCRunningApplication(processID: ownPID, bundleIdentifier: "cloud.noet.lusko")
        SCShareableContent.onScreen = SCShareableContent(windows: [SCWindow(windowID: 2, owningApplication: safari),
                                                                   SCWindow(windowID: 9, owningApplication: own)],
                                                         applications: [own])
        SCShareableContent.every = SCShareableContent(applications: [own])
        func updates(window: CGWindowID) async -> Int {
            let recorder = Recorder()
            let region = RecorderSupport.Region(displayID: 1, windowID: window,
                                                pixelRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                                                anchorRect: .zero, scale: 2)
            Recorder.LuskoCoveredWindows.running = []
            let failure = await recorder.start(region: region, frameRate: 30, capturesSystemAudio: false,
                                               excludedWindowNumbers: [], willStartCapture: { _ in },
                                               isCancelled: { false })
            guard failure == nil, let stream = SCStream.last else { return -1 }
            // A password manager launches.
            SCShareableContent.every = SCShareableContent(applications: [own, vault])
            Recorder.LuskoCoveredWindows.running = [vault.processID]
            try? await Task.sleep(for: .milliseconds(150))
            recorder.lifecycleLock.withLock { recorder.stream = nil }
            SCShareableContent.every = SCShareableContent(applications: [own])
            return stream.filters.count
        }
        let fallback = await updates(window: 5)  // not on screen, so its display is recorded
        suite.expect(fallback == 1, "a display recording standing in for a window leaves out an app that launches: \(fallback)")
        let single = await updates(window: 2)
        suite.expect(single == 0, "a single window's stream is left alone: \(single)")
    }

    /// A filter macOS will not replace ends the recording, so the covered app is never recorded on.
    @MainActor private static func rejected(_ suite: TestSuite) async {
        let own = SCRunningApplication(processID: ownPID, bundleIdentifier: "cloud.noet.lusko")
        let region = RecorderSupport.Region(displayID: 1, windowID: nil, pixelRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                                            anchorRect: .zero, scale: 2)
        SCShareableContent.onScreen = SCShareableContent(windows: [SCWindow(windowID: 9, owningApplication: own)],
                                                         applications: [own])
        Recorder.LuskoCoveredWindows.running = [vault.processID]
        func record(listed: [SCRunningApplication]) async -> (stopped: Int, live: Bool, told: [RecorderFailure]) {
            SCShareableContent.every = SCShareableContent(applications: listed)
            let recorder = Recorder()
            let delegate = Recorder.Delegate()
            let stream = SCStream()
            stream.rejects = true
            recorder.delegate = delegate
            recorder.stream = stream
            _ = recorder.lifecycle.beginStart()
            _ = recorder.lifecycle.didStart()
            let watch = Task { await recorder.keepCoveredAppsOut(of: stream, region: region, excluding: [], applied: []) }
            try? await Task.sleep(for: .milliseconds(150))
            let live = recorder.lifecycleLock.withLock { recorder.stream != nil }
            recorder.lifecycleLock.withLock { recorder.stream = nil }
            await watch.value
            return (stream.stopped, live, delegate.failures)
        }
        let refused = await record(listed: [own, vault])
        suite.expect(refused.stopped == 1 && !refused.live && refused.told == [.neverLearn],
                     "a rejected filter update stops the stream and says why: \(refused)")
        let windowless = await record(listed: [own])
        suite.expect(windowless.stopped == 0 && windowless.live && windowless.told.isEmpty,
                     "a covered app with nothing to leave out yet does not end the recording: \(windowless)")

        let service = Service()
        suite.expect(service.unexpectedStopReason(.neverLearn, audioOnly: false)
                        == "Recording stopped: an app Lusko never learns from could not be left out."
                        || service.unexpectedStopReason(.neverLearn, audioOnly: false)
                        == "Aufnahme beendet: Eine App, von der Lusko nie lernt, ließ sich nicht ausblenden.",
                     "the saved recording comes with the reason")
        suite.expect(service.unexpectedStopReason(.audioDeviceChanged, audioOnly: true) == "device changed"
                        && service.unexpectedStopReason(.streamFailed, audioOnly: false) == nil,
                     "other endings say what they said before")
    }

    /// The real frame check, with the window list given to it.
    private static func frameGate(_ suite: TestSuite) {
        var list: [[String: Any]]? = []
        func entry(pid: pid_t, x: CGFloat = 0) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid,
             kCGWindowBounds as String: ["X": x, "Y": CGFloat(0), "Width": CGFloat(100), "Height": CGFloat(100)]]
        }
        let owners: [pid_t: String] = [1: "com.apple.Safari", 2: "com.1password.1password"]
        list = [entry(pid: 1), entry(pid: 8)]  // 8 is a helper tool nobody can name
        let gate = LuskoRecordingGate(area: CGRect(x: 0, y: 0, width: 50, height: 50), leftOut: [],
                                      entries: { list }, app: { pid in owners[pid].map { .init(bundleID: $0) } })
        func held(_ at: Double = 10) -> Bool { gate.withholds(frameAt: CMTime(seconds: at, preferredTimescale: 600)) }
        suite.expect(!held(), "ordinary windows are recorded, and a tool that was there from the start")
        list = [entry(pid: 1), entry(pid: 2, x: 40)]
        suite.expect(held(), "a password manager that appears holds the frame back")
        list = [entry(pid: 2, x: 60)]
        suite.expect(!held(), "one outside the recorded area does not")
        list = [entry(pid: 9)]
        suite.expect(held(), "an owner that appears and cannot be named does")
        list = nil
        suite.expect(held(), "so does a window list that cannot be read")
        list = [entry(pid: 2)]
        gate.filterReplaced(leftOut: [2], at: CMTime(seconds: 20, preferredTimescale: 600))
        suite.expect(held(19), "a frame from before the filter changed may still show the window")
        suite.expect(!held(21), "after it, the filter has left the window out")
        list = [entry(pid: 1)]
        suite.expect(!LuskoRecordingGate(windowOwner: "com.apple.Safari").withholds(frameAt: .zero)
                        && LuskoRecordingGate(windowOwner: "com.1password.1password").withholds(frameAt: .zero),
                     "one window's recording is checked by its owner")
        suite.expect(LuskoNeverLearn.isPasswordManager("2BUA8C4S2C.com.agilebits.onepassword4-helper")
                        && LuskoNeverLearn.isPasswordManager("2BUA8C4S2C.com.1password.browser-helper")
                        && LuskoNeverLearn.isPasswordManager("LTZ2PFU5D6.com.bitwarden.desktop"),
                     "a helper with its team in front is its password manager")
        suite.expect(!LuskoNeverLearn.isPasswordManager("2BUA8C4S2C.com.example.app")
                        && !LuskoNeverLearn.isPasswordManager("com.example.com.agilebits.thing"),
                     "only a team id is taken off the front")
    }

    /// The stream callback writes no frame the check holds back.
    private static func written(_ suite: TestSuite) {
        let recorder = Recorder()
        let stream = SCStream()
        let delegate = Recorder.Delegate()
        let gate = Recorder.LuskoRecordingGate(area: .zero, leftOut: [])
        recorder.stream = stream
        recorder.delegate = delegate
        recorder.gate = gate
        _ = recorder.lifecycle.beginStart()
        _ = recorder.lifecycle.didStart()
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var buffer: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: nil, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                             sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
        guard let buffer else { return suite.expect(false, "a sample buffer") }
        recorder.stream(stream, didOutputSampleBuffer: buffer, of: .screen)
        suite.expect(delegate.frames == [.video], "a clear frame is written")
        gate.holds = true
        recorder.stream(stream, didOutputSampleBuffer: buffer, of: .screen)
        suite.expect(delegate.frames == [.video], "a held frame is not")
        recorder.stream(stream, didOutputSampleBuffer: buffer, of: .audio)
        suite.expect(delegate.frames == [.video, .systemAudio], "sound goes on")
    }

    /// A single window's recording: the check it starts with, and its end when the app is listed.
    @MainActor private static func oneWindow(_ suite: TestSuite) async {
        let own = SCRunningApplication(processID: ownPID, bundleIdentifier: "cloud.noet.lusko")
        SCShareableContent.onScreen = SCShareableContent(windows: [SCWindow(windowID: 2, owningApplication: safari),
                                                                   SCWindow(windowID: 9, owningApplication: own)],
                                                         applications: [own])
        SCShareableContent.every = SCShareableContent(applications: [own, vault])
        let kept = UserDefaults.standard.object(forKey: LuskoNeverLearn.appsKey)
        UserDefaults.standard.removeObject(forKey: LuskoNeverLearn.appsKey)
        defer { UserDefaults.standard.set(kept, forKey: LuskoNeverLearn.appsKey) }
        func start(window: CGWindowID?) async -> (Recorder, SCStream, Recorder.Delegate)? {
            let recorder = Recorder()
            let delegate = Recorder.Delegate()
            recorder.delegate = delegate
            let region = RecorderSupport.Region(displayID: 1, windowID: window,
                                                pixelRect: CGRect(x: 20, y: 40, width: 64, height: 64),
                                                anchorRect: .zero, scale: 2)
            Recorder.LuskoCoveredWindows.running = []
            let failure = await recorder.start(region: region, frameRate: 30, capturesSystemAudio: false,
                                               excludedWindowNumbers: [], willStartCapture: { _ in },
                                               isCancelled: { false })
            guard failure == nil, let stream = SCStream.last else { return nil }
            return (recorder, stream, delegate)
        }
        guard let area = await start(window: nil), let stoodIn = await start(window: 5),
              let single = await start(window: 2) else { return suite.expect(false, "the recordings start") }
        suite.expect(area.0.gate?.area == CGRect(x: 2010, y: 20, width: 32, height: 32)
                        && area.0.gate?.leftOut == [vault.processID], "an area's frames are checked over that area")
        suite.expect(stoodIn.0.gate?.area == CGRect(x: 2000, y: 0, width: 1000, height: 800),
                     "a display standing in for a window is checked whole")
        suite.expect(single.0.gate?.owner == "com.apple.Safari", "a window's frames are checked by its owner")
        try? await Task.sleep(for: .milliseconds(100))
        suite.expect(single.1.stopped == 0, "it records on while its app is not listed")
        UserDefaults.standard.set(["com.apple.Safari"], forKey: LuskoNeverLearn.appsKey)
        let deadline = Date().addingTimeInterval(2)
        while single.2.failures.isEmpty && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        suite.expect(single.1.stopped == 1 && single.2.failures == [.neverLearn],
                     "listing its app ends the recording and says why: \(single.2.failures)")
        for other in [area, stoodIn] { other.0.lifecycleLock.withLock { other.0.stream = nil } }
    }

    /// A covered window that appears between choosing what to leave out and the picture.
    @MainActor private static func appearing(_ suite: TestSuite) async {
        SCShareableContent.onScreen = SCShareableContent(windows: [SCWindow(windowID: 1, owningApplication: vault),
                                                                   SCWindow(windowID: 2, owningApplication: safari)])
        Screenshot.LuskoCoveredWindows.asked = []
        Screenshot.LuskoCoveredWindows.looks = []
        let clear = await Screenshot.captureDisplay(1, includePointer: false, hideVorssaintWindows: false,
                                                    protectedWindowIDs: [])
        let ask = Screenshot.LuskoCoveredWindows.asked.first
        suite.expect(clear != nil && ask?.area == CGRect(x: 2000, y: 0, width: 1000, height: 800) && ask?.except == [1, 2],
                     "after the picture, the display is looked over for windows that were not listed")
        Screenshot.LuskoCoveredWindows.looks = [true]
        let spoiled = await Screenshot.captureDisplay(1, includePointer: false, hideVorssaintWindows: false,
                                                      protectedWindowIDs: [])
        suite.expect(spoiled == nil, "a covered window that arrived throws the picture away")
    }

    /// A region session keeps one filter, so each frame is checked.
    @MainActor private static func frames(_ suite: TestSuite) async {
        SCShareableContent.onScreen = SCShareableContent(windows: [SCWindow(windowID: 1, owningApplication: vault)])
        let session = await Screenshot.prepareDisplayRegion(displayID: 1, pixelRect: CGRect(x: 20, y: 40, width: 200, height: 100),
                                                            includePointer: false, hideVorssaintWindows: false,
                                                            protectedWindowIDs: [])
        guard let session else { return suite.expect(false, "a region session starts") }
        Screenshot.LuskoCoveredWindows.asked = []
        Screenshot.LuskoCoveredWindows.looks = []
        let clear = await session.image()
        let ask = Screenshot.LuskoCoveredWindows.asked.first
        suite.expect(clear != nil && ask?.area == CGRect(x: 2010, y: 20, width: 100, height: 50) && ask?.except == [1],
                     "a frame is taken after looking over its own area, past the windows already left out")
        SCScreenshotManager.taken = []
        Screenshot.LuskoCoveredWindows.looks = [true]
        let arrived = await session.image()
        suite.expect(arrived == nil && SCScreenshotManager.taken.isEmpty, "no picture while a covered window is over the area")
        Screenshot.LuskoCoveredWindows.looks = [false, true]
        let during = await session.image()
        suite.expect(during == nil && SCScreenshotManager.taken.count == 1, "one that arrives during the picture discards it")
    }

    private static func unreadable(_ suite: TestSuite) {
        let area = CGRect(x: 0, y: 0, width: 50, height: 50)
        func app(_ pid: pid_t) -> LuskoCoveredWindows.App? {
            switch pid {
            case 1: return .init(bundleID: "com.apple.Safari")
            case 2: return .init(bundleID: nil)
            default: return nil
            }
        }
        func entry(pid: pid_t?, owner: String = "Some App") -> [String: Any] {
            var entry: [String: Any] = [kCGWindowOwnerName as String: owner,
                                        kCGWindowBounds as String: ["X": CGFloat(0), "Y": CGFloat(0),
                                                                    "Width": CGFloat(100), "Height": CGFloat(100)]]
            entry[kCGWindowOwnerPID as String] = pid
            return entry
        }
        func refuses(_ entries: [[String: Any]]?) -> Bool { LuskoCoveredWindows.refuses(entries: entries, app: app) }
        func blocks(_ entries: [[String: Any]]?) -> Bool { LuskoCoveredWindows.blocks(area, entries: entries, app: app) }
        suite.expect(refuses(nil) && blocks(nil), "no window list refuses")
        suite.expect(refuses([]), "a window the list does not have is refused")
        suite.expect(!blocks([]), "an empty screen is read")
        suite.expect(refuses([entry(pid: nil)]) && blocks([entry(pid: nil)]), "no owner process refuses")
        suite.expect(refuses([entry(pid: 3)]) && blocks([entry(pid: 3)]), "an owner that cannot be asked refuses")
        suite.expect(!refuses([entry(pid: 1)]) && !blocks([entry(pid: 1)]), "an ordinary app is taken")
        suite.expect(!refuses([entry(pid: 2)]) && !blocks([entry(pid: 2)]), "so is an app with no bundle id")
        let server = entry(pid: 3, owner: "Window Server")
        suite.expect(!refuses([server]) && !blocks([server]), "the menu bar's owner is not an app and blocks nothing")
    }

    @MainActor private static func watching(_ suite: TestSuite) {
        Watch.coveredWindows = [1]
        Watch.said = 0
        let watch = Watch()
        suite.expect(!watch.withholdsReading(of: .init(windowID: 2)) && watch.stops == 0, "an ordinary window is read")
        suite.expect(watch.withholdsReading(of: .init(windowID: 1)) && watch.stops == 1 && Watch.said == 1,
                     "a watched window that is covered ends the watch and says why")
        Watch.coveredArea = false
        suite.expect(!watch.withholdsReading(of: .init(windowID: nil)), "a clear area is read")
        Watch.coveredArea = true
        suite.expect(watch.withholdsReading(of: .init(windowID: nil)) && watch.stops == 1,
                     "a covered window over the area skips the reading and keeps watching")
    }
}
