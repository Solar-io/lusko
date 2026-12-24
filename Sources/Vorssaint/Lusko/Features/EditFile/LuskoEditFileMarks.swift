// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's geometry: where a mark goes when the picture under it is turned or resized, how heavy marks are on a picture
// of a given size, and a crop that keeps a shape. TEST-LINKED and PURE. Points are image pixels from the top left.

import CoreGraphics
import Foundation
import simd

enum LuskoEditFileMarks {
    /// Pixels per point for marks and text. A photo is shown shrunk to fit, so a 4 point line drawn 4 pixels wide would be
    /// a hair on it; this makes a mark look the same on a phone photo as on a small picture.
    static func weight(for size: CGSize) -> CGFloat {
        max(1, max(size.width, size.height) / 600)
    }

    /// A drag that starts on the selected mark moves it. In Edit File not with the pen: the next stroke of a letter or a
    /// drawing starts on the last one. A click on a stroke still picks it up.
    static func dragMovesSelected(with tool: ScreenshotSupport.Tool, isFile: Bool) -> Bool {
        if tool == .select || tool == .crop || tool == .expandCanvas { return false }
        return !(isFile && tool == .freehand)
    }

    /// A box dragged out with no width or no height draws nothing, so it must not stay as a mark.
    static func leavesNothing(_ mark: ScreenshotSupport.Annotation) -> Bool {
        mark.tool.dragsRect && (mark.rect.width < 1 || mark.rect.height < 1)
    }

    static func size(_ size: CGSize, after turn: LuskoEditFileTurn) -> CGSize {
        switch turn {
        case .left, .right: return CGSize(width: size.height, height: size.width)
        case .flipSideways, .flipUpDown: return size
        }
    }

    static func point(_ point: CGPoint, in size: CGSize, after turn: LuskoEditFileTurn) -> CGPoint {
        switch turn {
        case .right: return CGPoint(x: size.height - point.y, y: point.x)
        case .left: return CGPoint(x: point.y, y: size.width - point.x)
        case .flipSideways: return CGPoint(x: size.width - point.x, y: point.y)
        case .flipUpDown: return CGPoint(x: point.x, y: size.height - point.y)
        }
    }

    /// Marks stay on what they point at. Text stays readable: its box moves with the picture and the words stay upright.
    static func marks(_ marks: [ScreenshotSupport.Annotation], in size: CGSize,
                      after turn: LuskoEditFileTurn) -> [ScreenshotSupport.Annotation] {
        let turned = Self.size(size, after: turn)
        return marks.map { mark in
            var moved = mark
            moved.points = mark.points.map { point($0, in: size, after: turn) }
            // Pictures and signatures stay upright too.
            if mark.tool == .text || mark.tool == .sticker || mark.tool == .image {
                let centre = point(CGPoint(x: mark.rect.midX, y: mark.rect.midY), in: size, after: turn)
                moved.rect.origin = CGPoint(
                    x: kept(centre.x - mark.rect.width / 2, within: turned.width - mark.rect.width),
                    y: kept(centre.y - mark.rect.height / 2, within: turned.height - mark.rect.height))
            } else {
                let a = point(CGPoint(x: mark.rect.minX, y: mark.rect.minY), in: size, after: turn)
                let b = point(CGPoint(x: mark.rect.maxX, y: mark.rect.maxY), in: size, after: turn)
                moved.rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            }
            return moved
        }
    }

    private static func kept(_ value: CGFloat, within limit: CGFloat) -> CGFloat {
        min(max(value, 0), max(limit, 0))
    }

    static func marks(_ marks: [ScreenshotSupport.Annotation], scaledBy factor: CGFloat) -> [ScreenshotSupport.Annotation] {
        marks.map { mark in
            var scaled = mark
            scaled.points = mark.points.map { CGPoint(x: $0.x * factor, y: $0.y * factor) }
            scaled.rect = CGRect(x: mark.rect.minX * factor, y: mark.rect.minY * factor,
                                 width: mark.rect.width * factor, height: mark.rect.height * factor)
            scaled.renderReferenceSize = mark.renderReferenceSize.map {
                CGSize(width: $0.width * factor, height: $0.height * factor)
            }
            return scaled
        }
    }

    /// A mark drawn on a picture leaned one way, moved to where it belongs when it leans another.
    static func mark(_ mark: ScreenshotSupport.Annotation, from: LuskoEditFileLeaning, to: LuskoEditFileLeaning) -> ScreenshotSupport.Annotation {
        guard from != to else { return mark }
        let across = to.matrix * from.matrix.inverse
        func move(_ point: CGPoint) -> CGPoint { LuskoEditFileLeaning.through(across, point) }
        var moved = mark
        moved.points = mark.points.map(move)
        let rect = mark.rect
        switch mark.tool {
        case .counter:
            moved.rect.origin = move(rect.origin)
            moved.renderReferenceSize = mark.renderReferenceSize ?? CGSize(width: from.size.width, height: from.size.height)
        case .text, .sticker, .image:
            // Words stay upright and as large as they were, inside the picture as long as their spot is.
            let centre = move(CGPoint(x: rect.midX, y: rect.midY))
            moved.rect.origin = CGPoint(x: centre.x - rect.width / 2, y: centre.y - rect.height / 2)
            if CGRect(x: 0, y: 0, width: to.size.width, height: to.size.height).contains(centre) {
                moved.rect.origin = CGPoint(x: kept(moved.rect.minX, within: CGFloat(to.size.width) - rect.width),
                                            y: kept(moved.rect.minY, within: CGFloat(to.size.height) - rect.height))
            }
        case .ellipse:
            // A circle stays one: only its own outline has to fit, not the box around it.
            moved.rect = box(around: (0..<32).map { step in
                let angle = CGFloat(step) / 16 * .pi
                return move(CGPoint(x: rect.midX + rect.width / 2 * cos(angle), y: rect.midY + rect.height / 2 * sin(angle)))
            })
        default:
            // Everything that was inside still is, which a blur has to promise.
            guard rect.width > 0 || rect.height > 0 else { break }
            moved.rect = box(around: [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                                      CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].map(move))
            // And is hidden as well as before, though the trimmed picture is smaller.
            if mark.tool == .pixelate { moved.renderReferenceSize = mark.renderReferenceSize ?? CGSize(width: from.size.width, height: from.size.height) }
        }
        return moved
    }

