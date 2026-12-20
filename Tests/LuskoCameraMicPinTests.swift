// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E Camera & Mic — the mic pin and the level pin
// (docs/lusko/WPE-CAMERA-MIC.md §4.6, §4.7, §7.1 T17–T20), plus the Q4 label.
//
// `LuskoFakeHAL` and `LuskoFakeGate` are inputs: a CoreAudio that records what
// was written to it, and a mute gate that is open or closed. Neither
// re-implements a decision under test.

import Foundation

final class LuskoFakeHAL: LuskoMicHALPort {
    var devices: [LuskoMicDevice] = [
        LuskoMicDevice(uid: "usb-pnp", name: "USB PnP Sound Device", isVirtual: false),
        LuskoMicDevice(uid: "mbp", name: "MacBook Pro Microphone", isVirtual: false),
        LuskoMicDevice(uid: "blackhole", name: "iContact Control", isVirtual: true),
    ]
    var defaultUID: String? = "usb-pnp"
    var volumes: [String: Double] = ["usb-pnp": 0.33, "mbp": 0.5]
    private(set) var setDefaultCalls: [String] = []
    private(set) var volumeWrites: [(uid: String, scalar: Double)] = []
    private(set) var handler: ((LuskoMicHALEvent) -> Void)?
    private(set) var watchedVolume: String?
    var isListening: Bool { handler != nil }

    func inputDevices() -> [LuskoMicDevice] { devices }
    func defaultInputUID() -> String? { defaultUID }
    func setDefaultInput(uid: String) -> Bool {
        setDefaultCalls.append(uid)
        defaultUID = uid
        return true
    }
    func inputVolume(uid: String) -> Double? { volumes[uid] }
    func setInputVolume(uid: String, scalar: Double) -> Bool {
        volumeWrites.append((uid, scalar))
        volumes[uid] = scalar
        return true
    }
    func decibelTransform(uid: String) -> LuskoMicCheckAnalysis.DecibelTransform? { nil }
    func startListening(_ handler: @escaping (LuskoMicHALEvent) -> Void) { self.handler = handler }
    func stopListening() { handler = nil; watchedVolume = nil }
    func watchVolume(uid: String?) { watchedVolume = uid }
    func send(_ event: LuskoMicHALEvent) { handler?(event) }
}

final class LuskoFakeGate: LuskoMuteGate {
    var open = true
    private(set) var asked = 0
    func withUnmutedInput(_ write: () -> Void) -> Bool {
        asked += 1
        guard open else { return false }
        write()
        return true
    }
}

enum LuskoCameraMicPinTests {
    static func run(_ suite: TestSuite) {
        muteGate(suite)
        fightDetection(suite)
        firstRun(suite)
        pinOwnership(suite)
        pinConsent(suite)
        liveSeams(suite)
        otherEnforcer(suite)
        processingLabel(suite)
    }

    private static func pin(_ mode: LuskoMicLevelPinConfig.Mode = .reconnect,
                            scalar: Double = 0.55) -> LuskoMicLevelPinConfig {
        LuskoMicLevelPinConfig(enabled: true, deviceUID: "usb-pnp", scalar: scalar, mode: mode)
    }

    // MARK: T17 — a muted mic is never reopened (M-E18)

    private static func muteGate(_ suite: TestSuite) {
        let hal = LuskoFakeHAL(), gate = LuskoFakeGate(), clock = LuskoFakeClock()
        gate.open = false
        let hold = LuskoMicLevelHold(hal: hal, gate: gate, clock: clock)
        hold.update(pin(.hold))
        hold.apply(.launch)
        hold.apply(.deviceAppeared)
        hold.apply(.wake)
        hold.volumeChanged(uid: "usb-pnp", scalar: 0.1)
        suite.expect(hal.volumeWrites.isEmpty,
                     "T17: a muted mic is never reopened by level hold: got \(hal.volumeWrites.count) write(s)")
        suite.expect(gate.asked >= 4 && hold.refusedCount >= 4,
                     "T17: every trigger reached the gate (so the zero above is the gate's doing): "
                        + "asked \(gate.asked), refused \(hold.refusedCount)")

        gate.open = true
        hold.apply(.wake)
        suite.expect(hal.volumeWrites.count == 1 && hal.volumes["usb-pnp"] == 0.55,
                     "T17: with the gate open the same trigger writes once: got \(hal.volumeWrites.count)")
        hold.apply(.wake)
        suite.expect(hal.volumeWrites.count == 1, "T17: a level already at the target is not rewritten")

        hal.defaultUID = "mbp"
        hal.volumes["usb-pnp"] = 0.2
        hold.apply(.wake)
        suite.expect(hal.volumeWrites.count == 1,
                     "T17: no write while the pinned device is not the default input")
    }

