// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.3 (docs/lusko/PLAN-AI-ORGANIZER.md §4.1). On-device text recognition and image
// classification behind a protocol, so tests can run the real Vision framework on a generated image and the
// extractor can be tested with a fake that counts calls. Vision runs on this Mac: nothing is sent anywhere.
// Test-linked (the Vision framework links into the test binary; checked in slice 1.3).

import CoreGraphics
import Foundation
import Vision

protocol LuskoVisionPerforming: Sendable {
    /// Recognised text, lines joined into paragraphs. Empty when there is none.
    func recognizeText(in image: CGImage) -> String
    /// The same text a line at a time, as it stands in the picture.
    func recognizeLines(in image: CGImage) -> [String]
    /// Up to `limit` image labels, best first.
    func classify(_ image: CGImage, limit: Int) -> [String]
}

extension LuskoVisionPerforming {
    func recognizeLines(in image: CGImage) -> [String] {
        recognizeText(in: image).split(separator: "\n").map(String.init)
    }
}

struct LuskoVisionOCR: LuskoVisionPerforming {
    // Each call is its own autorelease pool: Vision hands back Objective-C objects (observations, candidates, buffers) that would otherwise
    // wait for a pool that a long-lived worker thread may not drain for a long time.
    func recognizeText(in image: CGImage) -> String {
        LuskoOCRText.joinLines(recognizeLines(in: image).joined(separator: "\n"))
    }

    func recognizeLines(in image: CGImage) -> [String] {
        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return [] }
            // Top-to-bottom reading order (Vision's origin is bottom-left).
            let ordered = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            return ordered.compactMap { $0.topCandidates(1).first?.string }
        }
    }

    func classify(_ image: CGImage, limit: Int) -> [String] {
        autoreleasepool {
            let request = VNClassifyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return [] }
            let results = (request.results ?? []).filter { $0.confidence >= 0.1 }.sorted { $0.confidence > $1.confidence }
            return results.prefix(limit).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        }
    }
}

private final class LuskoExtractionBox<T>: @unchecked Sendable { var value: T? }

/// The worker threads blocking extraction jobs may use, with a hard cap that counts ABANDONED jobs too.
///
/// Vision, PDFKit and AVFoundation cannot be interrupted, so a job that overruns its budget is abandoned, not
/// killed, and keeps its thread until it really ends. A slot is released only then, so a stream of hostile files
/// that hang can park at most `limit` threads; after that `run` waits (for its own budget) for a free slot and
/// gives up without starting anything. It has its own queue rather than borrowing the shared global pool.
final class LuskoExtractionPool: @unchecked Sendable {
    static let shared = LuskoExtractionPool(limit: 8)

    private let slots: DispatchSemaphore
    private let queue = DispatchQueue(label: "cloud.noet.lusko.extraction", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()
    private var running = 0
    let limit: Int

    init(limit: Int) {
        self.limit = max(1, limit)
        slots = DispatchSemaphore(value: self.limit)
    }

    /// Jobs started and not yet finished, abandoned ones included.
    var inFlight: Int { lock.lock(); defer { lock.unlock() }; return running }

    /// Takes a slot for a job the caller starts itself (a Swift task, say). The caller MUST call `end()` exactly when
    /// that job really finishes, not when it is given up on, so an abandoned job keeps counting against the cap.
    func begin(timeout: TimeInterval) -> Bool {
        guard slots.wait(timeout: .now() + max(0, timeout)) == .success else { return false }
        lock.lock(); running += 1; lock.unlock()
        return true
    }

    func end() {
        lock.lock(); running -= 1; lock.unlock()
        slots.signal()
    }

    func run<T: Sendable>(timeout: TimeInterval, _ job: @escaping @Sendable () -> T) -> T? {
        let deadline = DispatchTime.now() + max(0, timeout)
        guard begin(timeout: timeout) else { return nil }
        let box = LuskoExtractionBox<T>()
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            box.value = job()
            end()
            done.signal()
        }
        return done.wait(timeout: deadline) == .success ? box.value : nil
    }
}

enum LuskoExtractionClock {
    /// Runs a blocking job with a wall-clock limit on the shared pool. nil = it did not finish in time, or no worker
    /// was free in time; a job that overran keeps its slot until it ends.
    static func run<T: Sendable>(timeout: TimeInterval, _ job: @escaping @Sendable () -> T) -> T? {
        LuskoExtractionPool.shared.run(timeout: timeout, job)
    }
}
