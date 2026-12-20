// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Dictation's microphone. APP-ONLY. One input-only `AVAudioEngine` (no voice processing, no output) collecting mono
// samples while a dictation runs; the engine exists only between `start` and `stop`, so macOS shows its orange mic
// indicator for exactly that long. The session has already checked the microphone permission.

import AVFoundation
import CoreAudio
import Foundation

@MainActor
final class LuskoDictationMicSource: LuskoDictationAudioSource {
    struct CaptureError: LocalizedError {
        let errorDescription: String?
    }

    private var engine: AVAudioEngine?
    private let samples = LuskoDictationSamples()
    /// The saved microphone choice, read when each recording starts so a change needs no restart.
    private let savedInput: () -> String

    init(savedInput: @escaping () -> String = { LuskoDictationDefaults.inputDevice() }) {
        self.savedInput = savedInput
    }

    func start() throws {
        cancel()
        let resolution = LuskoDictationInputChoice.resolve(saved: savedInput(), available: LuskoDictationInputDevices.available())
        let engine = try Self.makeEngine(into: samples, device: resolution.device.flatMap { LuskoDictationInputDevices.deviceID(forUID: $0.uid) })
        self.engine = engine
    }

    func stop() -> URL? {
        teardown()
        let taken = samples.take()
        return LuskoDictationRecording.write(taken.samples, sampleRate: taken.sampleRate)
    }

    func cancel() {
        teardown()
        _ = samples.take()
    }

    private func teardown() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    /// `device` nil records from whatever macOS has as the default input right now. A device that will not take the
    /// engine is skipped the same way, so a half-unplugged microphone still records from the default.
    private static func makeEngine(into samples: LuskoDictationSamples, device: AudioDeviceID?) throws -> AVAudioEngine {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if var device, let unit = input.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError(errorDescription: "There is no microphone to listen to.")
        }
        samples.begin(sampleRate: format.sampleRate, maxSeconds: LuskoDictationDefaults.maxSeconds() + 5)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(max(256, Int(format.sampleRate * 0.1))), format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            samples.append(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
        return engine
    }
}
