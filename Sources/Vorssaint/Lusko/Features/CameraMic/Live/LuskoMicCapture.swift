// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-E. The level meter, the 10-second mic check and mic modes
// (docs/lusko/WPE-CAMERA-MIC.md §4.8).
//
// APP-ONLY. One `AVAudioEngine` with voice processing on the input node, so
// Lusko's own mic mode (Voice Isolation, chosen once in Control Center) applies
// — whether it ACTUALLY reaches this path is spike S2's question, and every
// result carries `LuskoMicCheckAnalysis.processingLabel` saying what it was
// measured with (owner decision Q4). AGC is off (Teams supplies it) and
// other-audio ducking is set to its minimum. During a check a second,
// input-only engine without voice processing records the raw mic, and the
// level and its suggestion come from that (§16.11).
//
//   * Meter: 50 ms RMS/peak blocks published at ~20 Hz. Runs only while a
//     surface is visible AND the user turned on "Show level"; stops itself
//     after 60 s. macOS shows the orange mic indicator while it runs.
//   * Check: the §4.8 timeline, prompts on screen, a 1 kHz −20 dBFS burst
//     through the voice-processing output at 9.0 s (skipped on headphones),
//     analysed by the pure `LuskoMicCheckAnalysis`, written to
//     `<temp>/mic-check.wav` (replaced by the next check, removed at quit) so
//     `ffmpeg -af ebur128` can re-measure it (live phase L9).
//   * Mic modes: `AVCaptureDevice.preferredMicrophoneMode` always;
//     `activeMicrophoneMode` while capture runs. The Mic Modes… button opens
//     the system picker, which macOS offers only to an app that is capturing.
//
// Nothing here runs unless `mixer.cameraMic.captureEnabled` is on (Q6) and the
// microphone permission is granted. No audio leaves the Mac.

import AVFoundation
import Foundation

@MainActor
final class LuskoMicCapture: ObservableObject {
    static let shared = LuskoMicCapture()
    static let meterLimit: TimeInterval = 60
    static let blockSeconds = 0.05

    enum Phase: Equatable {
        case warmup, quiet, read, quietAgain, burst, analysing
        var prompt: String {
            typealias S = LuskoCameraMicStrings.CheckRun
            switch self {
            case .warmup: return S.warmup
            case .quiet: return S.quiet
            case .read: return S.read
            case .quietAgain: return S.quietAgain
            case .burst: return S.burst
            case .analysing: return S.analysing
            }
        }
    }

    enum Activity: Equatable {
        case idle
        case meter
        case check(Phase)
    }

    struct CheckResult {
        let metrics: LuskoMicCheckAnalysis.Metrics
        let verdicts: [LuskoMicCheckAnalysis.Verdict]
        let headline: LuskoMicCheckAnalysis.Verdict
        let suggestion: LuskoMicCheckAnalysis.Suggestion?
        let label: String
        /// `activeMicrophoneMode` while the check ran (§16.11).
        let micMode: String
        /// Not Voice Isolation: the result shows how to choose it for Lusko.
        let modeHint: String?
        /// False when the level suggestion was withheld because the raw mic
        /// could not be read (the level is never taken from the VP path).
        let levelFromRaw: Bool
        /// Echo and tail are graded only when the capture cancelled echo.
        let echoCancelled: Bool
        let deviceUID: String
        let wavPath: String?
        let sampleRate: Double
        let measuredAt: Date
    }

    @Published private(set) var activity: Activity = .idle
    @Published private(set) var rmsDBFS: Double = -120
    @Published private(set) var peakDBFS: Double = -120
    @Published private(set) var modeName: String = LuskoMicCapture.modeName(AVCaptureDevice.preferredMicrophoneMode)
    @Published private(set) var modeIsActive = false
    @Published private(set) var lastResult: CheckResult?
    @Published private(set) var errorText: String?

