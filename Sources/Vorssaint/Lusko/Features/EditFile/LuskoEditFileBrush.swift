// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The brush that paints over what Edit File is to erase: how large it is on screen, and what has been painted, in the
// picture's own pixels. Its cursor and its paint are drawn by Surface/LuskoEditFileBrushLayer.swift. TEST-LINKED.

import Combine
import CoreGraphics
import Foundation

final class LuskoEditFileBrush: ObservableObject {
    /// Across, in points on the screen. Zooming in therefore makes the brush finer on the picture, and the cursor always shows
    /// exactly what it covers.
    @Published var size = startingSize
    /// While the size is being changed: it is shown over the picture then, since the pointer is somewhere else.
    @Published var isSizing = false
    @Published private(set) var strokes: [LuskoEditFileStroke] = []
    private(set) var isDown = false
    /// Called when the mouse is let go.
    var lifted: () -> Void = {}

    static let sizes: ClosedRange<Double> = 6...120
    static let startingSize = 24.0

    /// The slider's place for a size, 0 to 1. The small sizes, which most things need, get the larger part of it.
    static func position(of size: Double) -> Double {
        ((min(max(size, sizes.lowerBound), sizes.upperBound) - sizes.lowerBound) / (sizes.upperBound - sizes.lowerBound)).squareRoot()
    }

    static func size(at position: Double) -> Double {
        let position = position.isFinite ? min(max(position, 0), 1) : 0
        return (sizes.lowerBound + position * position * (sizes.upperBound - sizes.lowerBound)).rounded()
    }

    /// The brush goes to `point` of the picture as it is shown, `zoom` points for each of its pixels.
    func paint(at point: CGPoint, zoom: CGFloat) {
        guard zoom > 0, zoom.isFinite, point.x.isFinite, point.y.isFinite else { return }
        let place = CGPoint(x: point.x / zoom, y: point.y / zoom)
        guard isDown, let last = strokes.last?.points.last else {
            isDown = true
            strokes.append(LuskoEditFileStroke(points: [place], radius: size / 2 / zoom))
            return
        }
        // The mouse reports far more places than can be told apart.
        guard hypot(place.x - last.x, place.y - last.y) * zoom >= 1 else { return }
        strokes[strokes.count - 1].points.append(place)
    }

    func lift() {
        guard isDown else { return }
        isDown = false
        lifted()
    }

    /// Takes back the last stroke. False when there is none.
    func dropLast() -> Bool {
        guard !strokes.isEmpty else { return false }
        strokes.removeLast()
        isDown = false
        return true
    }

    func clear() {
        isDown = false
        if !strokes.isEmpty { strokes = [] }
    }
}

/// Told from the window that something is no longer wanted, and asked by the work that is still running elsewhere.
final class LuskoEditFileCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
