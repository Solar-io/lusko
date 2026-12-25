// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import CoreGraphics

/// The saves still on their way to disk, so a quit can ask before it stops them.
final class RecorderSavesInProgress {
    static let shared = RecorderSavesInProgress()

    private let lock = NSLock()
    private var running: [ObjectIdentifier: (exporter: RecorderExporter, partial: URL)] = [:]

    var isEmpty: Bool { lock.withLock { running.isEmpty } }

    func began(_ exporter: RecorderExporter, writing partial: URL) {
        lock.withLock { running[ObjectIdentifier(exporter)] = (exporter, partial) }
    }

    func ended(_ exporter: RecorderExporter) {
        lock.withLock { running[ObjectIdentifier(exporter)] = nil }
    }

    /// True when a save is running and the person chose to let it finish.
    func shouldCancelQuit(keepSaving: () -> Bool) -> Bool {
        !isEmpty && keepSaving()
    }

    /// For a quit that goes ahead: stops every save and removes what it had
    /// written so far, which the process would not live to clean up. A file
    /// already at the destination is left as it was.
    func abandonAll() {
        for save in lock.withLock({ Array(running.values) }) {
            save.exporter.cancel()
            try? FileManager.default.removeItem(at: save.partial)
        }
    }
}

/// Writes the finished file: reads the master, applies the edit and encodes.
///
/// Deliberately AVAssetReader into AVAssetWriter rather than an export
/// session: it is the only route that gives real control over the encoder
/// settings and the output size, and it keeps peak memory flat, because the
/// pixel buffer pool recycles instead of growing with the length of the clip.
final class RecorderExporter {

    final class ShareArtifact {
        let fileURL: URL

        fileprivate init(fileURL: URL) {
            self.fileURL = fileURL
        }

        func discard() {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    enum Output {
        case video
        case gif
    }

    enum Failure: Error, Equatable {
        case noVideo
        case readFailed
        case writeFailed
        case tooLargeForSharing
        case invalidShareArtifact
        case cancelled
        /// The reader or writer stopped moving and the save was given up on.
        case stalled
    }

    /// Flipped from the main thread and read from the writer queues, so a
    /// cancel lands within a frame instead of at the end of the file.
    private let cancelled = Cancellation()

    func cancel() {
        cancelled.cancel()
    }

    /// How long a video save may go without a single sample before it fails.
    var stallLimit: TimeInterval = 120
    /// Tests only: runs before each picture is read, to hold the reader still.
    var beforeVideoSample: (() -> Void)?

    // MARK: - Entry

    func export(take: RecorderTakeStore.Take,
                document: RecorderEditDocument,
                output: Output,
                to destination: URL,
                progress: @escaping (Double) -> Void) async -> Failure? {
        let asset = AVURLAsset(url: take.masterURL(named: document.masterFile))
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
              let durationTime = try? await asset.load(.duration)
        else { return .noVideo }

        let duration = CMTimeGetSeconds(durationTime)
        let trim = document.trim(duration: duration)
        guard trim.duration > 0 else { return .noVideo }
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let sourceSize = RecorderSupport.videoGeometry(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform).size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return .noVideo }
        let frameRate = Int(((try? await videoTrack.load(.nominalFrameRate)) ?? 60).rounded())

        // The file is written beside the destination and only takes its place
        // once it is whole. Save as can be pointed at a recording that already
        // exists, and a cancel or a failure halfway through must leave that
        // recording where it is instead of taking it down with the attempt.
        let staged = RecorderSupport.stagingURL(for: destination)
        defer { try? FileManager.default.removeItem(at: staged) }
        RecorderSavesInProgress.shared.began(self, writing: staged)
        defer { RecorderSavesInProgress.shared.ended(self) }
        let failure: Failure?
        switch output {
        case .video:
            failure = await exportVideo(asset: asset,
                                        videoTrack: videoTrack,
                                        pointerURL: take.pointerURL,
                                        document: document,
                                        trim: trim,
                                        sourceSize: sourceSize,
                                        frameRate: RecorderSupport.sanitizedFrameRate(frameRate),
                                        to: staged,
                                        progress: progress)
        case .gif:
            failure = await exportGIF(asset: asset,
                                      videoTrack: videoTrack,
                                      pointerURL: take.pointerURL,
                                      document: document,
                                      sourceSize: sourceSize,
                                      to: staged,
                                      progress: progress)
        }
        if let failure { return failure }
        // Finalizing the video or GIF can finish after a cancellation arrives.
        // The destination must still be kept until that last chance to cancel.
        guard !cancelled.isCancelled else { return .cancelled }
        guard RecorderSupport.commitExport(from: staged, to: destination) else {
            return .writeFailed
        }
        return nil
    }

