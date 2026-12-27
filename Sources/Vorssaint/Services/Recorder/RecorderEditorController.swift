// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// What the editor view watches. Holds the document, the player and the
/// filmstrip; every change goes through here so undo has one thing to record.
final class RecorderEditorModel: ObservableObject, BackdropEditing {
    enum ExportPhase: Equatable {
        case saving
        case compressing
        case uploading
    }

    enum ShareFailure: Error {
        case tooLarge
        case failed
        case cancelled
    }

    let take: RecorderTakeStore.Take
    let player: AVPlayer
    /// Read once: a take does not change from a recording into an import.
    let isImported: Bool
    /// What the opened file is called. Nil for a recording.
    let originalName: String?
    let originalFolder: URL?

    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var thumbnails: [CGImage] = []
    @Published private(set) var isExporting = false
    @Published private(set) var exportProgress: Double = 0
    @Published private(set) var exportPhase: ExportPhase = .saving
    /// The last file this recording produced. Kept so the editor can hand it
    /// over: a HUD naming a folder is not the same as giving somebody the file.
    @Published private(set) var lastExportedURL: URL?
    @Published private(set) var editPresets: [RecorderEditPreset] = []
    @Published private(set) var isUpdatingPreset = false
    @Published private(set) var audioWaveforms: [RecorderAudioSource: [Float]] = [:]
    @Published var document: RecorderEditDocument {
        didSet { documentDidChange(from: oldValue) }
    }

    private var history: RecorderEditHistory
    /// The captions panel's work: reading the speech and editing the lines.
    private(set) lazy var captionSession = RecorderCaptionsSession(model: self)
    private(set) lazy var soundSession = RecorderSoundSession(model: self)
    private(set) lazy var retakeSession = RecorderRetakeSession(model: self)
    /// What the preview plays: the edit, with a retake that is being listened to and not yet kept.
    private var previewSounded: RecorderEditDocument {
        guard let trial = retakeSession.trial else { return document }
        var next = document
        next.sounds = RecorderRetake.placing(trial.clip, among: next.sounds)
        return next
    }
    /// The side panel shows the captions alone, as it does for a selected text.
    @Published private(set) var showsCaptions = false

    // MARK: Timeline (RecorderPartsEditing.swift)

    /// Turned on by hand; a list of parts shows the timeline whatever this says.
    @Published var timelineOn = false
    @Published var selectedPartID: UUID?
    /// One shows the whole video.
    @Published var timelineZoom = 1.0
    /// The finished video's time at the left edge when zoomed in.
    @Published var timelineStart = 0.0
    private(set) lazy var timelineThumbnails = RecorderThumbnailCache()

    func toggleCaptions() {
        let shows = !showsCaptions || selectedTextID != nil || selectedImageID != nil
            || selectedBlurID != nil || selectedZoomID != nil || selectedPartIndex != nil
        selectedPartID = nil
        for kind in [RecorderZoomLane.Kind.zoom, .text, .image, .blur] { selectLaneItem(kind, id: nil) }
        showsCaptions = shows
    }
    fileprivate var suppressUndo = false

    var canUndo: Bool { history.canUndo(document) }
    var canRedo: Bool { history.canRedo }

    private var timeObserver: Any?
    private var thumbnailTask: Task<Void, Never>?
    private var waveformTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var compositionTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var joinTask: Task<Void, Never>?
    /// True while a second clip is being joined onto the end.
    @Published private(set) var isJoining = false
    /// Set when a join could not be written. Cleared by the next attempt.
    @Published private(set) var joinFailed = false
    /// The first file's own length; with clips added, `duration` is the whole reel's.
    private var baseDuration: Double = 0
    private var baseAudioSources: Set<RecorderAudioSource> = []
    /// The file being edited: the take's own copy, or the joined master.
    private(set) var sourceAsset: AVURLAsset
    /// How long the finished video is, which is what the transport shows.
    @Published private(set) var outputDuration: Double = 0
    private(set) var sourceSize: CGSize = .zero
    private var sourceFrameRate = 60
    private var audioTrackIDs: [RecorderAudioSource: CMPersistentTrackID] = [:]
    private var incomingAudioTrackIDs: [RecorderAudioSource: CMPersistentTrackID] = [:]
    private var soundTracks = RecorderSoundTracks()
    private(set) var audioSources: Set<RecorderAudioSource> = []
    private(set) var pointerTrack = RecorderPointerTrack()
    private(set) var typingTrack = RecorderTypingTrack()
    /// True when the recording carries a pointer track at all. Without one the
    /// pointer and zoom controls have nothing to act on and are hidden rather
    /// than shown doing nothing.
    var hasPointerTrack: Bool { !pointerTrack.isEmpty }
    private var typingTimes: [Double] {
        document.zoomsOnTyping ? typingTrack.times : []
    }

    var trim: RecorderSupport.Trim {
        document.trim(duration: duration)
    }

    init(take: RecorderTakeStore.Take) {
        self.take = take
        isImported = take.isImported
        originalName = take.originalName
        originalFolder = take.originalFolder
        history = RecorderEditHistory()
        // A recording opened for the first time starts from the person's own
        // preferences; after that the edit next to the master wins, so
        // reopening finds exactly what was left behind.
        let initial: RecorderEditDocument
        if let saved = try? Data(contentsOf: take.editURL) {
            initial = RecorderEditDocument.decoded(saved)
        } else {
            let defaults = UserDefaults.standard
            initial = RecorderEditDocument(
                quality: RecorderSupport.sanitizedQuality(
                    defaults.string(forKey: DefaultsKey.recorderQuality)).rawValue,
                keepsSystemAudio: defaults.bool(forKey: DefaultsKey.recorderSystemAudio),
                gifSize: RecorderSupport.sanitizedGIFSize(
                    defaults.string(forKey: DefaultsKey.recorderGIFSize)).rawValue,
                gifFrameRate: RecorderSupport.sanitizedGIFFrameRate(
                    defaults.integer(forKey: DefaultsKey.recorderGIFFrameRate)),
                zoomEnabled: defaults.bool(forKey: DefaultsKey.recorderAutomaticZoom))
        }
        document = initial
        sourceAsset = AVURLAsset(url: take.masterURL(named: initial.masterFile))
        player = AVPlayer(playerItem: AVPlayerItem(url: sourceAsset.url))
        player.actionAtItemEnd = .pause
        player.isMuted = false
        pointerTrack = RecorderPointerTrack.decoded(try? Data(contentsOf: take.pointerURL))
        typingTrack = RecorderTypingTrack.decoded(try? Data(contentsOf: take.typingURL))
        loadEditPresets()
        loadBackdropPresets()
        observeTime()
        load()
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        thumbnailTask?.cancel()
        waveformTask?.cancel()
        previewTask?.cancel()
        compositionTask?.cancel()
        loadTask?.cancel()
        joinTask?.cancel()
    }

    // MARK: - Loading

