// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-I, D1. Reads yt-dlp's stdout, one line at a time (docs/lusko/WPI-DOWNLOADER.md F7).
//
// The planner (`LuskoDLPostProcess`) asks yt-dlp for two machine lines:
//   LUSKODL {<%(progress)j>}   while bytes move
//   LUSKOPP {"p":…,"s":…,"f":…} when a post-processor (merge, move) starts or finishes
// Everything else yt-dlp prints is human text and is ignored here (errors are read from stderr by
// `LuskoDLFailure`). Verified against yt-dlp 2026.08.19 on 2026-10-17.
//
// TEST-LINKED and PURE.

import Foundation

enum LuskoDLLine: Equatable, Sendable {
    /// Bytes are moving. `total` falls back to yt-dlp's estimate when the exact size is unknown.
    case progress(LuskoDLProgress)
    /// A post-processor (Merger, MoveFiles, ExtractAudio…) started or finished.
    case postprocess(name: String, finished: Bool, path: String?)
    case ignored
}

struct LuskoDLProgress: Equatable, Sendable, Codable {
    var downloadedBytes: Int64
    var totalBytes: Int64?
    var bytesPerSecond: Double?
    var etaSeconds: Int?
    var finished: Bool
    /// The file yt-dlp is writing (a stream part, not the final merged file).
    var filename: String?

    /// 0...1, or nil when the total is unknown.
    var fraction: Double? {
        guard let total = totalBytes, total > 0 else { return nil }
        return min(1, max(0, Double(downloadedBytes) / Double(total)))
    }
}

enum LuskoDLProgressParser {
    static let downloadMarker = "LUSKODL "
    static let postprocessMarker = "LUSKOPP "

    static func parse(line: String) -> LuskoDLLine {
        if line.hasPrefix(downloadMarker) {
            return parseDownload(String(line.dropFirst(downloadMarker.count)))
        }
        if line.hasPrefix(postprocessMarker) {
            return parsePostprocess(String(line.dropFirst(postprocessMarker.count)))
        }
        return .ignored
    }

    private static func object(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return any as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        return nil
    }

    private static func parseDownload(_ text: String) -> LuskoDLLine {
        guard let o = object(text), let downloaded = number(o["downloaded_bytes"]) else { return .ignored }
        let total = number(o["total_bytes"]) ?? number(o["total_bytes_estimate"])
        let status = o["status"] as? String
        return .progress(LuskoDLProgress(downloadedBytes: Int64(downloaded),
                                         totalBytes: total.map { Int64($0) },
                                         bytesPerSecond: number(o["speed"]),
                                         etaSeconds: number(o["eta"]).map { Int($0) },
                                         finished: status == "finished",
                                         filename: o["filename"] as? String))
    }

    private static func parsePostprocess(_ text: String) -> LuskoDLLine {
        guard let o = object(text), let name = o["p"] as? String else { return .ignored }
        return .postprocess(name: name, finished: (o["s"] as? String) == "finished", path: o["f"] as? String)
    }

    /// "1.5 MB/s · 0:42 left" style summary for a row.
    static func describe(_ progress: LuskoDLProgress) -> String {
        var parts: [String] = []
        if let speed = progress.bytesPerSecond, speed > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s")
        }
        if let eta = progress.etaSeconds, eta >= 0 {
            let seconds = eta % 60
            parts.append("\(eta / 60):\(seconds < 10 ? "0" : "")\(seconds) left")
        }
        return parts.joined(separator: " · ")
    }
}