    var isCapturing: Bool { activity != .idle }

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var stopper: DispatchWorkItem?
    private var timeline: [DispatchWorkItem] = []
    private let recorder = Recorder()
    /// §16.11: a second, input-only engine WITHOUT voice processing records the
    /// raw mic alongside the VP engine during a check. The level is read from
    /// it, because voice processing adds its own gain.
    private var rawEngine: AVAudioEngine?
    private let rawRecorder = Recorder()
    private var rawSampleRate: Double = 48_000
    private var sampleRate: Double = 48_000
    /// Whether the running engine has voice processing (false after fallback).
    private var voiceProcessing = true
    private var checkContext: (uid: String, headphones: Bool, hal: LuskoMicHALPort)?

    static var wavURL: URL { FileManager.default.temporaryDirectory.appendingPathComponent("mic-check.wav") }

    private init() {}

    // MARK: Gate

    static var captureEnabled: Bool { UserDefaults.standard.bool(forKey: LuskoCameraMicKeys.captureEnabled) }

    /// Calls `start` once the mic permission is granted; reports otherwise.
    private func withPermission(_ start: @escaping () -> Void) {
        guard Self.captureEnabled else {
            errorText = LuskoCameraMicStrings.captureOffHint
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            start()
        case .notDetermined:
            Permissions.shared.requestMicrophone { [weak self] granted in
                guard let self else { return }
                // The prompt may have been up while capture was switched off.
                switch LuskoCaptureGate.afterPrompt(granted: granted, captureEnabled: Self.captureEnabled) {
                case .start: start()
                case .captureOff: self.errorText = LuskoCameraMicStrings.captureOffHint
                case .denied: self.errorText = LuskoCameraMicStrings.Mic.permissionDenied
                }
            }
        default:
            errorText = LuskoCameraMicStrings.Mic.permissionDenied
        }
    }

    // MARK: Meter

