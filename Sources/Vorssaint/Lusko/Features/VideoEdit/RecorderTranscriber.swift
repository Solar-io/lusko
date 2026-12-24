// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Speech to words with times, ON THIS MAC only. macOS 26 and later: SpeechTranscriber. Older, or where that is missing:
// SFSpeechRecognizer with on-device recognition required, never the online service. The one network use is Apple's language download on macOS 26, which
// `install` performs and nothing else does: callers ask the person first. TEST-LINKED.

import AVFoundation
import Foundation
import Speech

enum RecorderTranscriber {
    enum Readiness: Equatable {
        case ready
        /// Apple's speech reader for the language has to be downloaded once.
        case needsDownload
        case unsupported
        /// Before macOS 26: Speech Recognition was refused for Lusko.
        case notAllowed
    }

    enum Failure: Error, Equatable {
        case noSound
        case noWords
        case unsupported
        case notAllowed
        case needsDownload
        case failed(String)
    }

    /// Some Macs on 26 (virtual ones among them) have no SpeechTranscriber; they are read the older way.
    private static var usesAnalyzer: Bool {
        if #available(macOS 26.0, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    /// The languages this Mac can name. Not all of them are downloaded.
    static func languages() async -> [Locale] {
        if #available(macOS 26.0, *), usesAnalyzer { return await SpeechTranscriber.supportedLocales }
        return Array(SFSpeechRecognizer.supportedLocales())
    }

    /// Speech Recognition has not been asked for yet and reading speech here will need it (before macOS 26).
    static var needsPermission: Bool { !usesAnalyzer && SFSpeechRecognizer.authorizationStatus() == .notDetermined }

    /// Shows the system's question if it was never answered. True when speech may be read.
    static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    static func readiness(for language: Locale) async -> Readiness {
        if #available(macOS 26.0, *), usesAnalyzer {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { return .unsupported }
            let installed = await SpeechTranscriber.installedLocales
            let wanted = locale.identifier(.bcp47)
            return installed.contains { $0.identifier(.bcp47) == wanted } ? .ready : .needsDownload
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .denied, .restricted: return .notAllowed
        default: break
        }
        guard let recognizer = SFSpeechRecognizer(locale: language), recognizer.supportsOnDeviceRecognition else { return .unsupported }
        return .ready
    }