    /// `quietly` is for a master swap: the sanitizing that follows a load is
    /// not an edit the person made, so it must not become an undo step.
    private func load(quietly: Bool = false) {
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self,
                  let seconds = try? await self.sourceAsset.load(.duration),
                  !Task.isCancelled
            else { return }
            self.baseDuration = max(0, CMTimeGetSeconds(seconds))
            self.duration = self.document.reelDuration(base: self.baseDuration)
            if let track = try? await self.sourceAsset.loadTracks(withMediaType: .video).first {
                let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
                let preferredTransform = (try? await track.load(.preferredTransform)) ?? .identity
                self.sourceSize = RecorderSupport.videoGeometry(
                    naturalSize: naturalSize,
                    preferredTransform: preferredTransform).size
                let rate = (try? await track.load(.nominalFrameRate)) ?? 60
                self.sourceFrameRate = RecorderSupport.sanitizedFrameRate(Int(rate.rounded()))
            }
            let audioTracks = await RecorderAudioSource.tracks(in: self.sourceAsset)
            guard !Task.isCancelled else { return }
            self.baseAudioSources = Set(audioTracks.keys)
            self.audioSources = self.baseAudioSources
            self.loadAudioWaveforms()
            let sanitized = self.document.sanitized(duration: self.duration)
            if quietly || self.isImported { self.suppressUndo = true }
            self.document = sanitized
            self.suppressUndo = false
            self.generateZoomsIfNeeded()
            self.loadThumbnails()
            self.rebuildComposition()
        }
    }

    /// Switches the editor to another master, such as a joined file, and
    /// reads it the way a new recording is read.
    private func reloadMaster() {
        thumbnailTask?.cancel()
        waveformTask?.cancel()
        previewTask?.cancel()
        compositionTask?.cancel()
        sourceAsset = AVURLAsset(url: take.masterURL(named: document.masterFile))
        load(quietly: true)
    }

    /// What the player actually plays: the kept stretches, joined. Building it
    /// is what makes a piece cut out of the middle genuinely absent while
    /// scrubbing instead of skipped over by a player pretending.
    func rebuildComposition(keepingPlayhead: Bool = false, then: (() -> Void)? = nil) {
        compositionTask?.cancel()
        // Before anything reads the clock: a clip added, or taken back by undo, changes its length.
        if baseDuration > 0, duration != document.reelDuration(base: baseDuration) {
            duration = document.reelDuration(base: baseDuration)
            loadAudioWaveforms()
        }
        guard duration > 0 else { return }
        let map = timeMap
        let asset = sourceAsset
        let sounds = previewSounded.sounds, folder = take.folder
        let edit = document
        // Parts and speed change the length, and the playhead is placed at once.
        if !document.parts.isEmpty || document.exportTiming.speed != 1 { outputDuration = map.duration.seconds }
        compositionTask = Task { @MainActor [weak self] in
            var reel: RecorderReel?
            if RecorderReel.isNeeded(edit, timeMap: map) {
                guard let loaded = await RecorderReel.load(edit, base: asset.url, folder: folder) else { return }
                reel = loaded
            }
            guard let result = await RecorderComposition.build(from: asset,
                                                               timeMap: map,
                                                               includesAudio: true,
                                                               sounds: sounds,
                                                               soundFolder: folder,
                                                               reel: reel),
                  let self, !Task.isCancelled
            else { return }
            let item = AVPlayerItem(asset: result.asset)
            self.audioTrackIDs = result.audioTrackIDs
            self.soundTracks = result.sounds
            // Retimed parts keep the voice at its pitch, as the saved file does.
            if result.timeMap.changesSpeed { item.audioTimePitchAlgorithm = .spectral }
            self.incomingAudioTrackIDs = result.incomingAudioTrackIDs
            item.audioMix = RecorderComposition.audioMix(trackIDs: result.audioTrackIDs,
                                                         incoming: result.incomingAudioTrackIDs,
                                                         document: self.previewSounded,
                                                         timeMap: result.timeMap,
                                                         sounds: result.sounds)
            // A paused player keeps the shape the item had when it was put on
            // screen, so one that is cropped or turned has to arrive that way:
            // set later, the picture is stretched into the old shape.
            item.videoComposition = await self.previewComposition(
                of: result.asset, timeMap: result.timeMap, asCaptured: self.isPickingBlurArea || self.isAimingZoom)
            guard !Task.isCancelled else { return }
            let playhead = self.currentTime
            self.player.replaceCurrentItem(with: item)
            self.player.isMuted = false
            self.outputDuration = CMTimeGetSeconds(result.duration)
            // A split, a moved part or an added sound leaves the person where they were.
            if keepingPlayhead || !self.document.parts.isEmpty { self.seekOutput(to: playhead) }
            self.rebuildPreview()
            then?()
        }
    }

    /// The sound of every file on the reel, each where it lies on it. Also notes which sources there are to switch.
    private func loadAudioWaveforms() {
        waveformTask?.cancel()
        let duration = duration
        let clips = document.reel.isEmpty ? [RecorderClip(start: 0, duration: duration)]
            : document.reel.filter { $0.kind == .movie }
        let files = clips.map { (clip: $0, url: clipURL($0)) }
        let count = min(12_000, max(220, Int(duration * 20)))
        waveformTask = Task.detached(priority: .utility) { [weak self] in
            var waveforms: [RecorderAudioSource: [Float]] = [:]
            var found: Set<RecorderAudioSource> = []
            for (clip, url) in files {
                let asset = AVURLAsset(url: url)
                for (source, track) in await RecorderAudioSource.tracks(in: asset) {
                    guard !Task.isCancelled else { return }
                    found.insert(source)
                    let first = min(count - 1, max(0, Int(clip.start / duration * Double(count))))
                    let width = max(1, min(count - first, Int((clip.duration / duration * Double(count)).rounded())))
                    let peaks = RecorderAudioWaveform.load(asset: asset, track: track, duration: clip.duration,
                                                           count: width)
                    var line = waveforms[source] ?? Array(repeating: 0, count: count)
                    line.replaceSubrange(first..<(first + peaks.count), with: peaks)
                    waveforms[source] = line
                }
            }
            guard !Task.isCancelled else { return }
            let result = waveforms, sources = found
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.audioSources = self.baseAudioSources.union(sources)
                self.audioWaveforms = result
            }
        }
    }

    /// The file a clip on the reel is read from.
    func clipURL(_ clip: RecorderClip) -> URL {
        clip.file.map { take.folder.appendingPathComponent($0) } ?? sourceAsset.url
    }

    private func loadThumbnails() {
        let url = sourceAsset.url
        let times = RecorderSupport.filmstripTimes(duration: duration, count: 14)
        guard !times.isEmpty else { return }
        thumbnailTask = Task.detached(priority: .userInitiated) { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            // The strip is a rough map of the recording, not a frame-accurate
            // ruler, so a generous tolerance buys a much faster load.
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
            var images: [CGImage] = []
            for seconds in times {
                if Task.isCancelled { return }
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                guard let image = try? await generator.image(at: time).image else { continue }
                images.append(image)
            }
            let result = images
            await MainActor.run { [weak self] in
                self?.thumbnails = result
            }
        }
    }

    // MARK: - Playback

    private func observeTime() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 30, preferredTimescale: 600),
            queue: .main) { [weak self] time in
                guard let self else { return }
                // The player runs on the FINISHED video's clock; the strip,
                // the lane and everything else run on the recording's. One
                // conversion, in one place.
                self.currentTime = CMTimeGetSeconds(time)
                if self.isPlaying, self.currentTime >= self.outputDuration - 0.02 {
                    self.pause()
                    self.seekOutput(to: 0)
                }
            }
    }

    /// Where the playhead is in the RECORDING, which is what the timeline draws.
    var sourceTime: Double {
        timeMap.sourceTime(atOutput: currentTime)
    }

    /// The preview's clock, which is the saved file's.
    var timeMap: RecorderTimeMap {
        document.finishedTimeMap(duration: duration)
    }

    func seekOutput(to seconds: Double) {
        let clamped = max(0, min(seconds, max(0, outputDuration)))
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero)
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    /// The playhead is already on the FINISHED video's clock, and so is the
    /// composition the player holds: the trim is baked into it. So the only
    /// thing play has to catch is a playhead sitting at the very end, which
    /// would otherwise play nothing.
    func play() {
        if outputDuration > 0, currentTime >= outputDuration - 0.05 {
            seekOutput(to: 0)
        }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    /// Takes a moment of the RECORDING. A moment that was cut out lands on
    /// the nearest one that still exists, so the playhead can never sit in a
    /// place the video does not have.
    func seek(to seconds: Double) {
        guard let output = timeMap.nearestOutput(toSource: seconds, near: currentTime) else { return }
        seekOutput(to: output)
    }

    // MARK: - Editing

    /// Around the drag of a trim end or the volume, so undo takes back the
    /// whole drag.
    func beginDrag() { history.beginDrag(document) }
    func endDrag() { history.endDrag(document) }

    func setTrimStart(_ seconds: Double) {
        var next = document
        next.trimStart = seconds
        next.trimEnd = document.trimEnd == 0 ? duration : document.trimEnd
        document = next.sanitized(duration: duration)
        seek(to: trim.start)
    }

    func setTrimEnd(_ seconds: Double) {
        var next = document
        next.trimEnd = seconds
        document = next.sanitized(duration: duration)
        seek(to: max(trim.start, trim.end - 0.05))
    }

    func toggleSound() {
        toggleAudio(.system)
    }

    func toggleAudio(_ source: RecorderAudioSource) {
        var next = document
        switch source {
        case .system: next.keepsSystemAudio.toggle()
        case .microphone: next.keepsMicrophone.toggle()
        }
        document = next
    }

    func setAudioGain(_ gain: Double, for source: RecorderAudioSource) {
        var next = document
        switch source {
        case .system: next.systemAudioGain = RecorderSupport.sanitizedAudioGain(gain)
        case .microphone: next.microphoneGain = RecorderSupport.sanitizedAudioGain(gain)
        }
        document = next
    }

    func keepsAudio(_ source: RecorderAudioSource) -> Bool {
        switch source {
        case .system: return document.keepsSystemAudio
        case .microphone: return document.keepsMicrophone
        }
    }

    func audioGain(_ source: RecorderAudioSource) -> Double {
        switch source {
        case .system: return document.systemAudioGain
        case .microphone: return document.microphoneGain
        }
    }

    func hasAudio(_ source: RecorderAudioSource) -> Bool {
        audioSources.contains(source)
    }

    private func applyAudioMix() {
        player.currentItem?.audioMix = RecorderComposition.audioMix(trackIDs: audioTrackIDs,
                                                                    incoming: incomingAudioTrackIDs,
                                                                    document: previewSounded,
                                                                    timeMap: timeMap,
                                                                    sounds: soundTracks)
    }

    private func documentDidChange(from previous: RecorderEditDocument) {
        // Undo, a look or a preset can take the selected zoom away. A
        // selection left pointing at nothing turns aiming into a click that
        // does nothing; clearing it also ends aiming and restores the preview.
        if let selectedZoomID, zoom(selectedZoomID) == nil { self.selectedZoomID = nil }
        // The same goes for a blur whose area is being drawn.
        if let selectedBlurID, !document.blurs.contains(where: { $0.id == selectedBlurID }) {
            self.selectedBlurID = nil
            endPickingBlurArea()
        }
        guard !suppressUndo, previous != document else { return }
        history.record(previous)
        persist()
        applyEffects(from: previous)
    }

    /// What a change to the document costs: a new master, a new composition,
    /// a new audio mix or a redrawn preview, in that order of expense.
    private func applyEffects(from previous: RecorderEditDocument) {
        if previous.masterFile != document.masterFile {
            reloadMaster()
        } else if previous.affectsTiming(document) {
            // A new speed stretches the whole line: the playhead stays at its picture.
            let respeeded = previous.exportSpeed != document.exportSpeed
            if respeeded { currentTime *= previous.exportTiming.speed / document.exportTiming.speed }
            rebuildComposition(keepingPlayhead: respeeded)
        } else if previous.placesSoundsDifferently(document) {
            rebuildComposition(keepingPlayhead: true)
        } else if previous.affectsAudio(document) {
            applyAudioMix()
            // A fade from or to black changes the picture too.
            if previous.affectsPicture(document) { rebuildPreview() }
        } else if previous.affectsPicture(document) {
            rebuildPreview()
        }
    }

    /// The preview is the export, one frame at a time: the same composer draws
    /// both, so what is watched here cannot disagree with what is written.
    /// Rebuilt after a beat so dragging a slider does not thrash it.
    fileprivate func rebuildPreview() {
        previewTask?.cancel()
        // While an area is being drawn the stage shows the recording as
        // captured; whatever changed meanwhile is drawn when the drawing ends.
        guard duration > 0, sourceSize.width > 0, !isPickingBlurArea, !isAimingZoom else { return }
        previewTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self, let item = self.player.currentItem else { return }
            let composition = await self.previewComposition(of: item.asset, timeMap: self.timeMap)
            guard !Task.isCancelled else { return }
            item.videoComposition = composition
        }
    }

    /// While an area is drawn the picture has nothing over it. Several files cannot be shown that way: they are
    /// fitted into one frame, and no more.
    private func fitReelAsCaptured() {
        guard let item = player.currentItem, RecorderReel.isNeeded(document, timeMap: timeMap) else { return }
        previewTask?.cancel()
        previewTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let composition = await self.previewComposition(of: item.asset, timeMap: self.timeMap, asCaptured: true)
            guard !Task.isCancelled else { return }
            item.videoComposition = composition
        }
    }

    /// The edit as it is now, drawn over `asset`. Nil when it draws nothing.
    private func previewComposition(of asset: AVAsset, timeMap: RecorderTimeMap,
                                    asCaptured: Bool = false) async -> AVVideoComposition? {
        guard sourceSize.width > 0 else { return nil }
        var reel: RecorderReel?
        if RecorderReel.isNeeded(document, timeMap: timeMap) {
            reel = await RecorderReel.load(document, base: sourceAsset.url, folder: take.folder)
            guard reel != nil else { return nil }
        }
        let frameRate = reel?.frameRate ?? sourceFrameRate
        // While an area is drawn the recording is shown as captured, which with several files still needs them
        // fitted into one frame.
        let plan = asCaptured ? nil : RecorderComposer.makePlan(document: document,
                                                                track: pointerTrack,
                                                                sourceSize: sourceSize,
                                                                frameRate: frameRate,
                                                                duration: duration,
                                                                timeMap: timeMap,
                                                                transcript: .load(for: document.captions,
                                                                                  in: take.folder))
        let composer = plan.map { RecorderComposer(plan: $0) }
        guard composer != nil || reel != nil else { return nil }
        let duration = duration, sourceSize = sourceSize
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        return await RecorderComposer.videoComposition(
            track: videoTrack,
            asset: asset,
            duration: CMTime(seconds: duration, preferredTimescale: 600),
            frameRate: frameRate,
            composer: composer,
            sourceSize: sourceSize,
            outputSize: composer?.canvasSize ?? reel?.frameSize ?? sourceSize,
            timeMap: timeMap,
            reel: reel)
    }

    func undo() {
        guard let previous = history.undo(document) else { return }
        apply(previous)
    }

    func redo() {
        guard let next = history.redo(document) else { return }
        apply(next)
    }

    private func apply(_ next: RecorderEditDocument) {
        let previous = document
        suppressUndo = true
        document = next
        suppressUndo = false
        player.isMuted = false
        persist()
        applyEffects(from: previous)
        // Undoing words or a crop leaves the moment being looked at on screen.
        if isImported, !previous.affectsTiming(document), previous.masterFile == document.masterFile { return }
        // Parts have no single beginning to go back to; the rebuild keeps the playhead.
        if !document.parts.isEmpty || previous.exportSpeed != document.exportSpeed { return }
        seek(to: trim.start)
    }

    func applyLook(_ look: RecorderEditDocument.Look) {
        document = document.applying(look).restoringAutomaticZooms(
            clicks: pointerTrack.clicks,
            typingTimes: typingTimes,
            duration: duration)
    }

    func applyPreset(_ preset: RecorderEditPreset) {
        guard !isUpdatingPreset, duration > 0 else { return }
        guard let images = preset.images, !images.isEmpty else {
            finishApplyingPreset(preset)
            return
        }
        isUpdatingPreset = true
        let store = RecorderPresetImageStore()
        let take = self.take
        let duration = self.duration
        Task { @MainActor [weak self] in
            let restored = await Task.detached(priority: .userInitiated) {
                store.restore(images, into: take, duration: duration)
            }.value
            guard let self else { return }
            self.isUpdatingPreset = false
            guard let restored else {
                self.reportPresetImageFailure()
                return
            }
            var prepared = preset
            prepared.images = restored
            self.finishApplyingPreset(prepared)
        }
    }

    private func finishApplyingPreset(_ preset: RecorderEditPreset) {
        document = preset.applying(to: document)
            .restoringAutomaticZooms(clicks: pointerTrack.clicks,
                                     typingTimes: typingTimes,
                                     duration: duration)
            .sanitized(duration: duration)
        if let selectedImageID, !document.images.contains(where: { $0.id == selectedImageID }) {
            self.selectedImageID = nil
        }
    }

    func savePreset(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isUpdatingPreset else { return }
        isUpdatingPreset = true
        let snapshot = document
        let store = RecorderPresetImageStore()
        Task { @MainActor [weak self] in
            let images = await Task.detached(priority: .userInitiated) {
                store.capture(snapshot.images)
            }.value
            guard let self else {
                if let images { store.remove(images) }
                return
            }
            self.isUpdatingPreset = false
            guard let images else {
                self.reportPresetImageFailure()
                return
            }
            var prepared = snapshot
            prepared.images = images
            self.loadEditPresets()
            if !self.savePreset(named: clean, document: prepared) {
                store.remove(images)
                self.reportPresetImageFailure()
            }
        }
    }

    private func savePreset(named name: String, document: RecorderEditDocument) -> Bool {
        var presets = editPresets
        if let index = presets.firstIndex(where: {
            $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) {
            presets[index] = RecorderEditPreset(id: presets[index].id,
                                                name: name, document: document)
        } else {
            presets.append(RecorderEditPreset(name: name, document: document))
            presets = Array(presets.suffix(12))
        }
        return persistEditPresets(presets)
    }

    func removePreset(_ preset: RecorderEditPreset) {
        guard !isUpdatingPreset else { return }
        loadEditPresets()
        _ = persistEditPresets(editPresets.filter { $0.id != preset.id })
    }

    private func loadEditPresets() {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.recorderEditorPresets),
              let presets = try? JSONDecoder().decode([RecorderEditPreset].self, from: data)
        else { return }
        editPresets = Array(presets.suffix(12))
    }

    private func persistEditPresets(_ presets: [RecorderEditPreset]) -> Bool {
        guard let data = try? JSONEncoder().encode(presets) else { return false }
        UserDefaults.standard.set(data, forKey: DefaultsKey.recorderEditorPresets)
        let retainedPaths = Set(presets.flatMap { $0.images ?? [] }.map(\.path))
        let retiredImages = editPresets.flatMap { $0.images ?? [] }
            .filter { !retainedPaths.contains($0.path) }
        editPresets = presets
        DispatchQueue.global(qos: .utility).async {
            RecorderPresetImageStore().remove(retiredImages)
        }
        return true
    }

    private func reportPresetImageFailure() {
        QuickToolHUD.show(icon: "photo",
                         message: FeatureStrings.recorder(L10n.shared.language).imageImportFailed)
    }

    /// The edit lives next to the master, so reopening a recording finds it
    /// exactly as it was left.
    fileprivate func persist() {
        guard let data = document.encoded() else { return }
        try? data.write(to: take.editURL, options: .atomic)
    }

    /// The picture as it is shown: the recording after its turns and flips.
    var stageSize: CGSize {
        document.orientation.outputSize(for: sourceSize)
    }

    /// The size the current preset will write, for THIS recording.
    /// The whole picture, background included, before any size is picked.
    private var exportCanvas: CGSize {
        guard sourceSize.width > 0 else { return .zero }
        let style = document.resolvedBackdrop
        let padding = style.kind == .none ? 0 : style.padding * 0.18
        return RecorderSupport.canvasSize(source: stageSize,
                                          padding: padding,
                                          aspect: document.resolvedAspect,
                                          cropsToAspect: style.kind == .none)
    }

    /// Current, and the standard sizes below this picture.
    var qualityChoices: [RecorderSupport.Quality] { RecorderSupport.Quality.choices(for: exportCanvas) }

    /// The size in force.
    var quality: RecorderSupport.Quality {
        qualityChoices.contains(document.resolvedQuality) ? document.resolvedQuality : .current
    }

    var exportSize: CGSize {
        let canvas = exportCanvas
        guard canvas.width > 0 else { return .zero }
        return RecorderSupport.outputSize(source: canvas, quality: document.resolvedQuality)
    }

    // MARK: - Crop position

    /// Only a crop that cuts the picture has a part to choose: an imported take,
    /// a shape other than original, and no backdrop, which frames the whole picture.
    var canPositionCrop: Bool {
        isImported && document.resolvedAspect != .original && document.resolvedBackdrop.kind == .none
    }

    var isCropCentred: Bool { document.cropFocusX == 0.5 && document.cropFocusY == 0.5 }

    /// The canvas and the card as the composer draws them, in the same units,
    /// so a drag on the stage is measured against what the export keeps.
    private var cropGeometry: (canvas: CGSize, card: CGSize) {
        let canvas = RecorderSupport.canvasSize(source: stageSize, padding: 0,
                                                aspect: document.resolvedAspect, cropsToAspect: true)
        let card = RecorderSupport.cardRect(canvas: canvas, source: stageSize,
                                            padding: 0, fillsCanvas: true)
        return (canvas, card.size)
    }

    var cropCanvasSize: CGSize { cropGeometry.canvas }

    private var isMovingCrop = false

    /// A drag on the picture moves the kept part. The translation counts from
    /// where the drag began, so each step starts from the document at that
    /// moment. The whole drag is one undo step, taken by `endCropMove`.
    func moveCrop(by translation: CGSize, displayedSize: CGSize) {
        guard canPositionCrop else { return }
        if !isMovingCrop {
            isMovingCrop = true
            pause()
            beginSeparateStep()
        }
        let start = history.open ?? document
        let geometry = cropGeometry
        let focus = RecorderSupport.cropFocus(after: translation,
                                              from: CGPoint(x: start.cropFocusX, y: start.cropFocusY),
                                              displayed: displayedSize,
                                              canvas: geometry.canvas,
                                              card: geometry.card)
        var next = document
        next.cropFocusX = Double(focus.x)
        next.cropFocusY = Double(focus.y)
        guard next != document else { return }
        applyDuringInteraction(next)
        rebuildPreview()
    }

    /// End of a crop drag: one undo entry, one save, one preview.
    func endCropMove() {
        isMovingCrop = false
        commitZoomEdit()
    }

    /// Puts the kept part back in the middle, as one undo step.
    func centreCrop() {
        guard canPositionCrop, !isCropCentred else { return }
        var next = document
        next.cropFocusX = 0.5
        next.cropFocusY = 0.5
        document = next
    }

    // MARK: - Video tools

    /// Turns or flips the picture. Blur areas turn with it, so each keeps
    /// covering the same part of the picture. Imports only: a recording's
    /// pointer and zoom tracks are measured in the picture's original frame.
    func orient(_ step: RecorderOrientation.Step) {
        guard isImported, duration > 0 else { return }
        document = document.applyingOrientationStep(step)
    }

    /// The video the person picks to add to the end. Nil when they cancel.
    static func chooseClip(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = prompt
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// Adds a video to the take and puts it among the parts: at the end, or at the join nearest the playhead.
    /// The file is copied as it is, so nothing is encoded, and the original is only read.
    func addClip(at url: URL, atEnd: Bool = false) {
        guard !isJoining, duration > 0 else { return }
        let output = take.folder.appendingPathComponent(RecorderClip.newFileName(extension: url.pathExtension))
        let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard RecorderTakeStore.canImport(fileSize: bytes,
                                          availableBytes: RecorderTakeStore.shared.freeBytes(at: take.folder))
        else {
            joinFailed = true
            return
        }
        joinFailed = false
        isJoining = true
        joinTask = Task { @MainActor [weak self] in
            let added = await Task.detached(priority: .userInitiated) { () -> (Double, Bool)? in
                guard (try? FileManager.default.copyItem(at: url, to: output)) != nil else { return nil }
                let asset = AVURLAsset(url: output)
                guard let video = try? await asset.loadTracks(withMediaType: .video).first,
                      let range = try? await video.load(.timeRange),
                      range.duration.seconds >= RecorderTimeline.minimumSegment else { return nil }
                let sound = await RecorderAudioSource.tracks(in: asset)
                return (range.duration.seconds, !sound.isEmpty)
            }.value
            guard let self, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: output)
                return
            }
            self.joinTask = nil
            self.isJoining = false
            guard let (length, hasSound) = added else {
                try? FileManager.default.removeItem(at: output)
                self.joinFailed = true
                return
            }
            let clip = RecorderClip(file: output.lastPathComponent, start: 0, duration: length)
            self.insert(clip, shown: length, hasSound: hasSound, atEnd: atEnd)
        }
    }

    /// A card with words on it, put at the join nearest the playhead.
    func addCard(text: String) {
        guard duration > 0 else { return }
        let card = RecorderClip(kind: .card, start: 0, duration: RecorderClip.cardCapacity, text: text,
                                background: .black)
        insert(card, shown: RecorderClip.cardLength, hasSound: false, atEnd: false)
    }

    /// A picture that holds the screen for a while, copied into the take.
    func addStill(at url: URL) {
        guard duration > 0, RecorderCardRenderer.load(url, maxPixel: 16) != nil else {
            joinFailed = true
            return
        }
        let output = take.folder.appendingPathComponent(RecorderClip.newFileName(extension: url.pathExtension))
        let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard RecorderTakeStore.canImport(fileSize: bytes,
                                          availableBytes: RecorderTakeStore.shared.freeBytes(at: take.folder)),
              (try? FileManager.default.copyItem(at: url, to: output)) != nil
        else {
            joinFailed = true
            return
        }
        joinFailed = false
        let still = RecorderClip(kind: .still, file: output.lastPathComponent, start: 0,
                                 duration: RecorderClip.cardCapacity)
        insert(still, shown: RecorderClip.cardLength, hasSound: false, atEnd: false)
    }

    func setCard(_ id: UUID, text: String? = nil, background: RecorderTextOverlay.Palette? = nil) {
        guard let index = document.reel.firstIndex(where: { $0.id == id }) else { return }
        var next = document
        if let text { next.reel[index].text = String(text.prefix(200)) }
        if let background { next.reel[index].background = background }
        document = next
    }

    func setCardLength(_ index: Int, to seconds: Double) {
        guard let next = document.lasting(part: index, seconds, duration: duration) else { return }
        pause()
        endDrag()
        document = next
    }

    /// The card or still the `index`th part shows.
    func drawnClip(ofPart index: Int) -> RecorderClip? {
        let parts = timelineParts
        guard parts.indices.contains(index), let clip = document.clip(at: parts[index].start), clip.kind != .movie
        else { return nil }
        return clip
    }

    /// One step of undo: the clip on the reel and the part that shows it.
    func insert(_ clip: RecorderClip, shown: Double, hasSound: Bool, atEnd: Bool) {
        let index: Int
        if atEnd {
            index = timelineParts.count
        } else {
            let map = document.asParts(duration: duration).finishedTimeMap(duration: duration)
            index = map.segments.filter { ($0.outputStart.seconds + $0.outputEnd) / 2 < currentTime }.count
        }
        guard var next = document.inserting(clip, shown: shown, at: index, duration: duration) else {
            joinFailed = true
            return
        }
        // A clip's own sound is heard even where the take had none, whose switch was never on.
        if hasSound, baseAudioSources.isEmpty { next.document.keepsSystemAudio = true }
        pause()
        endDrag()
        document = next.document
        selectPart(next.part)
        // The playhead goes to what was just put in.
        if let index = selectedPartIndex, timeMap.segments.indices.contains(index) {
            seekOutput(to: timeMap.segments[index].outputStart.seconds)
        }
    }

    static func choosePicture(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = prompt
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// How the `index`th part arrives from the one before it.
    func setTransition(_ index: Int, to kind: RecorderTimeline.Transition.Kind?) {
        guard let next = document.transitioning(part: index, kind, duration: duration) else { return }
        pause()
        endDrag()
        document = next
    }

    // MARK: - Cutting

    /// The stretch of the recording picked out on the filmstrip, waiting to be
    /// removed. In the recording's own time, like everything else.
    @Published var cutSelection: ClosedRange<Double>?

    func setCutSelection(_ range: ClosedRange<Double>?) {
        guard let range else {
            cutSelection = nil
            return
        }
        let lower = max(0, min(range.lowerBound, duration))
        let upper = max(0, min(range.upperBound, duration))
        guard upper - lower >= RecorderTimeline.minimumCut else {
            cutSelection = nil
            return
        }
        cutSelection = lower...upper
    }

    /// Picks a first part to cut, for the ends on the film to be dragged from.
    func beginCut() {
        guard duration > 0 else { return }
        pause()
        selectZoom(nil)
        selectLaneItem(.text, id: nil)
        selectLaneItem(.image, id: nil)
        selectLaneItem(.blur, id: nil)
        selectedPartID = nil
        setCutSelection(LuskoVideoEditPlan.firstCut(playhead: sourceTime, kept: cutBounds(around: sourceTime)))
    }

    /// The picture follows the end being dragged, so a cut lands on the moment.
    func moveCutEdge(_ edge: RecorderTimeline.Edge, to seconds: Double, shortest: Double) {
        guard let cutSelection else { return }
        let moved = LuskoVideoEditPlan.moving(edge, of: cutSelection, to: seconds,
                                              shortest: max(shortest, RecorderTimeline.minimumCut),
                                              inside: cutBounds(around: (cutSelection.lowerBound + cutSelection.upperBound) / 2))
        setCutSelection(moved)
        seek(to: edge == .start ? moved.lowerBound : moved.upperBound)
    }

    func moveCut(to start: Double) {
        guard let cutSelection else { return }
        let moved = LuskoVideoEditPlan.sliding(cutSelection, to: start,
                                               inside: cutBounds(around: (cutSelection.lowerBound + cutSelection.upperBound) / 2))
        setCutSelection(moved)
        seek(to: moved.lowerBound)
    }

    var canCutSelection: Bool {
        guard let cutSelection else { return false }
        if !document.parts.isEmpty { return document.cutting(cutSelection, duration: duration) != nil }
        // Never let a cut take the whole recording with it.
        let trim = document.trim(duration: duration)
        var proposed = document.cuts
        proposed.append(RecorderTimeline.Cut(start: cutSelection.lowerBound,
                                             end: cutSelection.upperBound))
        let left = RecorderTimeline.outputDuration(
            trim: trim,
            cuts: RecorderTimeline.normalized(cuts: proposed, duration: duration))
        return left >= RecorderTimeline.minimumSegment
    }

    func cutSelectedRange() {
        guard let range = cutSelection, canCutSelection else { return }
        if !document.parts.isEmpty { return cutFromParts(range) }
        beginSeparateStep()
        var next = document
        next.cuts.append(RecorderTimeline.Cut(start: range.lowerBound, end: range.upperBound))
        next.cuts = RecorderTimeline.normalized(cuts: next.cuts, duration: duration)
        applyDuringInteraction(next)
        cutSelection = nil
        commitZoomEdit()
        rebuildComposition()
        seek(to: range.lowerBound)
    }

    /// Puts back the cut a seam belongs to, for whoever cut one piece too many.
    func restoreCut(at time: Double) {
        guard let index = document.cuts.firstIndex(where: {
            time >= $0.start - 0.15 && time <= $0.end + 0.15
        }) else { return }
        beginSeparateStep()
        var next = document
        next.cuts.remove(at: index)
        applyDuringInteraction(next)
        commitZoomEdit()
        rebuildComposition()
    }

    // MARK: - Zooms

    @Published var selectedZoomID: UUID? {
        didSet { if selectedZoomID != oldValue { endAiming() } }
    }
    /// A drag is one edit, not one per mouse-moved: the document changes
    /// freely while the finger is down and the whole thing lands on the undo
    /// stack once, when it is let go.
    private func beginInteraction() {
        history.begin(document)
    }

    /// The same, for a change that is a step of its own.
    private func beginSeparateStep() {
        history.beginSeparately(document)
    }

    /// What a new zoom inherits, so the second one matches the first without
    /// anybody setting anything.
    private var lastZoomAmount: Double?

    var selectedZoom: RecorderTimeline.ZoomSegment? {
        guard let selectedZoomID else { return nil }
        return zoom(selectedZoomID)
    }

    var canCreateAutomaticZooms: Bool {
        !RecorderTimeline.generatedSegments(
            clicks: pointerTrack.clicks,
            typingTimes: typingTimes,
            duration: duration,
            amount: document.zoomAmount).isEmpty
    }

    func setAutomaticZoomEnabled(_ enabled: Bool) {
        var next = document
        next.zoomEnabled = enabled
        if enabled {
            next = next.restoringAutomaticZooms(clicks: pointerTrack.clicks,
                                                typingTimes: typingTimes,
                                                duration: duration)
        }
        document = next
    }

    func setTypingZoomEnabled(_ enabled: Bool) {
        var next = document
        next.zoomsOnTyping = enabled
        next.zoomSegments = RecorderTimeline.generatedSegments(
            clicks: pointerTrack.clicks,
            typingTimes: enabled ? typingTrack.times : [],
            duration: duration,
            amount: RecorderSupport.sanitizedZoomAmount(next.zoomAmount))
        next.zoomEnabled = true
        next.zoomsGenerated = true
        document = next
    }

    func zoom(_ id: UUID) -> RecorderTimeline.ZoomSegment? {
        document.zoomSegments.first { $0.id == id }
    }

    func selectZoom(_ id: UUID?) {
        selectedZoomID = id
    }

    /// The first set of zooms a recording gets, from its own clicks. Done once
    /// and remembered as done, so reopening never writes over hand edits,
    /// including the edit of having deleted them all.
    private func generateZoomsIfNeeded() {
        guard !document.zoomsGenerated, duration > 0 else { return }
        var next = document.restoringAutomaticZooms(clicks: pointerTrack.clicks,
                                                    typingTimes: typingTimes,
                                                    duration: duration)
        next.zoomsGenerated = true
        suppressUndo = true
        document = next
        suppressUndo = false
        persist()
    }

    func addZoom(at time: Double) {
        guard duration > 0,
              let slot = RecorderTimeline.slotForNewSegment(at: time,
                                                            existing: document.zoomSegments,
                                                            duration: duration)
        else { return }
        beginSeparateStep()
        let segment = RecorderTimeline.ZoomSegment(
            start: slot.start,
            end: slot.end,
            amount: lastZoomAmount ?? RecorderSupport.sanitizedZoomAmount(document.zoomAmount))
        var next = document
        next.zoomSegments.append(segment)
        next.zoomEnabled = true
        next.zoomsGenerated = true
        applyDuringInteraction(next)
        selectLaneItem(.zoom, id: segment.id)
        commitZoomEdit()
    }

    func moveZoom(_ id: UUID, to start: Double) {
        guard let segment = zoom(id) else { return }
        beginInteraction()
        var next = document
        let moved = RecorderTimeline.moved(segment,
                                           to: start,
                                           among: next.zoomSegments,
                                           duration: duration)
        next.zoomSegments = next.zoomSegments.map { $0.id == id ? moved : $0 }
        applyDuringInteraction(next)
    }

    func resizeZoom(_ id: UUID, edge: RecorderTimeline.Edge, to time: Double) {
        guard let segment = zoom(id) else { return }
        beginInteraction()
        var next = document
        let resized = RecorderTimeline.resized(segment,
                                               edge: edge,
                                               to: time,
                                               among: next.zoomSegments,
                                               duration: duration)
        next.zoomSegments = next.zoomSegments.map { $0.id == id ? resized : $0 }
        applyDuringInteraction(next)
    }

    func setSelectedZoomAmount(_ amount: Double) {
        guard let id = selectedZoomID else { return }
        beginInteraction()
        var next = document
        next.zoomSegments = next.zoomSegments.map { segment -> RecorderTimeline.ZoomSegment in
            guard segment.id == id else { return segment }
            var copy = segment
            copy.amount = RecorderSupport.sanitizedZoomAmount(amount)
            return copy
        }
        lastZoomAmount = RecorderSupport.sanitizedZoomAmount(amount)
        applyDuringInteraction(next)
    }

    /// Where a hand-aimed zoom looks. Nil puts it back on following the
    /// pointer, which is what an automatic one does.
    func setSelectedZoomFocus(_ focus: CGPoint?) {
        guard let id = selectedZoomID else { return }
        defer { if focus == nil { endAiming() } }
        beginSeparateStep()
        var next = document
        next.zoomSegments = next.zoomSegments.map { segment -> RecorderTimeline.ZoomSegment in
            guard segment.id == id else { return segment }
            var copy = segment
            copy.focusX = focus.map { min(1, max(0, Double($0.x))) }
            copy.focusY = focus.map { min(1, max(0, Double($0.y))) }
            return copy
        }
        applyDuringInteraction(next)
        commitZoomEdit()
    }

    func removeSelectedZoom() {
        guard let id = selectedZoomID else { return }
        beginSeparateStep()
        var next = document
        next.zoomSegments.removeAll { $0.id == id }
        applyDuringInteraction(next)
        selectedZoomID = nil
        commitZoomEdit()
    }

    /// Puts every zoom back the way the clicks would have made them, for
    /// whoever edited themselves into a corner.
    func regenerateZooms() {
        guard duration > 0 else { return }
        beginSeparateStep()
        var next = document
        next.zoomSegments = RecorderTimeline.generatedSegments(
            clicks: pointerTrack.clicks,
            typingTimes: typingTimes,
            duration: duration,
            amount: RecorderSupport.sanitizedZoomAmount(document.zoomAmount))
        next.zoomEnabled = true
        next.zoomsGenerated = true
        applyDuringInteraction(next)
        selectedZoomID = nil
        commitZoomEdit()
    }

    /// True while the next click on the picture sets where the selected zoom
    /// looks, instead of playing or pausing.
    @Published private(set) var isAimingZoom = false {
        didSet { if isAimingZoom { fitReelAsCaptured() } }
    }

    func beginAiming() {
        guard selectedZoomID != nil else { return }
        pause()
        endPickingBlurArea()
        previewTask?.cancel()
        player.currentItem?.videoComposition = nil
        isAimingZoom = true
    }

    func endAiming() {
        guard isAimingZoom else { return }
        isAimingZoom = false
        rebuildPreview()
    }

    /// A click on the stage, turned into a spot in the recorded area's own
    /// 0...1 space so a later change of shape or quality cannot invalidate it.
    func aim(at location: CGPoint, in viewSize: CGSize) {
        defer { endAiming() }
        guard let point = RecorderSupport.unitPoint(at: location,
                                                    in: viewSize,
                                                    sourceSize: stageSize),
              point.x >= 0, point.x <= 1, point.y >= 0, point.y <= 1
        else { return }
        setSelectedZoomFocus(point)
    }

    private func applyDuringInteraction(_ next: RecorderEditDocument) {
        suppressUndo = true
        document = next
        suppressUndo = false
    }

    /// End of a drag: one undo entry for the whole thing, one save, one
    /// rebuild of the preview.
    func commitZoomEdit() {
        guard history.commit(document) else { return }
        persist()
        rebuildPreview()
    }

    // MARK: - Lanes

    /// Every lane speaks the same language to the view, so there is one set of
    /// gestures to learn and one implementation to keep right.
    @Published var selectedTextID: UUID?
    /// A text just added to an opened file, whose field takes the typing at
    /// once. The field lets go of it when it has.
    @Published var newTextID: UUID?
    @Published var selectedImageID: UUID?
    @Published var selectedBlurID: UUID?

    var selectedText: RecorderTextOverlay? {
        guard let selectedTextID else { return nil }
        return document.texts.first { $0.id == selectedTextID }
    }

    var selectedImage: RecorderImageOverlay? {
        guard let selectedImageID else { return nil }
        return document.images.first { $0.id == selectedImageID }
    }

    var selectedBlur: RecorderBlurRegion? {
        guard let selectedBlurID else { return nil }
        return document.blurs.first { $0.id == selectedBlurID }
    }

    func laneItems(_ kind: RecorderZoomLane.Kind) -> [RecorderZoomLane.Item] {
        switch kind {
        case .zoom:
            return document.zoomSegments.map {
                RecorderZoomLane.Item(id: $0.id,
                                      start: $0.start,
                                      end: $0.end,
                                      label: String(format: "%.1f×", locale: MetricFormat.locale,
                                                    $0.amount),
                                      glyph: $0.followsPointer ? "\u{2197}" : "\u{25C9}")
            }
        case .text:
            return document.texts.map {
                RecorderZoomLane.Item(id: $0.id,
                                      start: $0.start,
                                      end: $0.end,
                                      label: String($0.text.prefix(18)),
                                      glyph: "T")
            }
        case .image:
            return document.images.map {
                RecorderZoomLane.Item(id: $0.id,
                                      start: $0.start,
                                      end: $0.end,
                                      label: String(URL(fileURLWithPath: $0.path)
                                        .deletingPathExtension().lastPathComponent.prefix(18)),
                                      glyph: "\u{25A3}")
            }
        case .blur:
            let label = FeatureStrings.recorder(L10n.shared.language).blurLaneLabel
            return document.blurs.map {
                RecorderZoomLane.Item(id: $0.id,
                                      start: $0.start,
                                      end: $0.end,
                                      label: label,
                                      glyph: "\u{25A6}")
            }
        }
    }

    func laneSelection(_ kind: RecorderZoomLane.Kind) -> UUID? {
        switch kind {
        case .zoom: return selectedZoomID
        case .text: return selectedTextID
        case .image: return selectedImageID
        case .blur: return selectedBlurID
        }
    }

    func selectLaneItem(_ kind: RecorderZoomLane.Kind, id: UUID?) {
        switch kind {
        case .zoom:
            selectedZoomID = id
        case .text:
            selectedTextID = id
        case .image:
            selectedImageID = id
        case .blur:
            selectedBlurID = id
        }
        if id != nil {
            cutSelection = nil
            selectedPartID = nil
            if kind != .zoom { selectedZoomID = nil }
            if kind != .text { selectedTextID = nil }
            if kind != .image { selectedImageID = nil }
            if kind != .blur { selectedBlurID = nil }
        }
        // Drawing an area belongs to the blur that was selected; once that
        // selection is gone, so is the drawing.
        if selectedBlurID == nil { endPickingBlurArea() }
    }

    func addLaneItem(_ kind: RecorderZoomLane.Kind, at time: Double) {
        switch kind {
        case .zoom: addZoom(at: time)
        case .text: addText(at: time)
        case .image: addImage(at: time)
        case .blur: addBlur(at: time)
        }
    }

    func moveLaneItem(_ kind: RecorderZoomLane.Kind, id: UUID, to start: Double) {
        switch kind {
        case .zoom: moveZoom(id, to: start)
        case .text: moveBlock(\.texts, id: id, to: start)
        case .image: moveBlock(\.images, id: id, to: start)
        case .blur: moveBlock(\.blurs, id: id, to: start)
        }
    }

    /// A block keeps its length wherever it is dropped, and never hangs off
    /// the end of the recording.
    private func moveBlock<Block: RecorderTimelineBlock>(
        _ blocks: WritableKeyPath<RecorderEditDocument, [Block]>,
        id: UUID,
        to start: Double) {
        guard let block = document[keyPath: blocks].first(where: { $0.id == id }) else { return }
        beginInteraction()
        let span = block.duration
        let clamped = max(0, min(start, duration - span))
        var next = document
        next[keyPath: blocks] = next[keyPath: blocks].map { item -> Block in
            guard item.id == id else { return item }
            var copy = item
            copy.start = clamped
            copy.end = clamped + span
            return copy
        }
        applyDuringInteraction(next)
    }

    func resizeLaneItem(_ kind: RecorderZoomLane.Kind,
                        id: UUID,
                        edge: RecorderTimeline.Edge,
                        to time: Double) {
        switch kind {
        case .zoom: resizeZoom(id, edge: edge, to: time)
        case .text: resizeBlock(\.texts, id: id, edge: edge, to: time)
        case .image: resizeBlock(\.images, id: id, edge: edge, to: time)
        case .blur: resizeBlock(\.blurs, id: id, edge: edge, to: time)
        }
    }

    /// Either end can be dragged past the other only until the block would
    /// stop being a block, which is what keeps a lane grabbable.
    private func resizeBlock<Block: RecorderTimelineBlock>(
        _ blocks: WritableKeyPath<RecorderEditDocument, [Block]>,
        id: UUID,
        edge: RecorderTimeline.Edge,
        to time: Double) {
        guard let block = document[keyPath: blocks].first(where: { $0.id == id }) else { return }
        beginInteraction()
        var next = document
        next[keyPath: blocks] = next[keyPath: blocks].map { item -> Block in
            guard item.id == id else { return item }
            var copy = item
            switch edge {
            case .start: copy.start = max(0, min(time, block.end - 0.4))
            case .end: copy.end = min(duration, max(time, block.start + 0.4))
            }
            return copy
        }
        applyDuringInteraction(next)
    }

    func removeSelectedLaneItem(_ kind: RecorderZoomLane.Kind) {
        switch kind {
        case .zoom: removeSelectedZoom()
        case .text: removeSelectedText()
        case .image: removeSelectedImage()
        case .blur: removeSelectedBlur()
        }
    }

    // MARK: - Text

    func addText(at time: Double) {
        guard duration > 0 else { return }
        beginSeparateStep()
        let start = max(0, min(time, max(0, duration - 0.4)))
        let overlay = RecorderTextOverlay(
            text: FeatureStrings.recorder(L10n.shared.language).textPlaceholder,
            start: start,
            end: min(duration, start + RecorderTextOverlay.defaultLength))
        var next = document
        next.texts.append(overlay)
        applyDuringInteraction(next)
        selectLaneItem(.text, id: overlay.id)
        commitZoomEdit()
        guard isImported else { return }
        // A text fades in, so the moment it starts at does not show it yet.
        pause()
        seek(to: min(overlay.start + RecorderTextOverlay.fade, (overlay.start + overlay.end) / 2))
        newTextID = overlay.id
    }

    func updateSelectedText(_ change: (inout RecorderTextOverlay) -> Void) {
        guard let id = selectedTextID else { return }
        beginInteraction()
        var next = document
        next.texts = next.texts.map { item -> RecorderTextOverlay in
            guard item.id == id else { return item }
            var copy = item
            change(&copy)
            return copy
        }
        applyDuringInteraction(next)
        // The words show on the picture while they are typed.
        if isImported { rebuildPreview() }
    }

    func removeSelectedText() {
        guard let id = selectedTextID else { return }
        beginSeparateStep()
        var next = document
        next.texts.removeAll { $0.id == id }
        applyDuringInteraction(next)
        selectedTextID = nil
        commitZoomEdit()
    }

    // MARK: - Image

    /// A picture is picked straight away: an empty block on a lane would say
    /// nothing, and choosing the file is the first thing anyone does anyway.
    ///
    /// It runs to the end of the recording the way a blur does, because a mark
    /// of your own is normally meant to stay on the whole video.
    func addImage(at time: Double) {
        guard duration > 0, let url = Self.chooseImage() else { return }
        let take = take
        Task { @MainActor [weak self] in
            let imported = await Task.detached(priority: .userInitiated) {
                RecorderTakeStore.shared.importImage(at: url, into: take)
            }.value
            guard let self else {
                if let imported {
                    try? FileManager.default.removeItem(at: imported.deletingLastPathComponent())
                }
                return
            }
            guard let imported else {
                QuickToolHUD.show(icon: "photo",
                                 message: FeatureStrings.recorder(L10n.shared.language).imageImportFailed)
                return
            }
            self.beginSeparateStep()
            let start = max(0, min(time, max(0, self.duration - 0.4)))
            let overlay = RecorderImageOverlay(path: imported.path, start: start, end: self.duration)
            var next = self.document
            next.images.append(overlay)
            self.applyDuringInteraction(next)
            self.selectLaneItem(.image, id: overlay.id)
            self.commitZoomEdit()
        }
    }

    /// Only a file the person picked themselves, and only one the system can
    /// copy into the recording. Decoding happens with the import off the UI thread.
    private static func chooseImage() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url
        else { return nil }
        return url
    }

    func updateSelectedImage(_ change: (inout RecorderImageOverlay) -> Void) {
        guard let id = selectedImageID else { return }
        beginInteraction()
        var next = document
        next.images = next.images.map { item -> RecorderImageOverlay in
            guard item.id == id else { return item }
            var copy = item
            change(&copy)
            return copy
        }
        applyDuringInteraction(next)
    }

    func removeSelectedImage() {
        guard let id = selectedImageID else { return }
        beginSeparateStep()
        var next = document
        next.images.removeAll { $0.id == id }
        applyDuringInteraction(next)
        selectedImageID = nil
        commitZoomEdit()
    }

    // MARK: - Blur

    /// True while a drag on the picture draws the selected blur's area,
    /// instead of playing or pausing.
    @Published var isPickingBlurArea = false {
        didSet { if isPickingBlurArea { fitReelAsCaptured() } }
    }

    /// A new blur runs to the end of the recording: a name on screen at this
    /// moment is usually still there later, and a hidden thing that comes
    /// back is worse than a blur that stayed a beat too long.
    func addBlur(at time: Double) {
        guard duration > 0 else { return }
        beginSeparateStep()
        let start = max(0, min(time, max(0, duration - 0.4)))
        let region = RecorderBlurRegion(start: start, end: document.end(ofPictureAt: start, duration: duration))
        var next = document
        next.blurs.append(region)
        applyDuringInteraction(next)
        selectLaneItem(.blur, id: region.id)
        commitZoomEdit()
        beginPickingBlurArea()
    }

    /// Drawing the area happens over the recording as it was captured: no
    /// zoom, no background, nothing between the drag and the pixels it is
    /// meant to cover.
    func beginPickingBlurArea() {
        guard selectedBlurID != nil else { return }
        pause()
        endAiming()
        previewTask?.cancel()
        player.currentItem?.videoComposition = nil
        isPickingBlurArea = true
    }

    func endPickingBlurArea() {
        guard isPickingBlurArea else { return }
        isPickingBlurArea = false
        rebuildPreview()
    }

    /// The two corners of a drag on the stage, turned into the recorded
    /// picture's own space. A drag that leaves the picture is clamped to its
    /// edge; one too small to be an area leaves the blur where it was.
    func pickBlurArea(from first: CGPoint, to second: CGPoint, in viewSize: CGSize) {
        defer { endPickingBlurArea() }
        guard let id = selectedBlurID,
              let start = RecorderSupport.unitPoint(at: first, in: viewSize,
                                                    sourceSize: stageSize),
              let end = RecorderSupport.unitPoint(at: second, in: viewSize,
                                                  sourceSize: stageSize),
              let rect = RecorderBlurRegion.normalizedRect(from: start, to: end)
        else { return }
        beginSeparateStep()
        var next = document
        next.blurs = next.blurs.map { item -> RecorderBlurRegion in
            guard item.id == id else { return item }
            return RecorderBlurRegion(id: item.id, start: item.start, end: item.end, rect: rect,
                                      strength: item.strength)
        }
        applyDuringInteraction(next)
        commitZoomEdit()
    }

    func setSelectedBlurStrength(_ strength: Int) {
        guard let id = selectedBlurID else { return }
        let level = ScreenshotSupport.BlurStrength.sanitized(strength)
        guard document.blurs.first(where: { $0.id == id })?.strength != level else { return }
        beginInteraction()
        var next = document
        next.blurs = next.blurs.map { item -> RecorderBlurRegion in
            guard item.id == id else { return item }
            var copy = item
            copy.strength = level
            return copy
        }
        applyDuringInteraction(next)
    }

    func removeSelectedBlur() {
        guard let id = selectedBlurID else { return }
        isPickingBlurArea = false
        beginSeparateStep()
        var next = document
        next.blurs.removeAll { $0.id == id }
        applyDuringInteraction(next)
        selectedBlurID = nil
        commitZoomEdit()
    }

    // MARK: - Background

    /// The saved looks are the SAME list the screenshot tool keeps, so a
    /// background built once is available in both places.
    @Published private(set) var backdropPresets: [ScreenshotSupport.BackdropStyle] = []

    var backdropStyle: ScreenshotSupport.BackdropStyle {
        get { document.resolvedBackdrop }
        set {
            var next = document
            let sanitized = newValue.sanitized()
            next.backdrop = sanitized.kind == .none ? "" : sanitized.encoded()
            document = next
        }
    }

    var showsBackdrop: Bool { document.resolvedBackdrop.kind != .none }

    func loadBackdropPresets() {
        backdropPresets = ScreenshotSupport.decodedBackdropPresets(
            UserDefaults.standard.string(forKey: DefaultsKey.screenshotBackdropPresets))
    }

    func saveCurrentBackdropAsPreset() {
        let style = backdropStyle.sanitized()
        guard style.kind != .none, style.kind != .preset else { return }
        var snapshot = style
        // A saved look is the look, not this recording's sliders.
        snapshot.padding = 0.5
        snapshot.cornerRadius = 0.1
        snapshot.blur = 0
        guard !backdropPresets.contains(where: {
            var candidate = $0
            candidate.padding = 0.5
            candidate.cornerRadius = 0.1
            candidate.blur = 0
            return candidate == snapshot
        }) else { return }
        backdropPresets = Array((backdropPresets + [snapshot])
            .suffix(ScreenshotSupport.backdropPresetLimit))
        persistPresets()
    }

    func removeBackdropPreset(at index: Int) {
        guard backdropPresets.indices.contains(index) else { return }
        backdropPresets.remove(at: index)
        persistPresets()
    }

    private func persistPresets() {
        UserDefaults.standard.set(ScreenshotSupport.encodedBackdropPresets(backdropPresets),
                                  forKey: DefaultsKey.screenshotBackdropPresets)
    }

    // MARK: - Export

    private var exporter: RecorderExporter?
    private var shareTask: Task<Void, Never>?

    func export(_ output: RecorderExporter.Output,
                to destination: URL,
                rememberDestination: Bool = true,
                completion: @escaping (RecorderExporter.Failure?) -> Void) {
        guard !isExporting else { return }
        pause()
        isExporting = true
        exportProgress = 0
        exportPhase = .saving
        let exporter = RecorderExporter()
        self.exporter = exporter
        let document = document
        let take = take
        Task { @MainActor [weak self] in
            let failure = await exporter.export(take: take,
                                                document: document,
                                                output: output,
                                                to: destination) { value in
                DispatchQueue.main.async { [weak self] in
                    self?.exportProgress = value
                }
            }
            guard let self else { return }
            self.isExporting = false
            self.exporter = nil
            if failure == nil, rememberDestination { self.lastExportedURL = destination }
            completion(failure)
        }
    }

    func share(_ duration: RecordingShareDuration,
               completion: @escaping (Result<RecordingShareRecord, ShareFailure>) -> Void) {
        guard !isExporting else { return }
        pause()
        isExporting = true
        exportProgress = 0
        exportPhase = .compressing
        let exporter = RecorderExporter()
        self.exporter = exporter
        let document = document
        let take = take
        shareTask = Task { @MainActor [weak self] in
            let result = await exporter.exportForSharing(
                take: take,
                document: document) { value in
                    DispatchQueue.main.async { [weak self] in
                        self?.exportProgress = value
                    }
                }
            guard let self else {
                result.artifact?.discard()
                return
            }
            if let failure = result.failure {
                self.finishSharing()
                switch failure {
                case .cancelled:
                    completion(.failure(.cancelled))
                case .tooLargeForSharing:
                    completion(.failure(.tooLarge))
                default:
                    completion(.failure(.failed))
                }
                return
            }
            guard let artifact = result.artifact else {
                self.finishSharing()
                completion(.failure(.failed))
                return
            }
            if Task.isCancelled {
                artifact.discard()
                self.finishSharing()
                completion(.failure(.cancelled))
                return
            }
            self.exportPhase = .uploading
            self.exportProgress = 1
            do {
                let record = try await RecordingShareService.shared.createLink(
                    artifact: artifact,
                    duration: duration)
                self.finishSharing()
                completion(.success(record))
            } catch {
                self.finishSharing()
                completion(.failure(Task.isCancelled ? .cancelled : .failed))
            }
        }
    }

    private func finishSharing() {
        isExporting = false
        exporter = nil
        shareTask = nil
    }

    func cancelExport() {
        exporter?.cancel()
        shareTask?.cancel()
    }
}

