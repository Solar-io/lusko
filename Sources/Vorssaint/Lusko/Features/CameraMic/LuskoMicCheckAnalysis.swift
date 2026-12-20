// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. What the 10-second mic check measures, what it concludes, and what
// level it recommends (docs/lusko/WPE-CAMERA-MIC.md §4.8). Pure.
//
// Timeline (48 kHz mono float, 10.0 s):
//
//   0.0–0.5  discarded (engine warm-up)
//   0.5–3.0  "Stay quiet"   → noise floor: median of 100 ms RMS blocks
//   3.0–8.5  "Read aloud"   → BS.1770-4 integrated loudness, sample peak, clip runs
//   8.5–9.0  "Stay quiet"
//   9.0–9.1  1 kHz burst at −20 dBFS through the voice-processing output
//   9.1–10.0                → echo residual (max 50 ms RMS in windows starting
//                             9.13…9.55, minus the floor) and tail
//
// TARGETS are the owner's 2026-10-10 decision (§1.1): speech −16 to −18 LUFS
// after Voice Isolation, peaks below −1 dBFS, no clipping.
//
// THE LEVEL SUGGESTION is applied in the DEVICE's own dB domain when the device
// publishes scalar↔dB transforms, because input-volume tapers are not linear
// (T16, M-E17). Without them it falls back to 20·log10(scalar) and says the
// result is approximate.
//
// §16.11: the level (loudness, peak, clipping, suggestion) is measured on the
// RAW mic, not after voice processing (`combine`); one suggestion moves at most
// 12 dB and stays inside 15–90 % of the scalar; echo and tail are graded only
// when echo cancelling was on.

import Foundation

enum LuskoMicCheckAnalysis {
    // MARK: Timeline (seconds)

    enum Timeline {
        static let duration = 10.0
        static let floorWindow = 0.5..<3.0
        static let speechWindow = 3.0..<8.5
        static let burstStart = 9.0
        static let burstEnd = 9.1
        /// Residual windows START here: 30 ms after the burst ends, so voice
        /// processing's own latency is not counted as echo. Starting at the
        /// burst (9.0) would measure the burst itself (M-E22).
        static let residualStart = 9.13
        static let residualEnd = 9.6
        static let residualWindow = 0.05
        static let tailHop = 0.005
        static let tailCap = 0.9
    }

    /// The tone burst as played: 1 kHz at −20 dBFS peak, so −23.01 dBFS RMS.
    static let burstReferenceRMSDBFS = -20.0 - 10.0 * log10(2.0)

    // MARK: Targets (owner, 2026-10-10)

    enum Target {
        static let loudnessLow = -18.0
        static let loudnessHigh = -16.0
        /// The aim inside the band, used for the suggestion.
        static let loudnessAim = -17.0
        static let peakCeiling = -1.0
        static let peakMargin = 0.5
        static let floorGood = -60.0
        static let floorWarn = -50.0
        static let snrGood = 35.0
        static let snrWarn = 25.0
        static let echoGood = 3.0
        static let echoWarn = 10.0
        static let tailGood = 0.150
        static let tailWarn = 0.300
        /// Below this |Δ| the level is left alone.
        static let suggestionDeadband = 0.5
        /// Sanity guard (§16.11): one suggestion never moves the level more
        /// than this many dB (~4× in amplitude). A bigger measured gap means
        /// the reading itself is suspect (the VP path once added +12…16 dB),
        /// so the UI says "check the mic gain" instead of trusting it.
        static let maxStepDB = 12.0
        /// Sanity guard (§16.11): a suggestion never goes below 15 % or above
        /// 90 % of the input scalar. Outside that band, hardware gain or mic
        /// placement is the fix, not the slider.
        static let scalarFloor = 0.15
        static let scalarCeiling = 0.90
    }

    // MARK: Metrics

    struct Metrics: Equatable {
        var noiseFloorDBFS: Double
        /// Nil when the speech window held nothing above the gates.
        var speechLUFS: Double?
        var peakDBFS: Double
        var clipRuns: Int
        /// Speech loudness minus noise floor, in dB (LU and dB share a scale).
        var snrDB: Double?
        /// Nil when the burst was skipped ("I'm on headphones").
        var echoResidualDB: Double?
        /// How far the loudest residual window sits below the burst as played.
        var echoBelowBurstDB: Double?
        var tailSeconds: Double?
    }

