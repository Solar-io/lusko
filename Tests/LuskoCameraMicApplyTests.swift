// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E Camera & Mic — descriptor support set, identity, presets, config, the
// re-apply coordinator and the service's camera half
// (docs/lusko/WPE-CAMERA-MIC.md §7.1 T3–T9).
//
// The fakes below are INPUTS to the shipped code (a camera, a clock, event
// sources); none of them re-implements anything under test. Expected values
// are hardcoded from the spec, the owner's camera or the design's constants.

import Foundation

// MARK: - Fakes

/// Fake time. `schedule` queues; `advance` runs what falls due, in order.
final class LuskoFakeClock: LuskoClock {
    private final class Item: LuskoCancellable {
        let due: TimeInterval
        let order: Int
        let work: () -> Void
        var cancelled = false
        init(due: TimeInterval, order: Int, work: @escaping () -> Void) {
            self.due = due; self.order = order; self.work = work
        }
        func cancel() { cancelled = true }
    }

    private(set) var now: TimeInterval = 0
    private var items: [Item] = []
    private var counter = 0

    /// Scheduled and neither run nor cancelled.
    var pendingCount: Int { items.filter { !$0.cancelled }.count }

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) -> LuskoCancellable {
        counter += 1
        let item = Item(due: now + max(0, delay), order: counter, work: work)
        items.append(item)
        return item
    }

    func advance(by seconds: TimeInterval) {
        let end = now + seconds
        while let next = items.filter({ !$0.cancelled && $0.due <= end + 1e-9 })
            .min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
            items.removeAll { $0 === next }
            now = max(now, next.due)
            next.work()
        }
        items.removeAll { $0.cancelled }
        now = end
    }
}

/// A camera on the wire. Answers GET_CUR/MIN/MAX/RES/DEF from its state and
/// range table, STALLS GET_MIN/MAX/RES on the autos (as the owner's camera
/// does, §14), and can ignore writes to chosen controls for a number of
/// attempts — accepting the SET and keeping the old value.
final class LuskoFakeCamera: LuskoUVCTransport {
    let interfaceNumber: UInt8 = 0
    var state: [String: LuskoUVCValue] = ["auto-white-balance-temp": LuskoUVCValue(1),
                                          "white-balance-temp": LuskoUVCValue(4600),
                                          "hue": LuskoUVCValue(0)]
    var ranges: [String: LuskoUVCControlRange] = [
        "white-balance-temp": LuskoUVCControlRange(minimum: LuskoUVCValue(2800),
                                                   maximum: LuskoUVCValue(6500),
                                                   resolution: LuskoUVCValue(1),
                                                   defaultValue: LuskoUVCValue(4600)),
    ]
    var supportedControlNames: Set<String>? = Set(LuskoUVCControlCatalog.all.map(\.name))
    /// Writes to these controls are accepted and ignored while
    /// `ignoredAttempts` attempts remain. An attempt is counted at each write to
    /// the plan's first control, `auto-white-balance-temp`.
    var ignoring: Set<String> = []
    var ignoredAttempts = 0
    private(set) var attemptsSeen = 0
    private(set) var setLog: [(time: TimeInterval, name: String, value: LuskoUVCValue)] = []
    private(set) var rangeQueries: [String] = []
    weak var clock: LuskoFakeClock?

    func entityID(_ unit: LuskoUVCUnitKind) -> UInt8? { unit == .cameraTerminal ? 1 : 2 }

    private func control(for packet: LuskoUVCSetupPacket) -> LuskoUVCControl? {
        let unit: LuskoUVCUnitKind = (packet.wIndex >> 8) == 1 ? .cameraTerminal : .processingUnit
        return LuskoUVCControlCatalog.all.first {
            $0.unit == unit && UInt16($0.selector) << 8 == packet.wValue
        }
    }

    func perform(_ packet: LuskoUVCSetupPacket, payload: [UInt8]?) throws -> [UInt8] {
        guard let control = control(for: packet),
              let code = LuskoUVCRequestCode(rawValue: packet.bRequest) else {
            throw LuskoUVCError.transport(operation: "fake", code: -1)
        }
        let stall = LuskoUVCError.transport(operation: code.name, code: Int32(bitPattern: 0xE000_404F))
        switch code {
        case .setCur:
            let value = try LuskoUVCCodec.decode(payload ?? [], layout: control.layout)
            if control.name == "auto-white-balance-temp" { attemptsSeen += 1 }
            setLog.append((clock?.now ?? 0, control.name, value))
            if ignoring.contains(control.name), attemptsSeen <= ignoredAttempts { return [] }
            state[control.name] = value
            return []
        case .getCur:
            guard let value = state[control.name] else { throw stall }
            return try LuskoUVCCodec.encode(value, layout: control.layout)
        case .getMin, .getMax, .getRes, .getDef:
            rangeQueries.append("\(code.name) \(control.name)")
            guard !control.isAuto, let range = ranges[control.name] else { throw stall }
            let value = code == .getMin ? range.minimum : code == .getMax ? range.maximum
                : code == .getRes ? range.resolution : range.defaultValue
            return try LuskoUVCCodec.encode(value, layout: control.layout)
        case .getInfo, .getLen:
            return [0x03]
        }
    }
}

