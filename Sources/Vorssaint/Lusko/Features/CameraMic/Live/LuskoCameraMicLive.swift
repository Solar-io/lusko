// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The `sync()` witness and the live port assembly
// (docs/lusko/WPE-CAMERA-MIC.md §4.2, §5.2).
//
// APP-ONLY. In the app build, the `static func sync()` below is
// `LuskoCameraMicFeature`'s witness for `LuskoFeatureKind.sync()`, so
// `FeatureRuntime` reaches the live adapters with no upstream edit. In the test
// build this file is absent and the protocol's no-op default applies — the
// tests drive the services directly with fakes. THIS IS THE ONE WIRING NO
// UNIT TEST CAN SEE: deleting the witness leaves the suite green (mutation
// M-E14), and only live phase L1 catches it (`cameraMic watchers started`
// missing from the log, and uvc-util still reading auto white balance).
//
// sync() is upstream's contract: idempotent, lazy, main thread. It attaches the
// live ports once, then starts or stops both halves to match the hub flag, and
// stops any capture (meter, check, Fix my color) whenever the Q6 enable key
// `mixer.cameraMic.captureEnabled` is off.

import AppKit
import AVFoundation
import Foundation
import os

extension LuskoCameraMicFeature {
    static func sync() {
        MainActor.assumeIsolated { LuskoCameraMicLive.shared.sync() }
    }
}

/// The main-queue clock: one-shots only.
final class LuskoMainClock: LuskoClock {
    private final class Token: LuskoCancellable {
        let item: DispatchWorkItem
        init(_ item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> LuskoCancellable {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return Token(item)
    }
}

/// `config.json` → `extras["cameraMic"]` through the real store.
final class LuskoLiveCameraMicConfigPort: LuskoCameraMicConfigPort {
    func load() -> LuskoCameraMicConfig {
        LuskoCameraMicConfig(document: LuskoConfigStore.shared.document)
    }

    func save(_ config: LuskoCameraMicConfig) {
        LuskoConfigStore.shared.mutate { config.store(into: &$0) }
        LuskoConfigStore.shared.save()
    }
}

@MainActor
final class LuskoCameraMicLive: ObservableObject {
    static let shared = LuskoCameraMicLive()
    private static let logger = Logger(subsystem: LuskoConfigPaths.logSubsystem, category: "cameraMic")

    /// Bumped whenever either service changes, so SwiftUI re-reads them.
    @Published private(set) var revision = 0
    @Published private(set) var fix: FixState = .idle

    let camera = LuskoCameraMicService.shared
    let mic = LuskoMicService.shared
    let hal = LuskoMicHAL()
    private let usb = LuskoUSBCameraWatcher()
    private let wake = LuskoWakeWatcher()
    private let stream = LuskoCMIOStreamWatcher()
    private var attached = false
    /// Present only while the feature is available; emptied on uninstall.
    private let observers = LuskoObserverBag()

    private init() {}

    nonisolated static func log(_ line: String) {
        logger.notice("\(line, privacy: .public)")
    }

    var isAvailable: Bool { AppFeature.cameraMic.isAvailable }
    var captureEnabled: Bool { UserDefaults.standard.bool(forKey: LuskoCameraMicKeys.captureEnabled) }

    // MARK: sync

    func sync() {
        attachIfNeeded()
        let available = isAvailable
        Self.log("cameraMic sync available=\(available) capture=\(captureEnabled)")
        camera.sync(available: available)
        mic.sync(available: available)
        if available {
            installObserversIfNeeded()
        } else if !observers.isEmpty {
            // Uninstall leaves nothing registered. The terminate hook goes
            // with it, so the check's temp WAV is removed now instead.
            observers.removeAll()
            LuskoMicCapture.removeWAV()
            Self.log("cameraMic observers removed")
        }
        if !available || !captureEnabled {
            LuskoMicCapture.shared.stopAll()
            cancelFix()
        }
        revision += 1
    }

