// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The timeline's pictures: made for the moments in view and kept by moment, so moving a part or scrolling back costs nothing.

import AVFoundation

final class RecorderThumbnailCache: ObservableObject {
    /// A file and a moment of it: each clip on the reel has pictures of its own.
    private struct Key: Hashable {
        let url: URL
        let step: Int
    }

    @Published private var images: [Key: CGImage] = [:]
    private var wanted: Set<Key> = []
    private var task: Task<Void, Never>?

    /// Pictures a quarter of a second apart at the closest.
    private static let perSecond = 4.0
    private static let limit = 600

    /// Cards and stills, drawn small once for each way they look.
    private var drawn: [String: CGImage] = [:]

    deinit { task?.cancel() }

    func image(of clip: RecorderClip, folder: URL) -> CGImage? {
        let key = "\(clip.id) \(clip.background?.rawValue ?? "") \(clip.text ?? "")"
        if let image = drawn[key] { return image }
        if drawn.count >= 50 { drawn = [:] }
        let image = RecorderCardRenderer.image(for: clip, size: CGSize(width: 200, height: 112), folder: folder)
        drawn[key] = image
        return image
    }

    /// The picture for a moment of a file if it is made, else nil, and it is made soon.
    func image(of url: URL, at seconds: Double) -> CGImage? {
        let key = Key(url: url, step: Int((seconds * Self.perSecond).rounded(.down)))
        if let image = images[key] { return image }
        wanted.insert(key)
        if task == nil { start() }
        return nil
    }

    private func start() {
        task = Task { @MainActor [weak self] in
            var generators: [URL: AVAssetImageGenerator] = [:]
            while !Task.isCancelled, let key = self?.wanted.popFirst() {
                let generator = generators[key.url] ?? {
                    let made = AVAssetImageGenerator(asset: AVURLAsset(url: key.url))
                    made.appliesPreferredTrackTransform = true
                    made.maximumSize = CGSize(width: 200, height: 200)
                    made.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
                    made.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)
                    generators[key.url] = made
                    return made
                }()
                let time = CMTime(seconds: (Double(key.step) + 0.5) / Self.perSecond, preferredTimescale: 600)
                let image = try? await generator.image(at: time).image
                guard !Task.isCancelled, let self else { return }
                if let image {
                    if self.images.count >= Self.limit { self.images = [:] }
                    self.images[key] = image
                }
            }
            if !Task.isCancelled { self?.task = nil }
        }
    }
}
