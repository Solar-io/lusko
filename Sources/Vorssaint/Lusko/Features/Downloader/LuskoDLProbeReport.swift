// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D4. After a download, ask the BUNDLED ffprobe what the file really is, and judge that
// against the profile the user chose (docs/lusko/WPI-DOWNLOADER.md F4, F5). yt-dlp's own idea of
// the result is not trusted: the spike's default pick was AV1 + Opus, which an iPhone cannot play.
//
// Parsed from `ffprobe -v error -print_format json -show_format -show_streams`. The shape is
// pinned by real captured output in Tests/Fixtures/ffprobe-*.json.
//
// An embedded cover picture is a "video" stream with `disposition.attached_pic = 1`. It is not
// video: an audio-only m4a with cover art must pass, and an mp4 with a poster must not be judged
// by its poster. Those streams are kept in the report but excluded from `videoStreams`.
//
// TEST-LINKED and PURE (the runner that launches ffprobe lives in LuskoDLEngine.swift).

import Foundation

struct LuskoDLProbeStream: Equatable, Sendable {
    var index: Int
    var type: String            // video, audio, subtitle, data, ...
    var codec: String?
    var width: Int?
    var height: Int?
    var attachedPicture: Bool
}

struct LuskoDLProbeReport: Equatable, Sendable {
    enum ParseError: Error, Equatable { case notJSON, notAnObject, noStreams }

    var containers: [String]    // format_name split on ",": ["mov","mp4","m4a","3gp","3g2","mj2"]
    var streams: [LuskoDLProbeStream]
    var duration: Double?
    var sizeBytes: Int64?

    /// Real video, not cover art.
    var videoStreams: [LuskoDLProbeStream] { streams.filter { $0.type == "video" && !$0.attachedPicture } }
    var audioStreams: [LuskoDLProbeStream] { streams.filter { $0.type == "audio" } }

    static func parse(_ data: Data) throws -> LuskoDLProbeReport {
        let any: Any
        do { any = try JSONSerialization.jsonObject(with: data) } catch { throw ParseError.notJSON }
        guard let root = any as? [String: Any] else { throw ParseError.notAnObject }
        guard let rawStreams = root["streams"] as? [[String: Any]], !rawStreams.isEmpty else { throw ParseError.noStreams }
        let streams = rawStreams.enumerated().map { offset, s -> LuskoDLProbeStream in
            let disposition = s["disposition"] as? [String: Any]
            return LuskoDLProbeStream(index: (s["index"] as? Int) ?? offset,
                                      type: (s["codec_type"] as? String) ?? "unknown",
                                      codec: (s["codec_name"] as? String)?.lowercased(),
                                      width: s["width"] as? Int, height: s["height"] as? Int,
                                      attachedPicture: (disposition?["attached_pic"] as? Int) == 1)
        }
        let format = root["format"] as? [String: Any]
        let names = ((format?["format_name"] as? String) ?? "").split(separator: ",").map { String($0).lowercased() }
        // ffprobe prints numbers inside `format` as strings.
        func number<T>(_ key: String, _ convert: (String) -> T?) -> T? {
            if let text = format?[key] as? String { return convert(text) }
            return nil
        }
        return LuskoDLProbeReport(containers: names, streams: streams,
                                  duration: number("duration") { Double($0) },
                                  sizeBytes: number("size") { Int64($0) })
    }

    /// `-i` with an absolute path only: a path that starts with `-` must never look like a flag.
    static func ffprobeArguments(path: String) -> [String]? {
        guard path.hasPrefix("/") else { return nil }
        return ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", "-i", path]
    }
}

// MARK: - Verification

/// What the check found, stored on the job. All keys optional on decode so older files load.
struct LuskoDLVerifiedResult: Codable, Equatable, Sendable {
    enum Unmet: String, Codable, Equatable, Sendable {
        case wrongContainer, noVideo, videoNotH264, noAudio, audioNotAAC, hasVideoStream, wrongAudioCodec, unreadable