final class LuskoFakeEventSource: LuskoCameraEventSource {
    private(set) var handler: ((LuskoCameraEvent) -> Void)?
    private(set) var watched: Set<LuskoCameraIdentity> = []
    var isRegistered: Bool { handler != nil }
    /// Sent from inside `start`, the way the IOKit watcher's registration
    /// drain reports cameras already attached.
    var atStart: [LuskoCameraEvent] = []
    func start(_ handler: @escaping (LuskoCameraEvent) -> Void) {
        self.handler = handler
        atStart.forEach(handler)
    }
    func stop() { handler = nil }
    /// Like the live CoreMediaIO source, a source that has not started
    /// ignores `watch`.
    func watch(_ cameras: Set<LuskoCameraIdentity>) { if isRegistered { watched = cameras } }
    func send(_ event: LuskoCameraEvent) { handler?(event) }
}

final class LuskoFakeConfigPort: LuskoCameraMicConfigPort {
    var config: LuskoCameraMicConfig
    private(set) var saves = 0
    init(_ config: LuskoCameraMicConfig) { self.config = config }
    func load() -> LuskoCameraMicConfig { config }
    func save(_ config: LuskoCameraMicConfig) { self.config = config; saves += 1 }
}

// MARK: - Tests

extension LuskoCameraMicTests {
    static let owner = LuskoCameraIdentity(vendorID: 0x1bcf, productID: 0x28c4,
                                           serial: nil, locationID: 0x1420_0000)

    static func runApplyTests(_ suite: TestSuite) {
        supportedSet(suite)
        optionalRanges(suite)
        identity(suite)
        planOrdering(suite)
        configCodec(suite)
        verifyAndRetry(suite)
        coalescing(suite)
        serviceLifecycle(suite)
        identityAcrossPorts(suite)
    }

    // MARK: T3 — the supported set on the REAL fixture (M-E3, M-E3b)

    private static func supportedSet(_ suite: TestSuite) {
        let block = LuskoCameraMicFixtures.iContactVideoControlBlock
        guard let info = try? LuskoUVCDescriptors.parseClassSpecific(block, interfaceNumber: 0) else {
            suite.expect(false, "T3: the fixture parses")
            return
        }
        // The raw bitmaps, as dumped on a test Mac (§14).
        suite.expect(info.cameraTerminalControls == [0x2A, 0xFB, 0x02],
                     "T3: camera terminal bmControls is all 3 bytes, 2a fb 02: got "
                        + LuskoUVCCodec.hex(info.cameraTerminalControls))
        suite.expect(info.processingUnitControls == [0x7F, 0x15],
                     "T3: processing unit bmControls is 7f 15: got "
                        + LuskoUVCCodec.hex(info.processingUnitControls))
        suite.expect(info.advertisedBits(.cameraTerminal) == [1, 3, 5, 8, 9, 11, 12, 13, 14, 15, 17],
                     "T3: CT advertises bits 1 3 5 8 9 11 12 13 14 15 17: got "
                        + "\(info.advertisedBits(.cameraTerminal))")
        suite.expect(info.advertisedBits(.processingUnit) == [0, 1, 2, 3, 4, 5, 6, 8, 10, 12],
                     "T3: PU advertises bits 0-6 8 10 12: got \(info.advertisedBits(.processingUnit))")

        // The rule: catalog ∩ advertised. Exactly the owner's 17, sorted, hardcoded.
        let names = info.supportedControlNames
        suite.expect(names == ["auto-exposure-mode", "auto-focus", "auto-white-balance-temp",
                               "backlight-compensation", "brightness", "contrast",
                               "exposure-time-abs", "focus-abs", "gamma", "hue", "pan-tilt-abs",
                               "power-line-frequency", "roll-abs", "saturation", "sharpness",
                               "white-balance-temp", "zoom-abs"],
                     "T3: the supported set is exactly the owner's 17 controls: got \(names)")
        // Advertised, but not ours: iris (8), pan-tilt-rel (12), roll-rel (14),
        // reserved (15). Reported, never exposed.
        suite.expect(info.advertisedOutsideCatalog(.cameraTerminal) == [8, 12, 14, 15],
                     "T3: CT bits 8 12 14 15 are advertised but not exposed: got "
                        + "\(info.advertisedOutsideCatalog(.cameraTerminal))")
        suite.expect(info.advertisedOutsideCatalog(.processingUnit).isEmpty,
                     "T3: every PU bit the camera advertises is a catalog control")

        // A camera that does NOT advertise auto white balance (PU bit 12
        // cleared in a copy of the fixture: byte 0x15 → 0x05) must not be
        // offered it, though the catalog has it (M-E3b).
        var noAutoWB = block
        guard let puBitmap = noAutoWB.indices.first(where: {
            $0 + 1 < noAutoWB.count && noAutoWB[$0] == 0x7F && noAutoWB[$0 + 1] == 0x15
        }) else {
            suite.expect(false, "T3: fixture has the PU bitmap 7f 15")
            return
        }
        noAutoWB[puBitmap + 1] = 0x05
        let reduced = (try? LuskoUVCDescriptors.parseClassSpecific(noAutoWB, interfaceNumber: 0))?
            .supportedControlNames ?? []
        suite.expect(!reduced.contains("auto-white-balance-temp") && reduced.count == 16,
                     "T3: a control the camera does not advertise is not exposed: got "
                        + "\(reduced.count) controls, auto-WB present = "
                        + "\(reduced.contains("auto-white-balance-temp"))")

        // A bControlSize that runs past the descriptor throws.
        var bad = block
        if let size = bad.indices.first(where: { $0 + 3 < bad.count && bad[$0] == 0x03
                                            && bad[$0 + 1] == 0x2A && bad[$0 + 2] == 0xFB }) {
            bad[size] = 0x09
            suite.expect((try? LuskoUVCDescriptors.parseClassSpecific(bad, interfaceNumber: 0)) == nil,
                         "T3: a bControlSize past the descriptor's end throws")
        } else {
            suite.expect(false, "T3: fixture has CT bControlSize 3 before 2a fb")
        }
    }

