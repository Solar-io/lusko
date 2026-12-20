// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E Camera & Mic — the camera half's pure layer
// (docs/lusko/WPE-CAMERA-MIC.md §7.1).
//
// Runs inside `--test-suite=lusko-adapter` via `LuskoAdapterTests.run(_:)`.
// These drive the SHIPPED `Features/CameraMic/*.swift` sources, which build.sh
// links into the test binary through the `Features/*/*.swift` glob (U2).
//
// Every expected value is a hardcoded byte or number from the UVC 1.1 spec or
// from the owner's camera — never derived from the constant under test.

import Foundation

enum LuskoCameraMicTests {
    static func run(_ suite: TestSuite) {
        requestEncoding(suite)
        valueCodecs(suite)
        catalog(suite)
        descriptorAddressing(suite)
        transportSurface(suite)
        runApplyTests(suite)
        runFramingTests(suite)
    }

    // MARK: Descriptor addressing on the REAL fixture (step 3; T3 is step 4)

    private static func descriptorAddressing(_ suite: TestSuite) {
        let block = LuskoCameraMicFixtures.iContactVideoControlBlock
        suite.expect(block.count == 109, "fixture: the VC block is 109 bytes: got \(block.count)")

        let config = LuskoCameraMicFixtures.iContactConfigurationPrefix + block
        guard let info = try? LuskoUVCDescriptors.videoControl(inConfiguration: config) else {
            suite.expect(false, "descriptor: the real configuration walk finds the VC interface")
            return
        }
        // Hardcoded from the S1 dump on a test Mac: "VC interface 0, UVC 1.00, CT id 1, PU id 2".
        suite.expect(info.interfaceNumber == 0, "descriptor: VC interface 0: got \(info.interfaceNumber)")
        suite.expect(info.uvcVersion == 0x0100,
                     "descriptor: UVC 1.00: got " + String(format: "0x%04X", info.uvcVersion))
        suite.expect(info.cameraTerminalID == 1,
                     "descriptor: camera terminal id 1: got \(String(describing: info.cameraTerminalID))")
        suite.expect(info.processingUnitID == 2,
                     "descriptor: processing unit id 2: got \(String(describing: info.processingUnitID))")
        suite.expect(info.classSpecific == block,
                     "descriptor: the class-specific block is cut at wTotalLength, exactly")

        suite.expect((try? LuskoUVCDescriptors.videoControl(inConfiguration: Array(config.prefix(40)))) == nil,
                     "descriptor: a truncated configuration throws instead of guessing ids")
        suite.expect((try? LuskoUVCDescriptors.videoControl(
            inConfiguration: LuskoCameraMicFixtures.iContactConfigurationPrefix.prefix(17) + [])) == nil,
                     "descriptor: no VideoControl interface throws")
    }

    // MARK: The typed transport layer over a fake wire

    /// Records packets and answers from a script. INPUT to the shipped
    /// `LuskoUVCTransport` extension, not a copy of it.
    private final class FakeWire: LuskoUVCTransport {
        let interfaceNumber: UInt8 = 0
        var sent: [LuskoUVCSetupPacket] = []
        var payloads: [[UInt8]] = []
        var reply: [UInt8] = []
        func entityID(_ unit: LuskoUVCUnitKind) -> UInt8? { unit == .processingUnit ? 2 : nil }
        func perform(_ packet: LuskoUVCSetupPacket, payload: [UInt8]?) throws -> [UInt8] {
            sent.append(packet)
            if let payload { payloads.append(payload); return [] }
            return reply
        }
    }

