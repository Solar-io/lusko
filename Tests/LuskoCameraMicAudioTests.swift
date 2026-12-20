// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E Camera & Mic — the mic check's pure layer: BS.1770-4 loudness, levels,
// verdicts, the level suggestion and echo/tail
// (docs/lusko/WPE-CAMERA-MIC.md §7.1 T13–T16, T21).
//
// Two kinds of expected value, both hardcoded:
//   * analytic — a 997 Hz sine at −20 dBFS peak is −23.0 LUFS by construction
//     (BS.1770's −0.691 offset cancels K-weighting's gain at 1 kHz);
//   * ffmpeg's — `Tools/lusko-wpe-audio-fixtures.sh` generated the WAVs in
//     Tests/Fixtures/audio and printed ffmpeg 9.0.1 `ebur128=peak=sample`'s
//     integrated loudness and sample peak for each (2026-10-10). Those printed
//     numbers are pasted below; the owner's acceptance bar is 0.5 LU / 0.5 dB.

import Foundation

enum LuskoCameraMicAudioTests {
    static func run(_ suite: TestSuite) {
        bs1770Reference(suite)
        ffmpegAgreement(suite)
        levels(suite)
        verdictsAndSuggestion(suite)
        decibelDomain(suite)
        echoAndTail(suite)
        rawLevelAndGuard(suite)
    }

    // MARK: Signal helpers (inputs, not code under test)

    static func sine(_ hz: Double, peakDBFS: Double, seconds: Double, rate: Double,
                     phase: Double = 0) -> [Float] {
        let amplitude = pow(10.0, peakDBFS / 20.0)
        let count = Int((seconds * rate).rounded())
        return (0..<count).map { Float(amplitude * sin(2 * .pi * hz * Double($0) / rate + phase)) }
    }

