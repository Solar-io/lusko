// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The level pin: put a user-chosen input volume back on the pinned mic
// (docs/lusko/WPE-CAMERA-MIC.md §4.7).
//
// THREE RULES, each with a test that fails without it:
//
//   * FIRST RUN NEVER CHANGES THE LEVEL (owner rule, T19, M-E20). The pin is
//     seeded disabled; with `enabled` false this object performs no write of
//     any kind. Only "Apply suggested level" or the slider (with the pin on)
//     turns it on.
//   * A MUTED MIC IS NEVER REOPENED (T17, M-E18). Every write goes through
//     `LuskoMuteGate`, which refuses while upstream's mic mute is on — mute
//     silences a switchless device by setting its volume to 0, and a level
//     write that bypassed the gate would unmute the owner mid-call.
//   * NO FIGHTS (T18, M-E19). In `hold` mode an external change is answered,
//     but more than 3 within 30 s suspends the hold and says who to talk to
//     (Teams' "Automatically adjust mic sensitivity"). The default mode,
//     `reconnect`, ignores volume changes entirely, because the owner relies
//     on Teams' AGC (R7).
//
// When it applies: the pinned device appears, becomes the default input, the
// system wakes, or the app launches — and only while the effective default
// input IS `levelPin.deviceUID`.

import Foundation

final class LuskoMicLevelHold {
    static let fightWindow: TimeInterval = 30
    /// More than this many external changes inside `fightWindow` suspends.
    static let fightLimit = 3
    /// A volume notification this soon after our own write, at our value, is
    /// our own echo, not an external change.
    static let echoWindow: TimeInterval = 0.5
    /// Below this the level is already right and nothing is written.
    static let tolerance = 0.005

    enum State: Equatable, Sendable {
        case off
        case armed
        case suspended(Reason)

        enum Reason: String, Equatable, Sendable {
            case externalChanges = "external-changes"
        }
    }

    enum Trigger: String, Equatable, Sendable {
        case launch
        case deviceAppeared = "device-appeared"
        case becameDefault = "became-default"
        case wake
        case hold
        case userSet = "user-set"
    }

    private let hal: LuskoMicHALPort
    private let gate: LuskoMuteGate
    private let clock: LuskoClock
    private let log: (String) -> Void

    private(set) var config = LuskoMicLevelPinConfig()
    private(set) var state: State = .off
    /// Writes that actually reached the HAL. For the tests and the log.
    private(set) var writeCount = 0
    /// Writes the gate refused (muted).
    private(set) var refusedCount = 0
    private var externalChanges: [TimeInterval] = []
    private var lastWrite: (time: TimeInterval, scalar: Double)?

    var onChange: (() -> Void)?

    init(hal: LuskoMicHALPort, gate: LuskoMuteGate, clock: LuskoClock,
         log: @escaping (String) -> Void = { _ in }) {
        self.hal = hal
        self.gate = gate
        self.clock = clock
        self.log = log
    }

    /// New config from the page or config.json. Changing anything clears a
    /// suspension: the user has acted.
    func update(_ config: LuskoMicLevelPinConfig) {
        let changed = config != self.config
        self.config = config
        if !config.enabled || config.deviceUID == nil || config.scalar == nil {
            state = .off
        } else if changed || state == .off {
            state = .armed
            externalChanges.removeAll()
        }
        hal.watchVolume(uid: config.enabled && config.mode == .hold ? config.deviceUID : nil)
        onChange?()
    }

    /// Stop everything this object watches. No write happens after this.
    func stop() {
        hal.watchVolume(uid: nil)
        state = .off
        externalChanges.removeAll()
    }

    /// A reason to re-apply. Writes at most once.
    func apply(_ trigger: Trigger) {
        guard state == .armed, let uid = config.deviceUID, let target = config.scalar else { return }
        guard hal.defaultInputUID() == uid else { return }
        if let current = hal.inputVolume(uid: uid), abs(current - target) <= Self.tolerance { return }
        write(uid: uid, scalar: target, trigger: trigger)
    }

    /// A volume notification on the watched device.
    func volumeChanged(uid: String, scalar: Double) {
        guard config.enabled, config.mode == .hold, state == .armed,
              uid == config.deviceUID, let target = config.scalar else { return }
        let now = clock.now
        if let last = lastWrite, now - last.time <= Self.echoWindow,
           abs(last.scalar - scalar) <= Self.tolerance {
            return // our own write coming back
        }
        if abs(scalar - target) <= Self.tolerance { return }
        externalChanges = externalChanges.filter { now - $0 <= Self.fightWindow } + [now]
        if externalChanges.count > Self.fightLimit {
            state = .suspended(.externalChanges)
            log("level-pin suspended reason=external-changes count=\(externalChanges.count)")
            onChange?()
            return
        }
        apply(.hold)
    }

    private func write(uid: String, scalar: Double, trigger: Trigger) {
        let ran = gate.withUnmutedInput {
            if hal.setInputVolume(uid: uid, scalar: scalar) {
                writeCount += 1
                lastWrite = (clock.now, scalar)
            }
        }
        if ran {
            log("level-pin write trigger=\(trigger.rawValue) device=\(uid) scalar="
                + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), scalar))
        } else {
            refusedCount += 1
            log("level-pin skipped trigger=\(trigger.rawValue) reason=muted")
        }
    }
}
