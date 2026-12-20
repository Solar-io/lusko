// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1). Audio and video: the common metadata
// (title, artist, album, creation date) and the duration, read by AVFoundation on this Mac within 5 s.
// A file that makes AVFoundation hang costs a bounded wait, never a parked thread: the wait has the same
// deadline as the job, the loading task is cancelled when it passes, and the pool caps how many such jobs can
// exist at all. Duration is file-derived and untrusted: it is bounded here and again where it is printed.
// Test-linked.

import AVFoundation
import Foundation

enum LuskoMediaExtractor {
    static let mediaExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "opus", "mp4", "mov", "m4v", "mkv", "avi", "webm"]
    /// About 31 years: longer than any real recording, short enough that every conversion of it is safe.
    static let maxDuration = 1e9

    /// Reads the duration and the common metadata. Injectable so a test can supply a load that never finishes.
    typealias Loader = @Sendable (URL) async -> (duration: Double?, items: [(key: String, value: String)])

    static let avFoundationLoader: Loader = { url in
        var duration: Double?
        var items: [(key: String, value: String)] = []
        let asset = AVURLAsset(url: url)
        if let loaded = try? await asset.load(.duration) { duration = loaded.seconds }
        if let common = try? await asset.load(.commonMetadata) {
            for item in common {
                guard let key = item.commonKey?.rawValue else { continue }
                if key == "creationDate", let date = try? await item.load(.dateValue) {
                    items.append((key, ISO8601DateFormatter().string(from: date)))
                } else if let value = try? await item.load(.stringValue) {
                    items.append((key, value))
                }
            }
        }
        return (duration, items)
    }

    /// Pure mapping from AVFoundation's common keys, so the mapping can be tested without a tagged file.
    static func metadata(fromCommon items: [(key: String, value: String)], duration: Double?) -> LuskoMediaMetadata {
        var meta = LuskoMediaMetadata()
        // Finite, positive and below maxDuration: NaN, infinity, negatives and absurd values from hostile metadata are dropped.
        meta.duration = duration.flatMap { $0.isFinite && $0 > 0 && $0 < maxDuration ? $0 : nil }
        for (key, value) in items where !value.isEmpty {
            switch key {
            case "title": meta.title = meta.title ?? value
            case "artist": meta.artist = meta.artist ?? value
            case "albumName": meta.album = meta.album ?? value
            case "creationDate": meta.created = meta.created ?? LuskoAIDates.parse(value)
            default: break
            }
        }
        return meta
    }

    /// Reads at most `timeout` seconds. The loading task owns a pool slot from the moment it starts until it REALLY ends
    /// (signalled from inside the task), so a load that hangs keeps counting against the cap instead of being forgotten
    /// when this call gives up, and the cap bounds how many such tasks can ever be alive. On timeout the task is
    /// cancelled, which ends it at once if the load honours cancellation. The calling thread waits at most `timeout`.
    static func extract(_ url: URL, timeout: TimeInterval, pool: LuskoExtractionPool = .shared, loader: @escaping Loader = avFoundationLoader) -> LuskoMediaMetadata? {
        guard pool.begin(timeout: timeout) else { return nil }
        let box = LuskoMediaBox()
        let done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let loaded = await loader(url)
            box.set(loaded.duration, loaded.items)
            pool.end()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { task.cancel(); return nil }
        let meta = metadata(fromCommon: box.items, duration: box.duration)
        return meta == LuskoMediaMetadata() ? nil : meta
    }
}

private final class LuskoMediaBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedDuration: Double?
    private var storedItems: [(key: String, value: String)] = []
    func set(_ duration: Double?, _ items: [(key: String, value: String)]) { lock.lock(); storedDuration = duration; storedItems = items; lock.unlock() }
    var duration: Double? { lock.lock(); defer { lock.unlock() }; return storedDuration }
    var items: [(key: String, value: String)] { lock.lock(); defer { lock.unlock() }; return storedItems }
}