    /// Deterministic uniform noise with the given RMS (dBFS).
    static func noise(rmsDBFS: Double, count: Int, seed: UInt64 = 0x5EED) -> [Float] {
        var state = seed
        let scale = pow(10.0, rmsDBFS / 20.0) * 3.0.squareRoot()
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = Double(state >> 11) / Double(1 << 53) * 2 - 1
            return Float(unit * scale)
        }
    }

    /// Minimal RIFF/WAVE reader for the 16-bit mono PCM fixtures.
    static func readWAV(_ path: String) -> (samples: [Float], rate: Double)? {
        guard let data = FileManager.default.contents(atPath: path), data.count > 44 else { return nil }
        let bytes = [UInt8](data)
        func u32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        guard String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE" else { return nil }
        var offset = 12
        var rate = 0.0, channels = 0, bits = 0
        while offset + 8 <= bytes.count {
            let id = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = u32(offset + 4)
            let body = offset + 8
            if id == "fmt " {
                channels = u16(body + 2); rate = Double(u32(body + 4)); bits = u16(body + 14)
            } else if id == "data", channels == 1, bits == 16, body + size <= bytes.count {
                var samples: [Float] = []
                samples.reserveCapacity(size / 2)
                var index = body
                while index + 1 < body + size {
                    samples.append(Float(Int16(bitPattern: UInt16(u16(index)))) / 32768)
                    index += 2
                }
                return (samples, rate)
            }
            offset = body + size + (size & 1)
        }
        return nil
    }

    // MARK: T13 — BS.1770-4 reference (M-E13a, M-E13b)

    private static func bs1770Reference(_ suite: TestSuite) {
        let at48 = LuskoLoudness.integratedLUFS(sine(997, peakDBFS: -20, seconds: 10, rate: 48_000),
                                                sampleRate: 48_000)
        suite.expectClose(at48 ?? 0, -23.0, "T13: 997 Hz at -20 dBFS peak, 48 kHz, is -23.0 LUFS", tol: 0.1)
        let at44 = LuskoLoudness.integratedLUFS(sine(997, peakDBFS: -20, seconds: 10, rate: 44_100),
                                                sampleRate: 44_100)
        suite.expectClose(at44 ?? 0, -23.0,
                          "T13: the same tone at 44.1 kHz (coefficients recomputed) is -23.0 LUFS", tol: 0.1)

        let gated = sine(997, peakDBFS: -20, seconds: 5, rate: 48_000)
            + sine(997, peakDBFS: -60, seconds: 5, rate: 48_000)
        let gatedLUFS = LuskoLoudness.integratedLUFS(gated, sampleRate: 48_000) ?? 0
        suite.expectClose(gatedLUFS, -23.0,
                          "T13: 5 s at -20 + 5 s at -60 dBFS gates to about -23 LUFS, not about -26",
                          tol: 0.2)
        suite.expect(LuskoLoudness.integratedLUFS([Float](repeating: 0, count: 48_000),
                                                  sampleRate: 48_000) == nil,
                     "T13: silence has no integrated loudness (nil, not -inf)")
        // The 48 kHz coefficients against BS.1770-4 Table 1 / Table 2.
        let shelf = LuskoLoudness.shelf(sampleRate: 48_000)
        let rlb = LuskoLoudness.highPass(sampleRate: 48_000)
        suite.expectClose(shelf.b0, 1.53512485958697, "T13: shelf b0 at 48 kHz (BS.1770 Table 1)", tol: 1e-6)
        suite.expectClose(shelf.a1, -1.69065929318241, "T13: shelf a1 at 48 kHz", tol: 1e-6)
        suite.expectClose(rlb.a1, -1.99004745483398, "T13: RLB a1 at 48 kHz (BS.1770 Table 2)", tol: 1e-6)
        suite.expectClose(rlb.a2, 0.99007225036621, "T13: RLB a2 at 48 kHz", tol: 1e-6)
    }

    // MARK: Agreement with ffmpeg ebur128 on generated fixture audio

    private static func ffmpegAgreement(_ suite: TestSuite) {
        // (file, ffmpeg I: LUFS, ffmpeg sample peak dBFS) — printed by
        // Tools/lusko-wpe-audio-fixtures.sh, ffmpeg 9.0.1, 2026-10-10.
        let cases: [(String, Double, Double)] = [
            ("speechlike-48k.wav", -18.5, -5.7),
            ("tones-44k.wav", -20.2, -14.0),
        ]
        for (file, ffmpegLUFS, ffmpegPeak) in cases {
            guard let wav = readWAV("Tests/Fixtures/audio/\(file)"), !wav.samples.isEmpty else {
                suite.expect(false, "ffmpeg: fixture \(file) is readable")
                continue
            }
            let ours = LuskoLoudness.integratedLUFS(wav.samples, sampleRate: wav.rate) ?? 0
            suite.expectClose(ours, ffmpegLUFS,
                              "ffmpeg: \(file) integrated loudness matches ffmpeg ebur128 within 0.5 LU",
                              tol: 0.5)
            // ffmpeg prints one decimal, so ±0.05 of display rounding plus a
            // little for its histogram gating; 0.15 is the precision guard.
            suite.expectClose(ours, ffmpegLUFS,
                              "ffmpeg: \(file) integrated loudness within 0.15 LU (precision guard)",
                              tol: 0.15)
            suite.expectClose(LuskoLoudness.peakDBFS(wav.samples), ffmpegPeak,
                              "ffmpeg: \(file) sample peak matches ffmpeg within 0.5 dB", tol: 0.5)
        }
    }

    // MARK: T14 — floor, peak, clip runs (M-E15)

    private static func levels(_ suite: TestSuite) {
        // 25 blocks of 100 ms square waves: 12 at 0.001, 1 at 0.01, 12 at 0.1.
        // RMS of a ±a square wave is a, so the median block is 0.01 = -40 dBFS.
        let rate = 48_000.0
        let block = 4_800
        var square: [Float] = []
        for amplitude in [Float](repeating: 0.001, count: 12) + [0.01] + [Float](repeating: 0.1, count: 12) {
            square += (0..<block).map { $0 % 2 == 0 ? amplitude : -amplitude }
        }
        let rms = LuskoLoudness.blockRMS(square[...], sampleRate: rate, blockSeconds: 0.1)
        suite.expect(rms.count == 25, "T14: 2.5 s is 25 blocks of 100 ms: got \(rms.count)")
        suite.expectClose(LuskoLoudness.median(rms) ?? 0, -40.0, "T14: the median block RMS is -40 dBFS",
                          tol: 0.001)
        suite.expectClose(LuskoLoudness.median([1, 2, 3, 4]) ?? 0, 2.5, "T14: an even median averages the middle two")
        // The same buffer placed in the floor window of a 10 s check.
        let check = [Float](repeating: 0, count: 24_000) + square
            + [Float](repeating: 0, count: Int(rate * 10) - 24_000 - square.count)
        let metrics = LuskoMicCheckAnalysis.measure(check, sampleRate: rate, burstPlayed: false)
        suite.expectClose(metrics.noiseFloorDBFS, -40.0, "T14: the check's floor is the 0.5–3.0 s median",
                          tol: 0.001)

        suite.expectClose(LuskoLoudness.peakDBFS([0.1, -0.5, 0.25]), -6.0206,
                          "T14: sample peak of |-0.5| is -6.02 dBFS", tol: 0.001)
        let three: [Float] = [0, 0.9995, 0.9995, 0.9995, 0]
        suite.expect(LuskoLoudness.clipRuns(three) == 1,
                     "T14: a run at 0.9995 is clipping: got \(LuskoLoudness.clipRuns(three)) run(s)")
        let two: [Float] = [0, 0.9995, -0.9995, 0, 1, 1, 0]
        suite.expect(LuskoLoudness.clipRuns(two) == 0,
                     "T14: runs of 2 are peaks, not clipping: got \(LuskoLoudness.clipRuns(two))")
        let long: [Float] = [-1, -1, -1, -1, -1, 0, 1, 1, 1]
        suite.expect(LuskoLoudness.clipRuns(long) == 2,
                     "T14: a long run counts once, and a second run counts again: got "
                        + "\(LuskoLoudness.clipRuns(long))")
        suite.expect(LuskoLoudness.clipRuns([Float](repeating: 0.998, count: 10)) == 0,
                     "T14: 0.998 is below the 0.999 clip threshold")
    }

    // MARK: T15 — verdicts and suggestion on the owner's numbers (M-E16)

    private static func verdictsAndSuggestion(_ suite: TestSuite) {
        let owner = LuskoMicCheckAnalysis.suggestion(speechLUFS: -26, peakDBFS: -6,
                                                     currentScalar: 0.33, transform: nil)
        suite.expectClose(owner.deltaDB, 4.5, "T15: suggestion is 4.5 dB (peak-limited), not 9.0", tol: 1e-9)
        suite.expect(owner.limitedByPeak && owner.kind == .change,
                     "T15: the owner's suggestion is a peak-limited change")
        suite.expectClose(owner.predictedLUFS, -21.5, "T15: predicted -21.5 LUFS", tol: 1e-9)
        suite.expectClose(owner.predictedPeakDBFS, -1.5, "T15: predicted peak -1.5 dBFS", tol: 1e-9)
        suite.expect(owner.text == "Raise input level 4.5 dB (33 % → 55 %). Peaks stop it going higher; "
                        + "Teams' automatic gain will close the remaining ~4 dB. (approximate — run the "
                        + "check again)",
                     "T15: the owner's sentence mentions peaks and Teams' AGC: got \(owner.text)")

        let good = LuskoMicCheckAnalysis.Metrics(noiseFloorDBFS: -70, speechLUFS: -17, peakDBFS: -3,
                                                 clipRuns: 0, snrDB: 53, echoResidualDB: 1,
                                                 echoBelowBurstDB: 50, tailSeconds: 0.05)
        suite.expect(LuskoMicCheckAnalysis.headline(good).text == "On target for Teams",
                     "T15: L -17, peak -3 → On target: got \(LuskoMicCheckAnalysis.headline(good).text)")
        let onTarget = LuskoMicCheckAnalysis.suggestion(speechLUFS: -17, peakDBFS: -3,
                                                        currentScalar: 0.5, transform: nil)
        suite.expect(onTarget.kind == .levelIsRight && onTarget.text == "Level is right",
                     "T15: on target → Level is right: got \(onTarget.text)")

        var clipped = good
        clipped.speechLUFS = -26
        clipped.clipRuns = 1
        suite.expect(LuskoMicCheckAnalysis.headline(clipped).text == "Clipping — lower the level",
                     "T15: clipping outranks loudness: got \(LuskoMicCheckAnalysis.headline(clipped).text)")
        var quiet = good
        quiet.speechLUFS = -26
        suite.expect(LuskoMicCheckAnalysis.headline(quiet).text == "Too quiet",
                     "T15: below -18 LUFS is Too quiet")
        var hot = good
        hot.peakDBFS = -0.5
        suite.expect(LuskoMicCheckAnalysis.headline(hot).text == "Peaks are hot; lower slightly",
                     "T15: a peak above -1 dBFS outranks an on-target loudness")

        // Grade table edges.
        func grade(_ topic: LuskoMicCheckAnalysis.Verdict.Topic,
                   _ m: LuskoMicCheckAnalysis.Metrics) -> LuskoMicCheckAnalysis.Grade? {
            LuskoMicCheckAnalysis.verdicts(m).first { $0.topic == topic }?.grade
        }
        var m = good
        m.noiseFloorDBFS = -55
        suite.expect(grade(.noise, m) == .warn, "T15: a -55 dBFS floor is a warning")
        m.noiseFloorDBFS = -45
        suite.expect(grade(.noise, m) == .bad, "T15: a -45 dBFS floor is bad")
        m.snrDB = 30
        suite.expect(grade(.snr, m) == .warn, "T15: SNR 30 dB is a warning")
        m.echoResidualDB = 5
        suite.expect(grade(.echo, m) == .warn, "T15: echo 5 dB above floor is slight")
        m.tailSeconds = 0.4
        suite.expect(grade(.tail, m) == .bad, "T15: a 400 ms tail is bad")

        let atMax = LuskoMicCheckAnalysis.suggestion(speechLUFS: -26, peakDBFS: -20,
                                                     currentScalar: 1.0, transform: nil)
        suite.expect(atMax.kind == .atMaximum
                        && atMax.text == "Already at maximum; Teams' automatic gain will have to do the rest",
                     "T15: a quiet mic already at full scale says so")
        let lower = LuskoMicCheckAnalysis.suggestion(speechLUFS: -12, peakDBFS: -2,
                                                     currentScalar: 0.8, transform: nil)
        suite.expect(lower.deltaDB < 0 && lower.text.hasPrefix("Lower input level 5.0 dB"),
                     "T15: a loud mic is told to lower by 5 dB: got \(lower.text)")
    }

    // MARK: T16 — the device's dB domain (M-E17)

    private struct TaperTransform: LuskoMicCheckAnalysis.DecibelTransform {
        // dB = -50 + 50·scalar: linear in dB, which is a strongly non-linear
        // amplitude taper.
        func decibels(forScalar scalar: Double) -> Double? { -50 + 50 * scalar }
        func scalar(forDecibels decibels: Double) -> Double? { (decibels + 50) / 50 }
        var decibelRange: ClosedRange<Double>? { -50...0 }
    }

    private static func decibelDomain(_ suite: TestSuite) {
        let tapered = LuskoMicCheckAnalysis.suggestion(speechLUFS: -26, peakDBFS: -6,
                                                       currentScalar: 0.33, transform: TaperTransform())
        // 0.33 → -33.5 dB, +4.5 → -29 dB → scalar 0.42.
        suite.expectClose(tapered.newScalar, 0.42,
                          "T16: the device's own scalar↔dB transforms are used when present", tol: 1e-9)
        suite.expect(!tapered.approximate && !tapered.text.contains("approximate"),
                     "T16: a device transform is not labelled approximate")
        let linear = LuskoMicCheckAnalysis.suggestion(speechLUFS: -26, peakDBFS: -6,
                                                      currentScalar: 0.33, transform: nil)
        // 20·log10(0.33) = -9.6297 dB, +4.5 → -5.1297 dB → 0.55400.
        suite.expectClose(linear.newScalar, 0.55400, "T16: the 20·log10 fallback", tol: 1e-4)
        suite.expect(linear.approximate && linear.text.hasSuffix("(approximate — run the check again)"),
                     "T16: the fallback is labelled approximate")
        // §16.11: at 0.9 a raise would leave the 15–90 % band, so the device's
        // range clamp (to 1.0) is never offered; the guard says check the gain.
        let clamped = LuskoMicCheckAnalysis.suggestion(speechLUFS: -40, peakDBFS: -30,
                                                       currentScalar: 0.9, transform: TaperTransform())
        suite.expect(clamped.kind == .checkGain && clamped.newScalar == 0.9,
                     "T16: a raise from 90 % is check-gain, not 100 %: got \(clamped.kind) \(clamped.newScalar)")
        // In range: 0.5 → -25 dB, +12 (capped from +23) → -13 dB → 0.74.
        let inRange = LuskoMicCheckAnalysis.suggestion(speechLUFS: -40, peakDBFS: -30,
                                                       currentScalar: 0.5, transform: TaperTransform())
        suite.expectClose(inRange.newScalar, 0.74, "T16: the capped step lands in the device's dB domain",
                          tol: 1e-9)
    }

    // MARK: T21 — echo residual and tail (M-E22)

    /// A 10 s check: −80 dBFS RMS noise throughout, a −20 dBFS tone in the
    /// speech window, the 9.0–9.1 s burst, and optionally an echo — the
    /// burst's tone at −30 dB, delayed 80 ms (so 9.08–9.18 s, entirely inside
    /// the first residual window 9.13–9.18), then decaying with a 120 ms
    /// 60-dB decay time.
    static func checkBuffer(echo: Bool) -> [Float] {
        let rate = 48_000.0
        var x = noise(rmsDBFS: -80, count: Int(rate * 10))
        func add(_ signal: [Float], at seconds: Double) {
            let start = Int((seconds * rate).rounded())
            for (i, s) in signal.enumerated() where start + i < x.count { x[start + i] += s }
        }
        add(sine(997, peakDBFS: -20, seconds: 5.5, rate: rate), at: 3.0)
        add(sine(1000, peakDBFS: -20, seconds: 0.1, rate: rate), at: 9.0)
        if echo {
            let level = -50.0  // −30 dB re the −20 dBFS burst
            let copy = sine(1000, peakDBFS: level, seconds: 0.1, rate: rate)
            add(copy, at: 9.08)
            let decayCount = Int(rate * 0.3)
            let amplitude = pow(10.0, level / 20.0)
            let phase0 = 2 * Double.pi * 1000 * 0.1
            let tail: [Float] = (0..<decayCount).map { i in
                let t = Double(i) / rate
                return Float(amplitude * pow(10.0, -3.0 * t / 0.12) * sin(phase0 + 2 * .pi * 1000 * t))
            }
            add(tail, at: 9.18)
        }
        return x
    }

    private static func echoAndTail(_ suite: TestSuite) {
        let withEcho = LuskoMicCheckAnalysis.measure(checkBuffer(echo: true), sampleRate: 48_000,
                                                     burstPlayed: true)
        suite.expectClose(withEcho.noiseFloorDBFS, -80, "T21: the floor is the -80 dBFS noise", tol: 0.5)
        suite.expectClose(withEcho.echoBelowBurstDB ?? 0, 30,
                          "T21: the echo residual sits 30 dB below the burst reference", tol: 2)
        suite.expectClose(withEcho.tailSeconds ?? 0, 0.12, "T21: the tail is about 120 ms", tol: 0.04)
        let verdicts = LuskoMicCheckAnalysis.verdicts(withEcho)
        suite.expect(verdicts.contains { $0.topic == .echo && $0.text == "The other side will hear themselves" },
                     "T21: a residual 27 dB above the floor is bad: got \(withEcho.echoResidualDB ?? -1) dB")
        suite.expectClose(withEcho.speechLUFS ?? 0, -23.0, "T21: the speech window measures the -20 dBFS tone",
                          tol: 0.1)

        let dry = LuskoMicCheckAnalysis.measure(checkBuffer(echo: false), sampleRate: 48_000,
                                                burstPlayed: true)
        suite.expect(LuskoMicCheckAnalysis.verdicts(dry).contains {
            $0.topic == .echo && $0.text == "No echo will reach the call"
        }, "T21: no copy → No echo: got residual \(dry.echoResidualDB ?? -1) dB")
        suite.expect((dry.tailSeconds ?? 1) < 0.15, "T21: no copy → a dry room: got \(dry.tailSeconds ?? -1) s")

        let headphones = LuskoMicCheckAnalysis.measure(checkBuffer(echo: true), sampleRate: 48_000,
                                                       burstPlayed: false)
        suite.expect(headphones.echoResidualDB == nil && headphones.tailSeconds == nil
                        && !LuskoMicCheckAnalysis.verdicts(headphones).contains { $0.topic == .echo },
                     "T21: \"I'm on headphones\" skips echo and tail")
    }

    // MARK: §16.11 — raw level, the step cap, the 15–90 % band, echo grading, mode hint

    private static func rawLevelAndGuard(_ suite: TestSuite) {
        typealias A = LuskoMicCheckAnalysis
        typealias S = LuskoCameraMicStrings.MicCheck

        // Calibration pin: QuickTime measured the owner's raw voice at -26 LUFS
        // at his long-standing 33 %. Whatever the peak, a raw -26 at 0.33 never
        // asks to leave the band, and never lowers by more than 1.5 dB.
        for peak in stride(from: -30.0, through: 0.0, by: 0.5) {
            let s = A.suggestion(speechLUFS: -26, peakDBFS: peak, currentScalar: 0.33, transform: nil)
            suite.expect(s.newScalar >= A.Target.scalarFloor && s.newScalar <= A.Target.scalarCeiling,
                         "§16.11 pin: raw -26 LUFS at 33 % stays in 15–90 % (peak \(peak)): got \(s.newScalar)")
            suite.expect(s.deltaDB >= -1.5,
                         "§16.11 pin: raw -26 LUFS at 33 % never lowers more than 1.5 dB (peak \(peak)): got \(s.deltaDB)")
        }
        let owner = A.suggestion(speechLUFS: -26, peakDBFS: -6, currentScalar: 0.33, transform: nil)
        suite.expect(owner.kind == .change && !owner.guarded && abs(owner.deltaDB - 4.5) < 1e-9,
                     "§16.11 pin: the owner's §4.8 numbers still give +4.5 dB, unguarded: got \(owner.deltaDB)")

        // Raw vs processed: the processed path read the same voice about +14 dB
        // hotter, peaking at 0 dBFS with clips. The combined metrics take the
        // level from raw and noise/SNR/echo from processed.
        let processed = A.Metrics(noiseFloorDBFS: -72, speechLUFS: -12, peakDBFS: 0, clipRuns: 3,
                                  snrDB: 60, echoResidualDB: 1, echoBelowBurstDB: 50, tailSeconds: 0.05)
        let raw = A.Metrics(noiseFloorDBFS: -58, speechLUFS: -26, peakDBFS: -6, clipRuns: 0,
                            snrDB: 32, echoResidualDB: nil, echoBelowBurstDB: nil, tailSeconds: nil)
        let both = A.combine(processed: processed, raw: raw)
        suite.expect(both.speechLUFS == -26 && both.peakDBFS == -6 && both.clipRuns == 0,
                     "§16.11: loudness, peak and clipping come from the raw mic: got \(both)")
        suite.expect(both.noiseFloorDBFS == -72 && both.snrDB == 60 && both.echoResidualDB == 1
                        && both.tailSeconds == 0.05,
                     "§16.11: floor, SNR, echo and tail stay on the processed path: got \(both)")
        let fromBoth = A.suggestion(speechLUFS: both.speechLUFS!, peakDBFS: both.peakDBFS,
                                    currentScalar: 0.33, transform: nil)
        suite.expect(fromBoth.deltaDB > 0,
                     "§16.11: the combined check raises a raw -26 LUFS voice: got \(fromBoth.text)")

        // Step cap: L -40, peak -30 asks for +23 dB; one suggestion moves 12.
        let cap = A.suggestion(speechLUFS: -40, peakDBFS: -30, currentScalar: 0.2, transform: nil)
        suite.expectClose(cap.deltaDB, 12, "§16.11 cap: one suggestion moves at most 12 dB", tol: 1e-9)
        suite.expectClose(cap.measuredDeltaDB, 23, "§16.11 cap: the measured gap is kept", tol: 1e-9)
        suite.expect(cap.kind == .change && cap.guarded && cap.text.hasSuffix(S.guardedNote),
                     "§16.11 cap: a capped move says to check gain and placement: got \(cap.text)")
        let capDown = A.suggestion(speechLUFS: 0, peakDBFS: 10, currentScalar: 0.9, transform: nil)
        suite.expectClose(capDown.deltaDB, -12, "§16.11 cap: a lowering is capped at 12 dB too", tol: 1e-9)

        // Band floor: the processed-path reading that started the bug (L -10,
        // peak 0 at 33 %) would ask for 14.7 %; it stops at 15 %, guarded.
        let floor = A.suggestion(speechLUFS: -10, peakDBFS: 0, currentScalar: 0.33, transform: nil)
        suite.expectClose(floor.newScalar, 0.15, "§16.11 band: never below 15 %", tol: 1e-12)
        suite.expect(floor.kind == .change && floor.guarded && floor.text.hasSuffix(S.guardedNote),
                     "§16.11 band: a trimmed lowering is flagged: got \(floor.text)")
        // Band ceiling: +12 from 60 % would be 100 %; it stops at 90 %.
        let ceiling = A.suggestion(speechLUFS: -30, peakDBFS: -20, currentScalar: 0.6, transform: nil)
        suite.expectClose(ceiling.newScalar, 0.9, "§16.11 band: never above 90 %", tol: 1e-12)
        suite.expectClose(ceiling.deltaDB, 20 * log10(0.9 / 0.6), "§16.11 band: the dB shown is the dB applied",
                          tol: 1e-9)

        // checkGain: no room in the band in the asked direction.
        let atCeiling = A.suggestion(speechLUFS: -30, peakDBFS: -20, currentScalar: 0.9, transform: nil)
        suite.expect(atCeiling.kind == .checkGain && atCeiling.newScalar == 0.9 && atCeiling.deltaDB == 0
                        && atCeiling.text == S.checkGainLouder,
                     "§16.11 checkGain: a raise from 90 % says check the mic gain: got \(atCeiling.kind) \(atCeiling.text)")
        let atFloor = A.suggestion(speechLUFS: -10, peakDBFS: 0, currentScalar: 0.15, transform: nil)
        suite.expect(atFloor.kind == .checkGain && atFloor.text == S.checkGainQuieter,
                     "§16.11 checkGain: a lowering from 15 % says check the mic gain: got \(atFloor.kind) \(atFloor.text)")
        let below = A.suggestion(speechLUFS: -20, peakDBFS: -10, currentScalar: 0.05, transform: nil)
        suite.expect(below.kind == .checkGain,
                     "§16.11 checkGain: the band never pulls 5 % up past a +3 dB request: got \(below.kind) \(below.newScalar)")

        // Echo and tail are graded only when echo cancelling ran.
        let withEcho = A.measure(checkBuffer(echo: true), sampleRate: 48_000, burstPlayed: true)
        let graded = A.verdicts(withEcho, echoCancelled: true).map(\.topic)
        suite.expect(graded.contains(.echo) && graded.contains(.tail),
                     "§16.11: with echo cancelling, echo and tail are graded: got \(graded)")
        let ungraded = A.verdicts(withEcho, echoCancelled: false).map(\.topic)
        suite.expect(!ungraded.contains(.echo) && !ungraded.contains(.tail) && ungraded.contains(.loudness),
                     "§16.11: without echo cancelling, echo and tail are not graded: got \(ungraded)")
        let echoey = A.Metrics(noiseFloorDBFS: -70, speechLUFS: -17, peakDBFS: -3, clipRuns: 0, snrDB: 53,
                               echoResidualDB: 20, echoBelowBurstDB: 20, tailSeconds: 0.05)
        suite.expect(A.headline(echoey, echoCancelled: true).topic == .echo,
                     "§16.11: with echo cancelling, a bad echo leads an on-target result")
        suite.expect(A.headline(echoey, echoCancelled: false).topic == .loudness,
                     "§16.11: an ungraded echo cannot lead the result: got \(A.headline(echoey, echoCancelled: false))")

        // Mode hint.
        suite.expect(A.modeHint(voiceIsolation: true) == nil, "§16.11: no hint under Voice Isolation")
        suite.expect(A.modeHint(voiceIsolation: false)
                        == "Choose Voice Isolation for Lusko in Control Center → Mic Mode, so the check hears what your calls hear.",
                     "§16.11: the hint names Control Center → Mic Mode")
    }
}
