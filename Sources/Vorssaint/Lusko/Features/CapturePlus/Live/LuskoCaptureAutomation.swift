// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G4. The engine behind Capture+'s AppleScript commands and its
// window hotkey (docs/lusko/WPG-SHOTTR.md section 21). APP-ONLY.
//
// Everything decided is decided in `LuskoCaptureCommand.swift` (pure, tested);
// this file starts upstream's own capture paths, waits for the picture to come
// back through the `LuskoCaptureHook` seam, runs the caller's `then` actions in
// order, and hands the scripting layer a result string.
//
// One scripted capture at a time. A second command while one is waiting is an
// error, not a queue: the first may be sitting on a selection overlay.

import AppKit

@MainActor
final class LuskoCaptureAutomation {
    static let shared = LuskoCaptureAutomation()

    typealias Completion = (Result<String, LuskoCommandError>) -> Void

    private struct Pending {
        let id: String
        let plan: LuskoCapturePlan
        let completion: Completion
        let startedAt: Date
        var watchdog: LuskoCaptureWatchdog
        var countingDown = false
        var captureBegan = false
        var windowInFlight = false
    }

    private var pending: Pending?
    private var startWork: DispatchWorkItem?
    private var ticker: Timer?
    private var poller: Timer?
    /// The most recent capture, kept only while scripting is on, so `send last
    /// capture` has something to send without reading the disk.
    private var lastSource: LuskoSendSource?

    private var service: LuskoCapturePlusService { LuskoCapturePlusService.shared }
    private var strings: ScreenshotFeatureStrings { FeatureStrings.screenshot(L10n.shared.language) }

    private init() {}

    // MARK: Installation

    /// Idempotent. Also called when a scripted capture starts, so a capture never
    /// depends on `sync()` having run since the feature was installed.
    private func installHook() {
        LuskoCaptureHook.onCapture = { image, scale, rect in
            MainActor.assumeIsolated { LuskoCaptureAutomation.shared.handle(image, scale, rect) }
        }
    }

    func sync() {
        let installed = service.isInstalled
        if installed {
            installHook()
        } else {
            LuskoCaptureHook.onCapture = nil
        }
        if !installed || !service.config.automation.enabled {
            lastSource = nil
            if pending != nil {
                finish(.failure(LuskoAutomationGate.refusal(
                    installed: installed, automation: service.config.automation, sends: false)
                    ?? LuskoCommandError(message: "Scripting was turned off.")))
            }
        }
    }

    // MARK: Entry points

