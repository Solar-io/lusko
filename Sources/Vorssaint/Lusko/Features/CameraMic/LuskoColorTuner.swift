// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. *Fix my color*: search white-balance temperature (and, optionally, a
// small hue correction) toward neutral (docs/lusko/WPE-CAMERA-MIC.md §4.5
// steps 1, 4, 5 and 6). Pure apart from its two ports.
//
//   1. Read the restore point (WB-auto, WB-temp, hue). Switch WB-auto off.
//   2. Probe the current temperature −400 K and +400 K. The camera must move
//      b* monotonically and by at least 0.5 across the probe, or the run
//      aborts with `.unresponsive` (assumption A3, checked at runtime).
//   3. Secant steps toward b* = 0, with bisection whenever the secant would
//      leave the bracket, inside [GET_MIN, GET_MAX]. Stop at |b*| ≤ 1.0, an
//      interval under 50 K, or 6 iterations.
//   4. Hue, only when |a*| > 3 afterwards: a 3-step golden-section search over
//      the original hue ± 300. The new hue is KEPT ONLY IF it improves ΔE by
//      at least 1.0; otherwise hue goes back exactly (T12, M-E12). Hue rotates
//      every colour, skin included — that is why the guard exists.
//   5. Any error or a cancel restores the restore point and verifies it by
//      reading it back.
//
// Every write is SET followed by GET: a camera that ignores a write fails the
// step rather than letting the search reason about a temperature it never
// reached. The probe port does the §4.5 settle (500 ms, 10 frames discarded).
//
// SYNCHRONOUS AND BLOCKING by design: the live app runs it on a background
// queue, and the tests run it straight through against a simulated camera.

import Foundation

/// Measures the current frame. Blocks while the camera settles. Throws when
/// no frame arrives or nothing in the frame is measurable.
protocol LuskoColorProbe: AnyObject {
    func measure() throws -> LuskoColorCast
}

/// A cancel switch the UI flips and the tuner polls between steps.
final class LuskoCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

struct LuskoColorRestorePoint: Equatable, Sendable {
    var autoWhiteBalance: LuskoUVCValue
    var whiteBalance: LuskoUVCValue
    /// Nil when the camera has no hue control.
    var hue: LuskoUVCValue?
}

struct LuskoColorTuneResult: Equatable, Sendable {
    let restorePoint: LuskoColorRestorePoint
    let kelvin: Int
    /// The final hue, or nil when the camera has none.
    let hue: Int?
    let hueChanged: Bool
    let before: LuskoColorCast
    let after: LuskoColorCast
    /// Search steps after the probes.
    let iterations: Int
    let reachedTarget: Bool
    /// Every temperature measured, in order, with its b* — for the UI and the
    /// tests that check the search's direction.
    let trace: [LuskoColorTuner.Point]

    /// What "Save as preset" stores (§4.5 step 6).
    var presetValues: [String: LuskoUVCValue] {
        var values = ["auto-white-balance-temp": LuskoUVCValue(0),
                      "white-balance-temp": LuskoUVCValue(kelvin)]
        if let hue { values["hue"] = LuskoUVCValue(hue) }
        return values
    }
}

enum LuskoColorTuneError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The camera did not move b* monotonically, or by less than 0.5, across
    /// the ±400 K probe (A3).
    case unresponsive
    case cancelled
    case unsupported(String)
    case transport(String)
    /// A write was accepted but read back as something else.
    case didNotStick(String)
    case noMeasurement(String)

    var description: String {
        switch self {
        case .unresponsive: return LuskoCameraMicStrings.FixColor.unresponsive
        case .cancelled: return LuskoCameraMicStrings.FixColor.cancelled
        case let .unsupported(name): return "This camera has no \(name) control."
        case let .transport(detail): return "The camera refused a request: \(detail)"
        case let .didNotStick(name): return "The camera did not keep the new \(name)."
        case let .noMeasurement(detail): return "Could not measure the picture: \(detail)"
        }
    }
}

enum LuskoColorTuneOutcome: Equatable, Sendable {
    case tuned(LuskoColorTuneResult)
    /// `restored` is true when the restore point was written AND read back.
    case failed(LuskoColorTuneError, restored: Bool)
}

final class LuskoColorTuner {
    // MARK: Constants (§4.5)

    static let probeKelvin = 400
    static let minimumProbeResponse = 0.5
    static let targetBand = 1.0
    static let minimumInterval = 50
    static let maxIterations = 6
    static let hueTriggerA = 3.0
    static let hueSpan = 300
    static let hueSteps = 3
    static let minimumHueGain = 1.0
    static let fallbackKelvinRange = 2800...6500
    static let fallbackHueRange = -2000...2000

    struct Point: Equatable, Sendable {
        let kelvin: Int
        let b: Double
    }

