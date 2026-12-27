// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-F. The single owner of every float (docs/lusko/WPF-FLOAT.md §5.2).
// APP-ONLY. `sync()` is upstream's binding contract verbatim: idempotent, lazy,
// main thread. Calling it twice in a row equals calling it once, and an
// uninstalled (or switched-off) feature tears every stream down.
//
// This file is also `LuskoFloatFeature`'s `sync()` witness, so
// `LuskoRegistry.bindings` reaches it with no upstream FeatureRuntime edit.

import AppKit
import Combine

extension LuskoFloatFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoFloatService.shared.sync() }
    }
}

@MainActor
final class LuskoFloatService: ObservableObject {
    static let shared = LuskoFloatService()

    /// Bumped on any change the Settings page and panel section should redraw.
    @Published private(set) var revision = 0

    private(set) var controllers: [LuskoFloatController] = []
    private var escapeMonitor: Any?
    private var unpinTimer: Timer?
    /// The time source for auto-unpin. A property so a harness can replace it.
    var clock: () -> Date = { Date() }
    private var listObserver: NSObjectProtocol?

    private init() {
        listObserver = NotificationCenter.default.addObserver(
            forName: LuskoNeverLearn.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.recheckFloats() } }
    }

    /// The "never learn from" list or an allow switch changed: every float asks the policy again.
    func recheckFloats() {
        for controller in controllers { controller.recheckPolicy() }
        revision += 1
    }

    // MARK: Availability

    var isInstalled: Bool { AppFeature.float.isAvailable }
    var isEnabled: Bool { UserDefaults.standard.bool(forKey: LuskoFloatKeys.enabled) }
    var isActive: Bool { isInstalled && isEnabled && LuskoFloatProbe.isSupported }

    /// The enable switch, written the way upstream's Command Bar row writes it:
    /// the key, then a `FeatureRuntime` sync of this feature.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LuskoFloatKeys.enabled)
        FeatureRuntime.shared.sync([.float])
    }

    // MARK: sync (idempotent, lazy, main thread)

    func sync() {
        if isActive {
            reconcile()
        } else {
            teardownAll()
        }
        LuskoFloatHotkeyDriver.shared.sync(active: isActive)
        revision += 1
    }

    /// Controllers follow `config.json`: records without a controller get one,
    /// controllers without a record are dropped.
    private func reconcile() {
        // A timer that ran out while the app was closed (or the feature off)
        // releases its float before a controller is made for it.
        let expired = LuskoFloatAutoUnpin.expiredIDs(in: LuskoConfigStore.shared.document.floats, clock: clock)
        if !expired.isEmpty {
            LuskoConfigStore.shared.mutate { $0.floats.removeAll { expired.contains($0.id) } }
        }
        let records = LuskoConfigStore.shared.document.floats
        for record in records where !record.id.isEmpty && controller(for: record.id) == nil {
            let controller = LuskoFloatController(record: record, service: self)
            controllers.append(controller)
            controller.start()
        }
        for stale in controllers where !records.contains(where: { $0.id == stale.id }) {
            stale.shutdown()
            controllers.removeAll { $0 === stale }
        }
        refreshEscapeMonitor()
        rescheduleUnpinTimer()
    }

    /// Uninstall or switch-off: every stream and panel goes, `config.json` is
    /// untouched, so reinstalling brings the floats back.
    private func teardownAll() {
        unpinTimer?.invalidate()
        unpinTimer = nil
        LuskoFloatPickerWindow.close()
        for controller in controllers { controller.shutdown() }
        controllers.removeAll()
        refreshEscapeMonitor()
    }

    func controller(for id: String) -> LuskoFloatController? {
        controllers.first { $0.id == id }
    }

    var records: [LuskoFloatRecord] { LuskoConfigStore.shared.document.floats }

    // MARK: Adding, removing

    @discardableResult
    func addFloat(for info: LuskoFloatWindowInfo) -> String? {
        guard isActive else { return nil }
        // One arbiter (§5.2): a window that already has a float does not get a
        // second stream; the existing float comes forward instead.
        if let held = controllers.first(where: { $0.boundWindowID == info.id }) {
            held.bringForward()
            return held.id
        }
        let existing = records.map(\.id)
        let size = LuskoFloatScale.panelSize(sourcePoints: info.scWindow.frame.size,
                                             sourceScale: 2, panelScale: 2,
                                             mode: .fitWidth, currentWidth: 480)
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let cascade = CGFloat(controllers.count % 5) * 26
        let origin = CGPoint(x: visible.maxX - size.width - 24 - cascade,
                             y: visible.maxY - size.height - 24 - cascade)
        var record = LuskoFloatRecord(id: LuskoFloatRecord.nextID(avoiding: existing),
                                      bundleID: info.candidate.bundleID,
                                      windowTitle: info.candidate.title,
                                      titleIsStable: false,
                                      displayID: info.candidate.displayID)
        record.setFrame(CGRect(origin: origin, size: size))
        LuskoFloatAutoUnpin.arm(&record, minutes: defaultUnpinMinutes, clock: clock)
        LuskoConfigStore.shared.mutate { $0.floats.append(record) }
        let controller = LuskoFloatController(record: record, service: self)
        controllers.append(controller)
        controller.start(bound: info)
        rescheduleUnpinTimer()
        revision += 1
        return record.id
    }

    func remove(_ id: String) {
        LuskoConfigStore.shared.mutate { $0.floats.removeAll { $0.id == id } }
        if let controller = controller(for: id) {
            controller.shutdown()
            controllers.removeAll { $0 === controller }
        }
        refreshEscapeMonitor()
        rescheduleUnpinTimer()
        revision += 1
    }

    // MARK: Auto-unpin

    /// New floats take this many minutes; 0 (the default) is off.
    var defaultUnpinMinutes: Int? {
        LuskoFloatAutoUnpin.sanitize(UserDefaults.standard.integer(forKey: LuskoFloatKeys.defaultUnpinMinutes))
    }

    func setDefaultUnpinMinutes(_ minutes: Int?) {
        UserDefaults.standard.set(LuskoFloatAutoUnpin.sanitize(minutes) ?? 0,
                                  forKey: LuskoFloatKeys.defaultUnpinMinutes)
        revision += 1
    }

    /// Sets (or, with nil, clears) one float's timer, counting from now.
    func setAutoUnpin(_ id: String, minutes: Int?) {
        controller(for: id)?.setAutoUnpin(minutes)
    }

    /// One timer, aimed at the earliest deadline. Called whenever the set of
    /// deadlines can have changed.
    func rescheduleUnpinTimer() {
        unpinTimer?.invalidate()
        unpinTimer = nil
        guard isActive, let next = LuskoFloatAutoUnpin.nextDeadline(in: records) else { return }
        let timer = Timer(fire: max(next, clock().addingTimeInterval(0.2)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseExpired() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        unpinTimer = timer
    }

    /// Releases every float whose timer has run out.
    func releaseExpired() {
        for id in LuskoFloatAutoUnpin.expiredIDs(in: records, clock: clock) { remove(id) }
        rescheduleUnpinTimer()
    }

    // MARK: Pinning from the keyboard and from scripts

    enum PinResult: Equatable {
        case pinned(String)
        case alreadyPinned(String)
        case failed(String)

        var floatID: String? {
            switch self {
            case .pinned(let id), .alreadyPinned(let id): return id
            case .failed: return nil
            }
        }
    }

    private func windowList() async throws -> [LuskoFloatWindowInfo] {
        try await LuskoFloatCapture.windows(backingScale: LuskoFloatService.placement(of:))
    }

    /// The windows a script may pin: what the picker would list as allowed, in
    /// picker order. Refused windows (credential apps, Lusko's own) are left out
    /// entirely, so a script never learns their titles.
    func pinnableWindows() async -> Result<[LuskoFloatReply.WindowEntry], PinFailure> {
        guard isActive else { return .failure(PinFailure(message: LuskoFloatStrings.scriptNotActive)) }
        guard LuskoFloatProbe.screenRecordingGranted else {
            return .failure(PinFailure(message: LuskoFloatStrings.scriptNoPermission))
        }
        guard let windows = try? await windowList() else {
            return .failure(PinFailure(message: LuskoFloatStrings.scriptNoWindowList))
        }
        return .success(windows.filter { decision(for: $0).isAllowed }.map {
            LuskoFloatReply.WindowEntry(windowID: $0.id, app: $0.appName, bundleID: $0.candidate.bundleID,
                                        title: $0.candidate.title, onScreen: $0.isOnScreen)
        })
    }

    struct PinFailure: Error { var message: String }

    /// Floats the window with this id. Every check the picker makes applies:
    /// the same policy, the same refusal of Lusko's own windows.
    func pin(windowID: UInt32) async -> PinResult {
        guard isActive else { return .failed(LuskoFloatStrings.scriptNotActive) }
        guard LuskoFloatProbe.screenRecordingGranted else { return .failed(LuskoFloatStrings.scriptNoPermission) }
        guard let windows = try? await windowList() else { return .failed(LuskoFloatStrings.scriptNoWindowList) }
        guard let info = windows.first(where: { $0.id == windowID }) else {
            return .failed(LuskoFloatStrings.scriptNoSuchWindow)
        }
        return pin(info)
    }

    /// Floats the first window matching `app` (name or bundle id) and, if
    /// given, `title`.
    func pin(app: String, title: String?) async -> PinResult {
        guard isActive else { return .failed(LuskoFloatStrings.scriptNotActive) }
        guard LuskoFloatProbe.screenRecordingGranted else { return .failed(LuskoFloatStrings.scriptNoPermission) }
        guard let windows = try? await windowList() else { return .failed(LuskoFloatStrings.scriptNoWindowList) }
        let nameable = windows.map {
            LuskoFloatNameable(windowID: $0.id, appName: $0.appName, bundleID: $0.candidate.bundleID,
                               title: $0.candidate.title, isOnScreen: $0.isOnScreen)
        }
        guard let id = LuskoFloatControl.match(app: app, title: title, in: nameable),
              let info = windows.first(where: { $0.id == id }) else {
            return .failed(LuskoFloatStrings.scriptNoSuchWindow)
        }
        return pin(info)
    }

    /// The frontmost app's topmost ordinary window. `CGWindowListCopyWindowInfo`
    /// is public and needs no permission for ids, owners, layers or bounds.
    func pinFrontmost() async -> PinResult {
        guard isActive else { return .failed(LuskoFloatStrings.scriptNotActive) }
        let plan = LuskoFloatControl.pinPlan(frontWindowID: frontmostWindowID(), floats: floatRefs)
        switch plan {
        case .nothingToPin:
            return .failed(LuskoFloatStrings.scriptNoFrontWindow)
        case .alreadyPinned(let id):
            controller(for: id)?.bringForward()
            return .alreadyPinned(id)
        case .pin(let windowID):
            return await pin(windowID: windowID)
        }
    }

    private func pin(_ info: LuskoFloatWindowInfo) -> PinResult {
        if case .refused(let reason) = decision(for: info) {
            return .failed(LuskoFloatStrings.scriptRefused(reason))
        }
        let existed = controllers.contains { $0.boundWindowID == info.id }
        guard let id = addFloat(for: info) else { return .failed(LuskoFloatStrings.scriptNotActive) }
        return existed ? .alreadyPinned(id) : .pinned(id)
    }

    var floatRefs: [LuskoFloatRef] {
        controllers.map { LuskoFloatRef(id: $0.id, boundWindowID: $0.boundWindowID) }
    }

    func frontmostWindowID() -> UInt32? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                             kCGNullWindowID) as? [[String: Any]] ?? []
        let rows: [LuskoFloatWindowRow] = raw.compactMap { entry in
            guard let number = entry[kCGWindowNumber as String] as? UInt32,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1
            return LuskoFloatWindowRow(windowID: number, ownerPID: pid, layer: layer, alpha: alpha,
                                       size: CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0))
        }
        return LuskoFloatControl.frontmostWindowID(rows: rows, frontPID: front.processIdentifier,
                                                   ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    /// "Release": the frontmost window's float, else the newest one.
    @discardableResult
    func releaseFrontmostOrNewest() -> String? {
        guard let id = LuskoFloatControl.releaseTarget(frontWindowID: frontmostWindowID(), floats: floatRefs)
        else { return nil }
        remove(id)
        return id
    }

    /// Brings a float to the front of its Space. A float that has no controller
    /// (the feature was switched off and on) gets its controllers back first.
    @discardableResult
    func show(_ id: String) -> Bool {
        guard isActive, records.contains(where: { $0.id == id }) else { return false }
        if controller(for: id) == nil { reconcile() }
        guard let controller = controller(for: id) else { return false }
        controller.bringForward()
        return true
    }

    /// What `list floats` returns.
    func entries() -> [LuskoFloatReply.Entry] {
        records.map { record in
            let controller = self.controller(for: record.id)
            return LuskoFloatReply.Entry(
                id: record.id,
                app: LuskoFloatController.appName(forBundleID: record.bundleID),
                bundleID: record.bundleID, title: record.windowTitle,
                state: controller?.state.rawValue ?? "stopped",
                autoUnpinMinutes: record.unpinMinutes,
                minutesLeft: LuskoFloatAutoUnpin.minutesRemaining(record, clock: clock))
        }
    }

    func closeAll() {
        for id in controllers.map(\.id) { remove(id) }
    }

    func repick(_ id: String) {
        LuskoFloatPickerWindow.show(replacing: id)
    }

    func apply(pick info: LuskoFloatWindowInfo, replacing id: String?) {
        // Picking a window is asking for it to float; with the switch off nothing would appear.
        if !isEnabled { setEnabled(true) }
        if let id, let controller = controller(for: id) {
            controller.rebind(to: info)
            revision += 1
        } else {
            addFloat(for: info)
        }
    }

    func update(_ record: LuskoFloatRecord) {
        LuskoConfigStore.shared.mutate { document in
            if let index = document.floats.firstIndex(where: { $0.id == record.id }) {
                document.floats[index] = record
            }
        }
        rescheduleUnpinTimer()
        revision += 1
    }

    // MARK: Click-through escape hatch

    /// While any float ignores clicks, a global monitor watches for
    /// Option-click inside it and restores interaction. Without this a
    /// click-through float could never be caught again (same pattern as
    /// ScreenshotPinController).
    func refreshEscapeMonitor() {
        let needed = controllers.contains { $0.panel.ignoresMouseEvents }
        if needed, escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard event.modifierFlags.contains(.option) else { return }
                let location = NSEvent.mouseLocation
                MainActor.assumeIsolated {
                    guard let self else { return }
                    for controller in self.controllers
                    where controller.panel.ignoresMouseEvents && controller.panel.frame.contains(location) {
                        controller.setClickThrough(false)
                    }
                    self.refreshEscapeMonitor()
                }
            }
        } else if !needed, let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    // MARK: Placement

    /// Backing scale, display id and mirroring for a rectangle in global
    /// top-left (CG) space. Uses the pure flip so the y-axis conversion has one
    /// implementation.
    nonisolated static func placement(of cgRect: CGRect) -> (scale: CGFloat, displayID: UInt32, mirroring: Bool) {
        let screens = NSScreen.screens
        guard let primaryHeight = screens.first?.frame.height else { return (2, 0, false) }
        let appKit = LuskoFloatScale.appKitRect(fromCG: cgRect, primaryHeight: primaryHeight)
        let center = CGPoint(x: appKit.midX, y: appKit.midY)
        let screen = screens.first { $0.frame.contains(center) } ?? screens.first
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let displayID = number?.uint32Value ?? 0
        let mirroring = displayID != 0 && CGDisplayIsInMirrorSet(displayID) != 0
        return (screen?.backingScaleFactor ?? 2, displayID, mirroring)
    }

    // MARK: Settings the policy reads

    var allowedSensitiveApps: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: LuskoFloatKeys.allowedSensitiveApps) ?? [])
    }

    func setSensitiveApp(_ bundleID: String, allowed: Bool) {
        var set = allowedSensitiveApps
        if allowed { set.insert(bundleID) } else { set.remove(bundleID) }
        UserDefaults.standard.set(set.sorted(), forKey: LuskoFloatKeys.allowedSensitiveApps)
        recheckFloats()
    }

    var allowMirroring: Bool { UserDefaults.standard.bool(forKey: LuskoFloatKeys.allowMirroring) }

    func setAllowMirroring(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LuskoFloatKeys.allowMirroring)
        revision += 1
    }

    /// The picker's small picture of a window; none for one the policy refuses, where the capture itself would be the exposure.
    func thumbnail(for info: LuskoFloatWindowInfo) async -> CGImage? {
        guard LuskoFloatPolicy.pickerPresentation(for: decision(for: info)).showsThumbnail,
              #available(macOS 14, *), info.isOnScreen else { return nil }
        return try? await LuskoFloatCapture.still(of: info.scWindow, width: 192, height: 120)
    }

    func decision(for info: LuskoFloatWindowInfo) -> LuskoFloatPolicy.Decision {
        LuskoFloatPolicy.mayFloat(info.facts,
                                  ownBundleID: Bundle.main.bundleIdentifier ?? "",
                                  ownPID: ProcessInfo.processInfo.processIdentifier,
                                  allowedSensitiveBundleIDs: allowedSensitiveApps,
                                  allowMirroringDisplays: allowMirroring)
    }
}
