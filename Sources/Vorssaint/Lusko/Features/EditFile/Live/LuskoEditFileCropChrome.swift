// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// What Edit File draws over the picture while cropping: everything outside goes dark, thirds inside, and corners and side
// bars big enough to see and grab. `unit` is one point on screen in image pixels, so it looks the same at any zoom. APP-ONLY.

import CoreGraphics

enum LuskoEditFileCropChrome {
    static func draw(_ draft: CGRect, picture: CGSize, unit: CGFloat, in cg: CGContext) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setFillColor(CGColor(gray: 0, alpha: 0.55))
        cg.addRect(CGRect(origin: .zero, size: picture))
        cg.addRect(draft)
        cg.fillPath(using: .evenOdd)
        guard draft.width > 0, draft.height > 0 else { return }

        cg.setStrokeColor(CGColor(gray: 1, alpha: 0.38))
        cg.setLineWidth(unit)
        for part in [1.0 / 3, 2.0 / 3] {
            cg.move(to: CGPoint(x: draft.minX + draft.width * part, y: draft.minY))
            cg.addLine(to: CGPoint(x: draft.minX + draft.width * part, y: draft.maxY))
            cg.move(to: CGPoint(x: draft.minX, y: draft.minY + draft.height * part))
            cg.addLine(to: CGPoint(x: draft.maxX, y: draft.minY + draft.height * part))
        }
        cg.strokePath()

        cg.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        cg.setLineWidth(1.5 * unit)
        cg.stroke(draft)

        // The grips sit just inside the edge, so at the picture's own border none of one is cut off.
        let weight = 5 * unit
        let arm = min(24 * unit, min(draft.width, draft.height) / 3)
        let grip = draft.insetBy(dx: min(weight / 2, draft.width / 2), dy: min(weight / 2, draft.height / 2))
        let path = CGMutablePath()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: grip.minX, y: grip.minY), 1, 1), (CGPoint(x: grip.maxX, y: grip.minY), -1, 1),
            (CGPoint(x: grip.maxX, y: grip.maxY), -1, -1), (CGPoint(x: grip.minX, y: grip.maxY), 1, -1),
        ]
        for (corner, x, y) in corners {
            path.move(to: CGPoint(x: corner.x + arm * x, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * y))
        }
        for x in [grip.minX, grip.maxX] {
            path.move(to: CGPoint(x: x, y: grip.midY - arm / 2))
            path.addLine(to: CGPoint(x: x, y: grip.midY + arm / 2))
        }
        for y in [grip.minY, grip.maxY] {
            path.move(to: CGPoint(x: grip.midX - arm / 2, y: y))
            path.addLine(to: CGPoint(x: grip.midX + arm / 2, y: y))
        }
        cg.setLineCap(.square)
        cg.setLineJoin(.miter)
        // A thin dark rim keeps the white grips visible on a white picture.
        for (width, color) in [(weight + 1.5 * unit, CGColor(gray: 0, alpha: 0.35)), (weight, CGColor(gray: 1, alpha: 1))] {
            cg.addPath(path)
            cg.setLineWidth(width)
            cg.setStrokeColor(color)
            cg.strokePath()
        }
    }
}
