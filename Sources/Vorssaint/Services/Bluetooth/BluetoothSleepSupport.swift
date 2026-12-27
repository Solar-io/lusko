// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// The decisions behind Bluetooth on sleep, kept free of AppKit and IOKit so
/// they can be tested directly.
///
/// The rule the whole feature turns on: Vorssaint only ever puts back what it
/// took away. Bluetooth already off when the Mac went to sleep is never
/// switched on for the user, which is the part a plain sleep-and-wake toggle
/// gets wrong.
enum BluetoothSleepSupport {
    /// What to do as the Mac goes to sleep.
    struct SleepPlan: Equatable {
        /// Whether Bluetooth should be switched off now.
        let powersOff: Bool
        /// Whether a later wake owes the user a restore.
        let owesRestore: Bool
    }

    static func sleepPlan(isPoweredOn: Bool, restoresOnWake: Bool) -> SleepPlan {
        guard isPoweredOn else { return SleepPlan(powersOff: false, owesRestore: false) }
        return SleepPlan(powersOff: true, owesRestore: restoresOnWake)
    }

    /// Whether waking (or a launch that finds a restore still owed, because
    /// the Mac was shut down while asleep) should switch Bluetooth back on.
    /// Bluetooth the user turned on themselves in the meantime is left alone.
    /// Every launch asks, so the controller is read only when a restore is owed.
    static func restores(owesRestore: Bool, isPoweredOn: @autoclosure () -> Bool) -> Bool {
        owesRestore && !isPoweredOn()
    }
}

/// One Mac sleep, from the notice to the wake. Every touch of the controller goes through here.
///
/// The controller calls block while macOS asks for the Bluetooth permission, and the sleep path once
/// made that the first time it asked: the app hung, and the answer arrived on an awake Mac, where the
/// waiting "switch it off" then ran and left it off. So the controller is touched only once access is
/// already given, and it is switched off only while the sleep that asked for it is still going on.
final class BluetoothSleepCycle {
    struct Environment {
        /// Access has been given already, so a controller call cannot raise the question.
        var mayUse: () -> Bool
        var isPoweredOn: () -> Bool
        var setPowered: (Bool) -> Void
        var owesRestore: () -> Bool
        var setOwesRestore: (Bool) -> Void
        var restoresOnWake: () -> Bool
        /// Seconds on a clock that keeps running while the Mac sleeps.
        var now: () -> TimeInterval
    }

    /// A power reading that took longer than this waited on something; the moment has passed.
    static let lateAfter: TimeInterval = 5

    private let environment: Environment
    private var generation = 0
    private var isSleeping = false

    init(environment: Environment) {
        self.environment = environment
    }

    func willSleep() {
        generation += 1
        let sleep = generation
        isSleeping = true
        guard environment.mayUse() else { return }
        let asked = environment.now()
        let isPoweredOn = environment.isPoweredOn()
        guard sleep == generation, environment.now() - asked < Self.lateAfter else { return }
        let plan = BluetoothSleepSupport.sleepPlan(isPoweredOn: isPoweredOn,
                                                   restoresOnWake: environment.restoresOnWake())
        // Already off: a restore still owed from an earlier sleep with no wake between stands.
        guard plan.powersOff else { return }
        environment.setOwesRestore(plan.owesRestore)
        environment.setPowered(false)
    }

    func didWake() {
        generation += 1
        isSleeping = false
        restoreIfOwed()
    }

    /// Only ever switches Bluetooth on. Without access the debt is kept until there is.
    func restoreIfOwed() {
        guard !isSleeping, environment.mayUse(), environment.owesRestore() else { return }
        let restores = BluetoothSleepSupport.restores(owesRestore: true, isPoweredOn: environment.isPoweredOn())
        // Settled either way: Bluetooth the user switched on themselves cancels it.
        environment.setOwesRestore(false)
        if restores { environment.setPowered(true) }
    }
}
