// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. Loudness and level measurements for the mic check
// (docs/lusko/WPE-CAMERA-MIC.md §4.8, §5.1). Pure: samples in, numbers out.
//
// INTEGRATED LOUDNESS is ITU-R BS.1770-4, mono:
//
//   * K-weighting: a high-shelf pre-filter then the RLB high-pass, as biquads
//     whose coefficients are COMPUTED for the sample rate from the analog
//     prototype (the derivation libebur128 and pyloudnorm use), so 44.1 kHz
//     and 48 kHz both measure correctly — the two tabulated 48 kHz sets in the
//     standard would be wrong at 44.1 kHz.
//   * 400 ms blocks, 75 % overlap (100 ms hop).
//   * L = −0.691 + 10·log10(mean square), absolute gate −70 LUFS, relative
//     gate −10 LU below the absolutely-gated mean.
//
// Mutations: dropping K-weighting is M-E13a (≈0.7 dB off at 997 Hz), dropping
// the relative gate is M-E13b (−26 instead of −23 on the gating fixture), and a
// clip threshold of exactly 1.0 is M-E15.

import Foundation

enum LuskoLoudness {
    /// Gates (BS.1770-4 §2.8).
    static let absoluteGateLUFS = -70.0
    static let relativeGateLU = -10.0
    static let blockSeconds = 0.4
    static let hopSeconds = 0.1

    /// |x| at or above this is a clipped sample. Not 1.0: a converter that
    /// clips usually stops a hair short of full scale.
    static let clipThreshold: Float = 0.999
    /// A clip RUN is this many consecutive clipped samples or more; one or two
    /// samples at the rail is a peak, not audible clipping.
    static let clipRunLength = 3

    /// The silence floor for every dB conversion, so log10(0) never reaches a
    /// verdict as −inf.
    static let floorDB = -120.0

    // MARK: K-weighting

    struct Biquad: Equatable {
        var b0, b1, b2, a1, a2: Double

        func filter(_ input: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: input.count)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for index in input.indices {
                let x = input[index]
                let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x
                y2 = y1; y1 = y
                out[index] = y
            }
            return out
        }
    }

    /// Stage 1, the head-related high shelf (+4 dB above ~1.7 kHz).
    static func shelf(sampleRate: Double) -> Biquad {
        let f0 = 1681.974450955533, gain = 3.999843853973347, q = 0.7071752369554196
        let k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10.0, gain / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1.0 + k / q + k * k
        return Biquad(b0: (vh + vb * k / q + k * k) / a0,
                      b1: 2.0 * (k * k - vh) / a0,
                      b2: (vh - vb * k / q + k * k) / a0,
                      a1: 2.0 * (k * k - 1.0) / a0,
                      a2: (1.0 - k / q + k * k) / a0)
    }

    /// Stage 2, the RLB high-pass (~38 Hz).
    static func highPass(sampleRate: Double) -> Biquad {
        let f0 = 38.13547087602444, q = 0.5003270373238773
        let k = tan(Double.pi * f0 / sampleRate)
        let a0 = 1.0 + k / q + k * k
        return Biquad(b0: 1, b1: -2, b2: 1,
                      a1: 2.0 * (k * k - 1.0) / a0,
                      a2: (1.0 - k / q + k * k) / a0)
    }

    static func kWeighted(_ samples: [Float], sampleRate: Double) -> [Double] {
        let input = samples.map(Double.init)
        return highPass(sampleRate: sampleRate).filter(shelf(sampleRate: sampleRate).filter(input))
    }

    // MARK: Integrated loudness

    /// BS.1770-4 integrated loudness of a mono buffer, in LUFS. Nil when no
    /// block survives the gates (silence, or shorter than one block).
    static func integratedLUFS(_ samples: [Float], sampleRate: Double) -> Double? {
        let weighted = kWeighted(samples, sampleRate: sampleRate)
        let block = Int((blockSeconds * sampleRate).rounded())
        let hop = Int((hopSeconds * sampleRate).rounded())
        guard block > 0, hop > 0, weighted.count >= block else { return nil }

        // Running sum of squares so each block costs O(1).
        var prefix = [Double](repeating: 0, count: weighted.count + 1)
        for index in weighted.indices { prefix[index + 1] = prefix[index] + weighted[index] * weighted[index] }
        var powers: [Double] = []
        var start = 0
        while start + block <= weighted.count {
            powers.append((prefix[start + block] - prefix[start]) / Double(block))
            start += hop
        }

        func loudness(_ power: Double) -> Double { -0.691 + 10.0 * log10(power) }
        let absolute = powers.filter { $0 > 0 && loudness($0) > absoluteGateLUFS }
        guard !absolute.isEmpty else { return nil }
        let relativeGate = loudness(absolute.reduce(0, +) / Double(absolute.count)) + relativeGateLU
        let gated = absolute.filter { loudness($0) > relativeGate }
        guard !gated.isEmpty else { return nil }
        return loudness(gated.reduce(0, +) / Double(gated.count))
    }

    // MARK: Levels

    static func decibels(_ amplitude: Double) -> Double {
        amplitude > 0 ? max(20.0 * log10(amplitude), floorDB) : floorDB
    }

    /// RMS of `samples`, as dBFS (a full-scale square wave is 0 dBFS).
    static func rmsDBFS<C: Collection>(_ samples: C) -> Double where C.Element == Float {
        guard !samples.isEmpty else { return floorDB }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return decibels((sum / Double(samples.count)).squareRoot())
    }

    /// Sample peak, dBFS.
    static func peakDBFS<C: Collection>(_ samples: C) -> Double where C.Element == Float {
        decibels(Double(samples.reduce(Float(0)) { max($0, abs($1)) }))
    }

    /// Runs of `clipRunLength` or more consecutive samples at or above
    /// `clipThreshold`. A run counts once however long it is.
    static func clipRuns<C: Collection>(_ samples: C) -> Int where C.Element == Float {
        var runs = 0, current = 0
        for sample in samples {
            if abs(sample) >= clipThreshold {
                current += 1
                if current == clipRunLength { runs += 1 }
            } else {
                current = 0
            }
        }
        return runs
    }

    /// RMS (dBFS) of consecutive non-overlapping blocks of `blockSeconds`.
    static func blockRMS(_ samples: ArraySlice<Float>, sampleRate: Double,
                         blockSeconds: Double) -> [Double] {
        let size = max(1, Int((blockSeconds * sampleRate).rounded()))
        var out: [Double] = []
        var start = samples.startIndex
        while start + size <= samples.endIndex {
            out.append(rmsDBFS(samples[start..<(start + size)]))
            start += size
        }
        return out
    }

    /// The median of `values` (mean of the middle two for an even count).
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}
