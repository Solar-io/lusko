// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E Camera & Mic — Fix my color: the cast estimator and the tuner
// (docs/lusko/WPE-CAMERA-MIC.md §4.5, §7.1 T10–T12).
//
// The tuner runs against `LuskoFakeCamera` (the same wire-level fake the
// coordinator tests use) and a SIMULATED SCENE whose b* is a stated function of
// the camera's white-balance temperature and whose a* is a stated function of
// its hue. The scene reads the camera's state — it is an input to the shipped
// tuner, not a copy of any of its logic.

import Foundation

/// A scene in front of a fake camera: b* = `bModel(K)`, a* = `aModel(hue)`.
final class LuskoSimulatedScene: LuskoColorProbe {
    let camera: LuskoFakeCamera
    var bModel: (Int) -> Double
    var aModel: (Int) -> Double
    private(set) var measures = 0
    /// Flips `flag` when the n-th measurement is taken.
    var cancelAt: Int?
    let flag = LuskoCancelFlag()

    init(camera: LuskoFakeCamera, b: @escaping (Int) -> Double, a: @escaping (Int) -> Double = { _ in 0 }) {
        self.camera = camera
        self.bModel = b
        self.aModel = a
    }

    func measure() throws -> LuskoColorCast {
        measures += 1
        if let cancelAt, measures >= cancelAt { flag.cancel() }
        let kelvin = camera.state["white-balance-temp"]?.scalar ?? 0
        let hue = camera.state["hue"]?.scalar ?? 0
        let a = aModel(hue), b = bModel(kelvin)
        return LuskoColorCast(a: a, b: b, measured: LuskoLab(l: 50, a: a, b: b), mode: .neutral,
                              fellBack: false, sampleCount: 1)
    }
}

enum LuskoCameraMicColorTests {
    static func run(_ suite: TestSuite) {
        castEstimator(suite)
        faceMode(suite)
        wbSearch(suite)
        unresponsiveCamera(suite)
        hueGuard(suite)
        cancelRestores(suite)
    }

    // MARK: T10 — the cast estimator (M-E10)

    private static func castEstimator(_ suite: TestSuite) {
        let warm = LuskoFrame.solid(width: 64, height: 48, red: 140, green: 128, blue: 110)
        guard let warmCast = LuskoColorCastEstimator.measure(warm, mode: .neutral) else {
            suite.expect(false, "T10: a warm card is measurable")
            return
        }
        suite.expect(warmCast.b > 3, "T10: a warm card (R140 G128 B110) reads b* > 3: got \(warmCast.b)")
        suite.expect(warmCast.direction == .lowerKelvin,
                     "T10: a warm card asks for a LOWER assumed temperature: got \(warmCast.direction)")

        let gray = LuskoFrame.solid(width: 64, height: 48, red: 128, green: 128, blue: 128)
        let grayCast = LuskoColorCastEstimator.measure(gray, mode: .neutral)
        suite.expect(grayCast.map { abs($0.a) < 0.5 && abs($0.b) < 0.5 } == true,
                     "T10: a neutral card reads |a*|, |b*| < 0.5: got \(String(describing: grayCast))")
        suite.expect(grayCast?.direction == .neutral, "T10: a neutral card asks for no change")

        // Half the frame is a blown-out, slightly blue highlight. Clipped pixels
        // carry no colour; they are also the LOWEST-chroma pixels here, so if
        // they were let through, gray-world's "lowest 50 % chroma" would pick
        // them and the estimate would follow the lamp.
        var pixels = warm.pixels
        for y in 0..<24 { for x in 0..<64 {
            let o = (y * 64 + x) * 4
            pixels[o] = 255; pixels[o + 1] = 252; pixels[o + 2] = 250
        } }
        let clippedFrame = LuskoFrame(width: 64, height: 48, pixels: pixels)
        let clippedCast = LuskoColorCastEstimator.measure(clippedFrame, mode: .neutral)
        let moved = clippedCast.map { max(abs($0.a - warmCast.a), abs($0.b - warmCast.b)) } ?? .infinity
        suite.expect(moved <= 0.5,
                     "T10: clipped highlights (any channel ≥ 250) do not move the estimate: "
                        + "moved \(moved), b* \(String(describing: clippedCast?.b)) vs \(warmCast.b)")

        // Dark pixels are dropped too.
        var darkPixels = warm.pixels
        for y in 36..<48 { for x in 0..<64 {
            let o = (y * 64 + x) * 4
            darkPixels[o] = 2; darkPixels[o + 1] = 6; darkPixels[o + 2] = 9
        } }
        let darkCast = LuskoColorCastEstimator.measure(LuskoFrame(width: 64, height: 48, pixels: darkPixels),
                                                       mode: .neutral)
        suite.expect(darkCast.map { abs($0.b - warmCast.b) <= 0.5 } == true,
                     "T10: dark pixels (luma < 20) do not move the estimate: got \(String(describing: darkCast?.b))")

        let allClipped = LuskoFrame.solid(width: 8, height: 8, red: 255, green: 255, blue: 255)
        suite.expect(LuskoColorCastEstimator.measure(allClipped, mode: .neutral) == nil,
                     "T10: a frame with nothing measurable is nil, not a zero cast")

        // A hardcoded Lab reference: sRGB (255, 0, 0) is L 53.24, a 80.09, b 67.20 (D65).
        let red = LuskoColorCastEstimator.lab(red: 255, green: 0, blue: 0)
        suite.expectClose(red.l, 53.24, "T10: sRGB red L*", tol: 0.05)
        suite.expectClose(red.a, 80.09, "T10: sRGB red a*", tol: 0.05)
        suite.expectClose(red.b, 67.20, "T10: sRGB red b*", tol: 0.05)
    }