        var detail: String {
            switch self {
            case .wrongContainer:  return LuskoDLProfileStrings.wrongContainer
            case .noVideo:         return LuskoDLProfileStrings.noVideo
            case .videoNotH264:    return LuskoDLProfileStrings.videoNotH264
            case .noAudio:         return LuskoDLProfileStrings.noAudio
            case .audioNotAAC:     return LuskoDLProfileStrings.audioNotAAC
            case .hasVideoStream:  return LuskoDLProfileStrings.hasVideo
            case .wrongAudioCodec: return LuskoDLProfileStrings.wrongAudioCodec
            case .unreadable:      return LuskoDLProfileStrings.unreadable
            }
        }
    }

    var container: String?
    var videoCodec: String?
    var audioCodec: String?
    var width: Int?
    var height: Int?
    var duration: Double?
    var sizeBytes: Int64?
    /// True when the bundled ffmpeg re-encoded the file to meet the profile.
    var reencoded: Bool = false
    var unmet: [Unmet] = []

    var isSatisfied: Bool { unmet.isEmpty }
    /// The first thing that was wrong, in words.
    var unmetDetail: String? { unmet.first?.detail }

    /// "h264 + aac, 1.4 MB" for the details line.
    var summary: String {
        let codecs = [videoCodec, audioCodec].compactMap { $0 }.joined(separator: " + ")
        let size = sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return [codecs.isEmpty ? nil : codecs, size].compactMap { $0 }.joined(separator: ", ")
    }

    /// An unreadable file under a profile that has requirements.
    static let unreadable = LuskoDLVerifiedResult(unmet: [.unreadable])

    /// Judge `report` (for a file whose extension is `fileExtension`) against `profile`.
    /// `.best` has no requirements: the report is recorded and nothing is unmet.
    static func evaluate(profile: LuskoDLOutputProfile, report: LuskoDLProbeReport, fileExtension: String,
                         reencoded: Bool = false) -> LuskoDLVerifiedResult {
        let video = report.videoStreams.first
        let audio = report.audioStreams.first
        var result = LuskoDLVerifiedResult(container: report.containers.joined(separator: ","),
                                           videoCodec: video?.codec, audioCodec: audio?.codec,
                                           width: video?.width, height: video?.height,
                                           duration: report.duration, sizeBytes: report.sizeBytes,
                                           reencoded: reencoded, unmet: [])
        let ext = fileExtension.lowercased()
        switch profile {
        case .best:
            break
        case .mp4Compatible:
            if ext != "mp4" || !report.containers.contains("mp4") { result.unmet.append(.wrongContainer) }
            if video == nil { result.unmet.append(.noVideo) }
            else if video?.codec != "h264" { result.unmet.append(.videoNotH264) }
            if audio == nil { result.unmet.append(.noAudio) }
            else if audio?.codec != "aac" { result.unmet.append(.audioNotAAC) }
        case .audioOnly(let format, _):
            if video != nil { result.unmet.append(.hasVideoStream) }
            if audio == nil { result.unmet.append(.noAudio) }
            let expectedCodec: String
            let containerName: String
            switch format {
            case .m4a:  expectedCodec = "aac";  containerName = "mp4"
            case .mp3:  expectedCodec = "mp3";  containerName = "mp3"
            case .opus: expectedCodec = "opus"; containerName = "ogg"
            }
            if ext != format.rawValue || !report.containers.contains(containerName) { result.unmet.append(.wrongContainer) }
            if audio != nil, audio?.codec != expectedCodec { result.unmet.append(.wrongAudioCodec) }
        }
        return result
    }

    /// True when the ONLY problems are codecs inside an otherwise correct container, i.e. a
    /// re-encode can fix it. An audio-only file with a video stream is not re-encoded (that is a
    /// wrong download, not a codec to convert).
    var fixableByReencode: Bool {
        !unmet.isEmpty && unmet.allSatisfy { [.videoNotH264, .audioNotAAC, .wrongContainer].contains($0) }
    }
}