    // MARK: T18 — fight detection (M-E19)

    private static func fightDetection(_ suite: TestSuite) {
        let hal = LuskoFakeHAL(), gate = LuskoFakeGate(), clock = LuskoFakeClock()
        let hold = LuskoMicLevelHold(hal: hal, gate: gate, clock: clock)
        hold.update(pin(.hold))
        suite.expect(hal.watchedVolume == "usb-pnp", "T18: hold mode watches the pinned device's volume")
        for second in [0.0, 5, 10, 15, 20] {
            clock.advance(by: second - clock.now)
            hal.volumes["usb-pnp"] = 0.3
            hold.volumeChanged(uid: "usb-pnp", scalar: 0.3)
        }
        suite.expect(hal.volumeWrites.count == 3,
                     "T18: 4 external changes in 30 s suspend the hold: got \(hal.volumeWrites.count) counter-writes")
        suite.expect(hold.state == .suspended(.externalChanges),
                     "T18: the hold is suspended for external changes: got \(hold.state)")

        // Our own write echoing back is not an external change.
        let echoHAL = LuskoFakeHAL(), echoClock = LuskoFakeClock()
        let echo = LuskoMicLevelHold(hal: echoHAL, gate: LuskoFakeGate(), clock: echoClock)
        echo.update(pin(.hold))
        echoHAL.volumes["usb-pnp"] = 0.3
        echo.volumeChanged(uid: "usb-pnp", scalar: 0.3)
        for _ in 0..<5 { echo.volumeChanged(uid: "usb-pnp", scalar: 0.55) }
        suite.expect(echo.state == .armed && echoHAL.volumeWrites.count == 1,
                     "T18: our own write coming back is not counted: state \(echo.state)")

        // Reconnect mode ignores volume changes entirely (R7).
        let calmHAL = LuskoFakeHAL()
        let calm = LuskoMicLevelHold(hal: calmHAL, gate: LuskoFakeGate(), clock: LuskoFakeClock())
        calm.update(pin(.reconnect))
        suite.expect(calmHAL.watchedVolume == nil, "T18: reconnect mode does not watch the volume")
        calm.volumeChanged(uid: "usb-pnp", scalar: 0.1)
        suite.expect(calmHAL.volumeWrites.isEmpty, "T18: reconnect mode never answers a volume change")
    }

    // MARK: Service harness

    private final class Harness {
        let hal = LuskoFakeHAL()
        let gate = LuskoFakeGate()
        let clock = LuskoFakeClock()
        let config: LuskoFakeConfigPort
        let defaults: UserDefaults
        let suiteName = "com.vorssaint.tests.cameraMic-mic.\(UUID().uuidString)"
        var mixerAvailable = false
        var priority = false
        private(set) var upstreamPins: [String?] = []
        let service = LuskoMicService()

        /// `pinOn` stands for "the user turned Keep this mic selected on"; the
        /// tests of what the pin does once on pass true, and `pinConsent` checks
        /// the seeded-off state with false.
        init(config: LuskoCameraMicConfig = LuskoCameraMicConfig(), pinned: String? = "usb-pnp",
             pinOn: Bool = true) {
            self.config = LuskoFakeConfigPort(config)
            defaults = UserDefaults(suiteName: suiteName)!
            if let pinned { defaults.set(pinned, forKey: DefaultsKey.preferredInputDevice) }
            if pinOn { defaults.set(true, forKey: LuskoCameraMicKeys.micPinEnabled) }
            service.attach(LuskoMicPorts(
                hal: hal, gate: gate, clock: clock, config: self.config, defaults: defaults,
                enforcerInputs: { [unowned self] in (self.mixerAvailable, self.priority) },
                upstreamSetPreferred: { [unowned self] in self.upstreamPins.append($0) }))
        }