    // MARK: Range lookup is optional for autos (§14; M-E3c)

    private static func optionalRanges(_ suite: TestSuite) {
        let camera = LuskoFakeCamera()
        guard let wb = LuskoUVCControlCatalog.control(named: "white-balance-temp"),
              let wbAuto = LuskoUVCControlCatalog.control(named: "auto-white-balance-temp"),
              let ae = LuskoUVCControlCatalog.control(named: "auto-exposure-mode"),
              let af = LuskoUVCControlCatalog.control(named: "auto-focus") else {
            suite.expect(false, "ranges: catalog has the controls under test")
            return
        }
        for auto in [wbAuto, ae, af] {
            let before = camera.rangeQueries.count
            let result = Result { try camera.rangeIfNumeric(auto) }
            let sent = camera.rangeQueries.count - before
            suite.expect((try? result.get()) == .some(nil) && sent == 0,
                         "ranges: \(auto.name) has no range and NOTHING is sent (its GET_MIN stalls): "
                            + "sent \(sent), result \(result)")
        }
        suite.expect((try? camera.rangeIfNumeric(wb))??.maximum == LuskoUVCValue(6500),
                     "ranges: white-balance-temp's range is read (max 6500)")
        suite.expect(wbAuto.hasNumericRange == false && wb.hasNumericRange,
                     "ranges: autos have no numeric range; white-balance-temp does")
    }

    // MARK: Identity parsing (§4.4)

    private static func identity(_ suite: TestSuite) {
        let ids = LuskoCameraIdentity.usbIDs(fromModelID: "UVC Camera VendorID_7119 ProductID_10436")
        suite.expect(ids?.vendor == 0x1bcf && ids?.product == 0x28c4,
                     "identity: modelID VendorID_7119 ProductID_10436 is 1bcf:28c4 (decimal): got "
                        + "\(String(describing: ids))")
        suite.expect(LuskoCameraIdentity.usbIDs(fromModelID: "FaceTime HD Camera") == nil,
                     "identity: a modelID without USB ids is nil, not 0:0")
        suite.expect(LuskoCameraIdentity.locationID(fromUniqueID: "0x142000001bcf28c4") == 0x1420_0000,
                     "identity: uniqueID 0x14200000… starts with locationID 0x14200000")
        suite.expect(LuskoCameraIdentity.locationID(fromUniqueID: "47B4B64B-7067-4B9C") == nil,
                     "identity: a non-USB uniqueID has no locationID")
        suite.expect(owner.key == "1bcf:28c4" && owner.vidPid == "1bcf:28c4",
                     "identity: the owner's camera keys as 1bcf:28c4: got \(owner.key)")
        let serialled = LuskoCameraIdentity(vendorID: 0x046d, productID: 0x085e, serial: "A1B2")
        suite.expect(serialled.key == "046d:085e:A1B2", "identity: a serial joins the key")
        suite.expect(LuskoCameraIdentity(vendorID: 1, productID: 2, serial: "  ").serial == nil,
                     "identity: a blank serial is no serial")
        let match = LuskoCameraMatch(vendorID: 0x046d, productID: 0x085e, serial: "A1B2")
        suite.expect(match.matches(serialled)
                        && !match.matches(LuskoCameraIdentity(vendorID: 0x046d, productID: 0x085e,
                                                              serial: "ZZZ")),
                     "identity: a serial in the match must agree")
    }