    private static func transportSurface(_ suite: TestSuite) {
        guard let wb = LuskoUVCControlCatalog.control(named: "white-balance-temp"),
              let wbAuto = LuskoUVCControlCatalog.control(named: "auto-white-balance-temp"),
              let zoom = LuskoUVCControlCatalog.control(named: "zoom-abs") else {
            suite.expect(false, "transport: catalog has the controls under test")
            return
        }
        let wire = FakeWire()
        wire.reply = [0x38, 0x18]
        suite.expect((try? wire.get(wb)) == LuskoUVCValue(6200),
                     "transport: GET_CUR decodes the reply through the layout")
        suite.expect(wire.sent.last == LuskoUVCSetupPacket(request: .getCur, selector: 0x0A,
                                                           entityID: 2, interfaceNumber: 0, length: 2),
                     "transport: GET_CUR white-balance-temp is addressed to PU 2 / interface 0")

        try? wire.set(wb, LuskoUVCValue(5000))
        suite.expect(wire.payloads.last == [0x88, 0x13] && wire.sent.last?.bRequest == 0x01,
                     "transport: SET_CUR 5000 sends [88 13]")

        // A one-byte reply to a two-byte control is a FAILED read, not 56.
        wire.reply = [0x38]
        suite.expect((try? wire.get(wb)) == nil, "transport: a short GET_CUR throws")
        // And an empty reply to auto-WB is a failed read, not "auto off".
        wire.reply = []
        suite.expect((try? wire.get(wbAuto)) == nil,
                     "transport: an empty auto-WB read throws instead of reading as 0 (auto off)")

        // A control on an entity the camera does not have is refused before
        // anything is sent.
        let before = wire.sent.count
        suite.expect((try? wire.get(zoom)) == nil && wire.sent.count == before,
                     "transport: a control on a missing camera terminal sends nothing and throws")
        suite.expect((try? wire.get(wb, .setCur)) == nil,
                     "transport: get(_:.setCur) is refused")
    }

    // MARK: T1 — request encoding (mutation M-E1)

    private static func requestEncoding(_ suite: TestSuite) {
        // GET_CUR white-balance-temp on processing unit 3, VideoControl
        // interface 0 — the owner's camera's real addressing shape.
        let get = LuskoUVCSetupPacket(request: .getCur, selector: 0x0A,
                                      entityID: 3, interfaceNumber: 0, length: 2)
        suite.expect(get.bmRequestType == 0xA1,
                     "T1: a GET is device-to-host | class | interface (0xA1): got "
                        + String(format: "0x%02X", get.bmRequestType))
        suite.expect(get.bRequest == 0x81,
                     "T1: GET_CUR is 0x81: got " + String(format: "0x%02X", get.bRequest))
        suite.expect(get.wValue == 0x0A00,
                     "T1: wValue carries the selector in its HIGH byte: got "
                        + String(format: "0x%04X", get.wValue))
        suite.expect(get.wIndex == 0x0300,
                     "T1: wIndex is (entity id << 8) | interface number, so PU 3 on "
                        + "interface 0 is 0x0300: got " + String(format: "0x%04X", get.wIndex))
        suite.expect(get.wLength == 2, "T1: wLength is the payload size: got \(get.wLength)")

        // Discriminating case: entity and interface differ, and neither is 0, so
        // a swap of the two bytes cannot pass by coincidence.
        let odd = LuskoUVCSetupPacket(request: .getCur, selector: 0x0A,
                                      entityID: 2, interfaceNumber: 5, length: 2)
        suite.expect(odd.wIndex == 0x0205,
                     "T1: entity 2 on interface 5 is wIndex 0x0205 (entity HIGH, interface "
                        + "LOW): got " + String(format: "0x%04X", odd.wIndex))

        let set = LuskoUVCSetupPacket(request: .setCur, selector: 0x0B,
                                      entityID: 3, interfaceNumber: 0, length: 1)
        suite.expect(set.bmRequestType == 0x21 && set.bRequest == 0x01,
                     "T1: SET_CUR is host-to-device | class | interface (0x21), request "
                        + "0x01: got " + String(format: "0x%02X, 0x%02X",
                                                set.bmRequestType, set.bRequest))
        suite.expect(set.wValue == 0x0B00,
                     "T1: auto-white-balance-temp's selector is 0x0B: got "
                        + String(format: "0x%04X", set.wValue))

        // Every request code against UVC 1.1 Table A-8.
        let codes = LuskoUVCRequestCode.allCases.map { "\($0.name)=\(String(format: "%02X", $0.rawValue))" }
        suite.expect(codes == ["SET_CUR=01", "GET_CUR=81", "GET_MIN=82", "GET_MAX=83",
                               "GET_RES=84", "GET_LEN=85", "GET_INFO=86", "GET_DEF=87"],
                     "T1: request codes match UVC 1.1 Table A-8: got \(codes)")
        suite.expect(LuskoUVCRequestCode.allCases.filter(\.isWrite) == [.setCur],
                     "T1: only SET_CUR writes")
    }

    // MARK: T2 — value codecs (mutation M-E2)

