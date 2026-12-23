// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Fix That Line at work: hear a sentence, count down, record it over the silent picture, then listen and keep it, try again or
// give it up. The take is only listened to until Keep, which changes the edit once, so one undo takes it all back.

import AVFoundation
import Combine

final class RecorderRetakeSession: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case recording
        case fitting
        case review
        case tooLong(Double)
        case nothingHeard
        case cannotRecord
        case noMicrophone
    }

    /// A take being listened to.
    struct Trial {
        let clip: RecorderSoundClip
        let url: URL
        /// The new words, timed from the start of the take. Nil when they could not be read.
        let said: [RecorderTranscript.Word]?
        let transcript: RecorderTranscript
    }

    @Published private(set) var phase = Phase.idle
    @Published var isOpen = false
    @Published private(set) var selected: RecorderRetake.Sentence?
    /// The sentence being said again, and how much of its room has gone by.
    @Published private(set) var line = ""
    @Published private(set) var progress = 0.0
    private(set) var trial: Trial?

    var isBusy: Bool { phase != .idle }

    private unowned let model: RecorderEditorModel
    private var recorder: AVAudioRecorder?
    private var transcript: RecorderTranscript?
    private var task: Task<Void, Never>?
    private var ticks: AnyCancellable?
    private var stopper: AnyCancellable?

    init(model: RecorderEditorModel) {
        self.model = model
    }

    deinit {
        // The model is going away here, so only what needs no model is tidied.
        task?.cancel()
        recorder?.stop()
        for url in [recorder?.url, trial?.url].compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Sentences

    /// The words to work from: the captions' transcript, else one read for this.
    func words() -> RecorderTranscript? {
        var captions = model.document.captions
        captions.transcript = captions.transcript ?? model.captionSession.heard
        return .load(for: captions, in: model.take.folder)
    }

    func sentences() -> [RecorderRetake.Sentence] {
        guard let words = words() else { return [] }
        return RecorderRetake.sentences(in: words, kept: model.document.keptRanges(duration: model.duration))
    }

    func isRetaken(_ sentence: RecorderRetake.Sentence) -> Bool {
        model.document.sounds.contains { RecorderRetake.overlaps($0, sentence.start...sentence.end) }
    }

    /// One click hears it.
    func select(_ sentence: RecorderRetake.Sentence) {
        guard !isBusy else { return }
        selected = sentence
        play(from: sentence.start, to: sentence.end)
    }

    func restore(_ sentence: RecorderRetake.Sentence) {
        guard !isBusy, let words = words() else { return }
        let slot = RecorderRetake.slot(for: sentence, in: words.words, duration: model.duration)
        model.endDrag()
        model.document.sounds = RecorderRetake.clearing(slot.start...slot.limit, from: model.document.sounds)
    }

    private func play(from start: Double, to end: Double) {
        model.pause()
        model.seek(to: start)
        stop(at: end)
        model.play()
    }

    /// Pauses at a moment of the recording.
    private func stop(at end: Double) {
        guard let target = model.timeMap.nearestOutput(toSource: end, near: model.currentTime),
              target > model.currentTime else {
            stopper = nil
            return
        }
        stopper = model.$currentTime.sink { [weak self] time in
            guard let self, time >= target else { return }
            self.stopper = nil
            self.model.pause()
        }
    }

    // MARK: - Recording

    func record(_ sentence: RecorderRetake.Sentence) {
        guard !model.soundSession.isRecording, let words = words() else { return }
        discard()
        selected = sentence
        line = sentence.text
        transcript = words
        model.pause()
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard granted else {
                    self?.phase = .noMicrophone
                    return
                }
                self?.begin(sentence, words: words)
            }
        }
    }

    private func slot(for sentence: RecorderRetake.Sentence, in words: RecorderTranscript) -> RecorderRetake.Slot {
        RecorderRetake.slot(for: sentence, in: words.words, duration: model.duration)
    }

    private func begin(_ sentence: RecorderRetake.Sentence, words: RecorderTranscript) {
        task?.cancel()
        let slot = slot(for: sentence, in: words)
        model.pause()
        model.seek(to: slot.start)
        progress = 0
        phase = .countdown(3)
        task = Task { @MainActor [weak self] in
            do {
                for count in [3, 2] {
                    self?.phase = .countdown(count)
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                }
                self?.phase = .countdown(1)
                try await Task.sleep(nanoseconds: 400_000_000)
                // The microphone opens a little early, so no first word is lost and the room is heard on its own.
                guard self?.startRecorder() == true else { return }
                try await Task.sleep(nanoseconds: 600_000_000)
                self?.roll(slot)
            } catch {}
        }
    }

    private func startRecorder() -> Bool {
        let url = model.take.folder.appendingPathComponent("retake-raw-\(UUID().uuidString).wav")
        guard let recorder = try? AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: RecorderRetake.rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ]), recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            phase = .cannotRecord
            return false
        }
        self.recorder = recorder
        return true
    }

    /// The picture plays silently at the speed it was recorded, whatever speed its part has now.
    private func roll(_ slot: RecorderRetake.Slot) {
        phase = .recording
        model.player.isMuted = true
        let speed = model.timeMap.segments.first { slot.start >= $0.sourceStart && slot.start < $0.sourceEnd }?.piece.speed ?? 1
        model.play()
        model.player.rate = Float(1 / speed)
        stop(at: slot.limit)
        let room = slot.limit - slot.start
        let began = Date()
        ticks = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect().sink { [weak self] now in
            guard let self else { return }
            let gone = now.timeIntervalSince(began)
            self.progress = min(1, gone / max(0.1, room))
            // Time to react, and room enough to hear that it ran long.
            if gone >= room * RecorderRetake.fastest + 1.2 { self.finish() }
        }
    }

    private func stopRolling() {
        ticks = nil
        stopper = nil
        model.pause()
        model.player.isMuted = false
    }

    // MARK: - The take

    func finish() {
        guard phase == .recording, let recorder, let sentence = selected, let words = transcript else { return }
        recorder.stop()
        self.recorder = nil
        stopRolling()
        phase = .fitting
        let raw = recorder.url
        let slot = slot(for: sentence, in: words)
        let folder = model.take.folder
        task = Task { @MainActor [weak self] in
            defer { try? FileManager.default.removeItem(at: raw) }
            let recorded = await Task.detached { RecorderRetake.samples(of: raw) }.value
            guard !Task.isCancelled else { return }
            guard let recorded, let spoken = RecorderRetake.spoken(in: recorded) else {
                self?.phase = .nothingHeard
                return
            }
            guard case .fits(let from, let take, let speed, let length)
                    = RecorderRetake.fit(spoken: spoken, sentenceStart: sentence.start, slot: slot) else {
                if case .tooLong(let seconds) = RecorderRetake.fit(spoken: spoken, sentenceStart: sentence.start, slot: slot) {
                    self?.phase = .tooLong(seconds)
                }
                return
            }
            let file = RecorderSoundClip.newFileName(extension: "wav")
            let url = folder.appendingPathComponent(file)
            guard await RecorderRetake.render(recorded, from: from, take: take, speed: speed, length: length, to: url) else {
                if !Task.isCancelled { self?.phase = .cannotRecord }
                return
            }
            let said = await Self.read(url, language: words.language)
            guard !Task.isCancelled, let self else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            self.trial = Trial(clip: .retake(file: file, at: slot.start, length: length), url: url, said: said,
                               transcript: words)
            self.phase = .review
            // Played back at once.
            self.model.rebuildComposition(keepingPlayhead: true) { [weak self] in
                self?.play(from: slot.start, to: slot.start + length)
            }
        }
    }

    /// Only with what is already on this Mac: nothing is downloaded for it.
    private static func read(_ url: URL, language: String) async -> [RecorderTranscript.Word]? {
        let locale = Locale(identifier: language)
        guard await RecorderTranscriber.readiness(for: locale) == .ready else { return nil }
        return try? await RecorderTranscriber.transcribe(AVURLAsset(url: url), language: locale).words
    }

    func replay() {
        guard let clip = trial?.clip else { return }
        play(from: clip.start, to: clip.start + clip.length)
    }

    /// One change to the edit: the take, and the words and captions with it.
    func keep() {
        guard phase == .review, let trial else { return }
        model.pause()
        stopper = nil
        var next = model.document
        next.sounds = RecorderRetake.placing(trial.clip, among: next.sounds)
        next.captions.transcript = next.captions.transcript ?? model.captionSession.heard
        if let said = trial.said {
            let (words, captions) = RecorderRetake.splicing(said, at: trial.clip.start, length: trial.clip.length,
                                                            into: trial.transcript, captions: next.captions)
            let name = RecorderTranscript.newFileName()
            if (try? words.write(named: name, in: model.take.folder)) != nil {
                next.captions = captions
                next.captions.transcript = name
            }
        }
        self.trial = nil
        selected = nil
        phase = .idle
        model.endDrag()
        model.document = next
    }

    func retry() {
        guard let selected else { return }
        record(selected)
    }

    func cancel() {
        discard()
        phase = .idle
    }

    /// Stops whatever is going on and deletes what was not kept.
    private func discard() {
        task?.cancel()
        task = nil
        stopper = nil
        if let recorder {
            recorder.stop()
            try? FileManager.default.removeItem(at: recorder.url)
            self.recorder = nil
            stopRolling()
        }
        if let trial {
            model.pause()
            try? FileManager.default.removeItem(at: trial.url)
            self.trial = nil
            // The preview goes back to the edit as it is.
            model.rebuildComposition(keepingPlayhead: true)
        }
    }
}