    // MARK: T4 — plan ordering, clamping (M-E4)

    private static func planOrdering(_ suite: TestSuite) {
        let all = Set(LuskoUVCControlCatalog.all.map(\.name))
        let wbRange = LuskoUVCControlRange(minimum: LuskoUVCValue(2800), maximum: LuskoUVCValue(6500),
                                           resolution: LuskoUVCValue(1), defaultValue: LuskoUVCValue(4600))
        func names(_ plan: LuskoCameraPlan) -> [String] { plan.steps.map(\.description) }

        let desk = LuskoCameraPreset.plan(values: ["white-balance-temp": LuskoUVCValue(6200),
                                                   "auto-white-balance-temp": LuskoUVCValue(0)],
                                          supported: all, ranges: ["white-balance-temp": wbRange])
        suite.expect(names(desk) == ["auto-white-balance-temp=0", "white-balance-temp=6200"],
                     "T4: WB auto is switched off before temperature is written: got \(names(desk))")

        let autoOn = LuskoCameraPreset.plan(values: ["auto-white-balance-temp": LuskoUVCValue(1),
                                                     "white-balance-temp": LuskoUVCValue(6200)],
                                            supported: all, ranges: [:])
        suite.expect(names(autoOn) == ["auto-white-balance-temp=1"],
                     "T4: a preset that turns WB auto ON drops its manual temperature: got \(names(autoOn))")

        let hot = LuskoCameraPreset.plan(values: ["auto-white-balance-temp": LuskoUVCValue(0),
                                                  "white-balance-temp": LuskoUVCValue(7000)],
                                         supported: all, ranges: ["white-balance-temp": wbRange])
        suite.expect(names(hot) == ["auto-white-balance-temp=0", "white-balance-temp=6500"],
                     "T4: 7000 K clamps to the camera's 6500 maximum: got \(names(hot))")

        // Mixed: AE off and AF on in one preset → [AE off, exposure, AF on].
        let mixed = LuskoCameraPreset.plan(values: ["auto-focus": LuskoUVCValue(1),
                                                    "focus-abs": LuskoUVCValue(40),
                                                    "exposure-time-abs": LuskoUVCValue(300),
                                                    "auto-exposure-mode": LuskoUVCValue(1)],
                                           supported: all, ranges: [:])
        suite.expect(names(mixed) == ["auto-exposure-mode=1", "exposure-time-abs=300", "auto-focus=1"],
                     "T4: autos off, then manuals, then autos on: got \(names(mixed))")

        // Snapping onto a coarse GET_RES grid that starts at GET_MIN.
        let coarse = LuskoUVCControlRange(minimum: LuskoUVCValue(2800), maximum: LuskoUVCValue(6500),
                                          resolution: LuskoUVCValue(100), defaultValue: LuskoUVCValue(4600))
        suite.expect(LuskoCameraPreset.fit(LuskoUVCValue(6249), to: coarse) == LuskoUVCValue(6200)
                        && LuskoCameraPreset.fit(LuskoUVCValue(6250), to: coarse) == LuskoUVCValue(6300),
                     "T4: values snap to the GET_RES grid from GET_MIN")

        // Unknown and unsupported names are skipped, never sent.
        let partial = LuskoCameraPreset.plan(values: ["white-balance-temperature": LuskoUVCValue(1),
                                                      "zoom-abs": LuskoUVCValue(3),
                                                      "white-balance-temp": LuskoUVCValue(5000)],
                                             supported: ["white-balance-temp"], ranges: [:])
        suite.expect(names(partial) == ["white-balance-temp=5000"]
                        && partial.skipped == ["white-balance-temperature", "zoom-abs"],
                     "T4: unknown / unsupported controls are skipped: got \(names(partial)), "
                        + "skipped \(partial.skipped)")

        guard let wb = LuskoUVCControlCatalog.control(named: "white-balance-temp"),
              let wbAuto = LuskoUVCControlCatalog.control(named: "auto-white-balance-temp") else { return }
        suite.expect(LuskoCameraPreset.readBackMatches(wb, wrote: LuskoUVCValue(6200),
                                                       read: LuskoUVCValue(6201), range: wbRange)
                        && !LuskoCameraPreset.readBackMatches(wb, wrote: LuskoUVCValue(6200),
                                                              read: LuskoUVCValue(6202), range: wbRange),
                     "T4: read-back tolerates ±GET_RES (1), not 2")
        suite.expect(!LuskoCameraPreset.readBackMatches(wbAuto, wrote: LuskoUVCValue(0),
                                                        read: LuskoUVCValue(1), range: nil),
                     "T4: auto WB written 0 and read 1 is a mismatch")
    }