/// Owns the editor window. Same shape as the screenshot editor so the two
/// read as the same product: one dark surface, a band of actions at the top,
/// and the work in the middle.
final class RecorderEditorController: NSObject, NSWindowDelegate {
    private let model: RecorderEditorModel
    private var window: NSWindow?
    private var keyMonitor: Any?
    /// True once at least one file has been written from this recording. A
    /// recording that produced something can be closed without a question; one
    /// that produced nothing asks first, because closing throws it away.
    private var exported = false
    /// The edit as it was in the last file written. An opened file changed
    /// again since then still has something to lose.
    private var written: RecorderEditDocument?
    private var confirmedClose = false
    /// Set by the actions that delete the video on purpose.
    private var deletesTake = false
    /// Opened from the kept videos.
    private let wasKept: Bool

    private var keepsOnClose: Bool {
        LuskoKeptEditPolicy.keepsOnClose(retention: LuskoKeptEditDefaults.retention(), wasKept: wasKept,
                                         imported: model.isImported, edited: model.canUndo)
    }

    /// The recording this window owns, so the sweep can tell a folder somebody
    /// is still working in from one a crash left behind.
    var takeID: UUID { model.take.id }

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(L10n.shared.language)
    }

    private var shareStrings: RecorderShareStrings {
        FeatureStrings.recorderShare(L10n.shared.language)
    }

    /// The words for a file that was opened, where a recording's would be wrong.
    private var fileStrings: LuskoEditFileStrings { LuskoEditFileStrings(language: L10n.shared.language) }
    private var videoStrings: LuskoVideoEditStrings { .for(L10n.shared.language) }

    private var hudIcon: String { model.isImported ? "film" : "record.circle" }
    private var failedMessage: String { model.isImported ? videoStrings.exportFailed : strings.exportFailed }
    private var copiedMessage: String { model.isImported ? videoStrings.copied : strings.copiedHUD }

    init(take: RecorderTakeStore.Take) {
        RecorderTakeStore.shared.hold(take)
        wasKept = RecorderTakeStore.shared.isKept(take)
        // Dated again, so a crash while it is open does not leave it looking old.
        if wasKept { RecorderTakeStore.shared.keep(take) }
        model = RecorderEditorModel(take: take)
        super.init()
        _ = Self.asksBeforeQuittingDuringSave
    }

    /// Once, with the first editor: nothing can be saving before one exists.
    /// The question rides the quit hook the app already asks, and the saves are
    /// only stopped once the quit is certain.
    private static let asksBeforeQuittingDuringSave: Void = {
        LuskoCloudQuitHook.others.append {
            MainActor.assumeIsolated {
                RecorderSavesInProgress.shared.shouldCancelQuit(keepSaving: askToKeepSaving)
            }
        }
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                   object: nil, queue: nil) { _ in
            RecorderSavesInProgress.shared.abandonAll()
        }
    }()

    @MainActor
    private static func askToKeepSaving() -> Bool {
        let words = LuskoVideoEditStrings.for(L10n.shared.language)
        let alert = NSAlert()
        alert.messageText = words.quitWhileSavingTitle
        alert.informativeText = words.quitWhileSavingMessage
        alert.alertStyle = .warning
        alert.addButton(withTitle: words.keepSaving)
        alert.addButton(withTitle: words.quitAnyway)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func show() {
        let content = RecorderEditorView(model: model, controller: self)
        let host = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: host)
        window.title = model.originalName ?? strings.editorTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // Dark like every other picture editor, and like the sibling tool.
        window.appearance = NSAppearance(named: .darkAqua)
        // Dragging inside the window moves the trim handles, never the window.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]

        let visible = NSScreen.pointerVisibleFrame.size
        let width = min(max(1060, visible.width * 0.7), visible.width - 60)
        let height = min(max(600, visible.height * 0.68), visible.height - 80)
        window.setContentSize(CGSize(width: width.rounded(), height: height.rounded()))
        window.contentMinSize = CGSize(width: 940, height: 560)
        window.center()

        self.window = window
        installKeyMonitor()
        bringForward()
        if LuskoKeptEditDefaults.retention() == nil { askWhetherToKeep(in: window) }
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    /// Asked over the first editor, before anything can be lost. No button answers to Return.
    private func askWhetherToKeep(in window: NSWindow) {
        let words = LuskoKeptEditStrings.for(L10n.shared.language)
        let choices: [(String, LuskoEditRetention)] = [(words.askTwoWeeks, .twoWeeks),
                                                       (words.askUntilDeleted, .untilDeleted),
                                                       (words.askNever, .never)]
        let alert = NSAlert()
        alert.messageText = words.askTitle
        alert.informativeText = words.askMessage
        for (title, _) in choices { alert.addButton(withTitle: title).keyEquivalent = "" }
        alert.beginSheetModal(for: window) { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard choices.indices.contains(index) else { return }
            LuskoKeptEditDefaults.store(choices[index].1)
        }
    }

    // MARK: - Actions

    func saveVideo() {
        run(.video, to: saveDestination(fileExtension: "mp4"))
    }

    func saveGIF() {
        run(.gif, to: saveDestination(fileExtension: "gif"))
    }

    /// A recording is named after the moment, an opened file after itself.
    private func saveDestination(fileExtension: String) -> URL {
        let dated = ScreenRecorderService.saveDestination(strings: strings, fileExtension: fileExtension)
        let usual = dated.deletingLastPathComponent()
        return namedAfterOriginal(in: LuskoVideoEditPlan.folder(for: model.originalName, from: model.originalFolder,
                                                                options: LuskoEditFileDefaults.load(), otherwise: usual) {
            FileManager.default.isWritableFile(atPath: $0.path)
        }, fileExtension: fileExtension) ?? dated
    }

    private func namedAfterOriginal(in folder: URL, fileExtension: String) -> URL? {
        guard let originalName = model.originalName else { return nil }
        return LuskoVideoEditPlan.copy(of: originalName, in: folder, word: fileStrings.editedWord,
                                       fileExtension: fileExtension) {
            FileManager.default.fileExists(atPath: $0.path)
                || Self.beingWritten.contains($0.path.lowercased())
        }
    }

    /// Copies still on their way to disk. A long export has no file under its
    /// name until it is done, and a second window must not pick the same one.
    private static var beingWritten: Set<String> = []
    private var writing: URL?

    private func startWriting(_ destination: URL) {
        writing = destination
        Self.beingWritten.insert(destination.path.lowercased())
    }

    private func finishWriting() {
        if let writing { Self.beingWritten.remove(writing.path.lowercased()) }
        writing = nil
    }

    func saveVideoAs() {
        guard let window else { return }
        let suggested = saveDestination(fileExtension: "mp4")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.directoryURL = suggested.deletingLastPathComponent()
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.run(.video, to: url)
        }
    }

    func chooseSaveFolder() {
        guard let window else { return }
        let savesLikePictures = model.originalFolder != nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            if savesLikePictures {
                var options = LuskoEditFileDefaults.load()
                options.place = .folder
                options.folder = url.path
                LuskoEditFileDefaults.save(options)
            } else {
                UserDefaults.standard.set(url.path, forKey: DefaultsKey.recorderSaveFolder)
            }
        }
    }

    func copyVideo() {
        copyVideoAndDelete(false)
    }

    func copyGIF() {
        guard let destination = copyDestination(fileExtension: "gif") else {
            QuickToolHUD.show(icon: hudIcon, message: failedMessage)
            return
        }
        let (icon, failed, copied) = (hudIcon, failedMessage, copiedMessage)
        run(.gif, to: destination, rememberDestination: false) { url in
            // A long recording's GIF takes a while to check, so it goes on
            // the pasteboard's own lane instead of the main thread.
            GeneralPasteboardAccess.shared.async({
                RecorderGIFClipboard.publish(fileURL: url)
            }) { published in
                guard published else {
                    NSSound.beep()
                    QuickToolHUD.show(icon: icon, message: failed)
                    return
                }
                QuickToolHUD.show(icon: "doc.on.doc", message: copied)
            }
        }
    }

    func copyAndDelete() {
        copyVideoAndDelete(true)
    }

    func share(_ duration: RecordingShareDuration,
               completion: @escaping (RecordingShareRecord) -> Void) {
        model.share(duration) { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(record):
                completion(record)
            case .failure(.cancelled):
                break
            case .failure(.tooLarge):
                NSSound.beep()
                QuickToolHUD.show(icon: "link", message: self.shareStrings.tooLarge)
            case .failure(.failed):
                NSSound.beep()
                QuickToolHUD.show(icon: "link", message: self.shareStrings.failed)
            }
        }
    }

    private func copyVideoAndDelete(_ deletesRecording: Bool) {
        guard let destination = copyDestination(fileExtension: "mp4") else {
            QuickToolHUD.show(icon: hudIcon, message: failedMessage)
            return
        }
        run(.video, to: destination, rememberDestination: false) { [weak self] url in
            guard let self else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.writeObjects([url as NSURL]) else {
                NSSound.beep()
                QuickToolHUD.show(icon: self.hudIcon, message: self.failedMessage)
                return
            }
            pasteboard.declareVorssaintSource()
            QuickToolHUD.show(icon: "doc.on.doc", message: self.copiedMessage)
            if deletesRecording {
                self.deletesTake = true
                self.confirmedClose = true
                self.window?.close()
            }
        }
    }

    func saveCurrentPreset() {
        guard let window else { return }
        let field = NSTextField(string: "")
        field.placeholderString = strings.presetNamePlaceholder
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        let alert = NSAlert()
        alert.messageText = strings.savePreset
        alert.accessoryView = field
        alert.addButton(withTitle: strings.saveButton)
        alert.addButton(withTitle: strings.cancelButton)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.model.savePreset(named: field.stringValue)
        }
    }

    private func copyDestination(fileExtension: String) -> URL? {
        let manager = FileManager.default
        guard let base = manager.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let bundleID = Bundle.main.bundleIdentifier
        else { return nil }
        let folder = base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Copied Recordings", isDirectory: true)
        guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil
        else { return nil }
        if let files = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let cutoff = Date().addingTimeInterval(-24 * 3600)
            for file in files where (try? file.resourceValues(
                forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture < cutoff {
                try? manager.removeItem(at: file)
            }
        }
        if let copy = namedAfterOriginal(in: folder, fileExtension: fileExtension) { return copy }
        let name = ScreenshotSupport.fileName(prefix: strings.fileNamePrefix,
                                              date: Date(), fileExtension: fileExtension)
        let unique = ScreenshotSupport.uniqueFileName(name) { candidate in
            manager.fileExists(atPath: folder.appendingPathComponent(candidate).path)
        }
        return folder.appendingPathComponent(unique)
    }

    private func run(_ output: RecorderExporter.Output,
                     to destination: URL,
                     rememberDestination: Bool = true,
                     onSuccess: ((URL) -> Void)? = nil) {
        guard !model.isExporting else { return }
        startWriting(destination)
        let document = model.document
        model.export(output, to: destination, rememberDestination: rememberDestination) {
            [weak self] failure in
            guard let self else { return }
            self.finishWriting()
            switch failure {
            case nil:
                // The window stays: exports are slow and plural, and a person
                // who just made a video often wants the GIF of it too.
                self.exported = true
                self.written = document
                RecentCaptureService.shared.recordRecording(at: destination)
                if let onSuccess {
                    onSuccess(destination)
                } else {
                    QuickToolHUD.show(
                        icon: self.hudIcon,
                        message: String(format: self.strings.savedHUDFormat,
                                        destination.deletingLastPathComponent().lastPathComponent))
                }
            case .cancelled:
                break
            case .stalled:
                NSSound.beep()
                QuickToolHUD.show(icon: self.hudIcon, message: self.fileStrings.saveStalled)
            default:
                NSSound.beep()
                QuickToolHUD.show(icon: self.hudIcon, message: self.failedMessage)
            }
        }
    }

    /// Throwing the recording away, or closing a window that never produced a
    /// file, is the same act: the recording only exists here.
    func discard() {
        askBeforeLosingTheRecording { [weak self] in
            self?.deletesTake = true
            self?.confirmedClose = true
            self?.window?.close()
        }
    }

    private func askBeforeLosingTheRecording(_ confirmed: @escaping () -> Void) {
        guard let window else { return }
        model.pause()
        if model.isImported { return askBeforeLosingTheEdits(in: window, confirmed) }
        let alert = NSAlert()
        alert.messageText = strings.discardTitle
        alert.informativeText = exported ? strings.discardSavedMessage : strings.discardMessage
        alert.alertStyle = .warning
        alert.addButton(withTitle: strings.discardButton)
        alert.addButton(withTitle: strings.cancelButton)
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            confirmed()
        }
    }

    /// An opened file is still where it was, so only the edits are at stake.
    private func askBeforeLosingTheEdits(in window: NSWindow, _ confirmed: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = fileStrings.closeTitle
        alert.informativeText = fileStrings.closeMessage
        alert.addButton(withTitle: fileStrings.saveCopy)
        alert.addButton(withTitle: fileStrings.closeAnyway)
        alert.addButton(withTitle: fileStrings.cancel)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.run(.video, to: self.saveDestination(fileExtension: "mp4")) { url in
                    QuickToolHUD.show(icon: self.hudIcon,
                                      message: self.fileStrings.saved(url.lastPathComponent))
                    confirmed()
                }
            case .alertSecondButtonReturn:
                confirmed()
            default:
                break
            }
        }
    }

    // MARK: - Window

    /// A video that is kept closes straight away. Otherwise one that was never
    /// saved asks before it disappears, and one that was saved just closes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if model.isExporting {
            model.cancelExport()
        }
        guard !confirmedClose, !keepsOnClose else { return true }
        if model.isImported {
            // An opened file nobody changed has nothing to lose.
            if !model.canUndo || model.document == written { return true }
        } else if exported {
            return true
        }
        askBeforeLosingTheRecording { [weak self] in
            self?.confirmedClose = true
            self?.window?.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        model.pause()
        model.cancelExport()
        finishWriting()
        let retention = LuskoKeptEditDefaults.retention()
        if !deletesTake, keepsOnClose { model.persist() }
        let kept = RecorderTakeStore.shared.finishEditing(model.take, deleting: deletesTake, wasKept: wasKept,
                                                          imported: model.isImported, edited: model.canUndo,
                                                          retention: retention)
        if kept, retention != nil {
            QuickToolHUD.show(icon: hudIcon, message: LuskoKeptEditStrings.for(L10n.shared.language).keptHUD)
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        window = nil
        ScreenRecorderService.shared.editorDidClose(self)
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window,
                  ScreenshotSupport.editorOwnsKeyEvent(
                    eventWindowNumber: event.windowNumber,
                    editorWindowNumber: window.windowNumber,
                    editorIsKey: window.isKeyWindow)
            else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let editsText = window.firstResponder is NSTextView
            // Typing is a step like any other, so the words
            // and what was done before them are undone by the same key. Letters
            // still being composed are the input method's own.
            if editsText, Int(event.keyCode) == kVK_ANSI_Z,
               flags == .command || flags == [.command, .shift],
               (window.firstResponder as? NSTextView)?.hasMarkedText() == false {
                flags == .command ? self.model.undo() : self.model.redo()
                return nil
            }
            if editsText,
               !(flags == .command && Int(event.keyCode) == kVK_ANSI_S),
               !(flags == [.command, .shift] && Int(event.keyCode) == kVK_ANSI_S) {
                return event
            }
            // While a line is being said again, no key edits, saves or deletes anything; Esc gives it up.
            if self.model.retakeSession.isBusy {
                if flags.isEmpty {
                    if Int(event.keyCode) == kVK_Escape { self.model.retakeSession.cancel() }
                    return nil
                }
                let editing = [kVK_ANSI_B, kVK_ANSI_S, kVK_ANSI_Z, kVK_ANSI_C]
                return editing.contains(Int(event.keyCode)) ? nil : event
            }
            if flags == .command {
                switch Int(event.keyCode) {
                case kVK_ANSI_B:
                    self.model.split()
                    return nil
                case kVK_ANSI_S:
                    self.saveVideo()
                    return nil
                case kVK_ANSI_Z:
                    self.model.undo()
                    return nil
                case kVK_ANSI_C:
                    self.copyVideo()
                    return nil
                default:
                    return event
                }
            }
            if flags == [.command, .shift], Int(event.keyCode) == kVK_ANSI_Z {
                self.model.redo()
                return nil
            }
            if flags == [.command, .shift], Int(event.keyCode) == kVK_ANSI_S {
                self.saveVideoAs()
                return nil
            }
            if flags == [.command, .option], Int(event.keyCode) == kVK_ANSI_C {
                self.copyAndDelete()
                return nil
            }
            guard flags.isEmpty else { return event }
            switch Int(event.keyCode) {
            case kVK_Space:
                self.model.togglePlay()
                return nil
            case kVK_Delete, kVK_ForwardDelete:
                // Delete means the thing that is selected, and only falls
                // through to throwing the whole recording away when nothing
                // is.
                if self.model.cutSelection != nil {
                    self.model.cutSelectedRange()
                    return nil
                }
                // A selected part never falls through to throwing the recording away,
                // not even when it is the only one and cannot go.
                if self.model.selectedPartIndex != nil {
                    self.model.removeSelectedPart()
                    return nil
                }
                if self.model.selectedZoomID != nil {
                    self.model.removeSelectedZoom()
                    return nil
                }
                if self.model.selectedTextID != nil {
                    self.model.removeSelectedText()
                    return nil
                }
                if self.model.selectedImageID != nil {
                    self.model.removeSelectedImage()
                    return nil
                }
                if self.model.selectedBlurID != nil {
                    self.model.removeSelectedBlur()
                    return nil
                }
                if self.model.isImported { return event }
                self.discard()
                return nil
            case kVK_Escape:
                if self.model.isExporting {
                    self.model.cancelExport()
                    return nil
                }
                if self.model.isAimingZoom {
                    self.model.endAiming()
                    return nil
                }
                if self.model.isPickingBlurArea {
                    self.model.endPickingBlurArea()
                    return nil
                }
                if self.model.isImported, self.model.cutSelection != nil {
                    self.model.setCutSelection(nil)
                    return nil
                }
                if self.model.selectedPartIndex != nil {
                    self.model.selectedPartID = nil
                    return nil
                }
                if self.model.selectedZoomID != nil {
                    self.model.selectZoom(nil)
                    return nil
                }
                if self.model.selectedTextID != nil {
                    self.model.selectLaneItem(.text, id: nil)
                    return nil
                }
                if self.model.selectedImageID != nil {
                    self.model.selectLaneItem(.image, id: nil)
                    return nil
                }
                if self.model.selectedBlurID != nil {
                    self.model.selectLaneItem(.blur, id: nil)
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }
}
