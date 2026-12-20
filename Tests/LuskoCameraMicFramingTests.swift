// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Camera & Mic remembers the camera's framing (zoom and pan/tilt) per camera
// and restores it through the same apply-and-verify coordinator as presets,
// while a colour preset still never moves the camera.
//
// Runs inside `--test-suite=lusko-adapter` via `LuskoCameraMicTests.run`.
// Expected values are hardcoded numbers, not derived from the code under test.

import Foundation

extension LuskoCameraMicTests {
    private static let ownerKey = "1bcf:28c4"

    private struct FramingRig {
        let service = LuskoCameraMicService()
        let usb = LuskoFakeEventSource()
        let wake = LuskoFakeEventSource()
        let stream = LuskoFakeEventSource()
        let clock = LuskoFakeClock()
        let camera = LuskoFakeCamera()
        let config: LuskoFakeConfigPort
        let defaults: UserDefaults
        let suiteName: String

        init(config: LuskoCameraMicConfig) {
            self.config = LuskoFakeConfigPort(config)
            let suiteName = "com.vorssaint.tests.cameraMic-framing.\(UUID().uuidString)"
            self.suiteName = suiteName
            defaults = UserDefaults(suiteName: suiteName) ?? .standard
            camera.clock = clock
            camera.state["zoom-abs"] = LuskoUVCValue(100)
            camera.state["pan-tilt-abs"] = LuskoUVCValue([0, 0])
            let camera = self.camera
            service.attach(LuskoCameraMicPorts(usb: usb, wake: wake, stream: stream, clock: clock,
                                               transport: { _ in camera },
                                               config: self.config, defaults: defaults))
            service.sync(available: true)
        }

        func plug(atRegistration: Bool = false) {
            usb.send(.arrived(LuskoCameraMicTests.owner, name: "iContact Camera Pro",
                              atRegistration: atRegistration))
            clock.advance(by: 5)
        }

        /// The camera forgets its framing, as it does when it restarts.
        func resetCamera() {
            camera.state["zoom-abs"] = LuskoUVCValue(100)
            camera.state["pan-tilt-abs"] = LuskoUVCValue([0, 0])
        }