    // MARK: T9 — config codec, problems, seed one-shot (M-E9)

    private static func configCodec(_ suite: TestSuite) {
        let text = """
        {"agentNote": "keep me",
         "cameras": [{"match": {"vendorID": "0x1bcf", "productID": "0x28c4", "serial": null},
                      "name": "iContact Camera Pro", "activePreset": "desk-6200k",
                      "colorNote": 7,
                      "reapply": {"onConnect": true, "onWake": false, "onStreamStart": true},
                      "presets": [{"id": "desk-6200k", "name": "Desk 6200K",
                                   "values": {"auto-white-balance-temp": 0, "white-balance-temp": 6200}},
                                  {"id": "bad", "name": "Bad",
                                   "values": {"white-balance-temperature": 1, "white-balance-temp": 9000}},
                                  {"id": "bad", "name": "Dup", "values": {}}]}],
         "mic": {"levelPin": {"enabled": false, "deviceUID": null, "scalar": null, "mode": "reconnect",
                              "x": 1}, "y": true}}
        """
        guard let json = try? JSONDecoder().decode(LuskoJSONValue.self, from: Data(text.utf8)) else {
            suite.expect(false, "T9: fixture JSON decodes")
            return
        }
        let config = LuskoCameraMicConfig(json: json)
        suite.expect(config.cameras.count == 1 && config.cameras[0].reapply.onWake == false
                        && config.cameras[0].activePresetValues?["white-balance-temp"] == LuskoUVCValue(6200),
                     "T9: the camera entry decodes (onWake false, active preset 6200 K)")
        let back = LuskoCameraMicConfig(json: config.json)
        suite.expect(back == config, "T9: decode(encode(config)) is the same config")
        suite.expect(config.json["agentNote"]?.stringValue == "keep me"
                        && config.json["cameras"]?.arrayValue?.first?["colorNote"]?.intValue == 7
                        && config.json["mic"]?["y"]?.boolValue == true
                        && config.json["mic"]?["levelPin"]?["x"]?.intValue == 1,
                     "T9: unknown keys survive a round trip at every level")

        let wbRange = LuskoUVCControlRange(minimum: LuskoUVCValue(2800), maximum: LuskoUVCValue(6500),
                                           resolution: LuskoUVCValue(1), defaultValue: LuskoUVCValue(4600))
        let problems = config.problems(ranges: ["1bcf:28c4": ["white-balance-temp": wbRange]])
        let lines = problems.map(\.line)
        suite.expect(problems.allSatisfy { $0.severity == .warning },
                     "T9: config problems are warnings: got \(lines)")
        suite.expect(lines.contains { $0.contains("presets[bad].values.white-balance-temp")
                                        && $0.contains("outside this camera's range") },
                     "T9: 9000 K is out of the camera's range → warning: got \(lines)")
        suite.expect(lines.contains { $0.contains("white-balance-temperature") && $0.contains("not a camera control") },
                     "T9: an unknown control name → warning: got \(lines)")
        suite.expect(lines.contains { $0.contains("share the id \"bad\"") },
                     "T9: a duplicate preset id → warning: got \(lines)")
        var missing = config
        missing.cameras[0].activePreset = "gone"
        suite.expect(missing.problems().map(\.line).contains { $0.contains("activePreset") },
                     "T9: activePreset naming a missing preset → warning")

        // Seed one-shot, against the shipped function and a scratch domain.
        let suiteName = "com.vorssaint.tests.cameraMic-seed.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            suite.expect(false, "T9: scratch defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let all = Set(LuskoUVCControlCatalog.all.map(\.name))
        var fresh = LuskoCameraMicConfig()
        suite.expect(fresh.levelPin == LuskoMicLevelPinConfig(enabled: false, deviceUID: nil,
                                                              scalar: nil, mode: .reconnect),
                     "T9: the level pin is seeded OFF")
        let noWB = fresh.seedIfNeverSeeded(camera: owner, name: "Cam", supported: ["zoom-abs"],
                                           defaults: defaults)
        suite.expect(!noWB && !defaults.bool(forKey: LuskoCameraMicKeys.didSeed),
                     "T9: a camera without white balance neither seeds nor spends the one-shot")
        let seeded = fresh.seedIfNeverSeeded(camera: owner, name: "iContact Camera Pro",
                                             supported: all, defaults: defaults)
        suite.expect(seeded && fresh.cameras.first?.presets.map(\.id) == ["desk-6200k"]
                        && fresh.cameras.first?.presets.first?.values
                            == ["auto-white-balance-temp": LuskoUVCValue(0),
                                "white-balance-temp": LuskoUVCValue(6200)],
                     "T9: the first WB camera gets Desk 6200K (auto WB 0, 6200 K)")
        suite.expect(fresh.cameras.first?.activePreset == nil,
                     "T9: activePreset stays null after seeding: got "
                        + "\(String(describing: fresh.cameras.first?.activePreset))")
        fresh.cameras[0].presets.removeAll()
        let again = fresh.seedIfNeverSeeded(camera: owner, name: "iContact Camera Pro",
                                            supported: all, defaults: defaults)
        suite.expect(!again && fresh.cameras[0].presets.isEmpty,
                     "T9: deleting the seeded preset sticks: re-seeded = \(again)")
    }

