// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The mic half's orchestrator: the pin and the level pin
// (docs/lusko/WPE-CAMERA-MIC.md §4.6, §4.7).
//
// The camera half (`LuskoCameraMicService`) and this half share no state, only
// the config port. Both are started and stopped by the one `sync()` witness in
// `Live/LuskoCameraMicLive.swift`, and both leave NOTHING registered when the
// feature goes away.
//
// Pin enforcement follows `LuskoMicPinPolicy`, and only once the user has turned
// on our own "Keep this mic selected" switch (`LuskoCameraMicKeys.micPinEnabled`,
// seeded off). Then we write the default input only when neither upstream's volume mixer nor Audio device priority is running,
// and then only when upstream's own resolver says to. HAL notifications are
// coalesced for 200 ms, the same window upstream uses.
//
// R6 (another enforcer): if the default input moves away within 200 ms of our
// write three times, something else is enforcing a different mic — usually the
// official Vorssaint. We stop writing and say so rather than ping-pong.

import Foundation

struct LuskoMicPorts {
    var hal: LuskoMicHALPort
    var gate: LuskoMuteGate
    var clock: LuskoClock
    var config: LuskoCameraMicConfigPort
    var defaults: UserDefaults
    /// Read each time: whether upstream's volume mixer is installed, and
    /// whether Audio device priority is steering the input.
    var enforcerInputs: () -> (mixerAvailable: Bool, priorityInputActive: Bool)
    /// `AudioInputDeviceManager.shared.setPreferredInputDeviceUID(_:)` — used
    /// when upstream is the enforcer, so its manager re-reads the pin.
    var upstreamSetPreferred: (String?) -> Void
    var log: (String) -> Void = { _ in }
}

final class LuskoMicService {
    static let shared = LuskoMicService()
    static let coalesceDelay: TimeInterval = 0.2
    /// A default-input change this soon after our own write counts as a
    /// counter-write by another enforcer.
    static let fightWindow: TimeInterval = 0.2
    static let fightLimit = 3

    private(set) var ports: LuskoMicPorts?
    private(set) var isRunning = false
    private(set) var devices: [LuskoMicDevice] = []
    private(set) var defaultUID: String?
    private(set) var enforcer: LuskoMicPinEnforcer = .mixer
    /// Writes of the default input this service made.
    private(set) var defaultWrites = 0
    /// R6: another enforcer keeps moving the input away. We have stopped.
    private(set) var otherEnforcerSuspected = false
    private(set) var levelHold: LuskoMicLevelHold?

    private var pending: LuskoCancellable?
    private var lastDefaultWrite: TimeInterval?
    private var counterWrites = 0
    private var knownUIDs: Set<String> = []
    private var lastDefault: String?

    var onChange: (() -> Void)?

    init() {}

    func attach(_ ports: LuskoMicPorts) {
        if isRunning { stop() }
        self.ports = ports
    }

    func sync(available: Bool) {
        if available, !isRunning { start() }
        if !available, isRunning { stop() }
        if available, isRunning { evaluate() }
    }

    /// The pinned UID: upstream's key, sanitised upstream's way.
    var pinnedUID: String? {
        Defaults.sanitizedPreferredInputDeviceUID(ports?.defaults.object(forKey: DefaultsKey.preferredInputDevice))
    }

    /// Camera & Mic's own consent to enforce the pin. Seeded off; see
    /// `LuskoCameraMicKeys.micPinEnabled`.
    var pinEnabled: Bool {
        ports?.defaults.bool(forKey: LuskoCameraMicKeys.micPinEnabled) ?? false
    }

    var pinnedDevice: LuskoMicDevice? {
        guard let uid = pinnedUID else { return nil }
        return devices.first { $0.uid == uid }
    }

    // MARK: Start / stop

    private func start() {
        guard let ports else { return }
        let hold = LuskoMicLevelHold(hal: ports.hal, gate: ports.gate, clock: ports.clock, log: ports.log)
        hold.onChange = { [weak self] in self?.onChange?() }
        levelHold = hold
        isRunning = true
        ports.hal.startListening { [weak self] in self?.handle($0) }
        refresh()
        knownUIDs = Set(devices.map(\.uid))
        lastDefault = defaultUID
        hold.update(ports.config.load().levelPin)
        enforce()
        hold.apply(.launch)
        ports.log("cameraMic mic listeners started enforcer=\(enforcer.rawValue)")
        onChange?()
    }