    func startMeter() {
        guard activity == .idle else { return }
        errorText = nil
        withPermission { [weak self] in
            guard let self, self.activity == .idle, self.startEngine(burst: false) else { return }
            self.activity = .meter
            let stopper = DispatchWorkItem { [weak self] in self?.stopMeter() }
            self.stopper = stopper
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.meterLimit, execute: stopper)
        }
    }

    func stopMeter() {
        guard activity == .meter else { return }
        stopAll()
    }

    // MARK: Check

    /// Runs the 10 s check on `uid`, which must be the current default input
    /// (voice processing follows the system default).
    func runCheck(uid: String, headphones: Bool, hal: LuskoMicHALPort) {
        guard activity == .idle || activity == .meter else { return }
        errorText = nil
        guard hal.defaultInputUID() == uid else {
            errorText = LuskoCameraMicStrings.CheckRun.notPinned
            return
        }
        if activity == .meter { stopAll() }
        withPermission { [weak self] in
            guard let self, self.activity == .idle, self.startEngine(burst: !headphones) else { return }
            self.checkContext = (uid, headphones, hal)
            // With VP on, also record the raw mic for the level (§16.11). A
            // fallback run without VP is already raw.
            if self.voiceProcessing { self.startRawEngine() }
            self.recorder.begin(limit: Int(LuskoMicCheckAnalysis.Timeline.duration * self.sampleRate))
            if self.rawEngine != nil {
                self.rawRecorder.begin(limit: Int(LuskoMicCheckAnalysis.Timeline.duration * self.rawSampleRate))
            }
            self.activity = .check(.warmup)
            let steps: [(TimeInterval, () -> Void)] = [
                (0.5, { [weak self] in self?.activity = .check(.quiet) }),
                (3.0, { [weak self] in self?.activity = .check(.read) }),
                (8.5, { [weak self] in self?.activity = .check(.quietAgain) }),
                (LuskoMicCheckAnalysis.Timeline.burstStart, { [weak self] in
                    guard let self, !headphones else { return }
                    self.activity = .check(.burst)
                    self.playBurst()
                }),
                (LuskoMicCheckAnalysis.Timeline.duration + 0.15, { [weak self] in self?.finishCheck() }),
            ]
            self.timeline = steps.map { delay, work in
                let item = DispatchWorkItem(block: work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                return item
            }
        }
    }

    private func finishCheck() {
        guard case .check = activity, let context = checkContext else { return }
        activity = .check(.analysing)
        let samples = recorder.finish()
        let rawSamples = rawEngine != nil ? rawRecorder.finish() : nil
        let rate = sampleRate
        let rawRate = rawSampleRate
        let burst = !context.headphones
        let echoCancelled = voiceProcessing
        let mode = AVCaptureDevice.activeMicrophoneMode
        // Mic modes act only on the voice-processing path; a fallback run
        // (no VP) is "measured without Voice Isolation" (Q4).
        let viActive = voiceProcessing && mode == .voiceIsolation
        stopEngine()
        let viApplies = UserDefaults.standard.object(forKey: LuskoCameraMicKeys.voiceIsolationApplies) as? Bool
        let processed = LuskoMicCheckAnalysis.measure(samples, sampleRate: rate, burstPlayed: burst)
        // §16.11: the level comes from the raw mic. Without VP the main
        // recording is raw already; with VP it is the second engine's, and if
        // that one could not run there is no suggestion rather than a wrong one.
        let raw: LuskoMicCheckAnalysis.Metrics? = !voiceProcessing ? processed
            : rawSamples.flatMap { $0.isEmpty ? nil
                : LuskoMicCheckAnalysis.measure($0, sampleRate: rawRate, burstPlayed: false) }
        let metrics = raw.map { LuskoMicCheckAnalysis.combine(processed: processed, raw: $0) } ?? processed
        let suggestion = raw.flatMap { raw in
            raw.speechLUFS.flatMap { lufs in
                context.hal.inputVolume(uid: context.uid).map { scalar in
                    LuskoMicCheckAnalysis.suggestion(speechLUFS: lufs, peakDBFS: raw.peakDBFS,
                                                     currentScalar: scalar,
                                                     transform: context.hal.decibelTransform(uid: context.uid))
                }
            }
        }
        let wav = Self.writeWAV(samples, sampleRate: rate)
        lastResult = CheckResult(metrics: metrics,
                                 verdicts: LuskoMicCheckAnalysis.verdicts(metrics, echoCancelled: echoCancelled),
                                 headline: LuskoMicCheckAnalysis.headline(metrics, echoCancelled: echoCancelled),
                                 suggestion: suggestion,
                                 label: LuskoMicCheckAnalysis.processingLabel(voiceIsolationActive: viActive,
                                                                              viApplies: viApplies),
                                 micMode: Self.modeName(mode),
                                 modeHint: LuskoMicCheckAnalysis.modeHint(voiceIsolation: mode == .voiceIsolation),
                                 levelFromRaw: raw != nil, echoCancelled: echoCancelled,
                                 deviceUID: context.uid, wavPath: wav, sampleRate: rate, measuredAt: Date())
        let posix = Locale(identifier: "en_US_POSIX")
        LuskoCameraMicLive.log("mic-check done lufs=\(metrics.speechLUFS.map { String(format: "%.2f", locale: posix, $0) } ?? "none") "
            + "peak=\(String(format: "%.2f", locale: posix, metrics.peakDBFS)) floor=\(String(format: "%.2f", locale: posix, metrics.noiseFloorDBFS)) "
            + "vpLufs=\(processed.speechLUFS.map { String(format: "%.2f", locale: posix, $0) } ?? "none") "
            + "level=\(raw == nil ? "none" : (voiceProcessing ? "raw-engine" : "main-engine")) "
            + "mode=\(Self.modeName(mode)) vi=\(viActive) wav=\(wav ?? "none")")
        checkContext = nil
        activity = .idle
    }

    // MARK: Engine

    /// Starts the engine with voice processing, and without it if the voice
    /// processing unit refuses this input/output pair (§16.10). A fallback run
    /// is labelled "measured without Voice Isolation" by `finishCheck`.
    private func startEngine(burst: Bool) -> Bool {
        var lastError: Error?
        for vp in [true, false] {
            do {
                let (engine, player, rate) = try Self.makeEngine(voiceProcessing: vp, recorder: recorder) {
                    [weak self] rms, peak in
                    DispatchQueue.main.async { self?.publish(rms: rms, peak: peak) }
                }
                LuskoCameraMicLive.log("cameraMic mic-engine vp=\(vp) result=ok rate=\(Int(rate))")
                sampleRate = rate
                voiceProcessing = vp
                if burst { player.play() }
                self.engine = engine
                self.player = player
                return true
            } catch {
                LuskoCameraMicLive.log("cameraMic mic-engine vp=\(vp) result=err error=\(error.localizedDescription)")
                lastError = error
            }
        }
        errorText = "Could not start the microphone: \(lastError?.localizedDescription ?? "unknown error")"
        return false
    }

    /// Starts the raw, input-only engine for a check (§16.11). Failure is
    /// logged and leaves `rawEngine` nil; the check still runs.
    private func startRawEngine() {
        do {
            let (engine, rate) = try Self.makeRawEngine(recorder: rawRecorder)
            rawEngine = engine
            rawSampleRate = rate
            LuskoCameraMicLive.log("cameraMic mic-engine raw result=ok rate=\(Int(rate))")
        } catch {
            rawEngine = nil
            LuskoCameraMicLive.log("cameraMic mic-engine raw result=err error=\(error.localizedDescription)")
        }
    }

    /// An input-only engine with no voice processing and no output node in
    /// use: the device's own signal, which is what the system input volume
    /// scales. It follows the system default input, as the VP engine does.
    private static func makeRawEngine(recorder: Recorder) throws -> (AVAudioEngine, Double) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw EngineError(errorDescription: "The input has no usable format.")
        }
        let frames = AVAudioFrameCount(max(256, Int(format.sampleRate * blockSeconds)))
        input.installTap(onBus: 0, bufferSize: frames, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            recorder.append(Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
        return (engine, format.sampleRate)
    }

    private struct EngineError: LocalizedError {
        let errorDescription: String?
    }

    /// Builds and starts one engine. With voice processing on, the VP unit
    /// requires its client-side input and output formats to agree. Left
    /// implicit, `mainMixerNode → outputNode` defaults to 44.1 kHz while the VP
    /// input runs at the device rate (48 kHz on some Macs). The unit then refuses
    /// to initialise with -10875 (kAudioUnitErr_FormatNotSupported), logging
    /// "client-side input and output formats do not match". So the output path
    /// is connected explicitly at the VP input's rate.
    private static func makeEngine(voiceProcessing: Bool, recorder: Recorder,
                                   publish: @escaping @Sendable (Double, Double) -> Void)
        throws -> (AVAudioEngine, AVAudioPlayerNode, Double) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let output = engine.outputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
            input.isVoiceProcessingAGCEnabled = false
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw EngineError(errorDescription: "The input has no usable format.")
        }
        let hardwareOut = output.outputFormat(forBus: 0)
        // VP: the output client rate must equal the input client rate. Without
        // VP the two devices are independent, so the output keeps its own rate.
        let outRate = voiceProcessing ? format.sampleRate
            : (hardwareOut.sampleRate > 0 ? hardwareOut.sampleRate : format.sampleRate)
        let outChannels = hardwareOut.channelCount > 0 ? hardwareOut.channelCount : 2
        guard let luskoOut = AVAudioFormat(standardFormatWithSampleRate: outRate, channels: outChannels),
              let mono = AVAudioFormat(standardFormatWithSampleRate: outRate, channels: 1) else {
            throw EngineError(errorDescription: "The output has no usable format.")
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: mono)
        engine.connect(engine.mainMixerNode, to: output, format: luskoOut)
        let frames = AVAudioFrameCount(max(256, Int(format.sampleRate * blockSeconds)))
        // Channel 0 is the (processed) mic; with VP the extra channels are the
        // unit's reference channels.
        input.installTap(onBus: 0, bufferSize: frames, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            let block = Array(UnsafeBufferPointer(start: channel, count: count))
            recorder.append(block)
            publish(LuskoLoudness.rmsDBFS(block), LuskoLoudness.peakDBFS(block[...]))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
        return (engine, player, format.sampleRate)
    }

    private func playBurst() {
        guard let player, let format = player.outputFormat(forBus: 0) as AVAudioFormat?,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(format.sampleRate * 0.1)) else { return }
        let count = Int(buffer.frameCapacity)
        buffer.frameLength = AVAudioFrameCount(count)
        let amplitude = pow(10.0, -20.0 / 20.0)
        let fade = Int(format.sampleRate * 0.002)
        for i in 0..<count {
            let ramp = min(1.0, Double(min(i, count - 1 - i)) / Double(max(1, fade)))
            buffer.floatChannelData?[0][i] = Float(amplitude * ramp * sin(2 * .pi * 1000 * Double(i) / format.sampleRate))
        }
        player.scheduleBuffer(buffer, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }

    private func publish(rms: Double, peak: Double) {
        guard isCapturing else { return }
        rmsDBFS = rms
        peakDBFS = peak
        let active = AVCaptureDevice.activeMicrophoneMode
        modeIsActive = true
        modeName = Self.modeName(active)
    }

    private func stopEngine() {
        rawEngine?.inputNode.removeTap(onBus: 0)
        rawEngine?.stop()
        rawEngine = nil
        _ = rawRecorder.finish()
        engine?.inputNode.removeTap(onBus: 0)
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        modeIsActive = false
        modeName = Self.modeName(AVCaptureDevice.preferredMicrophoneMode)
    }

    /// Stops the meter or an unfinished check. Leaves `lastResult` alone.
    func stopAll() {
        stopper?.cancel()
        stopper = nil
        timeline.forEach { $0.cancel() }
        timeline.removeAll()
        _ = recorder.finish()
        checkContext = nil
        stopEngine()
        activity = .idle
        rmsDBFS = -120
        peakDBFS = -120
    }

    func showMicModes() {
        AVCaptureDevice.showSystemUserInterface(.microphoneModes)
    }

    /// The check result's Mic Modes… button (§16.11). Control Center offers
    /// modes only to an app that is capturing, so it starts the meter first
    /// when nothing runs.
    func openMicModes() {
        if !isCapturing { startMeter() }
        if isCapturing { showMicModes() }
    }

    func refreshMode() {
        if !isCapturing { modeName = Self.modeName(AVCaptureDevice.preferredMicrophoneMode) }
    }

    static func modeName(_ mode: AVCaptureDevice.MicrophoneMode) -> String {
        switch mode {
        case .standard: return "Standard"
        case .wideSpectrum: return "Wide Spectrum"
        case .voiceIsolation: return "Voice Isolation"
        @unknown default: return "Unknown"
        }
    }

    // MARK: WAV

    /// 32-bit float mono WAV, replaced by the next check.
    static func writeWAV(_ samples: [Float], sampleRate: Double) -> String? {
        let url = wavURL
        try? FileManager.default.removeItem(at: url)
        guard !samples.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData?[0].update(from: source.baseAddress!, count: samples.count)
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
            return url.path
        } catch {
            return nil
        }
    }

    static func removeWAV() {
        try? FileManager.default.removeItem(at: wavURL)
    }

    /// Collects samples from the audio thread up to a limit.
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var limit = 0

        func begin(limit: Int) {
            lock.withLock {
                samples = []
                samples.reserveCapacity(limit)
                self.limit = limit
            }
        }

        func append(_ block: [Float]) {
            lock.withLock {
                guard samples.count < limit else { return }
                samples.append(contentsOf: block.prefix(limit - samples.count))
            }
        }

        func finish() -> [Float] {
            lock.withLock {
                defer { samples = []; limit = 0 }
                return samples
            }
        }
    }
}
