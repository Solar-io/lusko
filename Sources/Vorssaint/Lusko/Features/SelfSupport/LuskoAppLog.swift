// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The app log a user can read, copy and save from Settings > Advanced: a small text file of what failed
// (and the few things that went right around it), kept across relaunches. Lines are scrubbed of the home
// folder and email addresses before they are written. The live view adds this session's system log
// (Lusko/Bridge/LuskoSelfSupport.swift).

import Foundation

final class LuskoAppLog: @unchecked Sendable {
    static let maxBytes = 262_144
    static let quietSeconds: TimeInterval = 600

    /// ~/Library/Logs/Lusko/App.log. Only app code touches it; tests make their own.
    static let shared = LuskoAppLog(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Lusko/App.log"))

    let url: URL
    private let limit: Int
    private let lock = NSLock()
    private var written: [String: Date] = [:]

    init(url: URL, limit: Int = LuskoAppLog.maxBytes) {
        self.url = url
        self.limit = limit
    }

    /// Appends one line. A log that cannot be written is not worth failing anything over.
    func add(_ category: String, _ message: String, at date: Date = Date()) {
        let flat = ReportDiagnostics.scrub(message).split(whereSeparator: \.isNewline).joined(separator: " ")
        let line = "\(ISO8601DateFormatter().string(from: date)) [\(category)] \(flat)\n"
        lock.lock()
        defer { lock.unlock() }
        var data = (try? Data(contentsOf: url)) ?? Data()
        data.append(Data(line.utf8))
        if data.count > limit {
            // Keep the newer half, starting at a whole line.
            let tail = data.suffix(limit / 2)
            data = Data(tail.drop { $0 != UInt8(ascii: "\n") }.dropFirst())
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// For failures that come back on every retry (an audio tap, a heartbeat): the same line is written again only after ten minutes.
    func addOnce(_ category: String, _ message: String, at date: Date = Date()) {
        let key = category + "\u{0}" + message
        lock.lock()
        let repeated = written[key].map { date.timeIntervalSince($0) < Self.quietSeconds } ?? false
        if !repeated { written[key] = date }
        lock.unlock()
        if !repeated { add(category, message, at: date) }
    }

    /// The last lines of another part's log file, scrubbed like the app's own. nil when there is none.
    static func tail(of url: URL, lines: Int = 200) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let kept = String(decoding: data.suffix(maxBytes), as: UTF8.self).split(whereSeparator: \.isNewline).suffix(lines)
        return kept.map { ReportDiagnostics.scrub(String($0)) }.joined(separator: "\n")
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}