    // MARK: Face mode (Q3)

    private static func faceMode(_ suite: TestSuite) {
        // Gray background with a skin-coloured block in the middle.
        var frame = LuskoFrame.solid(width: 100, height: 100, red: 128, green: 128, blue: 128).pixels
        for y in 30..<70 { for x in 30..<70 {
            let o = (y * 100 + x) * 4
            frame[o] = 120; frame[o + 1] = 150; frame[o + 2] = 200
        } }
        let image = LuskoFrame(width: 100, height: 100, pixels: frame)
        let face = LuskoNormalizedRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let skin = LuskoColorCastEstimator.lab(red: 200, green: 150, blue: 120)

        let onTarget = LuskoColorCastEstimator.measure(image, mode: .face, face: face,
                                                       skinHueTarget: skin.hueDegrees)
        suite.expect(onTarget?.mode == .face && onTarget?.fellBack == false,
                     "face: with a face, face mode runs")
        suite.expect(onTarget.map { $0.magnitude < 0.01 } == true,
                     "face: skin AT the target hue has no cast: got \(String(describing: onTarget?.magnitude))")

        let off = LuskoColorCastEstimator.measure(image, mode: .face, face: face,
                                                  skinHueTarget: skin.hueDegrees + 20)
        suite.expect(off.map { $0.magnitude > 3 } == true,
                     "face: skin 20° off the target hue has a cast: got \(String(describing: off?.magnitude))")

        let noFace = LuskoColorCastEstimator.measure(image, mode: .face, face: nil)
        suite.expect(noFace?.mode == .neutral && noFace?.fellBack == true,
                     "face: no face found → neutral, and it says it fell back")

        let suiteName = "com.vorssaint.tests.cameraMic-skin.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        suite.expectClose(LuskoCameraMicKeys.skinHue(defaults), 55, "Q3: the skin hue starts at 55°")
        defaults.set(48.5, forKey: LuskoCameraMicKeys.skinHueTarget)
        suite.expectClose(LuskoCameraMicKeys.skinHue(defaults), 48.5, "Q3: a calibrated skin hue is used")
        defaults.set(400.0, forKey: LuskoCameraMicKeys.skinHueTarget)
        suite.expectClose(LuskoCameraMicKeys.skinHue(defaults), 55, "Q3: a nonsense skin hue reads as 55°")
    }

    // MARK: T11 — WB search (M-E11)

    private static func makeCamera() -> LuskoFakeCamera {
        let camera = LuskoFakeCamera()
        camera.state = ["auto-white-balance-temp": LuskoUVCValue(1),
                        "white-balance-temp": LuskoUVCValue(4600),
                        "hue": LuskoUVCValue(0)]
        return camera
    }

    /// Small deterministic measurement noise, ±0.3.
    private static func noise(_ k: Int) -> Double { 0.3 * sin(Double(k) * 0.37) }

