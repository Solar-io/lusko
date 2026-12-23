// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Adding music and recording a voice-over. Owned by the editor model, so a recording goes on while the side panel shows
// something else. Pausing the video, reaching its end or closing the editor ends it.

import AVFoundation
import AppKit
import Combine
import UniformTypeIdentifiers

final class RecorderSoundSession: ObservableObject {
    enum Problem { case cannotRead, cannotRecord, noMicrophone }

    @Published private(set) var isRecording = false
    @Published private(set) var isImporting = false
    @Published private(set) var problem: Problem?

    private unowned let model: RecorderEditorModel
    private var recorder: AVAudioRecorder?
    /// Where in the recording the voice-over began.
    private var recordingAt = 0.0
    private var watchers: Set<AnyCancellable> = []

    init(model: RecorderEditorModel) {
        self.model = model
    }

    // MARK: - Music

    func addMusic(prompt: String) {
        model.pause()
        let panel = NSOpenPanel()
        panel.message = prompt
        panel.allowedContentTypes = RecorderSoundClip.fileTypes.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        problem = nil
        isImporting = true
        let folder = model.take.folder
        Task { @MainActor [weak self] in
            let found = await RecorderSoundClip.importing(url, into: folder)
            guard let self else { return }
            self.isImporting = false
            guard let found else {
                self.problem = .cannotRead
                return
            }
            self.add(.music(file: found.file, name: url.deletingPathExtension().lastPathComponent, length: found.length))
        }
    }

    // MARK: - Voice-over

    func record() {
        guard !isRecording, !model.retakeSession.isBusy, model.duration > 0 else { return }
        problem = nil
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard granted else {
                    self?.problem = .noMicrophone
                    return
                }
                self?.begin()
            }
        }
    }

    private func begin() {
        guard !isRecording else { return }
        model.pause()
        let url = model.take.folder.appendingPathComponent(RecorderSoundClip.newFileName(extension: "m4a"))
        guard let recorder = try? AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
        ]), recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            problem = .cannotRecord
            return
        }
        self.recorder = recorder
        isRecording = true
        // The video's own sound would be picked up by the microphone.
        model.player.isMuted = true
        model.play()
        recordingAt = model.sourceTime
        model.$isPlaying.dropFirst().filter { !$0 }.sink { [weak self] _ in self?.finish() }.store(in: &watchers)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: model.player.currentItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.finish() }
            .store(in: &watchers)
    }

    func finish() {
        guard isRecording, let recorder else { return }
        isRecording = false
        watchers = []
        let length = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        model.player.isMuted = false
        model.pause()
        // A click and a click again is not a voice-over.
        guard length >= 0.3 else {
            try? FileManager.default.removeItem(at: recorder.url)
            return
        }
        add(.voice(file: recorder.url.lastPathComponent, at: recordingAt, length: length))
    }

    // MARK: - Editing

    /// Each is one step of undo.
    private func add(_ clip: RecorderSoundClip) {
        model.endDrag()
        model.document.sounds.append(clip)
    }

    func change(_ id: UUID, _ change: (inout RecorderSoundClip) -> Void) {
        guard let index = model.document.sounds.firstIndex(where: { $0.id == id }) else { return }
        change(&model.document.sounds[index])
    }

    func remove(_ id: UUID) {
        model.endDrag()
        model.document.sounds.removeAll { $0.id == id }
    }

    func startAtPlayhead(_ clip: RecorderSoundClip) {
        model.endDrag()
        let start = clip.kind == .music ? model.currentTime : model.sourceTime
        change(clip.id) { $0.start = start }
    }
}
