// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The two tracks of a meeting. APP-ONLY. "Others" is the Mac's sound through a Core Audio process tap (audio only, no screen
// recording permission); "Me" is the default microphone, with no voice processing, so the call is never ducked. Both are
// timed on the host clock and written from one queue into files whose sample positions count from the same moment.

import AVFoundation

final class LuskoMeetingSystemCapture: LuskoMeetingCapturePort {
    /// Writes one track. Everything but `receive` runs on `queue`.
    private final class Sink: @unchecked Sendable {
        private let writer: LuskoMeetingAudio.Writer
        private let queue: DispatchQueue
        private let zero: Double
        private var converter: AVAudioConverter?
        private var sourceRate = 0.0
        private let failed: () -> Void
        private var broken = false

        init(url: URL, queue: DispatchQueue, zero: Double, failed: @escaping () -> Void) throws {
            writer = try LuskoMeetingAudio.Writer(url: url)
            self.queue = queue
            self.zero = zero
            self.failed = failed
        }

        /// Called on the capture's own threads.
        func receive(_ sample: CMSampleBuffer) {
            queue.async { [self] in write(sample) }
        }

        func close() { writer.close() }

        private func write(_ sample: CMSampleBuffer) {
            guard !broken, let description = CMSampleBufferGetFormatDescription(sample),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  stream.mFormatID == kAudioFormatLinearPCM, stream.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  stream.mBitsPerChannel == 32, stream.mSampleRate > 0 else { return }
            let planes: [[Float]]? = try? sample.withAudioBufferList(blockBufferMemoryAllocator: nil, flags: []) { list, _ in
                list.map { buffer in
                    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return [] }
                    return LuskoMeetingAudio.downmix(Array(UnsafeBufferPointer(start: data, count: count)),
                                                     channels: Int(buffer.mNumberChannels))
                }
            }
            guard let planes, var mono = planes.first, !mono.isEmpty else { return }
            // Non-interleaved sound arrives as one plane per channel.
            for plane in planes.dropFirst() where plane.count == mono.count {
                for index in mono.indices { mono[index] += plane[index] }
            }
            if planes.count > 1 { mono = mono.map { $0 / Float(planes.count) } }
            guard let resampled = resample(mono, rate: stream.mSampleRate) else { return }
            do {
                try writer.append(resampled, at: CMSampleBufferGetPresentationTimeStamp(sample).seconds - zero)
            } catch {
                broken = true
                failed()
            }
        }

        private func resample(_ samples: [Float], rate: Double) -> [Float]? {
            guard rate != LuskoMeetingAudio.sampleRate else { return samples }
            guard let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
                  let to = AVAudioFormat(standardFormatWithSampleRate: LuskoMeetingAudio.sampleRate, channels: 1) else { return nil }
            if converter == nil || sourceRate != rate {
                converter = AVAudioConverter(from: from, to: to)
                converter?.primeMethod = .none
                sourceRate = rate
            }
            guard let converter,
                  let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(samples.count)),
                  let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(
                      Double(samples.count) * LuskoMeetingAudio.sampleRate / rate) + 64) else { return nil }
            input.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            var given = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return input
            }
            guard error == nil, let data = output.floatChannelData?[0] else { return nil }
            return Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
        }
    }

    private let queue = DispatchQueue(label: "io.lusko.meeting.write", qos: .userInitiated)
    private var tap: RecorderSystemAudioTap?
    private var microphone: RecorderMicrophoneCapture?
    private var sinks: [Sink] = []
    private var observer: NSObjectProtocol?
    private var zero = 0.0
    /// Bumped by every `finish`, so a start that was overtaken lets go of what it opened.
    private var generation = 0

    var isSupported: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }

    func start(me: URL, others: URL, ended: @escaping (LuskoMeetingEnd) -> Void,
               completion: @escaping (LuskoMeetingCaptureError?) -> Void) {
        generation += 1
        let current = generation
        Task { @MainActor in
            completion(await open(me: me, others: others, ended: ended, generation: current))
        }
    }

    @MainActor
    private func open(me: URL, others: URL, ended: @escaping (LuskoMeetingEnd) -> Void, generation current: Int) async -> LuskoMeetingCaptureError? {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return .microphoneDenied }
        guard current == generation else { return nil }
        guard let device = AVCaptureDevice.default(for: .audio) else { return .noMicrophone }
        guard let tap = await RecorderSystemAudioTap.make(hearing: nil) else { return .noSystemAudio }
        guard current == generation else { await tap.stop(); return nil }

        let clock = CMClockGetHostTimeClock()
        zero = CMClockGetTime(clock).seconds
        let report: (LuskoMeetingEnd) -> Void = { [weak self] reason in
            DispatchQueue.main.async {
                guard self?.generation == current else { return }
                ended(reason)
            }
        }
        let mine: Sink, theirs: Sink
        do {
            mine = try Sink(url: me, queue: queue, zero: zero) { report(.writeFailed) }
            theirs = try Sink(url: others, queue: queue, zero: zero) { report(.writeFailed) }
        } catch {
            await tap.stop()
            return .cannotWrite
        }
        let microphone = RecorderMicrophoneCapture()
        microphone.onSample = { mine.receive($0) }
        microphone.onUnavailable = { report(.deviceLost) }
        tap.onSample = { theirs.receive($0) }
        tap.onReaderLost = { report(.deviceLost) }
        sinks = [mine, theirs]
        self.tap = tap
        self.microphone = microphone
        observer = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device,
                                                          queue: .main) { _ in report(.deviceLost) }
        guard await tap.start(synchronizingTo: clock) else { return .noSystemAudio }
        guard await microphone.start(synchronizingTo: clock) else { return .noMicrophone }
        // Overtaken while starting: `finish` already let go, but what started after it must stop too.
        if current != generation {
            await tap.stop()
            await microphone.stop()
        }
        return nil
    }

    func finish() -> Double {
        generation += 1
        let seconds = zero > 0 ? max(0, CMClockGetTime(CMClockGetHostTimeClock()).seconds - zero) : 0
        zero = 0
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        // Everything already heard is written, then the files are closed; later buffers are dropped by the closed writers.
        queue.sync { sinks.forEach { $0.close() } }
        sinks = []
        let tap = tap, microphone = microphone
        self.tap = nil
        self.microphone = nil
        Task {
            await tap?.stop()
            await microphone?.stop()
        }
        return seconds
    }
}