    // MARK: T5 — verify, retry, drift (M-E5)

    private static func coordinatorRig(_ camera: LuskoFakeCamera,
                                       values: [String: LuskoUVCValue]? = LuskoCameraPreset.desk6200K().values)
        -> (LuskoFakeClock, LuskoCameraApplyCoordinator, () -> [LuskoCameraApplyResult]) {
        let clock = LuskoFakeClock()
        camera.clock = clock
        let coordinator = LuskoCameraApplyCoordinator(clock: clock, resolve: { _ in
            LuskoCameraApplyTarget(transport: camera, presetValues: values)
        })
        var results: [LuskoCameraApplyResult] = []
        coordinator.onResult = { results.append($0) }
        return (clock, coordinator, { results })
    }

    private static func verifyAndRetry(_ suite: TestSuite) {
        // Accepts every SET but keeps the old WB value for 2 attempts.
        let stubborn = LuskoFakeCamera()
        stubborn.ignoring = ["white-balance-temp"]
        stubborn.ignoredAttempts = 2
        let (clock, coordinator, results) = coordinatorRig(stubborn)
        coordinator.trigger(.usbArrival, camera: owner)
        clock.advance(by: 60)
        let first = results().first
        suite.expect(results().count == 1 && first?.outcome == .verified && first?.attempts == 3,
                     "T5: a write the camera ignored twice is verified on attempt 3: got "
                        + "\(String(describing: first?.outcome)) after \(first?.attempts ?? 0) attempt(s)")
        suite.expect(stubborn.state["white-balance-temp"] == LuskoUVCValue(6200)
                        && stubborn.state["auto-white-balance-temp"] == LuskoUVCValue(0),
                     "T5: the camera ends at auto WB 0, 6200 K")
        suite.expect(first?.logLine.hasPrefix("reapply trigger=usb-arrival camera=1bcf:28c4 "
                                                + "result=verified attempts=3 elapsed=") == true,
                     "T5: the §4.3 log line: got \(first?.logLine ?? "nil")")
        // Settle 1.0 + verify 0.15 + backoff 0.5 + verify 0.15 + backoff 1 + verify 0.15 = 2.95 s.
        suite.expectClose(first?.elapsed ?? -1, 2.95, "T5: verified 2.95 s after the arrival", tol: 0.001)

        // Never sticks: drift, after 6 attempts and 15.5 s of backoff.
        let never = LuskoFakeCamera()
        never.ignoring = ["white-balance-temp"]
        never.ignoredAttempts = 1000
        let (clock2, coordinator2, results2) = coordinatorRig(never)
        coordinator2.trigger(.usbArrival, camera: owner)
        clock2.advance(by: 120)
        let last = results2().first
        suite.expect(results2().count == 1 && last?.outcome == .drifted(["white-balance-temp"]),
                     "T5: a write the camera ignored is reported as drift, not verified: got "
                        + "\(String(describing: last?.outcome))")
        suite.expect(last?.attempts == 6, "T5: 6 attempts (5 retries): got \(last?.attempts ?? 0)")
        // 1.0 settle + 6 × 0.15 verify + 0.5+1+2+4+8 backoff = 17.4 s.
        suite.expectClose(last?.elapsed ?? -1, 17.4, "T5: drift is reported after ~15.5 s of backoff",
                          tol: 0.001)
        suite.expect(clock2.pendingCount == 0, "T5: nothing stays scheduled after a result")

        // A transport failure is .failed, not .verified.
        let broken = LuskoFakeCamera()
        broken.supportedControlNames = nil
        broken.state.removeValue(forKey: "white-balance-temp")
        broken.ignoring = ["white-balance-temp"]
        broken.ignoredAttempts = 1000
        let (clock3, coordinator3, results3) = coordinatorRig(broken)
        coordinator3.trigger(.launch, camera: owner)
        clock3.advance(by: 120)
        if case .failed? = results3().first?.outcome {
            suite.expect(true, "T5: an unreadable control fails the run")
        } else {
            suite.expect(false, "T5: an unreadable control fails the run: got "
                            + "\(String(describing: results3().first?.outcome))")
        }

        // No active preset → skipped, nothing written.
        let idle = LuskoFakeCamera()
        let (clock4, coordinator4, results4) = coordinatorRig(idle, values: nil)
        coordinator4.trigger(.launch, camera: owner)
        clock4.advance(by: 5)
        suite.expect(results4().first?.outcome == .skipped(.noPreset) && idle.setLog.isEmpty,
                     "T5: no active preset → skipped(no-preset), no write")
    }