    private func stop() {
        guard let ports else { return }
        pending?.cancel()
        pending = nil
        levelHold?.stop()
        levelHold = nil
        ports.hal.stopListening()
        isRunning = false
        devices = []
        ports.log("cameraMic mic listeners stopped")
        onChange?()
    }

    // MARK: User actions

    /// The picker. Writes upstream's key (through upstream's manager when it is
    /// the enforcer) and enforces at once.
    func setPinnedUID(_ uid: String?) {
        guard let ports else { return }
        let sanitized = Defaults.sanitizedPreferredInputDeviceUID(uid)
        otherEnforcerSuspected = false
        counterWrites = 0
        if enforcer == .upstream {
            ports.upstreamSetPreferred(sanitized)
        } else if let sanitized {
            ports.defaults.set(sanitized, forKey: DefaultsKey.preferredInputDevice)
        } else {
            ports.defaults.removeObject(forKey: DefaultsKey.preferredInputDevice)
        }
        evaluate()
    }

    /// The "Keep this mic selected" switch. On enforces at once; off stops
    /// every default-input write (the pinned UID itself is kept).
    func setPinEnabled(_ on: Bool) {
        guard let ports else { return }
        ports.defaults.set(on, forKey: LuskoCameraMicKeys.micPinEnabled)
        otherEnforcerSuspected = false
        counterWrites = 0
        ports.log("mic-pin enabled=\(on)")
        if isRunning { evaluate() } else { onChange?() }
    }

    /// The level pin's controls: persisted, then applied once.
    func setLevelPin(_ pin: LuskoMicLevelPinConfig) {
        guard let ports else { return }
        var config = ports.config.load()
        config.levelPin = pin
        ports.config.save(config)
        levelHold?.update(pin)
        levelHold?.apply(.userSet)
        onChange?()
    }

    /// config.json changed underneath us.
    func reloadConfig() {
        guard let ports, isRunning else { return }
        levelHold?.update(ports.config.load().levelPin)
    }

    // MARK: Events

    private func handle(_ event: LuskoMicHALEvent) {
        guard isRunning, let ports else { return }
        switch event {
        case .devicesChanged, .defaultInputChanged:
            if case .defaultInputChanged = event, let written = lastDefaultWrite,
               ports.clock.now - written <= Self.fightWindow,
               ports.hal.defaultInputUID() != pinnedUID {
                counterWrites += 1
                if counterWrites >= Self.fightLimit, !otherEnforcerSuspected {
                    otherEnforcerSuspected = true
                    ports.log("mic-pin suspended reason=another-enforcer")
                }
            }
            schedule()
        case let .volumeChanged(uid, scalar):
            levelHold?.volumeChanged(uid: uid, scalar: scalar)
        case .wake:
            levelHold?.apply(.wake)
            schedule()
        }
    }

    private func schedule() {
        guard let ports, pending == nil else { return }
        pending = ports.clock.schedule(after: Self.coalesceDelay) { [weak self] in
            self?.pending = nil
            self?.evaluate()
        }
    }

    private func refresh() {
        guard let ports else { return }
        devices = ports.hal.inputDevices()
        defaultUID = ports.hal.defaultInputUID()
        let inputs = ports.enforcerInputs()
        enforcer = LuskoMicPinPolicy.enforcer(mixerAvailable: inputs.mixerAvailable,
                                              priorityInputActive: inputs.priorityInputActive)
    }

    private func enforce() {
        // Only once the user has turned the pin on in our UI: a leftover
        // upstream `preferredInputDevice` is not a request to switch inputs.
        guard let ports, pinEnabled, !otherEnforcerSuspected else { return }
        guard let target = LuskoMicPinPolicy.switchTarget(
            enforcer: enforcer, preferredUID: pinnedUID,
            availableUIDs: Set(devices.map(\.uid)), currentUID: defaultUID) else { return }
        if ports.hal.setDefaultInput(uid: target) {
            defaultWrites += 1
            lastDefaultWrite = ports.clock.now
            ports.log("mic-pin write device=\(target)")
            defaultUID = ports.hal.defaultInputUID()
        }
    }

    private func evaluate() {
        guard isRunning else { return }
        refresh()
        enforce()
        let uids = Set(devices.map(\.uid))
        if let pinned = levelHold?.config.deviceUID {
            if uids.contains(pinned), !knownUIDs.contains(pinned) {
                levelHold?.apply(.deviceAppeared)
            } else if defaultUID == pinned, lastDefault != pinned {
                levelHold?.apply(.becameDefault)
            }
        }
        knownUIDs = uids
        lastDefault = defaultUID
        onChange?()
    }
}
