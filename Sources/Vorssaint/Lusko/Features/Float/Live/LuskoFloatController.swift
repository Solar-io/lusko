// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. One float: its panel, its stream, its state (docs/lusko/WPF-FLOAT.md
// §4.2, §4.4). APP-ONLY. All decisions about WHICH state follow WHICH event are
// in the pure `LuskoFloatState.advance`; this file only feeds it events and
// acts on the result.

import AppKit
import os
import ScreenCaptureKit

@MainActor
final class LuskoFloatController: NSObject, NSWindowDelegate {
    private(set) var record: LuskoFloatRecord
    let model = LuskoFloatModel()
    private(set) var panel: LuskoFloatPanel!

    private unowned let service: LuskoFloatService
    private var stream: LuskoFloatStream?
    private var sourceWindow: SCWindow?
    private var sourcePID: pid_t = 0
    private var sessionWindowID: UInt32?
    private var streak = LuskoFloatFramePolicy.ProtectedStreak()
    private var lastFrame: LuskoFloatFrame?
    private var supervisor: Timer?
    private var starting = false
    private var resolving = false
    private var retryNotBefore = Date.distantPast
    private var protectedProbeTicks = 0
    private var saveWork: DispatchWorkItem?
    private var spaceObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?
    private var startedAt: Date?
    private var firstFrameLogged = false
    // V2 glue and portal state.
    private var glue = LuskoFloatGlue.Sync()
    private var glueDriver: LuskoFloatGlueDriver?
    private var glueLive = false
    private var glueRetryNotBefore = Date.distantPast
    private var sourceFullScreen = false
    private var portalEngaged = false
    private var activationObserver: NSObjectProtocol?
    private var replayTask: Task<Void, Never>?
    /// The window the float is bound to, and the one the policy took away, kept so that allowing it brings it back.
    private var boundInfo: LuskoFloatWindowInfo?
    private var withheld: LuskoFloatWindowInfo?
    // Category "float" is what Tools/lusko-wpf-live-check.sh reads back.
    private static let log = Logger(subsystem: LuskoConfigPaths.logSubsystem, category: "float")

    var id: String { record.id }
    /// The window this float is bound to in this launch, if any.
    var boundWindowID: UInt32? { sessionWindowID }
    var state: LuskoFloatState { model.state }

