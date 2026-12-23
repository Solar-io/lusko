// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The picture of a title card or a still, at the frame's size. The compositor puts it where a clip's frame would be, so
// colour, blur, text and the backdrop treat it like any other. TEST-LINKED.

import CoreImage
import CoreText
import Foundation
import ImageIO

enum RecorderCardRenderer {
    /// Nil for a still whose file cannot be read.
    static func image(for clip: RecorderClip, size: CGSize, folder: URL) -> CGImage? {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        let background = clip.kind == .card ? (clip.background ?? .black) : .black
        let fill = background.components
        context.setFillColor(CGColor(srgbRed: fill.red, green: fill.green, blue: fill.blue, alpha: 1))
        context.fill(bounds)
        if clip.kind == .card {
            draw(clip.text ?? "", on: background, in: context, bounds: bounds)
        } else {
            guard let file = clip.file, let picture = load(folder.appendingPathComponent(file),
                                                           maxPixel: max(width, height))
            else { return nil }
            // Whole and centred, with bars where the shapes differ.
            let scale = min(size.width / CGFloat(picture.width), size.height / CGFloat(picture.height))
            let shown = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: (size.width - shown.width) / 2, y: (size.height - shown.height) / 2,
                                             width: shown.width, height: shown.height))
        }
        return context.makeImage()
    }

    /// The picture upright, as its own file says to turn it.
    static func load(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    /// The title centred, made smaller until all of it fits.
    private static func draw(_ text: String, on background: RecorderTextOverlay.Palette, in context: CGContext,
                             bounds: CGRect) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let dark = background == .white || background == .yellow || background == .green
        let ink = (dark ? RecorderTextOverlay.Palette.black : .white).components
        let color = CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 1)
        var alignment = CTTextAlignment.center
        let style = withUnsafeMutableBytes(of: &alignment) { pointer in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: pointer.count, value: pointer.baseAddress!)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let room = CGSize(width: bounds.width * 0.84, height: bounds.height * 0.84)
        var points = max(8, bounds.height * 0.11)
        while true {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, points, nil)
                ?? CTFontCreateWithName("Helvetica-Bold" as CFString, points, nil)
            let words = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            ])
            let setter = CTFramesetterCreateWithAttributedString(words)
            var fits = CFRange()
            let needed = CTFramesetterSuggestFrameSizeWithConstraints(
                setter, CFRange(), nil, CGSize(width: room.width, height: .greatestFiniteMagnitude), &fits)
            if needed.height > room.height, points > 8 {
                points = max(8, points * 0.85)
                continue
            }
            let height = min(room.height, needed.height.rounded(.up) + 2)
            let box = CGRect(x: (bounds.width - room.width) / 2, y: (bounds.height - height) / 2,
                             width: room.width, height: height)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: box, transform: nil), nil), context)
            return
        }
    }
}