        deinit { defaults.removePersistentDomain(forName: suiteName) }
    }

    // MARK: T19 — first run never changes the input level (M-E20)

    private static func firstRun(_ suite: TestSuite) {
        let fresh = Harness()
        fresh.service.sync(available: true)
        fresh.hal.send(.wake)
        fresh.hal.send(.devicesChanged)
        fresh.clock.advance(by: 1)
        suite.expect(fresh.hal.volumeWrites.isEmpty,
                     "T19: first run never changes the input level: got \(fresh.hal.volumeWrites.count) write(s)")
        suite.expect(fresh.service.levelHold?.state == .off, "T19: the level pin starts off")
        suite.expect(LuskoMicLevelPinConfig().enabled == false, "T19: the level pin is seeded disabled")

        // An agent wrote a device and level but never said "enabled": still off.
        let json = LuskoJSONValue.object(["mic": .object(["levelPin": .object([
            "deviceUID": .string("usb-pnp"), "scalar": .double(0.55)])])])
        let half = Harness(config: LuskoCameraMicConfig(json: json))
        half.service.sync(available: true)
        half.hal.send(.wake)
        half.clock.advance(by: 1)
        suite.expect(half.hal.volumeWrites.isEmpty,
                     "T19: a level pin without `enabled` writes nothing: got \(half.hal.volumeWrites.count) write(s)")

        // Positive control: the user turns it on → exactly one write.
        half.service.setLevelPin(pin())
        suite.expect(half.hal.volumeWrites.count == 1 && half.hal.volumes["usb-pnp"] == 0.55,
                     "T19: Apply suggested level writes once: got \(half.hal.volumeWrites.count)")
        suite.expect(half.config.config.levelPin == pin(), "T19: the level pin is persisted in config.json")

        // Reconnect re-applies.
        half.hal.volumes["usb-pnp"] = 0.2
        half.hal.devices.removeAll { $0.uid == "usb-pnp" }
        half.hal.defaultUID = "mbp"
        half.hal.send(.devicesChanged)
        half.clock.advance(by: 0.3)
        half.hal.devices.insert(LuskoMicDevice(uid: "usb-pnp", name: "USB PnP Sound Device", isVirtual: false), at: 0)
        half.hal.defaultUID = "usb-pnp"
        half.hal.send(.devicesChanged)
        half.clock.advance(by: 0.3)
        suite.expect(half.hal.volumeWrites.count == 2 && half.hal.volumes["usb-pnp"] == 0.55,
                     "T19/L10: the pinned level is put back when the mic reappears: got \(half.hal.volumeWrites.count)")

        half.service.sync(available: false)
        suite.expect(!half.hal.isListening && half.hal.watchedVolume == nil,
                     "T7 (mic): uninstall leaves 0 HAL listeners")
    }

    // MARK: T20 — pin ownership (M-E21)

