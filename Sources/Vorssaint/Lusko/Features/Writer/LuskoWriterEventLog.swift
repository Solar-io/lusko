// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Strike's event file: `strike-events.jsonl` in the writer folder. One JSON line per sentence review (and per engine restart), so a
// person can zip the folder's files and send them in when Strike misbehaves. It is a TIMELINE of what happened, never of what was written:
// the fields are fixed (time, build, which app, the outcome code, the write route, phase milliseconds, the sentence's length), and the
// only strings a caller can add are short codes (letters, digits and `._-`, no spaces, 80 characters at most). No typed text, no model output,
// no window titles.
//
//   cap       at `maxLines` lines the oldest are dropped down to `keepLines` (so the trim happens once per ~500 writes, not on each one)
//   hot path  `record` only queues the work; the file is written on a utility queue. Every failure is swallowed
//   test seam `queue` (tests pass their own serial queue and call `flush()`), `now`

import Foundation

final class LuskoWriterEventLog {
    struct Event {
        /// "review" or "engine".
        var kind = "review"
        /// landed, offered, unchanged, refused, or an `LuskoWriterAutoSkip` rawValue; for the engine: restart.
        var outcome: String
        /// A short machine code (a refusal guard code, a restart reason). Never text from the field.
        var note: String?
        /// The app the field belongs to (its bundle ID).
        var app: String?
        var route: String?
        /// "model" or "rules".
        var source: String?
        var trigger: String?
        var phasesMs: [String: Double]?
        /// The sentence's length in characters (a number, nothing else).
        var chars: Int?
    }

    static let maxLines = 2000
    static let keepLines = 1500
    static let maxBytes = 500_000
    static let codeLimit = 80

    let url: URL
    private let build: String
    private let bundleID: String
    private let queue: DispatchQueue
    private let now: () -> Date
    private let maxLines: Int
    private let keepLines: Int
    private var lineCount: Int?

    init(url: URL, build: String? = nil, bundleID: String? = nil,
         queue: DispatchQueue = DispatchQueue(label: "lusko.strike-events", qos: .utility),
         now: @escaping () -> Date = Date.init, maxLines: Int = LuskoWriterEventLog.maxLines, keepLines: Int = LuskoWriterEventLog.keepLines) {
        self.url = url
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let number = info?["CFBundleVersion"] as? String ?? "?"
        self.build = build ?? "\(version) (\(number))"
        self.bundleID = bundleID ?? Bundle.main.bundleIdentifier ?? "?"
        self.queue = queue
        self.now = now
        self.maxLines = maxLines
        self.keepLines = min(keepLines, maxLines)
    }

    /// Queue one line. Returns at once; never throws.
    func record(_ event: Event) {
        let at = now()
        queue.async { [self] in append(line(for: event, at: at)) }
    }

    /// Wait for queued writes (tests).
    func flush() { queue.sync {} }

    // MARK: the line

    static func isCode(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= codeLimit else { return false }
        return s.unicodeScalars.allSatisfy { $0.value < 128 && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    func line(for event: Event, at date: Date) -> String {
        var object: [String: Any] = [
            "t": ISO8601DateFormatter().string(from: date), "build": build, "bundle": bundleID,
            "kind": event.kind, "outcome": event.outcome,
        ]
        if let note = event.note, Self.isCode(note) { object["note"] = note }
        if let app = event.app, Self.isCode(app) { object["app"] = app }
        if let route = event.route { object["route"] = route }
        if let source = event.source { object["source"] = source }
        if let trigger = event.trigger { object["trigger"] = trigger }
        if let phases = event.phasesMs { object["ms"] = phases.mapValues { Int($0.rounded()) } }
        if let chars = event.chars { object["chars"] = chars }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: the file

    private func append(_ line: String) {
        guard !line.isEmpty else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !fm.fileExists(atPath: url.path) {
                guard fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return }
                lineCount = 0
            }
            if lineCount == nil { lineCount = Self.lines(in: (try? Data(contentsOf: url)) ?? Data()).count }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            lineCount = (lineCount ?? 0) + 1
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if (lineCount ?? 0) > maxLines || size > Self.maxBytes { trim() }
        } catch {
            lineCount = nil
        }
    }

    private func trim() {
        guard let data = try? Data(contentsOf: url) else { return }
        var tail = Array(Self.lines(in: data).suffix(keepLines))
        // Still over the byte cap with the lines kept: halve until it fits.
        while tail.count > 1, tail.reduce(0, { $0 + $1.utf8.count + 1 }) > Self.maxBytes { tail = Array(tail.suffix(tail.count / 2)) }
        let text = tail.joined(separator: "\n") + "\n"
        try? Data(text.utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        lineCount = tail.count
    }

    private static func lines(in data: Data) -> [Substring] {
        String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
    }
}
