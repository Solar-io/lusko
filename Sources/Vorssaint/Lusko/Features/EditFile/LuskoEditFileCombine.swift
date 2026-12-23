// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Several pictures in one: side by side, stacked or in a grid, with room between them and a colour behind. Pictures are
// made to match by making the larger ones smaller, never the other way, and none is cut off or stretched. TEST-LINKED.

import CoreGraphics
import Foundation
import ImageIO

struct LuskoEditFileCombine: Equatable, Sendable {
    enum Arrangement: CaseIterable, Equatable, Sendable { case sideBySide, stacked, grid }

    /// The room between and around the pictures, as a share of the smallest picture's shorter side.
    enum Spacing: CaseIterable, Equatable, Sendable {
        case none, small, medium, large

        var share: Double {
            switch self {
            case .none: return 0
            case .small: return 0.02
            case .medium: return 0.05
            case .large: return 0.1
            }
        }
    }

    static let maxPictures = 20
    static let maxPixels = 50_000_000
    static let maxSide = 16_000

    var arrangement = Arrangement.sideBySide
    var spacing = Spacing.small
    /// Nil for see-through.
    var background: LuskoEditFileColor? = .white

    struct Layout: Equatable, Sendable {
        var canvas: LuskoPixelSize
        /// Where each picture goes, from the top left.
        var frames: [CGRect]
    }

    func layout(_ sizes: [LuskoPixelSize]) -> Layout? {
        guard sizes.count > 1, sizes.count <= Self.maxPictures, sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return nil }
        let widths = sizes.map { Double($0.width) }, heights = sizes.map { Double($0.height) }
        let gap = (min(widths.min()!, heights.min()!) * spacing.share).rounded()
        var frames: [CGRect] = []
        let width: Double, height: Double
        switch arrangement {
        case .sideBySide:
            let tall = heights.min()!
            var x = gap
            for size in sizes {
                let wide = max(1, (Double(size.width) * tall / Double(size.height)).rounded())
                frames.append(CGRect(x: x, y: gap, width: wide, height: tall))
                x += wide + gap
            }
            (width, height) = (x, tall + gap * 2)
        case .stacked:
            let wide = widths.min()!
            var y = gap
            for size in sizes {
                let tall = max(1, (Double(size.height) * wide / Double(size.width)).rounded())
                frames.append(CGRect(x: gap, y: y, width: wide, height: tall))
                y += tall + gap
            }
            (width, height) = (wide + gap * 2, y)
        case .grid:
            let columns = Int(Double(sizes.count).squareRoot().rounded(.up))
            let rows = (sizes.count + columns - 1) / columns
            // Cells the shape of the middle picture.
            let shapes = sizes.map { Double($0.height) / Double($0.width) }.sorted()
            let cellWide = widths.min()!, cellTall = max(1, (cellWide * shapes[shapes.count / 2]).rounded())
            for (index, size) in sizes.enumerated() {
                let factor = min(1, cellWide / Double(size.width), cellTall / Double(size.height))
                let wide = max(1, (Double(size.width) * factor).rounded()), tall = max(1, (Double(size.height) * factor).rounded())
                let x = gap + Double(index % columns) * (cellWide + gap), y = gap + Double(index / columns) * (cellTall + gap)
                frames.append(CGRect(x: x + ((cellWide - wide) / 2).rounded(), y: y + ((cellTall - tall) / 2).rounded(),
                                     width: wide, height: tall))
            }
            (width, height) = (Double(columns) * (cellWide + gap) + gap, Double(rows) * (cellTall + gap) + gap)
        }
        let factor = min(1, Double(Self.maxSide) / max(width, height), (Double(Self.maxPixels) / (width * height)).squareRoot())
        if factor < 1 {
            frames = frames.map { CGRect(x: $0.minX * factor, y: $0.minY * factor, width: $0.width * factor, height: $0.height * factor) }
        }
        return Layout(canvas: LuskoPixelSize(width: max(1, Int(width * factor)), height: max(1, Int(height * factor))), frames: frames)
    }

    /// The picture made of `count` pictures laid out as `layout` says, `scale` times as large. Each is asked for only when
    /// it is drawn, so they need not all be held at once.
    func drawn(_ layout: Layout, scale: Double = 1, picture: (Int) -> CGImage?) -> CGImage? {
        let width = max(1, Int(Double(layout.canvas.width) * scale)), height = max(1, Int(Double(layout.canvas.height) * scale))
        var context: CGContext?
        for (index, frame) in layout.frames.enumerated() {
            let drawn = autoreleasepool { () -> Bool in
                guard let image = picture(index) else { return false }
                if context == nil {
                    context = LuskoEditFilePicture.canvas(width, height, like: image, seeThrough: background == nil)
                    if let background {
                        context?.setFillColor(background.cgColor)
                        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
                    }
                    context?.interpolationQuality = .high
                }
                // Whole inside its place, whatever its exact size turned out to be.
                let fit = min(frame.width / Double(image.width), frame.height / Double(image.height)) * scale
                let size = CGSize(width: Double(image.width) * fit, height: Double(image.height) * fit)
                context?.draw(image, in: CGRect(x: frame.midX * scale - size.width / 2,
                                                y: Double(height) - frame.midY * scale - size.height / 2,
                                                width: size.width, height: size.height))
                return context != nil
            }
            guard drawn else { return nil }
        }
        return context?.makeImage()
    }

    /// A file's size as it is shown, without decoding it.
    static func size(of url: URL) -> LuskoPixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              case .success(let header) = LuskoEditFilePicture.header(of: source) else { return nil }
        return header.size
    }

    /// A small upright stand-in for the preview.
    static func thumbnail(of url: URL, side: Int = 600) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    enum Problem: Error, Equatable, Sendable {
        /// This file could not be read.
        case unreadable(String)
        case failed
    }

    /// The whole thing from the files, which are only read.
    func combined(_ urls: [URL]) -> Result<CGImage, Problem> {
        var sizes: [LuskoPixelSize] = []
        for url in urls {
            guard let size = Self.size(of: url) else { return .failure(.unreadable(url.lastPathComponent)) }
            sizes.append(size)
        }
        guard let layout = layout(sizes) else { return .failure(.failed) }
        var unread: String?
        let image = drawn(layout) { index in
            guard case .success(let picture) = LuskoEditFilePicture.read(urls[index]) else {
                unread = urls[index].lastPathComponent
                return nil
            }
            return picture.image
        }
        if let image { return .success(image) }
        return .failure(unread.map(Problem.unreadable) ?? .failed)
    }
}