    private static func pinOwnership(_ suite: TestSuite) {
        suite.expect(LuskoMicPinPolicy.enforcer(mixerAvailable: true, priorityInputActive: false) == .upstream,
                     "T20: the volume mixer installed → upstream enforces")
        suite.expect(LuskoMicPinPolicy.enforcer(mixerAvailable: true, priorityInputActive: true) == .priority,
                     "T20: input priority on → priority owns the input")
        suite.expect(LuskoMicPinPolicy.enforcer(mixerAvailable: false, priorityInputActive: false) == .mixer,
                     "T20: neither → Camera & Mic enforces")

        let upstream = Harness()
        upstream.mixerAvailable = true
        upstream.hal.defaultUID = "mbp"
        upstream.service.sync(available: true)
        upstream.hal.send(.defaultInputChanged)
        upstream.clock.advance(by: 1)
        suite.expect(upstream.hal.setDefaultCalls.isEmpty,
                     "T20: two writers: upstream enforcing and so are we: got \(upstream.hal.setDefaultCalls)")
        upstream.service.setPinnedUID("mbp")
        suite.expect(upstream.upstreamPins == ["mbp"],
                     "T20: with upstream enforcing, the pin goes through upstream's manager: got \(upstream.upstreamPins)")

        let priority = Harness()
        priority.mixerAvailable = true
        priority.priority = true
        priority.hal.defaultUID = "mbp"
        priority.service.sync(available: true)
        priority.clock.advance(by: 1)
        suite.expect(priority.hal.setDefaultCalls.isEmpty && priority.service.enforcer == .priority,
                     "T20: priority owns the input and we write nothing: got \(priority.hal.setDefaultCalls)")

        let ours = Harness()
        ours.hal.defaultUID = "mbp"
        ours.service.sync(available: true)
        suite.expect(ours.hal.setDefaultCalls == ["usb-pnp"],
                     "T20: neither running → we switch to the pinned mic at start: got \(ours.hal.setDefaultCalls)")
        ours.hal.defaultUID = "mbp"
        ours.clock.advance(by: 1)
        ours.hal.send(.defaultInputChanged)
        ours.hal.send(.devicesChanged)
        ours.clock.advance(by: 0.25)
        suite.expect(ours.hal.setDefaultCalls == ["usb-pnp", "usb-pnp"],
                     "T20: macOS switching away is undone once, after the 200 ms coalesce: got \(ours.hal.setDefaultCalls)")

        let missing = Harness()
        missing.hal.devices.removeAll { $0.uid == "usb-pnp" }
        missing.hal.defaultUID = "mbp"
        missing.service.sync(available: true)
        missing.clock.advance(by: 1)
        suite.expect(missing.hal.setDefaultCalls.isEmpty,
                     "T20: an unplugged pinned mic is not 'applied': got \(missing.hal.setDefaultCalls)")

        suite.expect(LuskoMicPinPolicy.pickerLabel(LuskoMicDevice(uid: "b", name: "iContact Control", isVirtual: true))
                        == "iContact Control (virtual)",
                     "T20: a virtual input is labelled")
    }

    // MARK: T20b — the pin is seeded off (QA defect, §16.9, M-E21b)

    private static func pinConsent(_ suite: TestSuite) {
        // Upstream's volume mixer left a preferred mic behind, then was
        // uninstalled, so Camera & Mic is the enforcer. Installing Camera & Mic
        // must not act on that leftover.
        let stale = Harness(pinned: "usb-pnp", pinOn: false)
        stale.hal.defaultUID = "mbp"
        stale.service.sync(available: true)
        stale.hal.send(.defaultInputChanged)
        stale.hal.send(.wake)
        stale.clock.advance(by: 1)
        stale.service.sync(available: true)
        suite.expect(stale.service.enforcer == .mixer && stale.service.pinnedUID == "usb-pnp",
                     "T20b: the precondition holds (we are the enforcer and a stale pin is present)")
        suite.expect(stale.hal.setDefaultCalls.isEmpty && stale.hal.defaultUID == "mbp",
                     "T20b: enabling Camera & Mic with a stale preferredInputDevice makes 0 setDefaultInput calls: "
                     + "got \(stale.hal.setDefaultCalls)")
        suite.expect(stale.service.pinEnabled == false
                        && stale.defaults.object(forKey: LuskoCameraMicKeys.micPinEnabled) == nil,
                     "T20b: the mic pin is seeded off and starting the feature does not turn it on")

        // Positive control: the user turns the pin on in our UI → we enforce
        // at once, and keep enforcing.
        stale.service.setPinEnabled(true)
        suite.expect(stale.hal.setDefaultCalls == ["usb-pnp"],
                     "T20b: turning the mic pin on enforces the pinned mic: got \(stale.hal.setDefaultCalls)")
        stale.clock.advance(by: 1)
        stale.hal.defaultUID = "mbp"
        stale.hal.send(.defaultInputChanged)
        stale.clock.advance(by: 0.25)
        suite.expect(stale.hal.setDefaultCalls == ["usb-pnp", "usb-pnp"],
                     "T20b: with the pin on, a switch away is undone: got \(stale.hal.setDefaultCalls)")

        // Turning it off again stops all writes.
        stale.service.setPinEnabled(false)
        stale.clock.advance(by: 1)
        stale.hal.defaultUID = "mbp"
        stale.hal.send(.defaultInputChanged)
        stale.clock.advance(by: 1)
        suite.expect(stale.hal.setDefaultCalls.count == 2,
                     "T20b: turning the mic pin off stops enforcing: got \(stale.hal.setDefaultCalls)")
    }