    static func measure(_ samples: [Float], sampleRate: Double, burstPlayed: Bool) -> Metrics {
        func slice(_ range: Range<Double>) -> ArraySlice<Float> {
            let lower = min(samples.count, max(0, Int((range.lowerBound * sampleRate).rounded())))
            let upper = min(samples.count, max(lower, Int((range.upperBound * sampleRate).rounded())))
            return samples[lower..<upper]
        }
        let floorBlocks = LuskoLoudness.blockRMS(slice(Timeline.floorWindow), sampleRate: sampleRate,
                                                 blockSeconds: 0.1)
        let floor = LuskoLoudness.median(floorBlocks) ?? LuskoLoudness.floorDB
        let speech = slice(Timeline.speechWindow)
        let lufs = LuskoLoudness.integratedLUFS(Array(speech), sampleRate: sampleRate)
        var metrics = Metrics(noiseFloorDBFS: floor,
                              speechLUFS: lufs,
                              peakDBFS: LuskoLoudness.peakDBFS(speech),
                              clipRuns: LuskoLoudness.clipRuns(speech),
                              snrDB: lufs.map { $0 - floor })
        guard burstPlayed else { return metrics }

        func windowRMS(at start: Double) -> Double {
            LuskoLoudness.rmsDBFS(slice(start..<(start + Timeline.residualWindow)))
        }
        var loudest = LuskoLoudness.floorDB
        var start = Timeline.residualStart
        while start + Timeline.residualWindow <= Timeline.residualEnd + 1e-9 {
            loudest = max(loudest, windowRMS(at: start))
            start += Timeline.tailHop
        }
        metrics.echoResidualDB = max(0, loudest - floor)
        metrics.echoBelowBurstDB = burstReferenceRMSDBFS - loudest

        // Tail: from the burst's end until a 50 ms window is within 3 dB of the
        // floor, capped.
        var tail = Timeline.tailCap
        var t = Timeline.burstEnd
        while t <= Timeline.burstEnd + Timeline.tailCap + 1e-9 {
            if windowRMS(at: t) <= floor + 3.0 {
                tail = t - Timeline.burstEnd
                break
            }
            t += Timeline.tailHop
        }
        metrics.tailSeconds = tail
        return metrics
    }

    // MARK: Raw level + processed rest (§16.11)

    /// The check records two streams of the same mic at once: the voice-
    /// processing path (what a call app with Voice Isolation hears) and the
    /// raw device signal. Apple's voice processing adds about +12…16 dB of its
    /// own gain, so a level read after it told the owner to drop a good 33 %
    /// setting to 9 %. The LEVEL — speech loudness, peak, clipping, and so the
    /// suggestion — therefore comes from the raw signal; the noise floor, SNR,
    /// echo and tail stay on the processed one. SNR is the processed loudness
    /// over the processed floor, so it never mixes the two paths.
    static func combine(processed: Metrics, raw: Metrics) -> Metrics {
        var out = processed
        out.speechLUFS = raw.speechLUFS
        out.peakDBFS = raw.peakDBFS
        out.clipRuns = raw.clipRuns
        return out
    }

    /// The one-line hint shown when the check did not run under Voice
    /// Isolation: the owner's calls always use it, so a check without it does
    /// not hear what the call hears. Nil when it did.
    static func modeHint(voiceIsolation: Bool) -> String? {
        voiceIsolation ? nil : LuskoCameraMicStrings.MicCheck.voiceIsolationHint
    }

    // MARK: Verdicts

    enum Grade: Int, Comparable, Equatable {
        case good, warn, bad
        static func < (lhs: Grade, rhs: Grade) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct Verdict: Equatable {
        enum Topic: String, Equatable { case loudness, peak, noise, snr, echo, tail }
        let topic: Topic
        let grade: Grade
        let text: String
    }