    private static func wbSearch(_ suite: TestSuite) {
        // The design's model: b* = 0.01·(5400 − K) + noise.
        let camera = makeCamera()
        let scene = LuskoSimulatedScene(camera: camera, b: { 0.01 * Double(5400 - $0) + noise($0) })
        let outcome = LuskoColorTuner(transport: camera, probe: scene).run()
        guard case let .tuned(result) = outcome else {
            suite.expect(false, "T11: the tuner converges on a monotone camera: got \(outcome)")
            return
        }
        suite.expect(abs(result.after.b) <= 1.0, "T11: final |b*| ≤ 1.0: got \(result.after.b)")
        suite.expect(result.iterations <= 6, "T11: within 6 iterations: got \(result.iterations)")
        suite.expect(result.reachedTarget, "T11: reports that it reached the target")
        suite.expect(result.trace.count >= 4,
                     "T11: three probes then at least one search step: got \(result.trace.count) point(s)")
        if result.trace.count >= 4 {
            let bestProbe = result.trace.prefix(3).map { abs($0.b) }.min() ?? .infinity
            suite.expect(abs(result.trace[3].b) < bestProbe,
                         "T11: search moves toward neutral, not away: first step b* \(result.trace[3].b), "
                            + "best probe |b*| \(bestProbe)")
        }
        suite.expect(camera.state["auto-white-balance-temp"] == LuskoUVCValue(0),
                     "T11: WB auto is left OFF")
        suite.expect(camera.state["white-balance-temp"] == LuskoUVCValue(result.kelvin),
                     "T11: the camera sits at the chosen temperature: got "
                        + "\(String(describing: camera.state["white-balance-temp"])) vs \(result.kelvin)")
        suite.expect(abs(result.kelvin - 5400) <= 100,
                     "T11: the chosen temperature is within 100 K of the model's neutral 5400 K: got \(result.kelvin)")
        suite.expect(result.presetValues == ["auto-white-balance-temp": LuskoUVCValue(0),
                                             "white-balance-temp": LuskoUVCValue(result.kelvin),
                                             "hue": LuskoUVCValue(0)],
                     "T11: Save as preset stores {wb-auto 0, wb K, hue H}: got \(result.presetValues)")

        // The opposite slope (the physical convention): the tuner must learn it.
        let other = makeCamera()
        let rising = LuskoSimulatedScene(camera: other, b: { 0.012 * Double($0 - 3900) + noise($0) })
        if case let .tuned(r) = LuskoColorTuner(transport: other, probe: rising).run() {
            suite.expect(abs(r.after.b) <= 1.0 && r.iterations <= 6,
                         "T11: a camera whose b* RISES with K also converges: b* \(r.after.b), \(r.iterations) it.")
        } else {
            suite.expect(false, "T11: a camera whose b* rises with K also converges")
        }

        // A target beyond the camera's range stops at the bound.
        let bounded = makeCamera()
        bounded.ranges["white-balance-temp"] = LuskoUVCControlRange(
            minimum: LuskoUVCValue(2800), maximum: LuskoUVCValue(6500),
            resolution: LuskoUVCValue(1), defaultValue: LuskoUVCValue(4600))
        let beyond = LuskoSimulatedScene(camera: bounded, b: { 0.01 * Double(8000 - $0) })
        if case let .tuned(r) = LuskoColorTuner(transport: bounded, probe: beyond).run() {
            suite.expect(r.kelvin == 6500 && !r.reachedTarget,
                         "T11: a neutral point past GET_MAX stops AT 6500 and says it did not reach it: "
                            + "got \(r.kelvin), reached \(r.reachedTarget)")
        } else {
            suite.expect(false, "T11: a neutral point past GET_MAX still finishes")
        }
    }

    private static func unresponsiveCamera(_ suite: TestSuite) {
        // Non-monotone: b* goes up then down across the ±400 K probe.
        let camera = makeCamera()
        let bumpy = LuskoSimulatedScene(camera: camera, b: { k in k < 4400 ? 1 : k <= 4800 ? 6 : 2 })
        let outcome = LuskoColorTuner(transport: camera, probe: bumpy).run()
        suite.expect(outcome == .failed(.unresponsive, restored: true),
                     "T11: a non-monotone camera aborts with .unresponsive and is restored: got \(outcome)")
        suite.expect(camera.state["auto-white-balance-temp"] == LuskoUVCValue(1)
                        && camera.state["white-balance-temp"] == LuskoUVCValue(4600),
                     "T11: after the abort the camera is back at auto / 4600 K: got \(camera.state)")

        let flatCamera = makeCamera()
        let flat = LuskoSimulatedScene(camera: flatCamera, b: { _ in 4 })
        suite.expect(LuskoColorTuner(transport: flatCamera, probe: flat).run() == .failed(.unresponsive, restored: true),
                     "T11: a camera whose b* does not move aborts with .unresponsive")
    }