    /// The Q6 switch, written exactly the way upstream's Command Bar row writes
    /// it: the key, then a `FeatureRuntime` sync of this feature.
    func setCaptureEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LuskoCameraMicKeys.captureEnabled)
        FeatureRuntime.shared.sync([.cameraMic])
    }

    private func attachIfNeeded() {
        guard !attached else { return }
        attached = true
        let clock = LuskoMainClock()
        let config = LuskoLiveCameraMicConfigPort()
        camera.attach(LuskoCameraMicPorts(
            usb: usb, wake: wake, stream: stream, clock: clock,
            transport: { identity in
                do {
                    return try LuskoUVCIOKitTransport(vendorID: Int(identity.vendorID),
                                                      productID: Int(identity.productID),
                                                      locationID: identity.locationID.map(Int.init))
                } catch {
                    Self.log("transport camera=\(identity.key) open failed: \(error)")
                    return nil
                }
            },
            config: config, defaults: .standard, log: Self.log))
        camera.onChange = { [weak self] in self?.revision += 1 }
        mic.attach(LuskoMicPorts(
            hal: hal, gate: LuskoLiveMuteGate(), clock: clock, config: config, defaults: .standard,
            enforcerInputs: {
                (AppFeature.mixer.isAvailable,
                 AppFeature.audioPriority.isAvailable
                    && UserDefaults.standard.bool(forKey: DefaultsKey.audioPriorityInputEnabled))
            },
            upstreamSetPreferred: { AudioInputDeviceManager.shared.setPreferredInputDeviceUID($0) },
            log: Self.log))
        mic.onChange = { [weak self] in self?.revision += 1 }
    }