    /// Produces the only artifact the sharing service accepts. There is no
    /// file picker or generic URL entry point: this file can only come from a
    /// take owned by the recorder and the current edit document.
    func exportForSharing(take: RecorderTakeStore.Take,
                          document: RecorderEditDocument,
                          progress: @escaping (Double) -> Void) async
        -> (artifact: ShareArtifact?, failure: Failure?) {
        guard RecorderTakeStore.shared.owns(take) else {
            return (nil, .invalidShareArtifact)
        }
        let asset = AVURLAsset(url: take.masterURL(named: document.masterFile))
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
              let durationTime = try? await asset.load(.duration)
        else { return (nil, .noVideo) }

        let duration = CMTimeGetSeconds(durationTime)
        let trim = document.trim(duration: duration)
        guard trim.duration > 0 else { return (nil, .noVideo) }
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? .zero
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let sourceSize = RecorderSupport.videoGeometry(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform).size
        guard sourceSize.width > 0, sourceSize.height > 0 else {
            return (nil, .noVideo)
        }
        let frameRate = RecorderSupport.sanitizedFrameRate(
            Int(((try? await videoTrack.load(.nominalFrameRate)) ?? 60).rounded()))
        guard let directory = Self.shareDirectory() else { return (nil, .writeFailed) }
        let destination = directory
            .appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension("mp4")

        var bitRateScale = 1.0
        for _ in 0..<3 {
            try? FileManager.default.removeItem(at: destination)
            let failure = await exportVideo(asset: asset,
                                            videoTrack: videoTrack,
                                            pointerURL: take.pointerURL,
                                            document: document,
                                            trim: trim,
                                            sourceSize: sourceSize,
                                            frameRate: frameRate,
                                            sharingBitRateScale: bitRateScale,
                                            to: destination,
                                            progress: progress)
            if let failure {
                try? FileManager.default.removeItem(at: destination)
                return (nil, failure)
            }
            let bytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes <= RecordingSharingSupport.maximumUploadBytes {
                guard await Self.isValidShareArtifact(destination, in: directory) else {
                    try? FileManager.default.removeItem(at: destination)
                    return (nil, .invalidShareArtifact)
                }
                progress(1)
                return (ShareArtifact(fileURL: destination), nil)
            }
            guard let retry = RecordingSharingSupport.retryScale(current: bitRateScale,
                                                                  actualBytes: bytes) else {
                break
            }
            bitRateScale = retry
        }
        try? FileManager.default.removeItem(at: destination)
        return (nil, .tooLargeForSharing)
    }

    // MARK: - Video