    /// `echoCancelled` false means the capture had no echo canceller (the
    /// check's raw path, §16.11): the burst then measures plain speaker→mic
    /// pickup, which the echo and tail grades were never calibrated for, so
    /// those two verdicts are left out and the UI shows the numbers ungraded.
    static func verdicts(_ m: Metrics, echoCancelled: Bool = true) -> [Verdict] {
        typealias S = LuskoCameraMicStrings.MicCheck
        var out: [Verdict] = []
        if let lufs = m.speechLUFS {
            if lufs < Target.loudnessLow {
                out.append(Verdict(topic: .loudness, grade: .warn, text: S.tooQuiet))
            } else if lufs > Target.loudnessHigh {
                out.append(Verdict(topic: .loudness, grade: .warn, text: S.loud))
            } else {
                out.append(Verdict(topic: .loudness, grade: .good, text: S.onTarget))
            }
        } else {
            out.append(Verdict(topic: .loudness, grade: .bad, text: S.noSpeech))
        }
        if m.clipRuns > 0 {
            out.append(Verdict(topic: .peak, grade: .bad, text: S.clipping))
        } else if m.peakDBFS > Target.peakCeiling {
            out.append(Verdict(topic: .peak, grade: .warn, text: S.peaksHot))
        } else {
            out.append(Verdict(topic: .peak, grade: .good, text: S.peaksOK))
        }
        out.append(m.noiseFloorDBFS <= Target.floorGood
                   ? Verdict(topic: .noise, grade: .good, text: S.quietRoom)
                   : m.noiseFloorDBFS <= Target.floorWarn
                   ? Verdict(topic: .noise, grade: .warn, text: S.someNoise)
                   : Verdict(topic: .noise, grade: .bad, text: S.noisy))
        if let snr = m.snrDB {
            out.append(snr >= Target.snrGood ? Verdict(topic: .snr, grade: .good, text: S.snrGood)
                       : snr >= Target.snrWarn ? Verdict(topic: .snr, grade: .warn, text: S.snrWarn)
                       : Verdict(topic: .snr, grade: .bad, text: S.snrBad))
        }
        guard echoCancelled else { return out }
        if let echo = m.echoResidualDB {
            out.append(echo < Target.echoGood ? Verdict(topic: .echo, grade: .good, text: S.noEcho)
                       : echo <= Target.echoWarn ? Verdict(topic: .echo, grade: .warn, text: S.slightEcho)
                       : Verdict(topic: .echo, grade: .bad, text: S.badEcho))
        }
        if let tail = m.tailSeconds {
            out.append(tail < Target.tailGood ? Verdict(topic: .tail, grade: .good, text: S.tailGood)
                       : tail <= Target.tailWarn ? Verdict(topic: .tail, grade: .warn, text: S.tailWarn)
                       : Verdict(topic: .tail, grade: .bad, text: S.tailBad))
        }
        return out
    }

    /// The single line the check leads with. Clipping outranks everything,
    /// hot peaks outrank loudness, and loudness outranks the rest (T15).
    static func headline(_ m: Metrics, echoCancelled: Bool = true) -> Verdict {
        let all = verdicts(m, echoCancelled: echoCancelled)
        if let peak = all.first(where: { $0.topic == .peak }), peak.grade != .good { return peak }
        let loudness = all.first { $0.topic == .loudness } ?? all[0]
        if loudness.grade != .good { return loudness }
        let worst = all.map(\.grade).max() ?? .good
        return worst == .good ? loudness : (all.first { $0.grade == worst } ?? loudness)
    }

    // MARK: What the result was measured with (owner decision Q4)

    /// The label a result carries. Voice Isolation is a per-app mode, and
    /// whether it acts on our capture path at all is spike S2's question: a
    /// result is labelled "with" only when the mode was active AND S2 proved it
    /// applies. `viApplies` nil means S2 has not run.
    static func processingLabel(voiceIsolationActive: Bool, viApplies: Bool?) -> String {
        typealias S = LuskoCameraMicStrings.CheckRun
        guard voiceIsolationActive, viApplies != false else { return S.withoutVI }
        return viApplies == true ? S.withVI : S.viUnverified
    }

    // MARK: Level suggestion

    /// The device's own scalar↔dB mapping (`kAudioDevicePropertyVolumeScalarToDecibels`,
    /// `…DecibelsToScalar`, `…VolumeRangeDecibels`). The live adapter wraps
    /// CoreAudio; tests use a fake taper.
    protocol DecibelTransform {
        func decibels(forScalar scalar: Double) -> Double?
        func scalar(forDecibels decibels: Double) -> Double?
        var decibelRange: ClosedRange<Double>? { get }
    }

