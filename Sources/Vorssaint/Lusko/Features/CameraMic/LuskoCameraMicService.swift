// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The Camera & Mic orchestrator (docs/lusko/WPE-CAMERA-MIC.md §4.1, §5.1).
//
// CAMERA HALF (the mic half is `LuskoMicService`). It owns the ports, turns events into
// coordinator triggers, keeps the state the UI renders, and — the property T7
// pins — when the feature goes away it leaves NOTHING behind: no watcher
// registered, no one-shot scheduled.
//
// Test-linked: every OS touchpoint is a port. The live adapters (IOKit watcher,
// NSWorkspace wake, CoreMediaIO stream listener, the IOKit transport) are
// attached by `Live/LuskoCameraMicLive.swift`'s `sync()` witness (§10 step 7).

import Foundation

// MARK: - Ports

enum LuskoCameraEvent: Equatable, Sendable {
    /// A UVC camera appeared. `atRegistration` is true for cameras already
    /// attached when the watcher armed (the IOKit iterator drain), which is
    /// the launch case.
    case arrived(LuskoCameraIdentity, name: String, atRegistration: Bool)
    case removed(LuskoCameraIdentity)
    case wake
    case streamStarted(LuskoCameraIdentity)
}

/// One notification source. `start` registers whatever OS observer backs it;
/// `stop` must remove it. The service starts and stops all of them together.
protocol LuskoCameraEventSource: AnyObject {
    func start(_ handler: @escaping (LuskoCameraEvent) -> Void)
    func stop()
    /// The cameras currently attached, so a per-device source (CoreMediaIO)
    /// can watch exactly those. Default: ignored.
    func watch(_ cameras: Set<LuskoCameraIdentity>)
}

extension LuskoCameraEventSource {
    func watch(_ cameras: Set<LuskoCameraIdentity>) {}
}

/// Where the config lives. The live port reads and writes
/// `LuskoConfigStore`'s document; tests hold it in memory.
protocol LuskoCameraMicConfigPort: AnyObject {
    func load() -> LuskoCameraMicConfig
    func save(_ config: LuskoCameraMicConfig)
}

struct LuskoCameraMicPorts {
    var usb: LuskoCameraEventSource
    var wake: LuskoCameraEventSource
    var stream: LuskoCameraEventSource
    var clock: LuskoClock
    /// Opens a transport for a camera, or nil when it cannot be reached.
    var transport: (LuskoCameraIdentity) -> LuskoUVCTransport?
    var config: LuskoCameraMicConfigPort
    var defaults: UserDefaults
    var log: (String) -> Void = { _ in }
}

// MARK: - Service

final class LuskoCameraMicService {
    static let shared = LuskoCameraMicService()
    static let resultHistoryLimit = 10

    private(set) var ports: LuskoCameraMicPorts?
    private var coordinator: LuskoCameraApplyCoordinator?
    private var transports: [LuskoCameraIdentity: LuskoUVCTransport] = [:]

    /// True between a `sync(available: true)` and the next `false`.
    private(set) var isRunning = false
    /// Cameras attached now, by identity, with the name the watcher reported.
    private(set) var connected: [LuskoCameraIdentity: String] = [:]
    /// The newest result per camera key.
    private(set) var lastResult: [String: LuskoCameraApplyResult] = [:]
    /// The last `resultHistoryLimit` results, newest first.
    private(set) var history: [LuskoCameraApplyResult] = []

    /// Called on the main thread whenever published state changes.
    var onChange: (() -> Void)?

    /// True while *Fix my color* drives the camera. Its own capture session
    /// starts the stream, and a stream-start (or any other) re-apply landing
    /// mid-search would write the preset over the temperature being measured.
    /// Triggers are dropped, not queued, while this is set; the tuner's result
    /// is what the user then saves or cancels.
    var isTuning = false

    init() {}

    /// Supplies the live (or fake) ports. Takes effect at the next start.
    func attach(_ ports: LuskoCameraMicPorts) {
        if isRunning { stop() }
        self.ports = ports
    }

    /// The feature runtime's single entry point: available → watchers armed;
    /// unavailable → everything torn down.
    func sync(available: Bool) {
        if available, !isRunning { start() }
        if !available, isRunning { stop() }
    }

    /// Re-apply now (the panel's **Reapply** button).
    func reapplyNow(_ camera: LuskoCameraIdentity) {
        guard isRunning, connected[camera] != nil else { return }
        coordinator?.trigger(.manual, camera: camera)
    }

    // MARK: Start / stop

    private func start() {
        guard let ports else { return }
        let coordinator = LuskoCameraApplyCoordinator(
            clock: ports.clock,
            resolve: { [weak self] in self?.target(for: $0) },
            log: ports.log)
        coordinator.onResult = { [weak self] in self?.record($0) }
        self.coordinator = coordinator
        isRunning = true
        for source in [ports.usb, ports.wake, ports.stream] {
            source.start { [weak self] in self?.handle($0) }
        }
        // The USB watcher's registration drain reports attached cameras from
        // INSIDE its start(), before the stream source has started, and a
        // source that has not started ignores `watch`. Tell it again now.
        // (Found by live phase L4; pinned by T7.)
        ports.stream.watch(Set(connected.keys))
        ports.log("cameraMic watchers started")
    }

    private func stop() {
        guard let ports else { return }
        for source in [ports.usb, ports.wake, ports.stream] { source.stop() }
        coordinator?.cancelAll()
        coordinator = nil
        transports.removeAll()
        connected.removeAll()
        isRunning = false
        ports.log("cameraMic watchers stopped")
        onChange?()
    }

