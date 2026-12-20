// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. What `yt-dlp -J --no-playlist <url>` tells us about a page, as a typed value
// (docs/lusko/WPI-DOWNLOADER.md §3.1, LuskoDLProbe). The parser reads only the fields we use and
// tolerates every one of them being absent or the wrong type: yt-dlp's extractors differ per site
// and a missing `filesize` is normal, not an error.
//
// TEST-LINKED and PURE.

import Foundation

struct LuskoDLFormat: Codable, Equatable, Sendable {
    var id: String
    var ext: String
    var height: Int?
    var width: Int?
    /// yt-dlp spells "no video stream" as the string `none`; that is kept as nil here.
    var videoCodec: String?
    var audioCodec: String?
    var fileSize: Int64?
    var fps: Double?
    var note: String?

    var hasVideo: Bool { videoCodec != nil }
    var hasAudio: Bool { audioCodec != nil }
    var isAudioOnly: Bool { hasAudio && !hasVideo }
}

struct LuskoDLMedia: Codable, Equatable, Sendable {
    var id: String?
    var title: String
    var duration: Double?
    var thumbnail: String?
    var pageURL: String?
    var uploader: String?
    var formats: [LuskoDLFormat]

    /// Distinct video heights, tallest first. What a "best / 1080p / 720p" picker offers.
    var availableHeights: [Int] {
        Array(Set(formats.compactMap { $0.hasVideo ? $0.height : nil })).sorted(by: >)
    }
}

enum LuskoDLProbeParser {
    enum ParseError: Error, Equatable { case notJSON, notAnObject, noTitle }

    static func parse(_ data: Data) throws -> LuskoDLMedia {
        let any: Any
        do { any = try JSONSerialization.jsonObject(with: data) } catch { throw ParseError.notJSON }
        guard let root = any as? [String: Any] else { throw ParseError.notAnObject }
        // A playlist or channel probed with --no-playlist still answers with `entries`; take the
        // first entry rather than refusing, so a pasted playlist link downloads its lead video.
        let object: [String: Any]
        if root["formats"] == nil, let entries = root["entries"] as? [[String: Any]], let first = entries.first {
            object = first
        } else {
            object = root
        }
        guard let title = (object["title"] as? String), !title.isEmpty else { throw ParseError.noTitle }
        let formats = (object["formats"] as? [[String: Any]] ?? []).compactMap(format)
        return LuskoDLMedia(id: object["id"] as? String,
                            title: title,
                            duration: number(object["duration"]),
                            thumbnail: object["thumbnail"] as? String,
                            pageURL: object["webpage_url"] as? String,
                            uploader: (object["uploader"] as? String) ?? (object["channel"] as? String),
                            formats: formats)
    }

    private static func format(_ raw: [String: Any]) -> LuskoDLFormat? {
        guard let id = raw["format_id"] as? String else { return nil }
        return LuskoDLFormat(id: id,
                             ext: (raw["ext"] as? String) ?? "",
                             height: number(raw["height"]).map { Int($0) },
                             width: number(raw["width"]).map { Int($0) },
                             videoCodec: codec(raw["vcodec"]),
                             audioCodec: codec(raw["acodec"]),
                             fileSize: (number(raw["filesize"]) ?? number(raw["filesize_approx"])).map { Int64($0) },
                             fps: number(raw["fps"]),
                             note: raw["format_note"] as? String)
    }

    private static func codec(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text != "none" else { return nil }
        return text
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        return nil
    }
}