    private let transport: LuskoUVCTransport
    private let probe: LuskoColorProbe
    private let cancel: LuskoCancelFlag
    private let progress: (String) -> Void
    private let tuneHue: Bool

    init(transport: LuskoUVCTransport, probe: LuskoColorProbe, tuneHue: Bool = true,
         cancel: LuskoCancelFlag = LuskoCancelFlag(), progress: @escaping (String) -> Void = { _ in }) {
        self.transport = transport
        self.probe = probe
        self.tuneHue = tuneHue
        self.cancel = cancel
        self.progress = progress
    }

    private static func control(_ name: String) throws -> LuskoUVCControl {
        guard let control = LuskoUVCControlCatalog.control(named: name) else {
            throw LuskoColorTuneError.unsupported(name)
        }
        return control
    }

    // MARK: Run

    func run() -> LuskoColorTuneOutcome {
        let restore: LuskoColorRestorePoint
        do {
            restore = try readRestorePoint()
        } catch {
            return .failed(Self.classify(error), restored: false)
        }
        do {
            return .tuned(try tune(from: restore))
        } catch {
            return .failed(Self.classify(error), restored: self.restore(restore))
        }
    }

    /// Writes `point` back and reads it back. True only when every control
    /// verifies.
    @discardableResult
    func restore(_ point: LuskoColorRestorePoint) -> Bool {
        do {
            if let hue = point.hue { try write("hue", hue) }
            // A manual temperature is written while auto is still OFF, then
            // auto goes back to what it was — the plan order (§4.3 step 5).
            try write("white-balance-temp", point.whiteBalance)
            try write("auto-white-balance-temp", point.autoWhiteBalance)
            return true
        } catch {
            return false
        }
    }

    func readRestorePoint() throws -> LuskoColorRestorePoint {
        let supported = transport.supportedControlNames ?? Set(LuskoUVCControlCatalog.all.map(\.name))
        for name in ["auto-white-balance-temp", "white-balance-temp"] where !supported.contains(name) {
            throw LuskoColorTuneError.unsupported(name)
        }
        let hue = supported.contains("hue") ? try transport.get(try Self.control("hue")) : nil
        return LuskoColorRestorePoint(
            autoWhiteBalance: try transport.get(try Self.control("auto-white-balance-temp")),
            whiteBalance: try transport.get(try Self.control("white-balance-temp")),
            hue: hue)
    }