    // MARK: Events

    private func handle(_ event: LuskoCameraEvent) {
        guard isRunning, let ports else { return }
        let config = ports.config.load()
        switch event {
        case let .arrived(camera, name, atRegistration):
            connected[camera] = name
            ports.stream.watch(Set(connected.keys))
            seedIfNeeded(camera, name: name, config: config)
            let reapply = config.cameraIndex(for: camera).map { config.cameras[$0].reapply }
            if isTuning {
                ports.log("reapply trigger=\(atRegistration ? "launch" : "usb-arrival") camera=\(camera.key) result=skipped(tuning)")
            } else if atRegistration {
                coordinator?.trigger(.launch, camera: camera)
            } else if reapply?.onConnect ?? true {
                coordinator?.trigger(.usbArrival, camera: camera)
            }
        case let .removed(camera):
            connected.removeValue(forKey: camera)
            transports.removeValue(forKey: camera)
            coordinator?.cancel(camera: camera)
            ports.stream.watch(Set(connected.keys))
        case .wake:
            guard !isTuning else { break }
            for camera in connected.keys.sorted(by: { $0.key < $1.key }) {
                let reapply = config.cameraIndex(for: camera).map { config.cameras[$0].reapply }
                if reapply?.onWake ?? true { coordinator?.trigger(.wake, camera: camera) }
            }
        case let .streamStarted(camera):
            guard connected[camera] != nil, !isTuning else { return }
            let reapply = config.cameraIndex(for: camera).map { config.cameras[$0].reapply }
            if reapply?.onStreamStart ?? true { coordinator?.trigger(.streamStarted, camera: camera) }
        }
        onChange?()
    }

    // MARK: Config edits (the surfaces)

    /// Reads, edits and persists the config, then re-renders.
    func updateConfig(_ body: (inout LuskoCameraMicConfig) -> Void) {
        guard let ports else { return }
        var config = ports.config.load()
        body(&config)
        ports.config.save(config)
        onChange?()
    }

    var config: LuskoCameraMicConfig { ports?.config.load() ?? LuskoCameraMicConfig() }

    /// Picks the active preset for a camera (nil = none) and, when one is
    /// picked and the camera is here, applies it now. Creates the camera's
    /// entry if it has none yet.
    func setActivePreset(_ id: String?, camera: LuskoCameraIdentity) {
        updateConfig { config in
            let index = config.cameraIndex(for: camera) ?? {
                config.cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(camera),
                                                        name: connected[camera] ?? camera.key,
                                                        activePreset: nil))
                return config.cameras.count - 1
            }()
            config.cameras[index].activePreset = id
        }
        if id != nil { reapplyNow(camera) }
    }

    /// Remembers a zoom or pan/tilt the person just set, as read back from the
    /// camera, so every re-apply trigger restores it. Anything that is not a
    /// framing control is ignored, so a colour change can never be stored here.
    func rememberFraming(_ control: String, _ value: LuskoUVCValue, camera: LuskoCameraIdentity) {
        guard LuskoCameraConfig.framingControls.contains(control) else { return }
        updateConfig { config in
            let index = config.cameraIndex(for: camera) ?? {
                config.cameras.append(LuskoCameraConfig(match: LuskoCameraMatch(camera),
                                                        name: connected[camera] ?? camera.key,
                                                        activePreset: nil))
                return config.cameras.count - 1
            }()
            config.cameras[index].framing[control] = value
        }
    }

    /// Forgets the remembered framing; the camera keeps whatever it holds now.
    func clearFraming(camera: LuskoCameraIdentity) {
        updateConfig { config in
            guard let index = config.cameraIndex(for: camera) else { return }
            config.cameras[index].framing = [:]
        }
    }

    /// The open transport for a connected camera, for the settings page's
    /// per-control rows and for Fix my color.
    func transport(for camera: LuskoCameraIdentity) -> LuskoUVCTransport? {
        guard connected[camera] != nil else { return nil }
        if let cached = transports[camera] { return cached }
        guard let opened = ports?.transport(camera) else { return nil }
        transports[camera] = opened
        return opened
    }

    private func target(for camera: LuskoCameraIdentity) -> LuskoCameraApplyTarget? {
        guard connected[camera] != nil, let ports, let transport = transport(for: camera) else {
            return nil
        }
        let config = ports.config.load()
        let values = config.cameraIndex(for: camera).flatMap { config.cameras[$0].reapplyValues }
        return LuskoCameraApplyTarget(transport: transport, presetValues: values)
    }

    private func seedIfNeeded(_ camera: LuskoCameraIdentity, name: String,
                              config: LuskoCameraMicConfig) {
        guard let ports, !ports.defaults.bool(forKey: LuskoCameraMicKeys.didSeed),
              let transport = transport(for: camera) else { return }
        var config = config
        let supported = transport.supportedControlNames ?? Set(LuskoUVCControlCatalog.all.map(\.name))
        if config.seedIfNeverSeeded(camera: camera, name: name, supported: supported,
                                    defaults: ports.defaults) {
            ports.config.save(config)
        }
    }

    private func record(_ result: LuskoCameraApplyResult) {
        lastResult[result.camera.key] = result
        history.insert(result, at: 0)
        if history.count > Self.resultHistoryLimit { history.removeLast(history.count - Self.resultHistoryLimit) }
        onChange?()
    }
}