    struct Suggestion: Equatable {
        enum Kind: Equatable {
            case levelIsRight
            case change
            case atMaximum
            /// The guard's band (15–90 %) leaves no room to move in the asked
            /// direction: hardware gain or placement is the fix. No Apply.
            case checkGain
        }
        let kind: Kind
        /// The gain the suggestion actually applies, dB, after the ±12 dB cap
        /// and the 15–90 % band. Positive raises. 0 unless `kind == .change`.
        let deltaDB: Double
        /// The gain the measurement asked for before the guard, dB.
        let measuredDeltaDB: Double
        let currentScalar: Double
        let newScalar: Double
        /// True when the device gave no dB transform and 20·log10 was used.
        let approximate: Bool
        /// True when the peak ceiling, not the loudness aim, set the request.
        let limitedByPeak: Bool
        /// True when the guard (step cap or 15–90 % band) trimmed the request:
        /// the reading is very hot or very quiet and the UI says to check the
        /// mic's gain rather than trust one big move.
        let guarded: Bool
        /// Predicted speech loudness and peak after the change.
        let predictedLUFS: Double
        let predictedPeakDBFS: Double
        let text: String
    }

    /// Δ = min(aim − L, (ceiling − margin) − peak) (§4.8; owner's numbers:
    /// L −26, peak −6 → +4.5 dB), capped at ±`maxStepDB`, applied in the
    /// device's dB domain, and kept inside `scalarFloor…scalarCeiling`
    /// (§16.11). Pure: it never writes; Apply is a separate click.
    static func suggestion(speechLUFS lufs: Double, peakDBFS peak: Double,
                           currentScalar: Double,
                           transform: DecibelTransform?) -> Suggestion {
        let toAim = Target.loudnessAim - lufs
        let toPeak = (Target.peakCeiling - Target.peakMargin) - peak
        let measured = min(toAim, toPeak)
        let limitedByPeak = toPeak < toAim
        let step = min(max(measured, -Target.maxStepDB), Target.maxStepDB)
        var guarded = step != measured

        var approximate = false
        var newScalar = currentScalar
        var applied = 0.0
        let kind: Suggestion.Kind
        if abs(step) < Target.suggestionDeadband {
            kind = .levelIsRight
        } else if step > 0, currentScalar >= 0.999 {
            kind = .atMaximum
        } else {
            // The scalar the step asks for, in the device's dB domain when it
            // publishes one.
            var target: Double
            var dbOf: (Double) -> Double?
            if let transform, let now = transform.decibels(forScalar: currentScalar),
               let range = transform.decibelRange {
                let wanted = min(max(now + step, range.lowerBound), range.upperBound)
                target = transform.scalar(forDecibels: wanted) ?? currentScalar
                dbOf = { transform.decibels(forScalar: $0) }
            } else {
                approximate = true
                target = pow(10.0, (LuskoLoudness.decibels(max(currentScalar, 1e-6)) + step) / 20.0)
                dbOf = { LuskoLoudness.decibels(max($0, 1e-6)) }
            }
            // Exact unless a clamp below moved it: the device's dB range above,
            // 0…1, or the 15–90 % band.
            let wantedScalar = target
            target = min(max(target, 0), 1)
            let bounded = min(max(target, Target.scalarFloor), Target.scalarCeiling)
            if bounded != target { guarded = true }
            // The band may only SHORTEN a move, never extend it: a level the
            // owner set below 15 % is not pulled up past what was measured.
            let movesRightWay = step > 0 ? bounded > currentScalar : bounded < currentScalar
            let overshoots = step > 0 ? bounded > target : bounded < target
            if movesRightWay, !overshoots {
                kind = .change
                newScalar = bounded
                if bounded == wantedScalar {
                    applied = step
                } else if let from = dbOf(currentScalar), let to = dbOf(bounded) {
                    applied = to - from
                } else {
                    applied = step
                }
            } else {
                kind = .checkGain
                guarded = true
            }
        }
        let predictedLUFS = lufs + applied
        let predictedPeak = peak + applied
        let text = LuskoCameraMicStrings.MicCheck.suggestion(
            kind: kind, deltaDB: kind == .change ? applied : measured,
            current: currentScalar, new: newScalar,
            limitedByPeak: limitedByPeak, approximate: approximate, guarded: guarded,
            remainingDB: Target.loudnessLow - predictedLUFS)
        return Suggestion(kind: kind, deltaDB: applied, measuredDeltaDB: measured,
                          currentScalar: currentScalar, newScalar: newScalar,
                          approximate: approximate, limitedByPeak: limitedByPeak, guarded: guarded,
                          predictedLUFS: predictedLUFS, predictedPeakDBFS: predictedPeak, text: text)
    }
}