    init(record: LuskoFloatRecord, service: LuskoFloatService) {
        self.record = record
        self.service = service
        super.init()
        model.appName = Self.appName(forBundleID: record.bundleID)
        model.windowTitle = record.windowTitle
        model.icon = Self.icon(forBundleID: record.bundleID)
        model.canRaise = true
        model.onGrant = { LuskoFloatProbe.openScreenRecordingSettings() }
        model.onRepick = { [weak self] in
            guard let self else { return }
            self.service.repick(self.id)
        }
        model.onClose = { [weak self] in self?.close() }
        model.onRaise = { [weak self] in self?.raiseSource() }

        let frame = LuskoFloatController.placeOnScreen(record.frameRect)
        panel = LuskoFloatPanel(controller: self, model: model, frame: frame, level: record.level,
                                opacity: record.opacity, clickThrough: record.clickThrough)
        panel.delegate = self
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.repaintLastFrame() } }
    }

    // MARK: Lifecycle

    /// Brings the float up from its persisted identity.
    func start() {
        startedAt = Date()
        // The panel is NOT ordered in here: it is created on the Space that
        // holds the source (V2 §2), which is known once the window resolves.
        beginResolution(using: nil)
    }

    /// Brings it up bound to a window the user just picked.
    func start(bound info: LuskoFloatWindowInfo) {
        startedAt = Date()
        beginResolution(using: info)
    }

    func shutdown() {
        disengage(.featureOff)
        detachGlue()
        saveWork?.cancel()
        supervisor?.invalidate()
        supervisor = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        spaceObserver = nil
        occlusionObserver = nil
        let stream = self.stream
        self.stream = nil
        lastFrame = nil
        Task { await stream?.stop() }
        panel.delegate = nil
        panel.orderOut(nil)
    }

    func close() {
        service.remove(id)
    }

    // MARK: Resolution

    private func beginResolution(using picked: LuskoFloatWindowInfo?) {
        guard LuskoFloatProbe.isSupported else { showOnActiveSpace(); return }
        guard LuskoFloatProbe.screenRecordingGranted else {
            apply(.permissionDenied)
            return
        }
        guard !resolving else { return }
        resolving = true
        Task { @MainActor in
            defer { self.resolving = false }
            do {
                let windows = try await LuskoFloatCapture.windows(backingScale: LuskoFloatService.placement(of:))
                let chosen: LuskoFloatWindowInfo?
                if let picked {
                    chosen = windows.first { $0.id == picked.id } ?? picked
                } else {
                    switch self.record.identity.resolve(in: windows.map(\.candidate),
                                                        sessionWindowID: self.sessionWindowID) {
                    case .matched(let index): chosen = windows[index]
                    case .unresolved: chosen = nil
                    }
                }
                guard let chosen else {
                    self.apply(.resolveFailed)
                    return
                }
                // Asked of the window found, before anything of it is bound: a restored float passed no picker.
                if case .refused(let reason) = self.service.decision(for: chosen) {
                    self.withdraw(chosen, reason)
                    return
                }
                self.bind(to: chosen)
                self.apply(.sourceResolved(self.record.mode))
                if self.record.mode == .frozen {
                    await self.captureStill()
                } else {
                    self.startStream()
                }
            } catch {
                self.handle(captureError: error)
            }
            self.updateSupervisor()
        }
    }

    private func bind(to info: LuskoFloatWindowInfo) {
        // A re-pick binds a different window: the old one's glue and engagement
        // must not carry over.
        if sessionWindowID != info.candidate.windowID {
            disengage(.rebound)
            detachGlue()
        }
        boundInfo = info
        if withheld != nil {
            withheld = nil
            model.notice = nil
        }
        sourceWindow = info.scWindow
        sourcePID = info.pid
        sessionWindowID = info.candidate.windowID
        model.windowTitle = info.candidate.title
        model.appName = info.appName
        panel.setSourceAspect(record.pictureOnly ? info.scWindow.frame.size : nil)
        // Glue first: the float adopts the window's frame BEFORE it is ordered in,
        // so it never flashes at its old place.
        reconcileGlue()
        reconcilePanelSpace()
        // A re-pick or first pick records the identity; a restore keeps it.
        if record.bundleID != info.candidate.bundleID || record.windowTitle != info.candidate.title {
            record.bundleID = info.candidate.bundleID
            record.windowTitle = info.candidate.title
            record.titleIsStable = false
            record.displayID = info.candidate.displayID
            persist()
            observeTitleStability(of: info)
        }
    }

    /// The policy refuses this float's window: no stream, no picture, no title, and the reason on screen.
    private func withdraw(_ info: LuskoFloatWindowInfo, _ reason: LuskoFloatPolicy.Reason) {
        withheld = info
        boundInfo = nil
        disengage(.rebound)
        detachGlue()
        stopStream()
        sessionWindowID = nil
        sourceWindow = nil
        lastFrame = nil
        panel.clearPicture()
        model.windowTitle = ""
        model.notice = LuskoFloatStrings.scriptRefused(reason)
        // A frozen float ignores source events, so it is taken out of that state first.
        if model.state == .frozen { model.state = .resolving }
        apply(.resolveFailed)
    }

    /// Asked again when the "never learn from" list or an allow switch changes.
    func recheckPolicy() {
        if let info = withheld {
            guard service.decision(for: info).isAllowed else { return }
            model.state = .resolving
            beginResolution(using: info)
        } else if let info = boundInfo, case .refused(let reason) = service.decision(for: info) {
            withdraw(info, reason)
        }
    }

    /// Two short observations of the title decide whether a restart may trust
    /// it (§4.6). One observation proves nothing, so a new float starts
    /// "unstable" and is upgraded only when two readings agree.
    private func observeTitleStability(of info: LuskoFloatWindowInfo) {
        let windowID = info.candidate.windowID
        let first = info.candidate.title
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard self.sessionWindowID == windowID,
                  let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  let now = content.windows.first(where: { $0.windowID == windowID })?.title else { return }
            let stable = LuskoFloatIdentity.titleLooksStable(observations: [first, now])
            if stable != self.record.titleIsStable {
                self.record.titleIsStable = stable
                self.persist()
            }
        }
    }

    /// Re-pick: the same float, a different window.
    func rebind(to info: LuskoFloatWindowInfo) {
        Task { await stream?.stop() }
        lastFrame = nil
        streak.reset()
        record.bundleID = ""
        record.windowTitle = ""
        model.state = .resolving
        beginResolution(using: info)
    }

    // MARK: Events

    func apply(_ event: LuskoFloatEvent) {
        let old = model.state
        let new = old.advance(event)
        guard new != old else { return }
        model.state = new
        Self.log.notice("float \(self.record.id, privacy: .public) state \(new.rawValue, privacy: .public)")
        switch new {
        case .sourceGone, .sourceMinimized, .permissionRequired, .unresolved, .frozen, .protected:
            stopStream()
        default:
            break
        }
        if new == .permissionRequired || new == .sourceGone { lastFrame = nil }
        if [.permissionRequired, .sourceGone, .unresolved].contains(new) {
            disengage(.sourceClosed)
            detachGlue()
        }
        // A banner has no source to follow: show it where the user is.
        if !panel.isVisible, [.permissionRequired, .sourceGone, .unresolved].contains(new) {
            showOnActiveSpace()
        }
        updateSupervisor()
    }

    // MARK: Space-local panel (V2 §2)

    /// Orders the panel in on the Space the user is on. The panel is
    /// `.managed`, so it belongs to the Space it was first ordered in on; one
    /// `.moveToActiveSpace` order-front moves it, then the traits go back.
    private func showOnActiveSpace() {
        panel.orderOut(nil)
        panel.collectionBehavior = LuskoFloatPanelTraits.rehomingBehavior
        panel.orderFrontRegardless()
        panel.collectionBehavior = LuskoFloatPanelTraits.collectionBehavior
    }

    /// Creates, moves or hides the panel so it is only ever with its source.
    /// Banner states (no source to follow) are left to `apply`.
    private func reconcilePanelSpace() {
        guard let windowID = sessionWindowID else { return }
        switch state {
        case .permissionRequired, .sourceGone, .unresolved: return
        default: break
        }
        // A minimized source has no on-screen entry but is not on another Space.
        let sourceHere = LuskoFloatProbe.isOnActiveSpace(windowID) || state == .sourceMinimized
        let exists = panel.isVisible
        let action = LuskoFloatSpacePolicy.action(
            sourceOnActive: sourceHere,
            panelOnActive: exists && panel.isOnActiveSpace,
            panelExists: exists)
        switch action {
        case .create, .rehome:
            showOnActiveSpace()
            Self.log.notice("float \(self.record.id, privacy: .public) \(action == .create ? "create" : "rehome", privacy: .public)")
        case .hide:
            panel.orderOut(nil)
        case .keep:
            break
        }
    }

    /// Brings an existing float forward (a window that already has one was picked again).
    func bringForward() {
        reconcilePanelSpace()
        if panel.isVisible, panel.isOnActiveSpace { panel.orderFrontRegardless() }
    }

    private func handle(captureError error: Error) {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.Code.userDeclined.rawValue {
            apply(.permissionDenied)
        } else if state == .frozen {
            model.notice = "Could not refresh."
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.model.notice = nil }
        } else if state == .resolving, sourceWindow == nil {
            apply(.resolveFailed)
        } else {
            apply(.streamStopped)
        }
    }

    // MARK: Stream

    private func capturePixelSize() -> (Int, Int) {
        let scale = panel.backingScaleFactor
        let size = panel.contentView?.bounds.size ?? CGSize(width: 480, height: 300)
        return LuskoFloatScale.captureSize(pointSize: size, backingScale: scale)
    }

    private func makeStream() -> LuskoFloatStream {
        let stream = LuskoFloatStream()
        stream.onFrame = { [weak self] frame in
            MainActor.assumeIsolated { self?.handle(frame: frame) }
        }
        stream.onEnded = { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stream = nil
                if let error { self.handle(captureError: error) } else { self.apply(.streamStopped) }
            }
        }
        return stream
    }

    func startStream() {
        guard !starting, !portalEngaged, record.mode == .live, let id = sessionWindowID else { return }
        guard LuskoFloatProbe.screenRecordingGranted else { apply(.permissionDenied); return }
        starting = true
        let (w, h) = capturePixelSize()
        let rate = record.rate
        Task { @MainActor in
            defer { self.starting = false }
            do {
                // A fresh SCWindow each start: a held one can be stale after a
                // Space change or a sleep.
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard self.sessionWindowID == id else { return }  // withdrawn while the list was fetched
                guard let window = content.windows.first(where: { $0.windowID == id }) else {
                    self.apply(.sourceClosed)
                    return
                }
                self.sourceWindow = window
                let stream = self.stream ?? self.makeStream()
                self.stream = stream
                guard #available(macOS 14, *) else { return }
                try await stream.start(window: window, width: w, height: h, rate: rate)
                if self.sessionWindowID != id { await stream.stop() }  // withdrawn while it started
            } catch {
                self.retryNotBefore = Date().addingTimeInterval(3)
                self.handle(captureError: error)
            }
        }
    }

    private func stopStream() {
        let stream = self.stream
        self.stream = nil
        streak.reset()
        Task { await stream?.stop() }
    }

    private func handle(frame: LuskoFloatFrame) {
        guard withheld == nil else { return }  // one still in flight from the stopped stream
        let sustained = streak.observe(protectedContent: frame.protectedContent)
        apply(.frame(protectedContent: sustained))
        lastFrame = frame
        if !firstFrameLogged, let startedAt {
            firstFrameLogged = true
            let ms = Int(Date().timeIntervalSince(startedAt) * 1000)
            Self.log.notice("float \(self.record.id, privacy: .public) first frame after \(ms) ms")
        }
        // Never paint a blanked frame over the last good picture.
        guard !frame.protectedContent, !portalEngaged,
              LuskoFloatFramePolicy.shouldDeliver(panelVisible: panel.isEffectivelyVisible, state: state)
        else { return }
        panel.show(pixelBuffer: frame.pixelBuffer)
    }

    private func repaintLastFrame() {
        guard panel.isEffectivelyVisible, !portalEngaged, let frame = lastFrame, !frame.protectedContent,
              state == .live || state == .resolving else { return }
        panel.show(pixelBuffer: frame.pixelBuffer)
    }

    // MARK: Frozen mode

    func captureStill() async {
        guard #available(macOS 14, *), let id = sessionWindowID else { return }
        guard LuskoFloatProbe.screenRecordingGranted else { apply(.permissionDenied); return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                if state != .frozen || !panel.hasPicture { apply(.sourceClosed) } else {
                    model.notice = "The window closed; keeping the held picture."
                }
                return
            }
            sourceWindow = window
            let (w, h) = capturePixelSize()
            let image = try await LuskoFloatCapture.still(of: window, width: w, height: h)
            guard sessionWindowID == id else { return }  // withdrawn while it was taken
            panel.show(image: image)
            model.frozenAt = Date()
            model.notice = nil
            apply(.stillCaptured)
        } catch {
            handle(captureError: error)
        }
    }

    // MARK: User actions

    func setMode(_ mode: LuskoFloatMode) {
        guard mode != record.mode else { return }
        record.mode = mode
        persist()
        if mode == .frozen {
            model.frozenAt = Date()
            apply(.userFroze)
        } else {
            model.frozenAt = nil
            apply(.userResumed)
            startStream()
        }
    }

    func refresh() {
        guard record.mode == .frozen else { return }
        Task { await captureStill() }
    }

    func setRate(_ rate: LuskoFloatRate) {
        record.rate = rate
        persist()
        pushConfiguration()
    }

    func setScale(_ mode: LuskoFloatScaleMode) {
        record.scaleMode = mode
        persist()
        // A glued float is the window's size; the window decides it.
        guard record.pictureOnly, let source = sourceWindow?.frame.size else { return }
        let size = LuskoFloatScale.panelSize(sourcePoints: source,
                                             sourceScale: panel.backingScaleFactor,
                                             panelScale: panel.backingScaleFactor,
                                             mode: mode,
                                             currentWidth: panel.contentView?.bounds.width ?? 480)
        panel.resize(toContent: size)
    }

    func setOpacity(_ value: Double) {
        record.opacity = min(1, max(0.1, value))
        if !portalEngaged { panel.alphaValue = CGFloat(record.opacity) }
        persist()
    }

    func setClickThrough(_ on: Bool) {
        record.clickThrough = on
        panel.ignoresMouseEvents = on || portalEngaged
        service.refreshEscapeMonitor()
        persist()
    }

    func setLevel(_ level: LuskoFloatLevel) {
        record.level = level
        panel.apply(level: level)
        persist()
    }

    func copyImage() {
        guard let image = panel.snapshotImage() else { NSSound.beep(); return }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    func raiseSource() {
        guard sourcePID != 0, let windowID = sessionWindowID else { return }
        if !LuskoFloatProbe.raise(pid: sourcePID, windowID: windowID, title: model.windowTitle) {
            model.canRaise = LuskoFloatProbe.accessibilityGranted
        }
    }

    private func pushConfiguration() {
        guard #available(macOS 14, *), let stream, stream.isRunning else { return }
        let (w, h) = capturePixelSize()
        let rate = record.rate
        Task { await stream.update(width: w, height: h, rate: rate) }
    }

    // MARK: Supervisor

    private var wantsSupervision: Bool {
        switch state {
        case .live, .resolving, .offSpace, .suspended, .protected, .sourceMinimized, .permissionRequired: return true
        case .frozen, .sourceGone, .unresolved: return false
        }
    }

    /// A timer exists only while something it could notice can change: a source
    /// that went away, a Space change, a granted permission. A frozen float, a
    /// closed source and an unresolved float run none (0.0 % CPU, §1.2).
    private func updateSupervisor() {
        if wantsSupervision {
            guard supervisor == nil else { return }
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            supervisor = timer
        } else {
            supervisor?.invalidate()
            supervisor = nil
        }
    }

    func tick() {
        checkEngagement()
        reconcileGlue()
        reconcilePanelSpace()
        defer {
            let plan = engageContext().map { LuskoFloatPortal.engagePlan($0) }
            model.canEngage = !portalEngaged && plan == .go
        }
        switch state {
        case .permissionRequired:
            if LuskoFloatProbe.screenRecordingGranted {
                apply(.permissionGranted)
                beginResolution(using: nil)
            }
        case .live, .resolving, .offSpace, .suspended, .protected, .sourceMinimized:
            guard let windowID = sessionWindowID else { return }
            guard LuskoFloatProbe.windowExists(windowID) else {
                apply(.sourceClosed)
                return
            }
            if LuskoFloatProbe.isOnActiveSpace(windowID) {
                if state == .offSpace { apply(.spaceReturned) }
                if state == .sourceMinimized { apply(.sourceRestored) }
            } else if state != .sourceMinimized {
                if LuskoFloatProbe.isMinimized(pid: sourcePID, windowID: windowID, title: model.windowTitle) == true {
                    apply(.sourceMinimized)
                } else {
                    apply(.leftActiveSpace)
                }
            }
            retryIfStopped()
        default:
            break
        }
    }

    private func retryIfStopped() {
        guard Date() >= retryNotBefore, !starting else { return }
        switch state {
        case .suspended:
            apply(.streamResumed)
            startStream()
        case .resolving where stream == nil:
            startStream()
        case .protected:
            // Do not keep a stream running against content we cannot show; look
            // again every few seconds in case the protected playback ended.
            protectedProbeTicks += 1
            if protectedProbeTicks >= 5 {
                protectedProbeTicks = 0
                startStream()
            }
        default:
            break
        }
    }

    // MARK: Glue (V2 W3)

    private var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    private func floatCGFrame() -> CGRect {
        LuskoFloatGlue.cgFrame(forAppKit: panel.frame, primaryHeight: primaryHeight)
    }

    private static func cgPoint(fromAppKit point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
    }

    /// Attaches, polls or detaches the Accessibility link to the real window so
    /// it matches what the float can do right now. Called every tick, so a
    /// granted permission, a Space return or an un-minimize re-glues by itself.
    private func reconcileGlue() {
        let bannerState = [.permissionRequired, .sourceGone, .unresolved].contains(state)
        guard !record.pictureOnly, !bannerState, let windowID = sessionWindowID,
              LuskoFloatProbe.accessibilityGranted,
              state == .sourceMinimized || LuskoFloatProbe.isOnActiveSpace(windowID)
        else {
            detachGlue()
            return
        }
        if glueDriver == nil {
            guard Date() >= glueRetryNotBefore else { return }
            guard let driver = LuskoFloatGlueDriver(pid: sourcePID, windowID: windowID, title: model.windowTitle) else {
                glueRetryNotBefore = Date().addingTimeInterval(3)
                return
            }
            driver.onChange = { [weak self] in self?.windowFrameChanged() }
            driver.onStateChange = { [weak self] in self?.tick() }
            glueDriver = driver
        }
        guard let driver = glueDriver else { return }
        sourceFullScreen = driver.isFullScreen ?? false
        let minimized = driver.isMinimized ?? false
        if sourceFullScreen || minimized {
            glueLive = false
            model.glueNote = sourceFullScreen ? LuskoFloatStrings.fullScreenNote : nil
            return
        }
        if !glueLive {
            guard let frame = driver.frame else { return }
            glue = LuskoFloatGlue.Sync()
            let action = glue.begin(windowFrame: frame)
            glue.declareUnsettable(position: !driver.positionSettable, size: !driver.sizeSettable)
            glueLive = true
            Self.log.notice("float \(self.record.id, privacy: .public) glue on position-settable \(driver.positionSettable, privacy: .public) size-settable \(driver.sizeSettable, privacy: .public)")
            applyGlue(action)
        } else {
            // The 1 Hz poll backs up the observer, which some apps never feed.
            windowFrameChanged()
        }
        model.glueNote = glue.refusal.map(LuskoFloatStrings.glueRefusal)
    }

    private func detachGlue() {
        glueDriver?.invalidate()
        glueDriver = nil
        glueLive = false
        sourceFullScreen = false
        model.glueNote = nil
    }

    private func applyGlue(_ action: LuskoFloatGlue.Action) {
        switch action {
        case .none:
            break
        case .driveWindow(let target):
            driveWindow(target)
        case .moveFloat(let target):
            moveFloat(to: target)
        case .both(let window, let float):
            driveWindow(window)
            moveFloat(to: float)
        }
    }

    private func driveWindow(_ target: CGRect) {
        guard let driver = glueDriver else { return }
        driver.write(target, current: driver.frame,
                     writePosition: !glue.positionRefused, writeSize: !glue.sizeRefused)
        let actual = driver.frame
        if !glue.userDriving, let actual, !LuskoFloatGlue.isSame(actual, target) {
            Self.log.notice("float \(self.record.id, privacy: .public) glue drift position \(Int(actual.minX - target.minX), privacy: .public),\(Int(actual.minY - target.minY), privacy: .public) size \(Int(actual.width - target.width), privacy: .public),\(Int(actual.height - target.height), privacy: .public)")
        }
        applyGlue(glue.readBack(requested: target, actual: actual))
    }

    private func moveFloat(to cgFrame: CGRect) {
        let target = LuskoFloatGlue.appKitFrame(forCG: cgFrame, primaryHeight: primaryHeight)
        guard target != panel.frame else { return }
        let resized = !LuskoFloatGlue.isSameSize(floatCGFrame(), cgFrame)
        panel.setFrame(target, display: true, animate: false)
        if resized { pushConfiguration() }
    }

    private func floatFrameChanged() {
        guard glueLive else { return }
        applyGlue(glue.floatChanged(floatCGFrame()))
    }

    private func windowFrameChanged() {
        guard glueLive, let frame = glueDriver?.frame else { return }
        applyGlue(glue.windowChanged(frame))
    }

    func userDriveBegan() {
        guard glueLive else { return }
        glue.beginUserDrive()
    }

    func userDriveEnded() {
        guard glueLive else { return }
        applyGlue(glue.endUserDrive(actual: glueDriver?.frame))
    }

    // MARK: Portal (V2 W4, W5)

    private func engageContext() -> LuskoFloatPortal.Context? {
        guard let windowID = sessionWindowID else { return nil }
        return LuskoFloatPortal.Context(
            pictureOnly: record.pictureOnly,
            sourceBundleID: record.bundleID,
            sourceFullScreen: sourceFullScreen,
            sourceMinimized: state == .sourceMinimized,
            sourceOnActiveSpace: LuskoFloatProbe.isOnActiveSpace(windowID),
            accessibilityGranted: LuskoFloatProbe.accessibilityGranted,
            glued: glueLive)
    }

    private func flash(_ text: String) {
        model.notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.model.notice == text { self?.model.notice = nil }
        }
    }

    /// A click on the idle float. True if it handed the float to the real window.
    func engage(button: LuskoFloatPortalDriver.Button) -> Bool {
        guard !portalEngaged, let context = engageContext(), let windowID = sessionWindowID else { return false }
        if case .refuse(let reason) = LuskoFloatPortal.engagePlan(context) {
            Self.log.notice("float \(self.record.id, privacy: .public) engage refused \(reason.rawValue, privacy: .public)")
            flash(LuskoFloatStrings.engageRefusal(reason))
            if reason == .noAccessibility { LuskoFloatProbe.requestAccessibility() }
            return false
        }
        portalEngaged = true
        model.engaged = true
        model.canEngage = false
        let clickPoint = Self.cgPoint(fromAppKit: NSEvent.mouseLocation)
        let began = Date()
        // Click-through BEFORE anything is posted, and invisible: the real window
        // is exactly underneath, so nothing visibly moves.
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        if record.mode == .live { stopStream() }
        LuskoFloatPortalDriver.bringToFront(pid: sourcePID, window: glueDriver?.window)
        observeActivations()
        Self.log.notice("float \(self.record.id, privacy: .public) engage ok")
        replayClick(button: button, at: clickPoint, began: began, windowID: windowID)
        return true
    }

    /// W5. The user clicked once and expects that click to land in the app. It is
    /// replayed only while the source is what the click would hit, and only soon.
    private func replayClick(button: LuskoFloatPortalDriver.Button, at point: CGPoint,
                             began: Date, windowID: UInt32) {
        replayTask?.cancel()
        let own = ProcessInfo.processInfo.processIdentifier
        replayTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.portalEngaged {
                let topmost = LuskoFloatPortal.topmostWindowID(
                    at: point, frontToBack: LuskoFloatPortalDriver.windowStack(), ignoringPID: own)
                let decision = LuskoFloatPortal.replayDecision(
                    clickPoint: point, cursorNow: Self.cgPoint(fromAppKit: NSEvent.mouseLocation),
                    elapsed: Date().timeIntervalSince(began), topmost: topmost, source: windowID)
                switch decision {
                case .post:
                    LuskoFloatPortalDriver.postClick(at: point, button: button)
                    Self.log.notice("float \(self.record.id, privacy: .public) replay posted")
                    return
                case .skip(.sourceNotOnTop):
                    try? await Task.sleep(nanoseconds: 40_000_000)
                case .skip(let reason):
                    Self.log.notice("float \(self.record.id, privacy: .public) replay skipped \(reason.rawValue, privacy: .public)")
                    return
                }
            }
        }
    }

    private func observeActivations() {
        guard activationObserver == nil else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                guard let self, self.portalEngaged,
                      LuskoFloatPortal.shouldDisengage(activatedPID: pid, sourcePID: self.sourcePID, ownPID: own)
                else { return }
                self.disengage(.otherAppActivated)
            }
        }
    }

    func disengage(_ reason: LuskoFloatPortal.DisengageReason) {
        guard portalEngaged else { return }
        portalEngaged = false
        replayTask?.cancel()
        replayTask = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        model.engaged = false
        panel.ignoresMouseEvents = record.clickThrough
        panel.alphaValue = CGFloat(record.clampedOpacity)
        Self.log.notice("float \(self.record.id, privacy: .public) disengage \(reason.rawValue, privacy: .public)")
        if record.mode == .live, reason != .featureOff, reason != .rebound { startStream() }
    }

    /// Source changes that end engagement, checked each tick.
    private func checkEngagement() {
        guard portalEngaged else { return }
        guard LuskoFloatProbe.accessibilityGranted else { disengage(.accessibilityLost); return }
        let exists = sessionWindowID.map { LuskoFloatProbe.windowExists($0) } ?? false
        let onSpace = sessionWindowID.map { LuskoFloatProbe.isOnActiveSpace($0) } ?? false
        if let reason = LuskoFloatPortal.disengageReason(
            sourceExists: exists, minimized: glueDriver?.isMinimized ?? false,
            fullScreen: glueDriver?.isFullScreen ?? false, onActiveSpace: onSpace) {
            disengage(reason)
        }
    }

    // MARK: Scroll forwarding (V2 W6, default off)

    func forwardScroll(_ event: NSEvent, panelPoint: CGPoint, panelSize: CGSize) -> Bool {
        guard !portalEngaged, sourcePID != 0, let windowID = sessionWindowID,
              LuskoFloatInputMap.allowsScrollForwarding(bundleID: record.bundleID,
                                                        floatSwitchOn: record.forwardScroll),
              LuskoFloatProbe.accessibilityGranted,
              let frame = glueLive ? glue.agreed : sourceWindow?.frame,
              let original = event.cgEvent,
              let target = LuskoFloatInputMap.globalPoint(panelPoint: panelPoint, panelSize: panelSize,
                                                          sourceFrame: frame)
        else { return false }
        return LuskoFloatPortalDriver.postScroll(original, to: sourcePID, at: target, windowID: windowID)
    }

    func setForwardScroll(_ on: Bool) {
        record.forwardScroll = on
        persist()
    }

    func setPictureOnly(_ on: Bool) {
        guard on != record.pictureOnly else { return }
        record.pictureOnly = on
        persist()
        if on {
            disengage(.pictureOnly)
            detachGlue()
            panel.setSourceAspect(sourceWindow?.frame.size)
            setScale(record.scaleMode)
        } else {
            panel.setSourceAspect(nil)
            reconcileGlue()
        }
        model.canEngage = false
    }

    // MARK: Auto-unpin

    /// Sets the timer from now (nil clears it). The service's single timer is
    /// re-aimed by `persist()`.
    func setAutoUnpin(_ minutes: Int?) {
        LuskoFloatAutoUnpin.arm(&record, minutes: minutes, clock: service.clock)
        persist()
    }

    /// Asks for a custom number of minutes. A plain alert with a text field:
    /// the parsing and the clamp live in `LuskoFloatAutoUnpin.parseCustom`.
    func promptCustomAutoUnpin() {
        let alert = NSAlert()
        alert.messageText = LuskoFloatStrings.autoUnpinPrompt
        alert.informativeText = LuskoFloatStrings.autoUnpinPromptDetail
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.stringValue = record.unpinMinutes.map(String.init) ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: LuskoFloatStrings.autoUnpinSet)
        alert.addButton(withTitle: LuskoFloatStrings.cancel)
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let minutes = LuskoFloatAutoUnpin.parseCustom(field.stringValue) { setAutoUnpin(minutes) }
    }

    // MARK: Persistence

    private func persist() {
        service.update(record)
    }

    func windowDidMove(_ notification: Notification) { frameDidChange(); floatFrameChanged() }
    func windowDidResize(_ notification: Notification) { frameDidChange(); floatFrameChanged() }

    func windowWillStartLiveResize(_ notification: Notification) { userDriveBegan() }

    func windowDidEndLiveResize(_ notification: Notification) {
        if record.scaleMode == .fitWidth { /* width is the user's now */ }
        userDriveEnded()
        pushConfiguration()
    }

    private func frameDidChange() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.record.setFrame(self.panel.frame)
            self.persist()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Menu

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: @escaping () -> Void, on: Bool = false) -> NSMenuItem {
            let entry = ClosureMenuItem(title: title, action: action)
            entry.state = on ? .on : .off
            return entry
        }
        if record.mode == .live {
            menu.addItem(item(LuskoFloatStrings.freeze, { [weak self] in self?.setMode(.frozen) }))
        } else {
            menu.addItem(item(LuskoFloatStrings.refresh, { [weak self] in self?.refresh() }))
            menu.addItem(item(LuskoFloatStrings.goLive, { [weak self] in self?.setMode(.live) }))
        }
        menu.addItem(.separator())

        menu.addItem(item(LuskoFloatStrings.pictureOnly, { [weak self] in
            guard let self else { return }
            self.setPictureOnly(!self.record.pictureOnly)
        }, on: record.pictureOnly))
        menu.addItem(item(LuskoFloatStrings.forwardScroll, { [weak self] in
            guard let self else { return }
            self.setForwardScroll(!self.record.forwardScroll)
        }, on: record.forwardScroll))

        if record.pictureOnly {
            let scale = NSMenuItem(title: "Scale", action: nil, keyEquivalent: "")
            let scaleMenu = NSMenu()
            for mode in LuskoFloatScaleMode.allCases {
                scaleMenu.addItem(item(LuskoFloatStrings.scaleName(mode), { [weak self] in self?.setScale(mode) },
                                       on: record.scaleMode == mode))
            }
            scale.submenu = scaleMenu
            menu.addItem(scale)
        }

        let rate = NSMenuItem(title: LuskoFloatStrings.rateHeader, action: nil, keyEquivalent: "")
        let rateMenu = NSMenu()
        for option in LuskoFloatRate.allCases {
            rateMenu.addItem(item(LuskoFloatStrings.rateName(option), { [weak self] in self?.setRate(option) },
                                  on: record.rate == option))
        }
        rate.submenu = rateMenu
        menu.addItem(rate)

        let opacity = NSMenuItem(title: LuskoFloatStrings.opacity, action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for percent in [100, 85, 70, 50] {
            opacityMenu.addItem(item("\(percent)%", { [weak self] in self?.setOpacity(Double(percent) / 100) },
                                     on: Int((record.opacity * 100).rounded()) == percent))
        }
        opacity.submenu = opacityMenu
        menu.addItem(opacity)

        let level = NSMenuItem(title: LuskoFloatStrings.level, action: nil, keyEquivalent: "")
        let levelMenu = NSMenu()
        levelMenu.addItem(item(LuskoFloatStrings.levelFloating, { [weak self] in self?.setLevel(.floating) },
                               on: record.level == .floating))
        levelMenu.addItem(item(LuskoFloatStrings.levelStatusBar, { [weak self] in self?.setLevel(.statusBar) },
                               on: record.level == .statusBar))
        level.submenu = levelMenu
        menu.addItem(level)

        menu.addItem(item(LuskoFloatStrings.clickThrough, { [weak self] in
            guard let self else { return }
            self.setClickThrough(!self.record.clickThrough)
        }, on: record.clickThrough))

        let left = LuskoFloatAutoUnpin.minutesRemaining(record, clock: service.clock)
        let unpin = NSMenuItem(title: left.map { "\(LuskoFloatStrings.autoUnpin) (\(LuskoFloatStrings.autoUnpinLeft($0)))" }
                                   ?? LuskoFloatStrings.autoUnpin, action: nil, keyEquivalent: "")
        let unpinMenu = NSMenu()
        unpinMenu.addItem(item(LuskoFloatStrings.autoUnpinOff, { [weak self] in self?.setAutoUnpin(nil) },
                               on: record.unpinMinutes == nil))
        for minutes in LuskoFloatAutoUnpin.presetMinutes {
            unpinMenu.addItem(item(LuskoFloatStrings.autoUnpinMinutes(minutes),
                                   { [weak self] in self?.setAutoUnpin(minutes) },
                                   on: record.unpinMinutes == minutes))
        }
        let isCustom = record.unpinMinutes.map { !LuskoFloatAutoUnpin.presetMinutes.contains($0) } ?? false
        unpinMenu.addItem(item(isCustom ? "\(LuskoFloatStrings.autoUnpinCustom) (\(LuskoFloatStrings.autoUnpinMinutes(record.unpinMinutes ?? 0)))"
                                        : LuskoFloatStrings.autoUnpinCustom,
                               { [weak self] in self?.promptCustomAutoUnpin() }, on: isCustom))
        unpin.submenu = unpinMenu
        menu.addItem(unpin)
        menu.addItem(.separator())
        menu.addItem(item(LuskoFloatStrings.copyImage, { [weak self] in self?.copyImage() }))
        menu.addItem(item(LuskoFloatStrings.raiseSource, { [weak self] in self?.raiseSource() }))
        menu.addItem(item(LuskoFloatStrings.repick, { [weak self] in
            guard let self else { return }
            self.service.repick(self.id)
        }))
        menu.addItem(.separator())
        menu.addItem(item(LuskoFloatStrings.closeFloat, { [weak self] in self?.close() }))
        menu.addItem(item(LuskoFloatStrings.closeAll, { [weak self] in self?.service.closeAll() }))
        return menu
    }

    // MARK: Helpers

    /// A saved frame may sit on a display that has since been removed. If it no
    /// longer meets any screen, bring it back onto the main one.
    static func placeOnScreen(_ frame: CGRect) -> CGRect {
        let width = max(LuskoFloatScale.minimumEdge, frame.width)
        let height = max(LuskoFloatScale.minimumEdge, frame.height)
        let rect = CGRect(x: frame.minX, y: frame.minY, width: width, height: height)
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) { return rect }
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }

    static func appName(forBundleID bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(forBundleID bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

/// An NSMenuItem that runs a closure. Keeps its own target alive.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