    private func exportVideo(asset: AVURLAsset,
                             videoTrack: AVAssetTrack,
                             pointerURL: URL,
                             document: RecorderEditDocument,
                             trim: RecorderSupport.Trim,
                             sourceSize: CGSize,
                             frameRate: Int,
                             sharingBitRateScale: Double? = nil,
                             to destination: URL,
                             progress: @escaping (Double) -> Void) async -> Failure? {
        let duration = document.reelDuration(base: CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero))
        let folder = pointerURL.deletingLastPathComponent()
        let track = RecorderPointerTrack.decoded(try? Data(contentsOf: pointerURL))
        // The parts shown become one continuous asset first, so the reader
        // never has to know that a piece was taken out of the middle.
        let map = document.finishedTimeMap(duration: duration)
        // Asked of the sources the file really has: the switch for one it lacks
        // stays on, and would write a silent track after the other was muted.
        var reel: RecorderReel?
        if RecorderReel.isNeeded(document, timeMap: map) {
            guard let loaded = await RecorderReel.load(document, base: asset.url, folder: folder) else {
                return .readFailed
            }
            reel = loaded
        }
        let frameRate = reel.map(\.frameRate) ?? frameRate
        var sources = reel?.audioSources ?? []
        if reel == nil { sources = Set(await RecorderAudioSource.tracks(in: asset).keys) }
        let keepsSourceAudio = sources
            .contains { RecorderComposition.volume(of: $0, in: document) > 0 }
        // A retake is the voice: with all of the take's sound off it goes too.
        let sounds = document.sounds.filter { $0.gain > 0 && ($0.kind != .retake || keepsSourceAudio) }
        let keepsAnyAudio = keepsSourceAudio || !sounds.isEmpty
        guard let result = await RecorderComposition.build(from: asset,
                                                           timeMap: map,
                                                           includesAudio: keepsSourceAudio,
                                                           sounds: sounds,
                                                           soundFolder: folder,
                                                           reel: reel),
              let timelineVideos = try? await result.asset.loadTracks(withMediaType: .video),
              let timelineVideo = timelineVideos.first
        else { return .readFailed }
        // Never saved without a sound the person added.
        guard result.sounds.missing.isEmpty else { return .readFailed }
        // Sound that changes speed is rendered first, so the reader below never has to.
        let stretched = FileManager.default.temporaryDirectory.appendingPathComponent("lusko-stretch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: stretched) }
        if keepsAnyAudio {
            guard (try? FileManager.default.createDirectory(at: stretched, withIntermediateDirectories: true)) != nil,
                  await RecorderAudioStretch.render(result.asset, into: stretched,
                                                    isCancelled: { [cancelled] in cancelled.isCancelled })
            else { return cancelled.isCancelled ? .cancelled : .readFailed }
        }
        let timeline = result.asset
        let timelineDuration = (try? await timeline.load(.duration)) ?? .zero
        let audioTracks = (try? await timeline.loadTracks(withMediaType: .audio)) ?? []

        let style = document.resolvedBackdrop
        let padding = style.kind == .none ? 0 : style.padding * 0.18
        // The picture the composer draws is the recording after its orientation.
        let pictureSize = document.orientation.outputSize(for: sourceSize)
        let fullCanvas = RecorderSupport.canvasSize(source: pictureSize,
                                                    padding: padding,
                                                    aspect: document.resolvedAspect,
                                                    cropsToAspect: style.kind == .none)
        let regularSize = RecorderSupport.evenSize(CGSize(
            width: fullCanvas.width * document.resolvedQuality.outputScale,
            height: fullCanvas.height * document.resolvedQuality.outputScale))
        let sharingPlan = sharingBitRateScale.flatMap {
            RecordingSharingSupport.encodingPlan(
                duration: timelineDuration.seconds,
                baseSize: regularSize,
                sourceFrameRate: frameRate,
                hasAudio: keepsAnyAudio && !audioTracks.isEmpty,
                bitRateScale: $0)
        }
        if sharingBitRateScale != nil, sharingPlan == nil { return .tooLargeForSharing }
        let outputFrameRate = sharingPlan?.frameRate ?? frameRate
        let outputScale: CGFloat
        if let sharingPlan {
            outputScale = min(1, min(sharingPlan.size.width / max(1, fullCanvas.width),
                                     sharingPlan.size.height / max(1, fullCanvas.height)))
        } else {
            outputScale = document.resolvedQuality.outputScale
        }

        // The export preset is folded into the canvas the composer draws, so
        // the background is rendered at the size it ships at instead of being
        // resampled afterwards.
        let plan = RecorderComposer.makePlan(document: document,
                                             track: track,
                                             sourceSize: sourceSize,
                                             frameRate: outputFrameRate,
                                             duration: duration,
                                             outputScale: outputScale,
                                             timeMap: result.timeMap,
                                             transcript: .load(for: document.captions,
                                                               in: pointerURL.deletingLastPathComponent()))
        let composer = plan.map { RecorderComposer(plan: $0) }
        let outputSize = composer?.canvasSize
            ?? sharingPlan?.size
            ?? RecorderSupport.outputSize(source: RecorderSupport.evenSize(pictureSize),
                                          quality: document.resolvedQuality)
        guard let composition = await RecorderComposer.videoComposition(
            track: timelineVideo,
            asset: timeline,
            duration: timelineDuration,
            frameRate: outputFrameRate,
            composer: composer,
            sourceSize: sourceSize,
            outputSize: outputSize,
            timeMap: result.timeMap,
            reel: reel)
        else { return .readFailed }

        guard let reader = try? AVAssetReader(asset: timeline),
              let writer = try? AVAssetWriter(outputURL: destination, fileType: .mp4)
        else { return .readFailed }
        writer.shouldOptimizeForNetworkUse = sharingPlan != nil

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: timelineVideos,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { return .readFailed }
        reader.add(videoOutput)

        let fade = RecorderFade(document, result.timeMap)
        var audioOutput: AVAssetReaderAudioMixOutput?
        if keepsAnyAudio, !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(
                audioTracks: audioTracks,
                audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ])
            output.audioMix = RecorderComposition.audioMix(trackIDs: result.audioTrackIDs,
                                                           incoming: result.incomingAudioTrackIDs,
                                                           document: document,
                                                           timeMap: result.timeMap,
                                                           sounds: result.sounds,
                                                           fades: false)
            // The fades change the samples, which then have to be this reader's own.
            output.alwaysCopiesSampleData = !fade.isNone
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        let resolved: [String: Any]
        if let sharingPlan {
            resolved = Self.sharingVideoSettings(size: outputSize,
                                                 frameRate: outputFrameRate,
                                                 bitRate: sharingPlan.videoBitRate)
        } else {
            let preferred = Self.videoSettings(size: outputSize,
                                               frameRate: outputFrameRate,
                                               quality: document.resolvedQuality,
                                               codec: .hevc)
            resolved = writer.canApply(outputSettings: preferred, forMediaType: .video)
                && RecorderWriter.hevcEncodes(width: Int(outputSize.width), height: Int(outputSize.height))
                ? preferred
                : Self.videoSettings(size: outputSize,
                                     frameRate: outputFrameRate,
                                     quality: document.resolvedQuality,
                                     codec: .h264)
        }
        guard writer.canApply(outputSettings: resolved, forMediaType: .video) else {
            return .writeFailed
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: resolved)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { return .writeFailed }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: sharingPlan?.audioBitRate ?? 160_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard reader.startReading(), writer.startWriting() else { return .writeFailed }
        writer.startSession(atSourceTime: .zero)