    /// Idempotent: adds the two observers only when none are registered.
    private func installObserversIfNeeded() {
        guard observers.isEmpty else { return }
        observers.add(LuskoConfigService.didChangeExternally) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.mic.reloadConfig()
                self?.revision += 1
            }
        }
        observers.add(NSApplication.willTerminateNotification) { _ in
            MainActor.assumeIsolated { LuskoMicCapture.removeWAV() }
        }
    }

    // MARK: Fix my color

    enum FixState {
        case idle
        case running(String)
        case done(LuskoColorTuneResult, before: CGImage?, after: CGImage?, fellBack: Bool)
        case failed(String)

        var isRunning: Bool { if case .running = self { return true } else { return false } }
    }

    private var fixCancel: LuskoCancelFlag?

    func startFix(camera identity: LuskoCameraIdentity, mode: LuskoColorCastMode) {
        guard !fix.isRunning else { return }
        guard captureEnabled else { fix = .failed(LuskoCameraMicStrings.captureOffHint); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            runFix(identity, mode: mode)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if granted { self.runFix(identity, mode: mode) }
                        else { self.fix = .failed("Camera access is off for Lusko.") }
                    }
                }
            }
        default:
            fix = .failed("Camera access is off for Lusko.")
        }
    }

    private func runFix(_ identity: LuskoCameraIdentity, mode: LuskoColorCastMode) {
        guard let transport = camera.transport(for: identity) else {
            fix = .failed(LuskoCameraMicStrings.FixColor.noCamera)
            return
        }
        guard let device = LuskoCameraFrameGrabber.device(for: identity) else {
            fix = .failed(LuskoCameraMicStrings.FixColor.noCamera)
            return
        }
        let grabber: LuskoCameraFrameGrabber
        do {
            grabber = try LuskoCameraFrameGrabber(device: device, mode: mode,
                                                  skinHueTarget: LuskoCameraMicKeys.skinHue(.standard))
        } catch {
            fix = .failed("\(error)")
            return
        }
        let cancel = LuskoCancelFlag()
        fixCancel = cancel
        camera.isTuning = true
        fix = .running(LuskoCameraMicStrings.FixColor.measuring)
        UserDefaults.standard.set(mode.rawValue, forKey: LuskoCameraMicKeys.colorMode)
        let started = ProcessInfo.processInfo.systemUptime
        Self.log("fix-color start camera=\(identity.key) mode=\(mode.rawValue)")
        DispatchQueue.global(qos: .userInitiated).async {
            grabber.start()
            var beforeFrame: LuskoFrame?
            let tuner = LuskoColorTuner(transport: transport, probe: FirstFrameProbe(grabber) { beforeFrame = $0 },
                                        cancel: cancel) { text in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if LuskoCameraMicLive.shared.fix.isRunning { LuskoCameraMicLive.shared.fix = .running(text) }
                } }
            }
            let outcome = tuner.run()
            let afterFrame = grabber.lastFrame
            let fellBack = grabber.lastFellBack
            grabber.stop()
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let live = LuskoCameraMicLive.shared
                    live.camera.isTuning = false
                    live.fixCancel = nil
                    switch outcome {
                    case let .tuned(result):
                        Self.log("fix-color done camera=\(identity.key) kelvin=\(result.kelvin) hue=\(result.hue.map(String.init) ?? "none") "
                            + "b-before=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), result.before.b)) b-after=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), result.after.b)) "
                            + "a-after=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), result.after.a)) iterations=\(result.iterations) "
                            + "elapsed=\(String(format: "%.1fs", locale: Locale(identifier: "en_US_POSIX"), elapsed))")
                        live.fix = .done(result, before: beforeFrame.flatMap(LuskoCameraFrameGrabber.cgImage),
                                         after: afterFrame.flatMap(LuskoCameraFrameGrabber.cgImage), fellBack: fellBack)
                    case let .failed(error, restored):
                        Self.log("fix-color failed camera=\(identity.key) error=\(error) restored=\(restored)")
                        live.fix = .failed(error.description + " "
                            + (restored ? LuskoCameraMicStrings.FixColor.restoredNote
                                        : LuskoCameraMicStrings.FixColor.restoreFailed))
                    }
                }
            }
        }
    }

    func cancelFix() {
        fixCancel?.cancel()
    }

    func dismissFix() {
        if !fix.isRunning { fix = .idle }
    }

    /// "Save as preset": stores the result and makes it active.
    func saveFix(_ result: LuskoColorTuneResult, camera identity: LuskoCameraIdentity) {
        let id = "fixed-\(result.kelvin)k"
        camera.updateConfig { config in
            let index = config.cameraIndex(for: identity) ?? {
                config.cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(identity),
                                                        name: camera.connected[identity] ?? identity.key,
                                                        activePreset: nil))
                return config.cameras.count - 1
            }()
            config.cameras[index].presets.removeAll { $0.id == id }
            config.cameras[index].presets.append(LuskoCameraPreset(
                id: id, name: "\(LuskoCameraMicStrings.FixColor.savedName) \(result.kelvin)K",
                values: result.presetValues))
            config.cameras[index].activePreset = id
        }
        fix = .idle
    }

    /// Restores the run's starting values (the "Cancel" on a finished result).
    func revertFix(_ result: LuskoColorTuneResult, camera identity: LuskoCameraIdentity) {
        if let transport = camera.transport(for: identity) {
            let tuner = LuskoColorTuner(transport: transport, probe: NoProbe())
            let ok = tuner.restore(result.restorePoint)
            Self.log("fix-color revert camera=\(identity.key) restored=\(ok)")
        }
        fix = .idle
    }

    /// Captures the first averaged frame (the "before" thumbnail).
    private final class FirstFrameProbe: LuskoColorProbe {
        let grabber: LuskoCameraFrameGrabber
        var first: ((LuskoFrame) -> Void)?
        init(_ grabber: LuskoCameraFrameGrabber, first: @escaping (LuskoFrame) -> Void) {
            self.grabber = grabber
            self.first = first
        }
        func measure() throws -> LuskoColorCast {
            let cast = try grabber.measure()
            if let frame = grabber.lastFrame, let first { first(frame); self.first = nil }
            return cast
        }
    }

    private final class NoProbe: LuskoColorProbe {
        func measure() throws -> LuskoColorCast { throw LuskoColorTuneError.noMeasurement("unused") }
    }
}