    /// Downloads Apple's speech reader for one language. USES THE NETWORK: only after the person said yes.
    static func install(_ language: Locale) async throws {
        guard #available(macOS 26.0, *), usesAnalyzer else { throw Failure.unsupported }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { throw Failure.unsupported }
        let transcriber = makeTranscriber(locale)
        do {
            // An app may hold only a few languages at a time.
            let reserved = await AssetInventory.reservedLocales
            if reserved.count >= AssetInventory.maximumReservedLocales,
               !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }), let oldest = reserved.first {
                _ = await AssetInventory.release(reservedLocale: oldest)
            }
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
        } catch {
            throw Failure.failed(error.localizedDescription)
        }
    }

    /// The words of a recording: from the microphone's track when there is one, else from the sound it has.
    static func transcribe(_ asset: AVAsset, language: Locale) async throws -> RecorderTranscript {
        let tracks = await RecorderAudioSource.tracks(in: asset)
        guard let track = tracks[.microphone] ?? tracks[.system] else { throw Failure.noSound }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-captions-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let loudness = try extract(track, of: asset, to: file)
        try Task.checkCancellation()
        let (words, identifier, _) = try await Self.words(inSpeechFile: file, language: language)
        try Task.checkCancellation()
        guard !words.isEmpty else { throw Failure.noWords }
        return RecorderTranscript(language: identifier, words: words).snapped(toQuietIn: loudness, step: loudnessStep)
    }

    /// The words of an audio file, read from disk as it goes. On this Mac only, and never fetches a language.
    static func words(inSpeechFile file: URL, language: Locale) async throws
        -> (words: [RecorderTranscript.Word], language: String, complete: Bool) {
        if #available(macOS 26.0, *), usesAnalyzer {
            let read = try await analyze(file, language: language)
            return (read.words, read.language, true)   // a failure part-way throws
        }
        return try await recognize(file, language: language)
    }

    // MARK: - Sound

    static let loudnessStep = 0.01
    private static let rate = 16_000.0

    /// Writes one track as 16 kHz mono, on the recording's own clock (a track that starts late gets silence first), and returns
    /// how loud each hundredth of a second is.
    static func extract(_ track: AVAssetTrack, of asset: AVAsset, to url: URL) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        guard reader.canAdd(output) else { throw Failure.noSound }
        reader.add(output)
        guard reader.startReading() else { throw Failure.noSound }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)

        let window = Int(rate * loudnessStep)
        var loudness: [Float] = []
        var sum: Float = 0
        var inWindow = 0
        var written = 0
        func append(_ samples: [Float]) throws {
            guard !samples.isEmpty,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            for (index, sample) in samples.enumerated() {
                channel[index] = sample
                sum += sample * sample
                inWindow += 1
                if inWindow == window {
                    loudness.append((sum / Float(window)).squareRoot())
                    sum = 0
                    inWindow = 0
                }
            }
            try file.write(from: buffer)
            written += samples.count
        }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            var samples = [Float](repeating: 0, count: count)
            let copied = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: $0.baseAddress!)
            }
            guard copied == kCMBlockBufferNoErr else { continue }
            let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            var gap = time.isFinite ? Int((time * rate).rounded()) - written : 0
            while gap > window {
                let length = min(gap, Int(rate))
                try append([Float](repeating: 0, count: length))
                gap -= length
            }
            try append(samples)
        }
        guard reader.status == .completed, written > 0 else { throw Failure.noSound }
        return loudness
    }

    // MARK: - macOS 26

    @available(macOS 26.0, *)
    private static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    @available(macOS 26.0, *)
    private static func analyze(_ url: URL, language: Locale) async throws -> (words: [RecorderTranscript.Word], language: String) {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { throw Failure.unsupported }
        // Never fetch here: a missing language is the person's decision.
        guard await readiness(for: locale) == .ready else { throw Failure.needsDownload }
        let transcriber = makeTranscriber(locale)
        do {
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let file = try AVAudioFile(forReading: url)
            let collected = Task { () -> [RecorderTranscript.Word] in
                var words: [RecorderTranscript.Word] = []
                for try await result in transcriber.results {
                    for run in result.text.runs {
                        let text = String(result.text[run.range].characters)
                        if let range = run.audioTimeRange, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                            words.append(.init(text: text, start: range.start.seconds, end: range.end.seconds))
                        } else if !words.isEmpty {
                            // Punctuation and spaces without a time of their own belong to the word before.
                            words[words.count - 1].text += text
                        }
                    }
                }
                return words
            }
            try await withTaskCancellationHandler {
                if let last = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            return (try await collected.value, locale.identifier)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Failure.failed(error.localizedDescription)
        }
    }

    // MARK: - Before macOS 26

    private static func recognize(_ url: URL, language: Locale) async throws
        -> (words: [RecorderTranscript.Word], language: String, complete: Bool) {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw Failure.notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: language), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { throw Failure.unsupported }
        // Filer's request: on-device recognition required.
        let request = FilerSpeech.legacyRequest(url: url, contextualStrings: [])
        request.addsPunctuation = true
        let identifier = recognizer.locale.identifier
        let state = LegacyState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.task = recognizer.recognitionTask(with: request) { result, error in
                    state.lock.lock()
                    defer { state.lock.unlock() }
                    guard !state.finished else { return }
                    // A long file can come back one stretch at a time, each closed by its metadata.
                    if let result, result.isFinal || result.speechRecognitionMetadata != nil {
                        state.collect(result.bestTranscription.segments)
                    }
                    switch legacyEnd(isFinal: result?.isFinal == true, failed: error != nil, haveWords: !state.words.isEmpty) {
                    case .complete, .partial:
                        state.finished = true
                        let complete = legacyEnd(isFinal: result?.isFinal == true, failed: error != nil, haveWords: true) == .complete
                        continuation.resume(returning: (state.words, identifier, complete))
                    case .failed:
                        state.finished = true
                        continuation.resume(throwing: legacyFailure(error))
                    case nil:
                        break
                    }
                }
            }
        } onCancel: {
            state.task?.cancel()
        }
    }

    enum LegacyEnd: Equatable { case complete, partial, failed }

    /// What one callback of the older recognizer means; nil to keep waiting. An error before the final result leaves only
    /// part of the file read.
    static func legacyEnd(isFinal: Bool, failed: Bool, haveWords: Bool) -> LegacyEnd? {
        if isFinal { return .complete }
        guard failed else { return nil }
        return haveWords ? .partial : .failed
    }

    /// The older recognizer reports sound with no words in it as an error. It is not a fault: the other track of a
    /// meeting must still be read.
    static func legacyFailure(_ error: Error?) -> Failure {
        let found = error as NSError?
        if found?.domain == "kAFAssistantErrorDomain", found?.code == 1110 { return .noWords }
        return .failed(error?.localizedDescription ?? "")
    }

    private final class LegacyState: @unchecked Sendable {
        let lock = NSLock()
        var finished = false
        var task: SFSpeechRecognitionTask?
        var words: [RecorderTranscript.Word] = []

        func collect(_ segments: [SFTranscriptionSegment]) {
            for segment in segments where segment.timestamp >= (words.last?.end ?? 0) - 0.01 {
                let wide = segment.substring.unicodeScalars.first.map { $0.value >= 0x2E80 } ?? false
                words.append(.init(text: (words.isEmpty || wide ? "" : " ") + segment.substring,
                                   start: segment.timestamp, end: segment.timestamp + segment.duration))
            }
        }
    }
}