        let expectedFrames = max(1, Int((timelineDuration.seconds
            * Double(outputFrameRate)).rounded()))
        let counter = FrameCounter()
        let frameProgress = ProgressThrottle(progress)

        let watch = StallWatch(limit: stallLimit, cancelled: cancelled) {
            reader.cancelReading()
            writer.cancelWriting()
        }
        let beforeVideoSample = beforeVideoSample
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [cancelled] in
                await Self.pump(input: videoInput,
                                label: "recorder.export.video",
                                cancelled: cancelled,
                                watch: watch) {
                    beforeVideoSample?()
                    return videoOutput.copyNextSampleBuffer()
                } onAppended: {
                    let done = counter.increment()
                    // Weighted so the bar never parks at almost-done while the
                    // sound is still being written. It reaches one when the
                    // file is closed, and not before.
                    frameProgress.report(min(0.9, Double(done) / Double(expectedFrames) * 0.9))
                }
            }
            if let audioInput, let audioOutput {
                group.addTask { [cancelled] in
                    await Self.pump(input: audioInput,
                                    label: "recorder.export.audio",
                                    cancelled: cancelled,
                                    watch: watch) {
                        let sample = audioOutput.copyNextSampleBuffer()
                        if let sample { fade.apply(to: sample) }
                        return sample
                    } onAppended: {}
                }
            }
        }

        // An abandoned reader and writer may still be in use on a stuck thread,
        // so nothing here touches them. The watch cancels them if it returns.
        if watch.stop() {
            try? FileManager.default.removeItem(at: destination)
            if cancelled.isCancelled { return .cancelled }
            // A writer that failed stops asking for samples, which looks the same.
            return writer.status == .failed ? .writeFailed : .stalled
        }
        if cancelled.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            return .cancelled
        }
        let readerStatus = reader.status
        guard readerStatus == .completed else {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            return readerStatus == .failed ? .readFailed : .writeFailed
        }
        progress(0.95)
        // Retimed sound can come out a little longer than the picture, and so can added sound.
        if result.timeMap.changesSpeed || !result.sounds.placed.isEmpty || reel != nil {
            writer.endSession(atSourceTime: result.duration)
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            return .writeFailed
        }
        progress(1)
        return nil
    }

    /// One input drained on its own queue, the way AVFoundation asks: append
    /// while it says it is ready, return when it is not, and let it call back.
    private static func pump(input: AVAssetWriterInput,
                             label: String,
                             cancelled: Cancellation,
                             watch: StallWatch,
                             next: @escaping () -> CMSampleBuffer?,
                             onAppended: @escaping () -> Void) async {
        let queue = DispatchQueue(label: "com.vorssaint." + label, qos: .userInitiated)
        await withCheckedContinuation { continuation in
            let finished = OnceFlag()
            // AVFoundation invokes this callback only on the serial queue above.
            nonisolated(unsafe) let serializedInput = input
            watch.onAbandon {
                if finished.set() { continuation.resume() }
            }
            input.requestMediaDataWhenReady(on: queue) {
                guard watch.enter() else { return }
                defer { watch.leave() }
                while serializedInput.isReadyForMoreMediaData {
                    if cancelled.isCancelled {
                        if finished.set() {
                            serializedInput.markAsFinished()
                            continuation.resume()
                        }
                        return
                    }
                    let sample = next()
                    if watch.moved() { return }
                    guard let buffer = sample else {
                        if finished.set() {
                            serializedInput.markAsFinished()
                            continuation.resume()
                        }
                        return
                    }
                    if serializedInput.append(buffer) {
                        onAppended()
                    } else {
                        if finished.set() {
                            serializedInput.markAsFinished()
                            continuation.resume()
                        }
                        return
                    }
                }
            }
        }
    }

    private static func videoSettings(size: CGSize,
                                      frameRate: Int,
                                      quality: RecorderSupport.Quality,
                                      codec: AVVideoCodecType) -> [String: Any] {
        let width = Int(size.width)
        let height = Int(size.height)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: RecorderSupport.averageBitRate(width: width,
                                                                     height: height,
                                                                     fps: frameRate,
                                                                     quality: quality),
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalDurationKey: quality.keyframeSeconds,
            AVVideoAllowFrameReorderingKey: false,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
    }

    private static func sharingVideoSettings(size: CGSize,
                                             frameRate: Int,
                                             bitRate: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalDurationKey: 4,
                AVVideoAllowFrameReorderingKey: true,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
    }

    private static func shareDirectory() -> URL? {
        let manager = FileManager.default
        guard let cache = manager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = cache
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.vorssaint.utils",
                                    isDirectory: true)
            .appendingPathComponent("Temporary Recording Uploads", isDirectory: true)
        do {
            try manager.createDirectory(at: directory,
                                        withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700],
                                      ofItemAtPath: directory.path)
            let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
            let files = try manager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles])
            for file in files {
                let values = try? file.resourceValues(
                    forKeys: [.contentModificationDateKey, .isRegularFileKey])
                if values?.isRegularFile == true,
                   (values?.contentModificationDate ?? .distantFuture) < cutoff {
                    try? manager.removeItem(at: file)
                }
            }
            return directory
        } catch {
            return nil
        }
    }

    private static func isValidShareArtifact(_ url: URL, in directory: URL) async -> Bool {
        guard url.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL,
              let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              let bytes = values.fileSize,
              bytes > 0,
              bytes <= RecordingSharingSupport.maximumUploadBytes
        else { return false }

        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks),
              tracks.allSatisfy({ $0.mediaType == .video || $0.mediaType == .audio })
        else { return false }
        let video = tracks.filter { $0.mediaType == .video }
        let audio = tracks.filter { $0.mediaType == .audio }
        guard video.count == 1, audio.count <= 1,
              let videoFormats = try? await video[0].load(.formatDescriptions),
              !videoFormats.isEmpty,
              videoFormats.allSatisfy({ CMFormatDescriptionGetMediaSubType($0)
                == kCMVideoCodecType_H264 })
        else { return false }
        if let audioTrack = audio.first {
            guard let audioFormats = try? await audioTrack.load(.formatDescriptions),
                  !audioFormats.isEmpty,
                  audioFormats.allSatisfy({ CMFormatDescriptionGetMediaSubType($0)
                    == kAudioFormatMPEG4AAC })
            else { return false }
        }
        return true
    }

    // MARK: - GIF

    /// Sample the edited timeline and encode it chunk by chunk into a
    /// disk-backed GIF. Decoded frames never exceed one chunk and the encoded
    /// file is not held in memory, however long the recording gets.
    private func exportGIF(asset: AVURLAsset,
                           videoTrack: AVAssetTrack,
                           pointerURL: URL,
                           document: RecorderEditDocument,
                           sourceSize: CGSize,
                           to destination: URL,
                           progress: @escaping (Double) -> Void) async -> Failure? {
        let fps = document.resolvedGIFFrameRate
        let duration = document.reelDuration(base: CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero))
        // The GIF is the same finished video, sampled: the parts shown become
        // one continuous asset first, exactly as the video export does,
        // so a piece taken out of the middle is genuinely absent here too and
        // the composer is asked for frames on the clock it draws in.
        let map = document.finishedTimeMap(duration: duration)
        var reel: RecorderReel?
        if RecorderReel.isNeeded(document, timeMap: map) {
            guard let loaded = await RecorderReel.load(document, base: asset.url,
                                                       folder: pointerURL.deletingLastPathComponent()) else {
                return .readFailed
            }
            reel = loaded
        }
        guard let result = await RecorderComposition.build(from: asset,
                                                           timeMap: map,
                                                           includesAudio: false,
                                                           reel: reel),
              let timelineVideo = try? await result.asset.loadTracks(withMediaType: .video).first
        else { return .readFailed }
        let timeline = result.asset
        let outputDuration = CMTimeGetSeconds((try? await timeline.load(.duration)) ?? .zero)
        let frameCount = RecorderSupport.gifFrameCount(duration: outputDuration, fps: fps)
        guard frameCount > 0 else { return .noVideo }

        // Rendered through the same composer as the video, so a background and
        // a smoothed pointer are in it too.
        var frameRate = Int(((try? await videoTrack.load(.nominalFrameRate)) ?? 60).rounded())
        if let reel { frameRate = reel.frameRate }
        let track = RecorderPointerTrack.decoded(try? Data(contentsOf: pointerURL))
        let plan = RecorderComposer.makePlan(document: document,
                                             track: track,
                                             sourceSize: sourceSize,
                                             frameRate: RecorderSupport.sanitizedFrameRate(frameRate),
                                             duration: duration,
                                             timeMap: result.timeMap,
                                             transcript: .load(for: document.captions,
                                                               in: pointerURL.deletingLastPathComponent()))
        let composer = plan.map { RecorderComposer(plan: $0) }
        let canvas = composer?.canvasSize
            ?? RecorderSupport.evenSize(document.orientation.outputSize(for: sourceSize))
        let size = RecorderSupport.gifOutputSize(source: canvas, size: document.resolvedGIFSize)

        let generator = AVAssetImageGenerator(asset: timeline)
        defer { generator.cancelAllCGImageGeneration() }
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = size
        if composer != nil || reel != nil {
            guard let composition = await RecorderComposer.videoComposition(
                track: timelineVideo,
                asset: timeline,
                duration: (try? await timeline.load(.duration)) ?? .zero,
                frameRate: RecorderSupport.sanitizedFrameRate(frameRate),
                composer: composer,
                sourceSize: sourceSize,
                outputSize: canvas,
                timeMap: result.timeMap,
                reel: reel)
            else { return .readFailed }
            generator.videoComposition = composition
        }

        guard let workspace = try? RecorderGIFWorkspace() else { return .writeFailed }
        defer { workspace.discard() }
        let frameProgress = ProgressThrottle(progress)
        do {
            let writer = try RecorderGIFWriter(url: workspace.fileURL, fps: fps)
            // A frame that does not decode, as in a damaged stretch of an
            // imported movie, repeats the one before it, and frames before
            // the first that decodes take that one, so the animation keeps
            // its length. Only a timeline without a single frame fails, and
            // then the existing destination stays.
            var previous: CGImage?
            var missing = 0
            for index in 0..<frameCount {
                if cancelled.isCancelled { return .cancelled }
                var seconds = min(outputDuration, Double(index) / Double(fps))
                // The last picture of a GIF that fades out is the video's last,
                // which its own slower clock would stop short of.
                if document.closingFade > 0, index == frameCount - 1, index > 0 {
                    seconds = max(seconds, outputDuration
                        - 0.5 / Double(RecorderSupport.sanitizedFrameRate(frameRate)))
                }
                let time = CMTime(seconds: seconds, preferredTimescale: 600)
                let decoded = try? await generator.image(at: time).image
                if cancelled.isCancelled { return .cancelled }
                if let frame = decoded ?? previous {
                    for _ in 0...missing { try writer.append(frame) }
                    missing = 0
                    previous = frame
                } else {
                    missing += 1
                }
                frameProgress.report(min(0.99, Double(index + 1) / Double(frameCount)))
            }
            guard previous != nil else { return .readFailed }
            if cancelled.isCancelled { return .cancelled }
            try writer.finish()
            if cancelled.isCancelled { return .cancelled }
            // Copy the completed file to the destination volume before the
            // entry point's atomic replacement. Both scratch and this staged
            // sibling are removed on error or cancellation.
            try FileManager.default.copyItem(at: workspace.fileURL, to: destination)
        } catch {
            return .writeFailed
        }
        progress(1)
        return nil
    }
}