    private func tune(from restore: LuskoColorRestorePoint) throws -> LuskoColorTuneResult {
        progress(LuskoCameraMicStrings.FixColor.measuring)
        let before = try measure()
        try write("auto-white-balance-temp", LuskoUVCValue(0))

        let wbControl = try Self.control("white-balance-temp")
        let range = (try? transport.rangeIfNumeric(wbControl)).flatMap { $0 }
        let low = range?.minimum.scalar ?? Self.fallbackKelvinRange.lowerBound
        let high = range?.maximum.scalar ?? Self.fallbackKelvinRange.upperBound
        let resolution = max(1, abs(range?.resolution.scalar ?? 1))
        func snap(_ kelvin: Double) -> Int {
            let clamped = min(max(kelvin, Double(low)), Double(high))
            let steps = ((clamped - Double(low)) / Double(resolution)).rounded()
            return min(low + Int(steps) * resolution, high)
        }

        let start = snap(Double(restore.whiteBalance.scalar ?? (low + high) / 2))
        var points: [Point] = []
        var lastCast = before
        func probeAt(_ kelvin: Int) throws -> Point {
            try write("white-balance-temp", LuskoUVCValue(kelvin))
            lastCast = try measure()
            let point = Point(kelvin: kelvin, b: lastCast.b)
            points.append(point)
            return point
        }

        // Probe: current, −400, +400.
        progress(LuskoCameraMicStrings.FixColor.probing)
        let center = try probeAt(start)
        let minus = try probeAt(snap(Double(start - Self.probeKelvin)))
        let plus = try probeAt(snap(Double(start + Self.probeKelvin)))
        guard plus.kelvin > minus.kelvin,
              abs(plus.b - minus.b) >= Self.minimumProbeResponse else {
            throw LuskoColorTuneError.unresponsive
        }
        // Monotone: both half-steps move b* the same way.
        let upper = plus.b - center.b, lower = center.b - minus.b
        if plus.kelvin > center.kelvin, center.kelvin > minus.kelvin,
           upper * lower < 0, min(abs(upper), abs(lower)) >= Self.minimumProbeResponse / 2 {
            throw LuskoColorTuneError.unresponsive
        }
        let slope = (plus.b - minus.b) / Double(plus.kelvin - minus.kelvin)

        // Search.
        var iterations = 0
        func best() -> Point { points.min { abs($0.b) < abs($1.b) }! }
        while abs(best().b) > Self.targetBand, iterations < Self.maxIterations {
            let sorted = points.sorted { $0.kelvin < $1.kelvin }
            var next: Int?
            if let index = sorted.indices.dropLast().first(where: {
                (sorted[$0].b > 0) != (sorted[$0 + 1].b > 0)
            }) {
                let left = sorted[index], right = sorted[index + 1]
                if right.kelvin - left.kelvin < Self.minimumInterval { break }
                let secant = Double(left.kelvin)
                    - left.b * Double(right.kelvin - left.kelvin) / (right.b - left.b)
                let inside = secant > Double(left.kelvin) && secant < Double(right.kelvin)
                next = snap(inside ? secant : Double(left.kelvin + right.kelvin) / 2)
            } else {
                // No bracket yet: step from the best point along the probed
                // slope. At a bound with the target beyond it, stop there.
                let from = best()
                next = snap(Double(from.kelvin) - from.b / slope)
            }
            guard let kelvin = next, !points.contains(where: { $0.kelvin == kelvin }) else { break }
            try checkCancel()
            iterations += 1
            progress(LuskoCameraMicStrings.FixColor.searching(kelvin))
            _ = try probeAt(kelvin)
        }

        let chosen = best()
        if points.last?.kelvin != chosen.kelvin {
            _ = try probeAt(chosen.kelvin)
        }
        var after = lastCast

        // Hue.
        var finalHue = restore.hue?.scalar
        var hueChanged = false
        if tuneHue, let originalHue = restore.hue?.scalar, abs(after.a) > Self.hueTriggerA {
            let hueControl = try Self.control("hue")
            let hueRange = (try? transport.rangeIfNumeric(hueControl)).flatMap { $0 }
            let hueLow = max(hueRange?.minimum.scalar ?? Self.fallbackHueRange.lowerBound,
                             originalHue - Self.hueSpan)
            let hueHigh = min(hueRange?.maximum.scalar ?? Self.fallbackHueRange.upperBound,
                              originalHue + Self.hueSpan)
            var evaluated: [Int: LuskoColorCast] = [originalHue: after]
            func cost(_ hue: Int) throws -> Double {
                if let known = evaluated[hue] { return known.magnitude }
                try checkCancel()
                progress(LuskoCameraMicStrings.FixColor.hue(hue))
                try write("hue", LuskoUVCValue(hue))
                let cast = try measure()
                evaluated[hue] = cast
                return cast.magnitude
            }
            let phi = (5.0.squareRoot() - 1) / 2
            var lo = Double(hueLow), hi = Double(hueHigh)
            var x1 = Int((hi - phi * (hi - lo)).rounded()), x2 = Int((lo + phi * (hi - lo)).rounded())
            var f1 = try cost(x1), f2 = try cost(x2)
            for _ in 0..<Self.hueSteps {
                if f1 < f2 {
                    hi = Double(x2); x2 = x1; f2 = f1
                    x1 = Int((hi - phi * (hi - lo)).rounded()); f1 = try cost(x1)
                } else {
                    lo = Double(x1); x1 = x2; f1 = f2
                    x2 = Int((lo + phi * (hi - lo)).rounded()); f2 = try cost(x2)
                }
            }
            let bestHue = evaluated.min { $0.value.magnitude < $1.value.magnitude }!
            let gain = after.magnitude - bestHue.value.magnitude
            if bestHue.key != originalHue, gain >= Self.minimumHueGain {
                try write("hue", LuskoUVCValue(bestHue.key))
                after = bestHue.value
                finalHue = bestHue.key
                hueChanged = true
            } else {
                // The guard: back to exactly the original hue.
                try write("hue", LuskoUVCValue(originalHue))
                finalHue = originalHue
            }
        }

        return LuskoColorTuneResult(restorePoint: restore, kelvin: chosen.kelvin, hue: finalHue,
                                    hueChanged: hueChanged, before: before, after: after,
                                    iterations: iterations,
                                    reachedTarget: abs(after.b) <= Self.targetBand,
                                    trace: points)
    }

    // MARK: Steps

    private func checkCancel() throws {
        if cancel.isCancelled { throw LuskoColorTuneError.cancelled }
    }

    private func measure() throws -> LuskoColorCast {
        try checkCancel()
        return try probe.measure()
    }

    /// SET, then GET: a write the camera did not keep fails the step.
    private func write(_ name: String, _ value: LuskoUVCValue) throws {
        let control = try Self.control(name)
        try transport.set(control, value)
        let read = try transport.get(control)
        guard LuskoCameraPreset.readBackMatches(control, wrote: value, read: read, range: nil) else {
            throw LuskoColorTuneError.didNotStick(name)
        }
    }

    private static func classify(_ error: Error) -> LuskoColorTuneError {
        if let tune = error as? LuskoColorTuneError { return tune }
        if let uvc = error as? LuskoUVCError { return .transport(uvc.description) }
        return .noMeasurement("\(error)")
    }
}
