// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Music and voice-over as the edit document keeps them. The sound itself is a copy in the take's folder, named here and never
// given as a path, so an edit can only reach files of its own take and a kept video still has its sound. TEST-LINKED.

import AVFoundation

struct RecorderSoundClip: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        /// Pinned to the finished video: cuts and speed move the picture under it, not the music.
        case music
        /// Pinned to the picture it was spoken over.
        case voice
        /// A sentence said again (RecorderRetake.swift). It covers `start` to `start + length` of the recording, where the
        /// voice track is silent, and follows that picture through cuts and speed.
        case retake
    }

    var id = UUID()
    var kind: Kind
    /// The copy's name in the take's folder.
    var file: String
    /// What the person knows it as.
    var name = ""
    /// Music: seconds into the finished video. Voice: seconds into the recording.
    var start = 0.0
    var fileStart = 0.0
    /// How much of the file plays. The end of the video stops it sooner.
    var length: Double
    var gain = 1.0
    var fadeIn = 0.0
    var fadeOut = 0.0
    var lowersUnderSpeech = false

    static func music(file: String, name: String, length: Double) -> RecorderSoundClip {
        RecorderSoundClip(kind: .music, file: file, name: name, length: length,
                          gain: 0.6, fadeIn: 1, fadeOut: 2, lowersUnderSpeech: true)
    }

    static func voice(file: String, at source: Double, length: Double) -> RecorderSoundClip {
        RecorderSoundClip(kind: .voice, file: file, start: source, length: length, fadeIn: 0.05, fadeOut: 0.05)
    }

    static func retake(file: String, at source: Double, length: Double) -> RecorderSoundClip {
        RecorderSoundClip(kind: .retake, file: file, start: source, length: length)
    }

    /// What decides the composition. Volume and fades are only the mix over it.
    struct Placement: Equatable {
        let id: UUID
        let kind: Kind
        let file: String
        let start, fileStart, length: Double
        let lowersUnderSpeech: Bool
    }

    var placement: Placement {
        Placement(id: id, kind: kind, file: file, start: start, fileStart: fileStart, length: length,
                  lowersUnderSpeech: lowersUnderSpeech)
    }

    // MARK: - Files

    static let fileTypes = ["m4a", "mp3", "wav", "aif", "aiff", "caf", "aac", "mp4", "mov"]

    static func isFileName(_ name: String) -> Bool {
        name.hasPrefix("sound-") && !name.contains("/") && !name.contains("..") && name.count <= 64
            && fileTypes.contains((name as NSString).pathExtension)
    }

    static func newFileName(extension fileExtension: String) -> String {
        "sound-" + String(UUID().uuidString.prefix(8)) + "." + fileExtension.lowercased()
    }

    /// Copies a sound into the take and says how long it is. Nil for a file with no sound this Mac can read; the original is
    /// only read.
    static func importing(_ source: URL, into folder: URL) async -> (file: String, length: Double)? {
        let file = newFileName(extension: source.pathExtension)
        guard isFileName(file) else { return nil }
        let copy = folder.appendingPathComponent(file)
        do { try FileManager.default.copyItem(at: source, to: copy) } catch { return nil }
        guard let length = await length(of: copy) else {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
        return (file, length)
    }

    static func length(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              (try? await asset.load(.isReadable)) == true,
              let range = try? await track.load(.timeRange)
        else { return nil }
        let seconds = range.duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    /// A damaged or hand-edited document drops what cannot be played and keeps the rest in range.
    static func sanitized(_ clips: [RecorderSoundClip]) -> [RecorderSoundClip] {
        var seen = Set<UUID>()
        return clips.compactMap { clip in
            guard isFileName(clip.file), clip.length.isFinite, clip.length > 0, seen.insert(clip.id).inserted else { return nil }
            func time(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
            var next = clip
            next.start = time(clip.start)
            next.fileStart = time(clip.fileStart)
            next.gain = RecorderSupport.sanitizedAudioGain(clip.gain)
            next.fadeIn = min(clip.length, time(clip.fadeIn))
            next.fadeOut = min(clip.length, time(clip.fadeOut))
            return next
        }
    }
}