/// Small thread-safe helpers the export queues share.
/// Gives up on a save whose samples have stopped, as when
/// `copyNextSampleBuffer` never returns. AVFoundation forbids `cancelReading`
/// while that call is running, and `cancelWriting` beside an append, so a stuck
/// save is abandoned rather than cancelled: the pumps are released at once, and
/// the reader and writer are cancelled only when no pump is inside them. A call
/// that never returns keeps them, and its thread, until the app quits.
private final class StallWatch: @unchecked Sendable {
    /// How long a cancel waits for a pump to notice before it gives up too.
    private static let cancelGrace: TimeInterval = 5

    private let lock = NSLock()
    private let limit: TimeInterval
    private let cancelled: Cancellation
    private let timer: DispatchSourceTimer
    private var last = DispatchTime.now()
    private var busy = 0
    private var abandoned = false
    private var releases: [() -> Void] = []
    private var cleanUp: (() -> Void)?

    init(limit: TimeInterval, cancelled: Cancellation, cleanUp: @escaping () -> Void) {
        self.limit = limit
        self.cancelled = cancelled
        self.cleanUp = cleanUp
        timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
    }

    deinit { timer.cancel() }

    func onAbandon(_ release: @escaping () -> Void) {
        let now = lock.withLock { () -> Bool in
            if !abandoned { releases.append(release) }
            return abandoned
        }
        if now { release() }
    }