    // MARK: T6 — coalescing (M-E6)

    private static func coalescing(_ suite: TestSuite) {
        let camera = LuskoFakeCamera()
        let (clock, coordinator, results) = coordinatorRig(camera)
        coordinator.trigger(.usbArrival, camera: owner)
        clock.advance(by: 0.5)
        coordinator.trigger(.wake, camera: owner)
        clock.advance(by: 30)
        let firstWrites = camera.setLog.filter { $0.name == "auto-white-balance-temp" }
        suite.expect(results().count == 1 && firstWrites.count == 1,
                     "T6: arrival + wake within the settle window → one apply: got "
                        + "\(results().count) result(s), \(firstWrites.count) apply(s)")
        suite.expectClose(firstWrites.first?.time ?? -1, 1.0,
                          "T6: the coalesced run starts when the ARRIVAL settles (1.0 s)", tol: 0.001)

        // A trigger while a run is in flight (backing off) → exactly one rerun.
        let slow = LuskoFakeCamera()
        slow.ignoring = ["white-balance-temp"]
        slow.ignoredAttempts = 1
        let (clock2, coordinator2, results2) = coordinatorRig(slow)
        coordinator2.trigger(.usbArrival, camera: owner)
        clock2.advance(by: 1.3)          // attempt 1 done and drifted, backing off
        coordinator2.trigger(.wake, camera: owner)
        coordinator2.trigger(.streamStarted, camera: owner)
        clock2.advance(by: 60)
        suite.expect(results2().map(\.trigger) == [.usbArrival, .wake],
                     "T6: a trigger during a run → exactly one rerun after it: got "
                        + "\(results2().map(\.trigger.rawValue))")
        suite.expect(results2().allSatisfy { $0.outcome == .verified },
                     "T6: both runs verify")

        // Removal cancels an in-flight run without a result.
        let gone = LuskoFakeCamera()
        let (clock3, coordinator3, results3) = coordinatorRig(gone)
        coordinator3.trigger(.usbArrival, camera: owner)
        coordinator3.cancel(camera: owner)
        clock3.advance(by: 10)
        suite.expect(results3().isEmpty && gone.setLog.isEmpty && clock3.pendingCount == 0,
                     "T6: a removed camera's pending run is dropped, nothing written")
    }

    // MARK: T7 — start / stop leaves nothing behind (M-E7)

    private struct ServiceRig {
        let service = LuskoCameraMicService()
        let usb = LuskoFakeEventSource()
        let wake = LuskoFakeEventSource()
        let stream = LuskoFakeEventSource()
        let clock = LuskoFakeClock()
        let camera = LuskoFakeCamera()
        let config: LuskoFakeConfigPort
        let defaults: UserDefaults
        let suiteName: String
        var opened: [LuskoCameraIdentity] = []

        init(config: LuskoCameraMicConfig) {
            self.config = LuskoFakeConfigPort(config)
            suiteName = "com.vorssaint.tests.cameraMic-service.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suiteName) ?? .standard
            camera.clock = clock
            let camera = self.camera
            service.attach(LuskoCameraMicPorts(usb: usb, wake: wake, stream: stream, clock: clock,
                                               transport: { _ in camera },
                                               config: self.config, defaults: defaults))
        }

        var registrations: Int { [usb, wake, stream].filter(\.isRegistered).count }
        func tearDown() { defaults.removePersistentDomain(forName: suiteName) }
    }

    private static func activeDeskConfig() -> LuskoCameraMicConfig {
        var config = LuskoCameraMicConfig()
        config.cameras = [LuskoCameraConfig(match: LuskoCameraMatch(vendorID: 0x1bcf, productID: 0x28c4),
                                            name: "iContact Camera Pro", activePreset: "desk-6200k",
                                            presets: [.desk6200K()])]
        return config
    }