    /// Runs a capture command. `completion` is called once, on the main thread.
    func capture(kind: LuskoCaptureKind, arguments: CaptureArguments, completion: @escaping Completion) {
        let config = service.config
        let prepared = LuskoCaptureCommand.prepare(
            kind: kind, installed: service.isInstalled, config: config, delay: arguments.delay,
            then: arguments.actions, destination: arguments.destination, windowID: arguments.windowID,
            app: arguments.app, title: arguments.title, shadow: arguments.shadow, scroll: arguments.scroll)
        let plan: LuskoCapturePlan
        switch prepared {
        case .failure(let error):
            completion(.failure(error))
            return
        case .success(let value):
            plan = value
        }
        guard pending == nil else {
            completion(.failure(LuskoCommandError(message: "Another scripted capture is still waiting.")))
            return
        }
        guard LuskoScreenshotTool.ready else {
            completion(.failure(LuskoCommandError(message: "The Screenshot tool is not installed in Lusko.")))
            return
        }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            completion(.failure(LuskoCommandError(message: "Lusko needs Screen Recording permission to capture.")))
            return
        }
        let userDelay = ScreenshotSupport.sanitizedDelay(UserDefaults.standard.integer(forKey: DefaultsKey.screenshotDelay))
        let watchdog = LuskoCaptureWatchdog(
            idleLimit: LuskoCaptureWatchdog.idleLimit(kind: kind, userDelaySeconds: userDelay),
            overallLimit: 600)
        installHook()
        var entry = Pending(id: UUID().uuidString, plan: plan, completion: completion, startedAt: Date(), watchdog: watchdog)
        if plan.delaySeconds > 0 { entry.countingDown = true }
        pending = entry
        startPolling()
        if plan.delaySeconds > 0 {
            beginCountdown(seconds: plan.delaySeconds)
        } else {
            beginCapture()
        }
    }

    struct CaptureArguments {
        var delay: Int?
        var actions: [String]?
        var destination: String?
        var windowID: Int?
        var app: String?
        var title: String?
        var shadow: String?
        var scroll: LuskoScrollRequest?
    }

    /// The window hotkey: the frontmost window, through the ordinary route (the
    /// person's own default action), no script involved.
    func captureFrontmostWindowFromHotkey() {
        guard service.isInstalled, pending == nil else { return }
        guard LuskoScreenshotTool.ready, Permissions.shared.screenRecording else {
            if LuskoScreenshotTool.ready { Permissions.shared.requestScreenRecording() }
            return
        }
        Task { @MainActor in
            if case .failure(let error) = await self.grabWindow(.frontmost) {
                QuickToolHUD.show(icon: "macwindow", message: error.message)
            }
        }
    }

    // MARK: Delay

    private func beginCountdown(seconds: Int) {
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + TimeInterval(seconds)
        QuickToolHUD.showCountdown(seconds)
        ticker = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let left = LuskoCaptureCountdown.secondsLeft(deadline: deadline, now: ProcessInfo.processInfo.systemUptime)
                if left > 0 { QuickToolHUD.showCountdown(left) }
            }
        }
        RunLoop.main.add(ticker!, forMode: .common)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pending != nil else { return }
                self.ticker?.invalidate()
                self.ticker = nil
                self.pending?.countingDown = false
                self.beginCapture()
            }
        }
        startWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(seconds * 1000), execute: work)
    }

    // MARK: Start

    private func beginCapture() {
        guard var entry = pending else { return }
        entry.captureBegan = true
        pending = entry
        switch entry.plan.kind {
        case .area:
            ScreenshotService.shared.capture()
        case .repeatArea:
            LuskoCaptureHook.repeatRequested = true
            ScreenshotService.shared.capture()
        case .fullScreen:
            ScreenshotService.shared.captureFullScreen()
        case .scrolling:
            // G7: the next scrolling capture reads this once, when the region is picked.
            LuskoScrollHook.request = entry.plan.scroll
            ScreenshotService.shared.captureScrolling()
        case .window:
            pending?.windowInFlight = true
            let selector = entry.plan.window
            let shadow = entry.plan.windowShadow
            Task { @MainActor in
                LuskoWindowShadowHook.override = shadow
                let outcome = await self.grabWindow(selector)
                LuskoWindowShadowHook.override = nil
                self.pending?.windowInFlight = false
                if case .failure(let error) = outcome { self.finish(.failure(error)) }
            }
        }
    }

    // MARK: Waiting

    private func startPolling() {
        poller?.invalidate()
        poller = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { LuskoCaptureAutomation.shared.pollOnce() }
        }
        RunLoop.main.add(poller!, forMode: .common)
    }

    private func pollOnce() {
        guard var entry = pending else {
            stopTimers()
            return
        }
        let active = entry.countingDown || entry.windowInFlight || !entry.captureBegan
            || ScreenshotSelectionController.isSessionOnScreen
            || QuickToolHUD.currentScrollingWindowNumber != nil
        let verdict = entry.watchdog.observe(active: active, elapsed: Date().timeIntervalSince(entry.startedAt))
        pending = entry
        if verdict != .keepWaiting {
            var sentence = LuskoCaptureWatchdog.sentence(for: verdict, kind: entry.plan.kind)
            // G7: an automatic scrolling capture that ended with nothing to keep says why.
            if verdict == .cancelled, entry.plan.kind == .scrolling, let notice = LuskoScrollHook.takeNotice() {
                sentence = notice
            }
            finish(.failure(LuskoCommandError(message: sentence)))
        }
    }

    private func stopTimers() {
        poller?.invalidate()
        poller = nil
        ticker?.invalidate()
        ticker = nil
        startWork?.cancel()
        startWork = nil
    }

    /// Ends the pending command with `result`. Safe to call when nothing waits.
    private func finish(_ result: Result<String, LuskoCommandError>) {
        guard let entry = pending else { return }
        pending = nil
        stopTimers()
        LuskoCaptureHook.repeatRequested = false
        LuskoScrollHook.request = nil
        entry.completion(result)
    }

    // MARK: The picture arrives

    /// `ScreenshotService.route`'s first line. Returns true when the actions ran
    /// here and upstream's default action must not.
    private func handle(_ image: CGImage, _ scale: CGFloat, _ rect: CGRect) -> Bool {
        guard service.isInstalled, service.config.automation.enabled else { return false }
        lastSource = LuskoSendSource(image: image, scale: scale)
        guard let entry = pending, entry.captureBegan else { return false }
        pending = nil
        stopTimers()
        LuskoCaptureHook.repeatRequested = false
        LuskoScrollHook.request = nil
        let capture = ScreenshotSelectionController.Capture(image: image, scale: scale, anchorRect: rect)
        let summary = LuskoCaptureReply.Captured(
            id: entry.id, kind: entry.plan.kind, width: image.width, height: image.height,
            path: nil, link: nil, actions: entry.plan.actions,
            note: entry.plan.kind == .scrolling ? LuskoScrollHook.takeNotice() : nil)
        guard !entry.plan.actions.isEmpty else {
            entry.completion(.success(LuskoCaptureReply.captured(summary)))
            return false
        }
        RecentCaptureService.shared.recordScreenshot(capture)
        Task { @MainActor in
            let result = await self.perform(entry.plan, on: capture, summary: summary)
            entry.completion(result)
        }
        return true
    }

    // MARK: then

    private func perform(_ plan: LuskoCapturePlan, on capture: ScreenshotSelectionController.Capture,
                         summary: LuskoCaptureReply.Captured) async -> Result<String, LuskoCommandError> {
        var reply = summary
        var done: [LuskoCaptureAction] = []
        func fail(_ step: LuskoCaptureAction, _ reason: String) -> Result<String, LuskoCommandError> {
            .failure(LuskoCommandError(message: LuskoCaptureReply.failure(step: step.rawValue, reason: reason, completed: done)))
        }
        for action in plan.actions {
            switch action {
            case .copy:
                guard copy(capture) else { return fail(.copy, "the picture could not be put on the clipboard") }
            case .save:
                switch save(capture) {
                case .success(let url): reply.path = url.path
                case .failure(let error): return fail(.save, error.message)
                }
            case .edit:
                ScreenshotService.shared.openEditor(with: capture)
            case .pin:
                ScreenshotPinController.shared.pin(image: capture.image, scale: capture.scale)
            case .thumbnail:
                ScreenshotService.shared.restorePreview(capture)
            case .send:
                // The switches are read again here: the person may have turned
                // sending off while a delay or an area pick was running.
                let config = service.config
                if let refusal = LuskoAutomationGate.refusal(installed: service.isInstalled,
                                                             automation: config.automation, sends: true) {
                    return fail(.send, refusal.message)
                }
                guard let id = plan.destinationID, let destination = config.destination(id: id) else {
                    return fail(.send, "the destination was removed")
                }
                let outcome = await send(LuskoSendSource(image: capture.image, scale: capture.scale), to: destination)
                switch Self.describe(outcome) {
                case .success(let sent):
                    if let path = sent.path { reply.path = path }
                    if let link = sent.link { reply.link = link }
                case .failure(let error): return fail(.send, error.message)
                }
            }
            done.append(action)
        }
        return .success(LuskoCaptureReply.captured(reply))
    }

    private func flatten(_ capture: ScreenshotSelectionController.Capture) -> ScreenshotRenderer.Export? {
        ScreenshotRenderer.renderExport(
            baseImage: capture.image, annotations: [], blurSources: .none, scale: capture.scale,
            annotationShadowsEnabled: false, watermark: ScreenshotSupport.WatermarkStyle(), watermarkImage: nil,
            style: ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0), fill: .none,
            downscaleTo1x: UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale))
    }

    private func copy(_ capture: ScreenshotSelectionController.Capture) -> Bool {
        guard let export = flatten(capture),
              ScreenshotEditorController.copyImage(export, fileNamePrefix: strings.fileNamePrefix) else { return false }
        QuickToolHUD.show(icon: "camera.viewfinder", message: strings.copiedHUD)
        return true
    }

    /// Writes to the Screenshot tool's own save folder, under its naming pattern.
    private func save(_ capture: ScreenshotSelectionController.Capture) -> Result<URL, LuskoCommandError> {
        guard let export = flatten(capture),
              let data = ScreenshotRenderer.pngData(from: export.image, scale: export.scale) else {
            return .failure(LuskoCommandError(message: "the picture could not be encoded"))
        }
        let (url, consumedNumber) = ScreenshotService.saveDestination(strings: strings)
        do {
            try LuskoOutputHook.write(data, to: url, scale: export.scale)   // G5: JPEG when the setting says so
            ScreenshotSupport.markAsScreenCapture(url)
            QuickToolHUD.show(icon: "camera.viewfinder",
                              message: String(format: strings.savedHUDFormat, url.deletingLastPathComponent().lastPathComponent))
            return .success(url)
        } catch {
            if let consumedNumber { ScreenshotService.rewindNumberSequence(toReuse: consumedNumber) }
            return .failure(LuskoCommandError(message: "the file could not be written"))
        }
    }

    /// Through the same entry the Send menu uses, so the destination's own rules
    /// apply unchanged (the MEGA first-link confirmation is a modal alert there).
    private func send(_ source: LuskoSendSource, to destination: LuskoDestination) async -> LuskoSendOutcome {
        await withCheckedContinuation { continuation in
            service.send(source, to: destination) { continuation.resume(returning: $0) }
        }
    }

    struct Sent { var path: String?; var link: String? }

    static func describe(_ outcome: LuskoSendOutcome) -> Result<Sent, LuskoCommandError> {
        switch outcome {
        case .saved(let url): return .success(Sent(path: url.path, link: nil))
        case .uploaded(let folder, let link): return .success(Sent(path: "mega:" + folder, link: link))
        case .failed(let failure):
            return .failure(LuskoCommandError(message: LuskoCapturePlusStrings.reason(failure)))
        }
    }

    // MARK: Send last capture

    func sendLastCapture(destination: String?, completion: @escaping Completion) {
        let config = service.config
        if let refusal = LuskoAutomationGate.refusal(installed: service.isInstalled, automation: config.automation, sends: false)
            ?? LuskoAutomationGate.refusal(installed: service.isInstalled, automation: config.automation, sends: true) {
            completion(.failure(refusal))
            return
        }
        let target: LuskoDestination
        switch LuskoCaptureCommand.resolveDestination(named: destination, in: config) {
        case .failure(let error):
            completion(.failure(error))
            return
        case .success(let found): target = found
        }
        let history = RecentCaptureService.shared
        guard let source = lastSource ?? history.entries.first(where: { $0.kind == .screenshot }).flatMap(history.luskoSendSource(for:)) else {
            completion(.failure(LuskoCommandError(message: "There is no capture to send yet.")))
            return
        }
        Task { @MainActor in
            switch Self.describe(await self.send(source, to: target)) {
            case .success(let sent): completion(.success(LuskoCaptureReply.sendResult(path: sent.path, link: sent.link)))
            case .failure(let error):
                completion(.failure(LuskoCommandError(
                    message: LuskoCaptureReply.failure(step: "send", reason: error.message, completed: []))))
            }
        }
    }

    // MARK: Lists

    func listDestinations() -> Result<String, LuskoCommandError> {
        let config = service.config
        if let refusal = LuskoAutomationGate.refusal(installed: service.isInstalled, automation: config.automation, sends: false) {
            return .failure(refusal)
        }
        return .success(LuskoCaptureReply.destinations(config))
    }

    func listCaptures(limit: Int?) -> Result<String, LuskoCommandError> {
        let config = service.config
        if let refusal = LuskoAutomationGate.refusal(installed: service.isInstalled, automation: config.automation, sends: false) {
            return .failure(refusal)
        }
        let items = RecentCaptureService.shared.entries.map { entry -> LuskoCaptureReply.Recent in
            let scale = entry.scale ?? 1
            let width = entry.anchorWidth.map { Int(($0 * scale).rounded()) }
            let height = entry.anchorHeight.map { Int(($0 * scale).rounded()) }
            return LuskoCaptureReply.Recent(
                id: entry.id.uuidString, kind: entry.kind.rawValue, created: entry.createdAt,
                width: (width ?? 0) > 0 ? width : nil, height: (height ?? 0) > 0 ? height : nil,
                path: entry.kind == .recording ? entry.recordingPath : nil)
        }
        return .success(LuskoCaptureReply.recent(items, limit: limit))
    }

    // MARK: Open an image

    func openImage(path: String?, clipboard: Bool, inspector: Bool) -> Result<String, LuskoCommandError> {
        let config = service.config
        if let refusal = LuskoAutomationGate.refusal(installed: service.isInstalled, automation: config.automation, sends: false) {
            return .failure(refusal)
        }
        guard LuskoScreenshotTool.ready else {
            return .failure(LuskoCommandError(message: "The Screenshot tool is not installed in Lusko."))
        }
        let source = LuskoOpenImage.source(path: path, clipboard: clipboard,
                                           home: NSHomeDirectory(), facts: Self.facts(of:))
        switch source {
        case .failure(let error):
            return .failure(error)
        case .success(.file(let resolved)):
            let url = URL(fileURLWithPath: resolved)
            if inspector {
                DispatchQueue.global(qos: .userInitiated).async {
                    let capture = autoreleasepool { NSImage(contentsOf: url).flatMap { ScreenshotService.imageCapture(from: $0) } }
                    DispatchQueue.main.async {
                        guard let capture else { NSSound.beep(); return }
                        LuskoInspectorWindowController.open(image: capture.image, scale: capture.scale)
                    }
                }
            } else {
                ScreenshotService.shared.editImage(at: url)
            }
            return .success(resolved)
        case .success(.clipboard):
            guard let image = NSImage(pasteboard: NSPasteboard.general),
                  let capture = ScreenshotService.imageCapture(from: image) else {
                return .failure(LuskoCommandError(message: "There is no image on the clipboard."))
            }
            if inspector {
                LuskoInspectorWindowController.open(image: capture.image, scale: capture.scale)
            } else {
                ScreenshotService.shared.openEditor(with: capture)
            }
            return .success("clipboard")
        }
    }

    nonisolated static func facts(of path: String) -> LuskoFileFacts {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return LuskoFileFacts(exists: false, isRegularFile: false, size: 0)
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
        return LuskoFileFacts(exists: true, isRegularFile: !isDirectory.boolValue, size: size)
    }

    // MARK: Window capture

    /// Captures one window and feeds it to upstream's route (which, for a scripted
    /// capture, reaches `handle` first).
    private func grabWindow(_ selector: LuskoWindowSelector) async -> Result<Void, LuskoCommandError> {
        let windows: [LuskoFloatWindowInfo]
        do {
            windows = try await LuskoFloatCapture.windows(backingScale: LuskoFloatService.placement(of:))
        } catch {
            return .failure(LuskoCommandError(message: "Lusko could not list windows."))
        }
        // Windows Lusko itself refuses to float (its own, password managers) are
        // refused here too, and are left out of every match so a script cannot
        // learn their titles.
        let ownBundle = Bundle.main.bundleIdentifier ?? ""
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let allowed = windows.filter {
            LuskoFloatPolicy.mayFloat($0.facts, ownBundleID: ownBundle, ownPID: ownPID) == .allowed
                && !LuskoNeverLearn.covers($0.candidate.bundleID)
        }
        let chosen: LuskoFloatWindowInfo?
        if let id = selector.windowID {
            if windows.contains(where: { $0.id == id }), !allowed.contains(where: { $0.id == id }) {
                return .failure(LuskoCommandError(message: "That window cannot be captured. It belongs to Lusko or to an app that holds credentials."))
            }
            chosen = allowed.first { $0.id == id }
        } else if let app = selector.app {
            let nameable = allowed.map {
                LuskoFloatNameable(windowID: $0.id, appName: $0.appName, bundleID: $0.candidate.bundleID,
                                   title: $0.candidate.title, isOnScreen: $0.isOnScreen)
            }
            chosen = LuskoFloatControl.match(app: app, title: selector.title, in: nameable)
                .flatMap { matched in allowed.first { $0.id == matched } }
        } else {
            guard let front = LuskoFloatService.shared.frontmostWindowID() else {
                return .failure(LuskoCommandError(message: "There is no frontmost window to capture."))
            }
            if windows.contains(where: { $0.id == front }), !allowed.contains(where: { $0.id == front }) {
                return .failure(LuskoCommandError(message: "That window cannot be captured. It belongs to Lusko or to an app that holds credentials."))
            }
            chosen = allowed.first { $0.id == front }
        }
        guard let info = chosen else {
            return .failure(LuskoCommandError(message: "No matching window."))
        }
        let frame = info.scWindow.frame
        let scale = LuskoFloatService.placement(of: frame).scale
        guard let shot = await ScreenshotCaptureEngine.captureWindow(CGWindowID(info.id), scale: scale) else {
            return .failure(LuskoCommandError(message: "The window could not be captured."))
        }
        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
        let anchor = CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
        ScreenshotService.shared.receiveUnifiedCapture(
            ScreenshotSelectionController.Capture(image: shot.image, scale: shot.scale, anchorRect: anchor))
        return .success(())
    }
}