    // MARK: T12 — the hue guard (M-E12)

    private static func hueGuard(_ suite: TestSuite) {
        // Hue can buy at most ~0.6 ΔE here: below the 1.0 the guard demands.
        let camera = makeCamera()
        let small = LuskoSimulatedScene(camera: camera, b: { 0.01 * Double(5400 - $0) },
                                        a: { 3.5 - 0.002 * Double($0) })
        guard case let .tuned(result) = LuskoColorTuner(transport: camera, probe: small).run() else {
            suite.expect(false, "T12: the small-gain scene tunes")
            return
        }
        suite.expect(!result.hueChanged && result.hue == 0,
                     "T12: hue unchanged when the gain is < 1 ΔE: got hue \(String(describing: result.hue)), "
                        + "changed \(result.hueChanged)")
        suite.expect(camera.state["hue"] == LuskoUVCValue(0),
                     "T12: the camera's hue is back at exactly its original value: got "
                        + "\(String(describing: camera.state["hue"]))")
        suite.expect(small.measures > 9,
                     "T12: the hue search actually ran (more measurements than the WB search alone): got \(small.measures)")

        // Positive control: a large gain is taken.
        let big = makeCamera()
        let large = LuskoSimulatedScene(camera: big, b: { 0.01 * Double(5400 - $0) },
                                        a: { 8 - 0.025 * Double($0) })
        if case let .tuned(r) = LuskoColorTuner(transport: big, probe: large).run() {
            suite.expect(r.hueChanged && (r.hue ?? 0) > 100 && abs(r.after.a) < 3,
                         "T12: a hue step that buys ≥ 1 ΔE is kept: hue \(String(describing: r.hue)), a* \(r.after.a)")
            suite.expect(big.state["hue"] == r.hue.map(LuskoUVCValue.init),
                         "T12: the camera holds the kept hue")
        } else {
            suite.expect(false, "T12: the large-gain scene tunes")
        }

        // No hue search when a* is already small.
        let calm = makeCamera()
        let calmScene = LuskoSimulatedScene(camera: calm, b: { 0.01 * Double(5400 - $0) }, a: { _ in 1 })
        let calmTuner = LuskoColorTuner(transport: calm, probe: calmScene)
        if case let .tuned(r) = calmTuner.run() {
            suite.expect(!r.hueChanged && calm.state["hue"] == LuskoUVCValue(0),
                         "T12: |a*| ≤ 3 leaves hue alone")
        }
    }

    // MARK: Cancel restores (§4.5 step 6)

    private static func cancelRestores(_ suite: TestSuite) {
        let camera = makeCamera()
        let scene = LuskoSimulatedScene(camera: camera, b: { 0.01 * Double(5400 - $0) })
        scene.cancelAt = 4
        let tuner = LuskoColorTuner(transport: camera, probe: scene, cancel: scene.flag)
        let outcome = tuner.run()
        suite.expect(outcome == .failed(.cancelled, restored: true),
                     "cancel: a cancelled run reports .cancelled with a verified restore: got \(outcome)")
        suite.expect(camera.state["auto-white-balance-temp"] == LuskoUVCValue(1)
                        && camera.state["white-balance-temp"] == LuskoUVCValue(4600)
                        && camera.state["hue"] == LuskoUVCValue(0),
                     "cancel: WB-auto, WB-temp and hue are back to the restore point: got \(camera.state)")

        // A camera that ignores the temperature write fails the step, then restores.
        let stubborn = makeCamera()
        stubborn.ignoring = ["white-balance-temp"]
        stubborn.ignoredAttempts = 99
        let stuck = LuskoSimulatedScene(camera: stubborn, b: { 0.01 * Double(5400 - $0) })
        let stuckOutcome = LuskoColorTuner(transport: stubborn, probe: stuck).run()
        if case let .failed(error, _) = stuckOutcome {
            suite.expect(error == .didNotStick("white-balance-temp"),
                         "a temperature the camera did not keep fails the run by name: got \(error)")
        } else {
            suite.expect(false, "a temperature the camera did not keep fails the run: got \(stuckOutcome)")
        }
    }
}
