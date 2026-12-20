// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Organizer, slice 1.5. Thumbnails for the card grid. APP-ONLY.
//
// BOUNDED. With 5,000 rows the grid must not hold 5,000 images. Only cards on screen ask for one (a lazy grid
// builds a card when it scrolls into view and `.task` ends when it scrolls away, which cancels the request); the
// cache keeps at most `capacity` of them (`NSCache` also drops entries under memory pressure); at most `maxInFlight`
// requests run at once; and a repeat request for the same file and size is answered from the cache. QuickLook does
// the rendering, so nothing here decodes a file itself and a hostile file is QuickLook's problem, in its own process.

import AppKit
import QuickLookThumbnailing
import SwiftUI

@MainActor
final class LuskoOrganizerThumbnails {
    static let shared = LuskoOrganizerThumbnails()

    static let capacity = 300
    static let maxInFlight = 4

    private let cache = NSCache<NSString, NSImage>()
    private var inFlight = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// `shared` is the Organizer's. The clipboard panel keeps an instance of its own, so it can let go of its thumbnails when it closes.
    init(capacity: Int = LuskoOrganizerThumbnails.capacity, costLimit: Int = 48 * 1_024 * 1_024) {
        cache.countLimit = capacity
        cache.totalCostLimit = costLimit
    }

    func empty() { cache.removeAllObjects() }

    private func key(_ path: String, _ side: CGFloat) -> NSString { "\(Int(side))|\(path)" as NSString }

    func cached(_ path: String, side: CGFloat) -> NSImage? { cache.object(forKey: key(path, side)) }

    /// The thumbnail, or nil (cancelled, or QuickLook has none). Never throws and never blocks the main thread.
    func image(for path: String, side: CGFloat) async -> NSImage? {
        if let hit = cached(path, side: side) { return hit }
        await acquire()
        defer { release() }
        if Task.isCancelled { return nil }
        if let hit = cached(path, side: side) { return hit }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: side, height: side), scale: scale, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request), !Task.isCancelled else { return nil }
        // The picture's own proportions: QuickLook fits it inside the square it was asked for.
        let cgImage = representation.cgImage
        let image = NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale))
        cache.setObject(image, forKey: key(path, side), cost: Int(side * side * 4 * scale * scale))
        return image
    }

    private func acquire() async {
        if inFlight < Self.maxInFlight { inFlight += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { inFlight -= 1 } else { waiting.removeFirst().resume() }
    }
}