        func tearDown() {
            service.sync(available: false)
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    private static func cameraConfig(preset: String?) -> LuskoCameraMicConfig {
        var config = LuskoCameraMicConfig()
        config.cameras = [LuskoCameraConfig(match: LuskoCameraMatch(vendorID: 0x1bcf, productID: 0x28c4),
                                            name: "iContact Camera Pro", activePreset: preset,
                                            presets: [.desk6200K()])]
        return config
    }

    static func runFramingTests(_ suite: TestSuite) {
        framingConfig(suite)
        framingRestore(suite)
        framingNeverFromPresets(suite)
    }

    private static func framingConfig(_ suite: TestSuite) {
        var config = cameraConfig(preset: nil)
        config.cameras[0].framing = ["zoom-abs": LuskoUVCValue(250),
                                     "pan-tilt-abs": LuskoUVCValue([3600, -7200])]
        let reloaded = LuskoCameraMicConfig(json: config.json)
        suite.expect(reloaded.cameras[0].framing["zoom-abs"] == LuskoUVCValue(250)
                        && reloaded.cameras[0].framing["pan-tilt-abs"] == LuskoUVCValue([3600, -7200]),
                     "framing: zoom and pan/tilt survive a config reload: got \(reloaded.cameras[0].framing)")
        suite.expect(reloaded == config, "framing: the whole config round-trips unchanged")

        // A config written before framing existed still loads, with none.
        let old: LuskoJSONValue = .object(["cameras": .array([.object([
            "match": .object(["vendorID": .string("0x1bcf"), "productID": .string("0x28c4")]),
            "name": .string("Old"), "activePreset": .string("p"), "vendorNote": .string("keep"),
            "presets": .array([.object(["id": .string("p"), "name": .string("P"),
                                        "values": .object(["hue": .int(3)])])]),
        ])])])
        let loaded = LuskoCameraMicConfig(json: old)
        suite.expect(loaded.cameras.count == 1 && loaded.cameras[0].framing.isEmpty
                        && loaded.cameras[0].activePresetValues == ["hue": LuskoUVCValue(3)],
                     "framing: an old config without framing loads with none")
        let reencoded = loaded.json.objectValue?["cameras"]?.arrayValue?.first?.objectValue
        suite.expect(reencoded?["framing"] == nil && reencoded?["vendorNote"]?.stringValue == "keep",
                     "framing: no framing key is written when empty, unknown keys are kept")

        // Hand-edited framing may only carry framing controls.
        var edited = config.json
        if case var .object(top) = edited, case var .array(cams) = top["cameras"] ?? .null,
           case var .object(cam) = cams[0] {
            cam["framing"] = .object(["hue": .int(9), "zoom-abs": .int(180)])
            cams[0] = .object(cam)
            top["cameras"] = .array(cams)
            edited = .object(top)
        }
        suite.expect(LuskoCameraMicConfig(json: edited).cameras[0].framing == ["zoom-abs": LuskoUVCValue(180)],
                     "framing: a non-framing control in the framing object is dropped")
    }

    private static func framingRestore(_ suite: TestSuite) {
        let rig = FramingRig(config: cameraConfig(preset: "desk-6200k"))
        defer { rig.tearDown() }
        rig.plug(atRegistration: true)
        suite.expect(rig.camera.setLog.contains { $0.name == "white-balance-temp" }
                        && !rig.camera.setLog.contains { $0.name == "zoom-abs" || $0.name == "pan-tilt-abs" },
                     "framing: before anything is remembered, re-apply writes the preset and no framing")

        // The person zooms in the Camera & Mic page.
        rig.camera.state["zoom-abs"] = LuskoUVCValue(250)
        rig.camera.state["pan-tilt-abs"] = LuskoUVCValue([3600, -7200])
        rig.service.rememberFraming("zoom-abs", LuskoUVCValue(250), camera: owner)
        rig.service.rememberFraming("pan-tilt-abs", LuskoUVCValue([3600, -7200]), camera: owner)
        let stored = LuskoCameraMicConfig(json: rig.config.config.json).cameras[0].framing
        suite.expect(stored == ["zoom-abs": LuskoUVCValue(250), "pan-tilt-abs": LuskoUVCValue([3600, -7200])],
                     "framing: a zoom change is stored in the saved config: got \(stored)")

        // Every trigger restores it, verified.
        let triggers: [(String, LuskoCameraTrigger, () -> Void)] = [
            ("launch", .launch, { rig.usb.send(.arrived(owner, name: "iContact Camera Pro", atRegistration: true)) }),
            ("usb-arrival", .usbArrival, {
                rig.usb.send(.removed(owner))
                rig.usb.send(.arrived(owner, name: "iContact Camera Pro", atRegistration: false))
            }),
            ("wake", .wake, { rig.wake.send(.wake) }),
            ("stream-start", .streamStarted, { rig.stream.send(.streamStarted(owner)) }),
        ]
        for (name, trigger, fire) in triggers {
            rig.resetCamera()
            fire()
            rig.clock.advance(by: 5)
            let result = rig.service.lastResult[ownerKey]
            suite.expect(rig.camera.state["zoom-abs"] == LuskoUVCValue(250)
                            && rig.camera.state["pan-tilt-abs"] == LuskoUVCValue([3600, -7200])
                            && result?.outcome == .verified && result?.trigger == trigger,
                         "framing: \(name) restores zoom 250 and pan/tilt, verified: got "
                            + "zoom=\(String(describing: rig.camera.state["zoom-abs"])) "
                            + "result=\(String(describing: result?.logLine))")
        }

        // A camera that ignores the first zoom write is retried until it sticks.
        rig.resetCamera()
        rig.camera.ignoring = ["zoom-abs"]
        rig.camera.ignoredAttempts = rig.camera.attemptsSeen + 1
        rig.wake.send(.wake)
        rig.clock.advance(by: 20)
        suite.expect(rig.camera.state["zoom-abs"] == LuskoUVCValue(250)
                        && (rig.service.lastResult[ownerKey]?.attempts ?? 0) >= 2,
                     "framing: a zoom the camera ignored once is re-written until verified")
        rig.camera.ignoring = []

        // Clearing forgets it.
        rig.service.clearFraming(camera: owner)
        suite.expect(rig.config.config.cameras[0].framing.isEmpty, "framing: forgetting clears the stored framing")
        rig.resetCamera()
        rig.wake.send(.wake)
        rig.clock.advance(by: 5)
        suite.expect(rig.camera.state["zoom-abs"] == LuskoUVCValue(100),
                     "framing: after forgetting, zoom is no longer restored")

        // Framing alone (no active preset) is restored, not skipped.
        let bare = FramingRig(config: cameraConfig(preset: nil))
        defer { bare.tearDown() }
        bare.plug(atRegistration: true)
        bare.service.rememberFraming("zoom-abs", LuskoUVCValue(180), camera: owner)
        bare.resetCamera()
        bare.wake.send(.wake)
        bare.clock.advance(by: 5)
        suite.expect(bare.camera.state["zoom-abs"] == LuskoUVCValue(180)
                        && bare.service.lastResult[ownerKey]?.outcome == .verified,
                     "framing: zoom is restored even with no active preset")
    }

    private static func framingNeverFromPresets(_ suite: TestSuite) {
        let rig = FramingRig(config: cameraConfig(preset: "desk-6200k"))
        defer { rig.tearDown() }
        rig.plug(atRegistration: true)
        rig.camera.state["zoom-abs"] = LuskoUVCValue(300)
        rig.camera.state["pan-tilt-abs"] = LuskoUVCValue([1000, 1000])
        let triggers: [() -> Void] = [{ rig.wake.send(.wake) }, { rig.stream.send(.streamStarted(owner)) }]
        for trigger in triggers {
            trigger()
            rig.clock.advance(by: 5)
        }
        suite.expect(rig.camera.state["zoom-abs"] == LuskoUVCValue(300)
                        && rig.camera.state["pan-tilt-abs"] == LuskoUVCValue([1000, 1000])
                        && !rig.camera.setLog.contains { $0.name == "zoom-abs" || $0.name == "pan-tilt-abs" },
                     "framing: re-applying a colour preset never writes zoom or pan/tilt")

        // Colour and focus controls are not framing, so they are never stored as it.
        rig.service.rememberFraming("white-balance-temp", LuskoUVCValue(5000), camera: owner)
        rig.service.rememberFraming("focus-abs", LuskoUVCValue(10), camera: owner)
        suite.expect(rig.config.config.cameras[0].framing.isEmpty,
                     "framing: only zoom and pan/tilt are remembered")
        suite.expect(LuskoCameraConfig.positionalControls
                        == ["pan-tilt-abs", "zoom-abs", "roll-abs", "focus-abs", "auto-focus"],
                     "framing: presets still exclude every positional control")
    }
}
