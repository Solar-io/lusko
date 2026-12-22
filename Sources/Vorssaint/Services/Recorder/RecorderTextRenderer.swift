// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreText

/// Turns overlay text into pixels, once.
///
/// Rasterized rather than drawn per frame: the same words at the same size
/// come out identical every time, so a two-minute export draws each caption
/// exactly once and composites a texture for the rest of it.
///
/// Text with room for itself is drawn as one block, as it was typed. Text that
/// would leave the frame is broken into lines at the size that was chosen, and
/// only made smaller when a word has no room on a line of its own or the lines
/// have no room above each other.
enum RecorderTextRenderer {

    /// Everything a drawing depends on. The frame and the place are part of it
    /// because they decide where the lines break.
    private struct Key: Hashable {
        let text: String
        let size: Double
        let palette: RecorderTextOverlay.Palette
        let anchor: RecorderTextOverlay.Anchor
        let canvas: CGSize
        let fullCanvas: CGSize
    }

    private static var cache: [Key: CGImage] = [:]
    private static let lock = NSLock()

    /// `fullCanvas` is the frame before an export makes it smaller, which is
    /// the one the preview shows. Lines break where they break there, so a
    /// small file never reads differently from what was watched.
    static func image(for overlay: RecorderTextOverlay,
                      canvas: CGSize,
                      fullCanvas: CGSize) -> CGImage? {
        let key = Key(text: overlay.text, size: overlay.size, palette: overlay.palette,
                      anchor: overlay.anchor, canvas: canvas, fullCanvas: fullCanvas)
        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        guard let image = render(overlay, canvas: canvas, fullCanvas: fullCanvas) else { return nil }
        lock.lock()
        if cache.count > 48 { cache.removeAll() }
        cache[key] = image
        lock.unlock()
        return image
    }

    static func clearCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    // MARK: - Layout

    /// The words with their line breaks, and how large they are.
    private struct Layout {
        let text: String
        let pointSize: CGFloat
        /// Room left and right of the words inside the drawing.
        let side: CGFloat
        /// Nil for text that was not broken: it keeps the alignment it had.
        let alignment: NSTextAlignment?
    }

    private static func pointSize(_ overlay: RecorderTextOverlay, canvas: CGSize) -> CGFloat {
        max(8, (canvas.height * CGFloat(overlay.size)).rounded())
    }

    private static func render(_ overlay: RecorderTextOverlay,
                               canvas: CGSize,
                               fullCanvas: CGSize) -> CGImage? {
        let text = overlay.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, canvas.width > 0, canvas.height > 0, fullCanvas.height > 0 else { return nil }
        let full = pointSize(overlay, canvas: fullCanvas)
        let chosen = pointSize(overlay, canvas: canvas)
        let layout: Layout
        if fits(text, pointSize: full, anchor: overlay.anchor, canvas: fullCanvas) {
            if fits(text, pointSize: chosen, anchor: overlay.anchor, canvas: canvas) {
                return draw(Layout(text: text, pointSize: chosen, side: chosen * 0.5, alignment: nil),
                            palette: overlay.palette)
            }
            layout = Layout(text: text, pointSize: full, side: full * 0.5, alignment: nil)
        } else {
            layout = broken(text, pointSize: full, anchor: overlay.anchor, canvas: fullCanvas)
        }
        let scale = canvas.height / fullCanvas.height
        return draw(Layout(text: layout.text, pointSize: layout.pointSize * scale,
                           side: layout.side * scale, alignment: layout.alignment),
                    palette: overlay.palette)
    }

    /// Whether every letter is inside the frame when the text is drawn as typed.
    private static func fits(_ text: String,
                             pointSize: CGFloat,
                             anchor: RecorderTextOverlay.Anchor,
                             canvas: CGSize) -> Bool {
        let words = measure(text, pointSize: pointSize)
        let padding = pointSize * 0.5
        let origin = anchor.origin(of: CGSize(width: (words.width + padding * 2).rounded(.up),
                                              height: (words.height + padding * 2).rounded(.up)),
                                   in: canvas)
        return CGRect(origin: .zero, size: canvas)
            .contains(CGRect(x: origin.x + padding, y: origin.y + padding,
                             width: words.width, height: words.height))
    }