    private static func box(around points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .zero }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// The few choices each mark has. The screenshot editor has more of all three.
enum LuskoEditFileMarkStyle {
    /// Arrow, line, box, circle, text and blur, in that order.
    static let tools: [ScreenshotSupport.Tool] = [.arrow, .line, .rect, .ellipse, .text, .pixelate]
    /// Behind More.
    static let moreTools: [ScreenshotSupport.Tool] = [.freehand, .highlight, .counter, .sticker, .spotlight, .redact]
    /// Small, medium, large, huge.
    static let textSizes = [16, 28, 48, 96]
    /// Normal, strong, strongest. The two weaker levels can leave large writing readable, so they are not offered.
    static let blurLevels = [3, 4, 5]
}

/// The shapes offered while cropping.
enum LuskoEditFileCropShape: String, CaseIterable, Equatable, Sendable {
    case free, square, fourThree, threeFour, wide, tall

    /// Width over height; nil is any shape.
    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .fourThree: return 4.0 / 3
        case .threeFour: return 3.0 / 4
        case .wide: return 16.0 / 9
        case .tall: return 9.0 / 16
        }
    }

    /// Nil for the two that have words.
    var figures: String? {
        switch self {
        case .free, .square: return nil
        case .fourThree: return "4:3"
        case .threeFour: return "3:4"
        case .wide: return "16:9"
        case .tall: return "9:16"
        }
    }
}

enum LuskoEditFileCrop {
    /// The largest area of `ratio` in the middle of the picture.
    static func largest(ratio: CGFloat, in bounds: CGRect) -> CGRect {
        guard ratio > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        var size = CGSize(width: bounds.width, height: bounds.width / ratio)
        if size.height > bounds.height { size = CGSize(width: bounds.height * ratio, height: bounds.height) }
        size = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        return CGRect(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// A crop after dragging a grip to `point` with its shape kept. A corner holds the opposite corner still; a side holds
    /// the opposite side and grows evenly around the middle. It stops at the picture's edge rather than changing shape.
    static func dragged(_ origin: CGRect, handle: ScreenshotSupport.Handle, to point: CGPoint,
                        ratio: CGFloat, in bounds: CGRect) -> CGRect {
        let least: CGFloat = 8
        let x: Int = [.topLeft, .left, .bottomLeft].contains(handle) ? -1 : ([.topRight, .right, .bottomRight].contains(handle) ? 1 : 0)
        let y: Int = [.topLeft, .top, .topRight].contains(handle) ? -1 : ([.bottomLeft, .bottom, .bottomRight].contains(handle) ? 1 : 0)
        let anchor = CGPoint(x: x < 0 ? origin.maxX : (x > 0 ? origin.minX : origin.midX),
                             y: y < 0 ? origin.maxY : (y > 0 ? origin.minY : origin.midY))
        // The width asked for, from whichever direction the grip moves in.
        let byWidth = x == 0 ? 0 : (point.x - anchor.x) * CGFloat(x)
        let byHeight = y == 0 ? 0 : (point.y - anchor.y) * CGFloat(y) * ratio
        var width = max(byWidth, byHeight)
        // The room there is, from the anchor to the edges.
        let roomX = x < 0 ? anchor.x - bounds.minX : (x > 0 ? bounds.maxX - anchor.x : 2 * min(anchor.x - bounds.minX, bounds.maxX - anchor.x))
        let roomY = y < 0 ? anchor.y - bounds.minY : (y > 0 ? bounds.maxY - anchor.y : 2 * min(anchor.y - bounds.minY, bounds.maxY - anchor.y))
        width = min(max(width, least, least * ratio), roomX, roomY * ratio)
        let height = width / ratio
        return CGRect(x: x < 0 ? anchor.x - width : (x > 0 ? anchor.x : anchor.x - width / 2),
                      y: y < 0 ? anchor.y - height : (y > 0 ? anchor.y : anchor.y - height / 2),
                      width: width, height: height)
    }

    /// A new area drawn from `start` to `point` with its shape kept.
    static func drawn(from start: CGPoint, to point: CGPoint, ratio: CGFloat, in bounds: CGRect) -> CGRect {
        let start = CGPoint(x: min(max(start.x, bounds.minX), bounds.maxX), y: min(max(start.y, bounds.minY), bounds.maxY))
        let handle: ScreenshotSupport.Handle = point.x >= start.x
            ? (point.y >= start.y ? .bottomRight : .topRight)
            : (point.y >= start.y ? .bottomLeft : .topLeft)
        return dragged(CGRect(origin: start, size: .zero), handle: handle, to: point, ratio: ratio, in: bounds)
    }
}
