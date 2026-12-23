// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What the canvas shows for a moment instead of the picture being edited: the small version while a slider moves, or the
// picture as it was opened. It fills the same place, brings its own marks and the pixels its blurs hide, and changes nothing.
// TEST-LINKED.

import CoreGraphics

struct LuskoEditFileStandIn {
    /// What is drawn over it while cropping.
    enum Crop: Equatable { case fineGrid, hidden }

    let image: CGImage
    /// In `image`'s own pixels, as is `scale`, their weight.
    let marks: [ScreenshotSupport.Annotation]
    let scale: CGFloat
    let blurs: ScreenshotRenderer.BlurSources
    let crop: Crop

    var size: CGSize { CGSize(width: image.width, height: image.height) }

    /// `marks` and `scale` as they are on the full picture, which is `width` pixels wide.
    init(_ image: CGImage, marks: [ScreenshotSupport.Annotation] = [], scale: CGFloat = 1, onWidth width: Int? = nil, crop: Crop) {
        let factor = CGFloat(image.width) / CGFloat(max(width ?? image.width, 1))
        let scaled = LuskoEditFileMarks.marks(marks, scaledBy: factor)
        self.image = image
        self.marks = scaled
        self.scale = scale * factor
        self.crop = crop
        func samples(_ levels: Set<Int>, _ made: (Int) -> CGImage?) -> [Int: CGImage] {
            Dictionary(uniqueKeysWithValues: levels.compactMap { level in made(level).map { (level, $0) } })
        }
        // A blur measured against another size than the picture's own, as on a straightened one, has a sample of its own.
        let cache = ScreenshotRenderer.ImageLayerCache()
        let plain = scaled.filter { $0.renderReferenceSize == nil }
        blurs = ScreenshotRenderer.BlurSources(
            mosaics: samples(ScreenshotSupport.mosaicLevels(for: plain)) { ScreenshotRenderer.pixelatedImage(from: image, level: $0) },
            softBlurs: samples(ScreenshotSupport.softBlurLevels(for: plain)) { ScreenshotRenderer.softBlurredImage(from: image, level: $0) },
            image: image, imageLayerCache: cache)
        // Made here, away from the main thread, so the canvas only has to use it.
        cache.beginPass(base: image)
        for mark in scaled where mark.tool == .pixelate { _ = cache.sources(for: mark, images: [], original: blurs) }
    }
}