    /// The largest type, up to the size that was chosen, at which the text
    /// broken into lines stays inside the frame's margins.
    private static func broken(_ text: String,
                               pointSize chosen: CGFloat,
                               anchor: RecorderTextOverlay.Anchor,
                               canvas: CGSize) -> Layout {
        let margin = RecorderTextOverlay.Anchor.margin(in: canvas)
        let room = CGSize(width: canvas.width - margin * 2, height: canvas.height - margin * 2)
        let longest = longestPiece(of: text, pointSize: chosen)
        let alignment: NSTextAlignment
        switch anchor.unitPoint.x {
        case 0: alignment = .left
        case 1: alignment = .right
        default: alignment = .center
        }
        var size = chosen
        while true {
            // A long word takes the room beside it before it gets smaller. What
            // is left there is still enough for its shadow.
            let piece = measure(longest, pointSize: size).width.rounded(.up)
            let side = min(size * 0.5, max(size * 0.2, (room.width - piece) / 2))
            let width = (room.width - side * 2).rounded(.down)
            let lines = lines(of: text, pointSize: size, width: max(1, width))
            let height = measure(lines, pointSize: size).height
            if size <= 1 || (piece <= width && height + size <= room.height) {
                return Layout(text: lines, pointSize: size, side: side, alignment: alignment)
            }
            size = max(1, min(size - 1, (size * 0.95).rounded(.down)))
        }
    }

    /// The text with a line break wherever a line is full.
    private static func lines(of text: String, pointSize: CGFloat, width: CGFloat) -> String {
        text.components(separatedBy: .newlines).map { paragraph -> String in
            let words = NSAttributedString(string: paragraph, attributes: [.font: font(pointSize)])
            let typesetter = CTTypesetterCreateWithAttributedString(words)
            let characters = paragraph as NSString
            var lines: [String] = []
            var start = 0
            while start < characters.length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
                lines.append(characters.substring(with: NSRange(location: start, length: count))
                    .trimmingCharacters(in: .whitespaces))
                start += count
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// The widest stretch no line may end inside of: a word in most languages,
    /// a character or two in the ones written without spaces.
    private static func longestPiece(of text: String, pointSize: CGFloat) -> String {
        let characters = text as NSString
        let tokenizer = CFStringTokenizerCreate(nil, text as CFString,
                                                CFRange(location: 0, length: characters.length),
                                                kCFStringTokenizerUnitLineBreak, nil)
        var longest = (text: "", width: CGFloat(0))
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let piece = characters.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let width = measure(piece, pointSize: pointSize).width
            if width > longest.width { longest = (piece, width) }
        }
        return longest.text
    }

    private static func measure(_ text: String, pointSize: CGFloat) -> CGSize {
        NSAttributedString(string: text, attributes: [.font: font(pointSize)])
            .boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                       height: CGFloat.greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin])
            .size
    }

    private static func font(_ pointSize: CGFloat) -> NSFont {
        .systemFont(ofSize: pointSize, weight: .semibold)
    }

    // MARK: - Drawing

    private static func draw(_ layout: Layout, palette: RecorderTextOverlay.Palette) -> CGImage? {
        let pointSize = layout.pointSize
        let components = palette.components
        let color = NSColor(srgbRed: components.red,
                            green: components.green,
                            blue: components.blue,
                            alpha: 1)
        // A shadow rather than an outline: text over a screen recording lands
        // on anything, and a soft drop is what keeps it readable without
        // looking like a sticker.
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = pointSize * 0.18
        shadow.shadowOffset = CGSize(width: 0, height: -pointSize * 0.04)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(pointSize),
            .foregroundColor: color,
            .shadow: shadow,
        ]
        if let alignment = layout.alignment {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            attributes[.paragraphStyle] = paragraph
        }
        let bounds = measure(layout.text, pointSize: pointSize)
        let padding = pointSize * 0.5
        let width = Int((bounds.width + layout.side * 2).rounded(.up))
        let height = Int((bounds.height + padding * 2).rounded(.up))
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSAttributedString(string: layout.text, attributes: attributes)
            .draw(with: CGRect(x: layout.side, y: padding,
                               width: bounds.width, height: bounds.height),
                  options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