    private static func serviceLifecycle(_ suite: TestSuite) {
        // The live order: the USB watcher's registration drain reports the
        // camera from INSIDE its start(), before the stream source has started.
        let drained = ServiceRig(config: activeDeskConfig())
        drained.usb.atStart = [.arrived(owner, name: "iContact Camera Pro", atRegistration: true)]
        drained.service.sync(available: true)
        suite.expect(drained.stream.watched == [owner],
                     "T7: a camera found by the launch drain is watched for stream starts: got \(drained.stream.watched)")
        drained.tearDown()

        let rig = ServiceRig(config: activeDeskConfig())
        defer { rig.tearDown() }
        suite.expect(rig.registrations == 0, "T7: nothing is registered before sync")
        rig.service.sync(available: true)
        suite.expect(rig.registrations == 3,
                     "T7: sync(available: true) registers 3 watchers: got \(rig.registrations)")

        // The launch drain applies with no settle.
        rig.usb.send(.arrived(owner, name: "iContact Camera Pro", atRegistration: true))
        suite.expect(rig.stream.watched == [owner], "T7: the stream watcher is told which camera to watch")
        rig.clock.advance(by: 1)
        suite.expect(rig.service.lastResult["1bcf:28c4"]?.outcome == .verified
                        && rig.service.lastResult["1bcf:28c4"]?.trigger == .launch,
                     "T7: a camera present at launch gets the active preset, verified")

        // Leave a settle pending, then uninstall.
        rig.wake.send(.wake)
        suite.expect(rig.clock.pendingCount == 1, "T7: a wake schedules one settle")
        rig.service.sync(available: false)
        suite.expect(rig.registrations == 0,
                     "T7: uninstall leaves 0 watchers: got \(rig.registrations)")
        suite.expect(rig.clock.pendingCount == 0,
                     "T7: uninstall leaves 0 timers: got \(rig.clock.pendingCount)")
        suite.expect(!rig.service.isRunning && rig.service.connected.isEmpty,
                     "T7: uninstall forgets connected cameras")
        let writes = rig.camera.setLog.count
        rig.clock.advance(by: 30)
        suite.expect(rig.camera.setLog.count == writes, "T7: nothing is written after uninstall")

        // Events after stop are ignored even if a source misbehaves.
        rig.service.sync(available: true)
        rig.service.sync(available: true)
        suite.expect(rig.registrations == 3, "T7: a second sync(true) does not double-register")
        rig.service.sync(available: false)
        suite.expect(rig.registrations == 0, "T7: and stops cleanly again")

        // Seeding on first bind: Desk 6200K offered, not activated.
        let seedRig = ServiceRig(config: LuskoCameraMicConfig())
        defer { seedRig.tearDown() }
        seedRig.service.sync(available: true)
        seedRig.usb.send(.arrived(owner, name: "iContact Camera Pro", atRegistration: false))
        seedRig.clock.advance(by: 5)
        suite.expect(seedRig.config.config.cameras.first?.presets.map(\.id) == ["desk-6200k"]
                        && seedRig.config.config.cameras.first?.activePreset == nil
                        && seedRig.config.saves == 1,
                     "T7: the first bind seeds Desk 6200K once and activates nothing")
        suite.expect(seedRig.camera.setLog.isEmpty
                        && seedRig.service.lastResult["1bcf:28c4"]?.outcome == .skipped(.noPreset),
                     "T7: a seeded-but-inactive preset changes nothing on the camera")
        seedRig.service.sync(available: false)
    }

    // MARK: T8 — identity across ports (M-E8)

    private static func identityAcrossPorts(_ suite: TestSuite) {
        let rig = ServiceRig(config: activeDeskConfig())
        defer { rig.tearDown() }
        rig.service.sync(available: true)
        let portA = LuskoCameraIdentity(vendorID: 0x1bcf, productID: 0x28c4, locationID: 0x1420_0000)
        let portB = LuskoCameraIdentity(vendorID: 0x1bcf, productID: 0x28c4, locationID: 0x0110_0000)
        suite.expect(portA == portB && portA.key == portB.key,
                     "T8: the same camera on another port is the same identity: got "
                        + "\(portA.key) vs \(portB.key)")
        rig.usb.send(.arrived(portA, name: "iContact Camera Pro", atRegistration: false))
        rig.clock.advance(by: 5)
        rig.usb.send(.removed(portA))
        rig.camera.state["auto-white-balance-temp"] = LuskoUVCValue(1)   // the camera reset
        rig.camera.state["white-balance-temp"] = LuskoUVCValue(4600)
        rig.usb.send(.arrived(portB, name: "iContact Camera Pro", atRegistration: false))
        rig.clock.advance(by: 5)
        suite.expect(rig.camera.state["white-balance-temp"] == LuskoUVCValue(6200)
                        && rig.camera.state["auto-white-balance-temp"] == LuskoUVCValue(0),
                     "T8: replug into another port still re-applies")
        suite.expect(rig.service.lastResult.keys.sorted() == ["1bcf:28c4"]
                        && rig.service.history.count == 2,
                     "T8: both replugs report against ONE binding: got "
                        + "\(rig.service.lastResult.keys.sorted()), \(rig.service.history.count) results")
        rig.service.sync(available: false)
    }
}