    private static func valueCodecs(_ suite: TestSuite) {
        let s2 = LuskoUVCLayout.single(.s2)
        let u2 = LuskoUVCLayout.single(.u2)
        let u4 = LuskoUVCLayout.single(.u4)
        let panTilt = LuskoUVCLayout(fields: [.init(name: "pan", type: .s4),
                                              .init(name: "tilt", type: .s4)])

        // hue −2000 (its minimum on the owner's camera)
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(-2000), layout: s2)) == [0x30, 0xF8],
                     "T2: hue -2000 encodes as S2 little-endian [30 F8]: got "
                        + String(describing: try? LuskoUVCCodec.encode(LuskoUVCValue(-2000), layout: s2)))
        let hue = try? LuskoUVCCodec.decode([0x30, 0xF8], layout: s2)
        suite.expect(hue == LuskoUVCValue(-2000),
                     "T2: S2 [30 F8] decodes as -2000, not as 63536: got \(String(describing: hue))")

        // brightness, S2, a small negative — sign extension at the low end.
        let minusOne = try? LuskoUVCCodec.decode([0xFF, 0xFF], layout: s2)
        suite.expect(minusOne == LuskoUVCValue(-1),
                     "T2: S2 [FF FF] is -1: got \(String(describing: minusOne))")

        // white-balance-temp 6200 / 5000 — the values S1 and the preset use.
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(6200), layout: u2)) == [0x38, 0x18],
                     "T2: white-balance-temp 6200 encodes as U2 [38 18]")
        suite.expect((try? LuskoUVCCodec.decode([0x88, 0x13], layout: u2)) == LuskoUVCValue(5000),
                     "T2: U2 [88 13] decodes as 5000")
        // U2 above 0x7FFF stays positive.
        suite.expect((try? LuskoUVCCodec.decode([0x30, 0xF8], layout: u2)) == LuskoUVCValue(63536),
                     "T2: the same bytes as UNSIGNED U2 are 63536")

        // exposure-time-abs 2047 (its maximum on the owner's camera)
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(2047), layout: u4))
                        == [0xFF, 0x07, 0x00, 0x00],
                     "T2: exposure-time-abs 2047 encodes as U4 [FF 07 00 00]")
        suite.expect((try? LuskoUVCCodec.decode([0xFF, 0x07, 0x00, 0x00], layout: u4))
                        == LuskoUVCValue(2047),
                     "T2: U4 [FF 07 00 00] decodes as 2047")

        // pan/tilt (−36000, 3600): two S4 fields, round trip, plus the exact bytes.
        let pt = LuskoUVCValue([-36000, 3600])
        let ptBytes = try? LuskoUVCCodec.encode(pt, layout: panTilt)
        suite.expect(ptBytes == [0x60, 0x73, 0xFF, 0xFF, 0x10, 0x0E, 0x00, 0x00],
                     "T2: pan-tilt {-36000, 3600} is [60 73 FF FF 10 0E 00 00]: got "
                        + (ptBytes.map(LuskoUVCCodec.hex) ?? "throw"))
        let ptBack = ptBytes.flatMap { try? LuskoUVCCodec.decode($0, layout: panTilt) }
        suite.expect(ptBack == pt,
                     "T2: pan-tilt round-trips: got \(String(describing: ptBack))")

        // Boolean and bitmap autos are one byte.
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(0), layout: .single(.boolean))) == [0x00],
                     "T2: auto OFF encodes as one zero byte")
        suite.expect((try? LuskoUVCCodec.decode([0x08], layout: .single(.bitmap1))) == LuskoUVCValue(8),
                     "T2: M1 [08] is aperture-priority 8")

        // THE NO-ZERO-ON-ERROR RULE. A short read must throw, never decode as 0
        // — 0 is "auto white balance off".
        do {
            _ = try LuskoUVCCodec.decode([], layout: .single(.boolean))
            suite.expect(false, "T2: an empty read throws instead of decoding as 0 (auto off)")
        } catch let error as LuskoUVCError {
            suite.expect(error == .wrongLength(expected: 1, got: 0),
                         "T2: an empty read reports wrongLength(1, 0): got \(error)")
        } catch {
            suite.expect(false, "T2: unexpected error type \(error)")
        }
        suite.expect((try? LuskoUVCCodec.decode([0x38], layout: u2)) == nil,
                     "T2: a one-byte read of a U2 control throws")

        // Out-of-range values throw rather than wrapping.
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(70000), layout: u2)) == nil,
                     "T2: 70000 does not fit U2 and is refused, not wrapped to 4464")
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(-1), layout: u2)) == nil,
                     "T2: -1 does not fit U2 and is refused")
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(2), layout: .single(.boolean))) == nil,
                     "T2: a boolean write is 0 or 1 only")
        suite.expect((try? LuskoUVCCodec.encode(LuskoUVCValue(1), layout: panTilt)) == nil,
                     "T2: a one-component value for a two-field control is refused")
    }

    // MARK: Catalog — the seventeen controls, their selectors and auto pairs

    private static func catalog(_ suite: TestSuite) {
        // The owner's measured list (§1.1), sorted, hardcoded.
        let names = LuskoUVCControlCatalog.sortedNames
        suite.expect(names == ["auto-exposure-mode", "auto-focus", "auto-white-balance-temp",
                               "backlight-compensation", "brightness", "contrast",
                               "exposure-time-abs", "focus-abs", "gamma", "hue", "pan-tilt-abs",
                               "power-line-frequency", "roll-abs", "saturation", "sharpness",
                               "white-balance-temp", "zoom-abs"],
                     "catalog: exactly the owner's 17 controls: got \(names)")

        // Addressing against UVC 1.1 Tables A-12 / A-13, and uvc-util's layouts.
        func row(_ name: String) -> String {
            guard let c = LuskoUVCControlCatalog.control(named: name) else { return "missing" }
            return "\(c.unit.rawValue) \(String(format: "0x%02X", c.selector)) "
                + "\(c.layout.typeDescription) bit\(c.bmControlsBit)"
        }
        let expected: [String: String] = [
            "white-balance-temp": "PU 0x0A {U2} bit6",
            "auto-white-balance-temp": "PU 0x0B {B} bit12",
            "hue": "PU 0x06 {S2} bit2",
            "brightness": "PU 0x02 {S2} bit0",
            "backlight-compensation": "PU 0x01 {U2} bit8",
            "power-line-frequency": "PU 0x05 {U1} bit10",
            "auto-exposure-mode": "CT 0x02 {M1} bit1",
            "exposure-time-abs": "CT 0x04 {U4} bit3",
            "auto-focus": "CT 0x08 {B} bit17",
            "zoom-abs": "CT 0x0B {U2} bit9",
            "pan-tilt-abs": "CT 0x0D {S4 pan; S4 tilt} bit11",
            "roll-abs": "CT 0x0F {S2} bit13",
        ]
        for (name, want) in expected.sorted(by: { $0.key < $1.key }) {
            suite.expect(row(name) == want, "catalog: \(name) is \(want): got \(row(name))")
        }

        // Auto pairs (§4.3 step 5) and what "auto off" means for each.
        let wbAuto = LuskoUVCControlCatalog.control(named: "auto-white-balance-temp")
        suite.expect(wbAuto?.manualControl == "white-balance-temp" && wbAuto?.autoOffValue == 0,
                     "catalog: auto-white-balance-temp overrides white-balance-temp, off = 0")
        suite.expect(LuskoUVCControlCatalog.control(named: "white-balance-temp")?.autoControl
                        == "auto-white-balance-temp",
                     "catalog: white-balance-temp is overridden by auto-white-balance-temp")
        let ae = LuskoUVCControlCatalog.control(named: "auto-exposure-mode")
        suite.expect(ae?.manualControl == "exposure-time-abs" && ae?.autoOffValue == 1,
                     "catalog: auto-exposure-mode's OFF is manual mode 1, not 0")
        suite.expect(ae?.isAutoOn(LuskoUVCValue(8)) == true && ae?.isAutoOn(LuskoUVCValue(1)) == false,
                     "catalog: AE mode 8 (aperture priority) is auto ON, 1 is auto OFF")
        suite.expect(LuskoUVCControlCatalog.control(named: "auto-focus")?.manualControl == "focus-abs",
                     "catalog: auto-focus overrides focus-abs")
        suite.expect(LuskoUVCControlCatalog.all.filter(\.isAuto).count == 3,
                     "catalog: exactly three auto controls")

        suite.expect((try? LuskoUVCControlCatalog.require("white-balance-temperature")) == nil,
                     "catalog: an unknown name throws rather than matching loosely")
    }
}