    /// False once the save is abandoned: the pump must not touch anything.
    func enter() -> Bool {
        lock.withLock {
            guard !abandoned else { return false }
            busy += 1
            return true
        }
    }

    func leave() {
        lock.withLock { busy -= 1 }
        cleanUpIfIdle()
    }

    /// Records a returned read, and says whether it came back too late.
    func moved() -> Bool {
        lock.withLock {
            last = .now()
            return abandoned
        }
    }

    /// Ends the watch after the pumps. True when the save was abandoned.
    func stop() -> Bool {
        timer.cancel()
        return lock.withLock {
            releases = []
            if !abandoned { cleanUp = nil }
            return abandoned
        }
    }

    private func check() {
        let waiting = lock.withLock { () -> [() -> Void] in
            // Uptime, so a Mac that slept does not look like a stall.
            let idle = Double(DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1e9
            let allowed = cancelled.isCancelled ? min(Self.cancelGrace, limit) : limit
            guard !abandoned, idle >= allowed else { return [] }
            abandoned = true
            defer { releases = [] }
            return releases
        }
        guard !waiting.isEmpty else { return }
        timer.cancel()
        cleanUpIfIdle()
        waiting.forEach { $0() }
    }

    private func cleanUpIfIdle() {
        let work = lock.withLock { () -> (() -> Void)? in
            guard abandoned, busy == 0 else { return nil }
            defer { cleanUp = nil }
            return cleanUp
        }
        work?()
    }
}

private final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    func cancel() {
        lock.lock()
        flag = true
        lock.unlock()
    }
}

private final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}

/// Passes progress on at most ten times a second, and only once it has
/// moved by half a percent. Frames are appended far faster than that, and
/// every report redraws the editor on the main thread (#3075).
private final class ProgressThrottle: @unchecked Sendable {
    private static let interval: TimeInterval = 0.1
    private static let step = 0.005
    private let lock = NSLock()
    private let forward: (Double) -> Void
    private var lastValue = 0.0
    private var lastTime = -TimeInterval.infinity

    init(_ forward: @escaping (Double) -> Void) {
        self.forward = forward
    }

    func report(_ value: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard value - lastValue >= Self.step, now - lastTime >= Self.interval else {
            lock.unlock()
            return
        }
        lastValue = value
        lastTime = now
        lock.unlock()
        forward(value)
    }
}

/// Guards the single resume of a continuation: the ready callback can fire
/// again after the last buffer, and resuming twice is a crash.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func set() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !used else { return false }
        used = true
        return true
    }
}