    // MARK: §16.9 — the live layer's two testable seams

    private final class Hits: @unchecked Sendable { var count = 0 }

    private static func liveSeams(_ suite: TestSuite) {
        // A grant that arrives after capture was switched off starts nothing.
        suite.expect(LuskoCaptureGate.afterPrompt(granted: true, captureEnabled: false) == .captureOff,
                     "§16.9: a mic grant arriving after capture was disabled does not start capture")
        suite.expect(LuskoCaptureGate.afterPrompt(granted: true, captureEnabled: true) == .start,
                     "§16.9: a mic grant with capture on starts capture")
        suite.expect(LuskoCaptureGate.afterPrompt(granted: false, captureEnabled: true) == .denied,
                     "§16.9: a refused prompt reports denied")

        // The observer bag really unregisters from the center it was given.
        let center = NotificationCenter()
        let name = Notification.Name("mixer.tests.cameraMic.observer")
        let hits = Hits()
        let bag = LuskoObserverBag(center: center)
        bag.add(name, queue: nil) { _ in hits.count += 1 }
        center.post(name: name, object: nil)
        suite.expect(bag.count == 1 && hits.count == 1,
                     "§16.9: an added observer is registered: count \(bag.count), hits \(hits.count)")
        bag.removeAll()
        center.post(name: name, object: nil)
        suite.expect(bag.isEmpty && hits.count == 1,
                     "§16.9: removeAll leaves 0 observers registered: count \(bag.count), hits \(hits.count)")
    }

    // MARK: R6 — another enforcer

    private static func otherEnforcer(_ suite: TestSuite) {
        let h = Harness()
        h.hal.defaultUID = "mbp"
        h.service.sync(available: true)
        for _ in 0..<4 {
            h.clock.advance(by: 0.05)
            h.hal.defaultUID = "mbp"      // someone else puts it back at once
            h.hal.send(.defaultInputChanged)
            h.clock.advance(by: 0.25)
        }
        suite.expect(h.service.otherEnforcerSuspected,
                     "R6: the input moving away within 200 ms of our write, 3 times, is another enforcer")
        let writes = h.hal.setDefaultCalls.count
        h.hal.send(.defaultInputChanged)
        h.clock.advance(by: 1)
        suite.expect(h.hal.setDefaultCalls.count == writes && writes <= 4,
                     "R6: once suspected we stop switching back: got \(h.hal.setDefaultCalls.count) after \(writes)")
    }

    // MARK: Q4 — the check says what it measured with

    private static func processingLabel(_ suite: TestSuite) {
        typealias S = LuskoCameraMicStrings.CheckRun
        suite.expect(LuskoMicCheckAnalysis.processingLabel(voiceIsolationActive: false, viApplies: true) == S.withoutVI,
                     "Q4: a check run in Standard mode is labelled without Voice Isolation")
        suite.expect(LuskoMicCheckAnalysis.processingLabel(voiceIsolationActive: true, viApplies: false) == S.withoutVI,
                     "Q4: if S2 proved VI does not reach our path, the label says without")
        suite.expect(LuskoMicCheckAnalysis.processingLabel(voiceIsolationActive: true, viApplies: nil) == S.viUnverified,
                     "Q4: before S2 the label says the effect is unverified")
        suite.expect(LuskoMicCheckAnalysis.processingLabel(voiceIsolationActive: true, viApplies: true) == S.withVI,
                     "Q4: VI active and proven → with Voice Isolation")
    }
}
