// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// How the picture is turned and flipped before anything is drawn on it.
///
/// The state is a quarter-turn count (clockwise, as on screen) and two flips,
/// applied in that order: the flips act on the turned picture, so "flip
/// horizontal" is always left to right in the frame the person is looking at.
/// Every edit a person makes is a single step on that frame, and each step maps
/// the areas already drawn on the picture (blurs) with it, so a blur keeps
/// covering the same thing after the picture is turned.
///
/// The default is the identity, which leaves every existing recording alone.
struct RecorderOrientation: Codable, Equatable {
    enum Step: CaseIterable {
        case turnClockwise, turnCounterclockwise, flipHorizontal, flipVertical
    }

    /// Clockwise quarter turns, 0...3.
    let quarterTurns: Int
    let flipsHorizontally: Bool
    let flipsVertically: Bool

    static let identity = RecorderOrientation()

    /// Two turns and both flips are the same picture as no turn and no flip,
    /// and one turn with both flips is the same as three turns. Every value is
    /// stored in the one form the search below finds first, so pictures that
    /// look alike compare equal.
    init(quarterTurns: Int = 0, flipsHorizontally: Bool = false, flipsVertically: Bool = false) {
        let target = Matrix.of(turns: quarterTurns, horizontal: flipsHorizontally,
                               vertical: flipsVertically)
        let stored = Self.canonicalTuple(for: target)
        self.quarterTurns = stored.turns
        self.flipsHorizontally = stored.horizontal
        self.flipsVertically = stored.vertical
    }

    private enum CodingKeys: String, CodingKey {
        case quarterTurns, flipsHorizontally, flipsVertically
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(quarterTurns: try container.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0,
                  flipsHorizontally: try container.decodeIfPresent(Bool.self, forKey: .flipsHorizontally) ?? false,
                  flipsVertically: try container.decodeIfPresent(Bool.self, forKey: .flipsVertically) ?? false)
    }

    private static func canonicalTuple(for target: Matrix) -> (turns: Int, horizontal: Bool, vertical: Bool) {
        for turns in 0..<4 {
            for horizontal in [false, true] {
                for vertical in [false, true]
                where Matrix.of(turns: turns, horizontal: horizontal, vertical: vertical) == target {
                    return (turns, horizontal, vertical)
                }
            }
        }
        return (0, false, false)
    }

    var isIdentity: Bool { self == .identity }

    /// Odd quarter turns swap the picture's width and height.
    var swapsAxes: Bool { quarterTurns % 2 == 1 }

    func outputSize(for size: CGSize) -> CGSize {
        swapsAxes ? CGSize(width: size.height, height: size.width) : size
    }

    /// The step applied to the picture as it is now, in the same frame the
    /// person sees. The result is decoded back into turns and flips.
    func applying(_ step: Step) -> RecorderOrientation {
        let stepMatrix: Matrix
        switch step {
        case .turnClockwise: stepMatrix = Matrix.clockwise
        case .turnCounterclockwise: stepMatrix = Matrix.clockwise.times(.clockwise).times(.clockwise)
        case .flipHorizontal: stepMatrix = Matrix.flipHorizontal
        case .flipVertical: stepMatrix = Matrix.flipVertical
        }
        let stored = Self.canonicalTuple(for: stepMatrix.times(matrix))
        return RecorderOrientation(quarterTurns: stored.turns,
                                   flipsHorizontally: stored.horizontal,
                                   flipsVertically: stored.vertical)
    }

    /// Core Image measures from the bottom-left in pixels. The picture is
    /// turned first and then flipped in the turned frame, which is what
    /// `applying` describes.
    func transform(forInputSize size: CGSize) -> CGAffineTransform {
        let w = size.width
        let h = size.height
        var result: CGAffineTransform
        switch quarterTurns {
        case 1: result = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 2: result = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 3: result = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: result = .identity
        }
        let output = outputSize(for: size)
        if flipsHorizontally {
            result = result.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1,
                                                            tx: output.width, ty: 0))
        }
        if flipsVertically {
            result = result.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                                            tx: 0, ty: output.height))
        }
        return result
    }

    /// Maps a point in the picture's own 0...1 space (bottom-left origin, the
    /// space blur areas are stored in) to where it lands after the orientation.
    func map(_ point: CGPoint) -> CGPoint {
        let centered = CGPoint(x: point.x - 0.5, y: point.y - 0.5)
        let mapped = matrix.apply(centered)
        return CGPoint(x: mapped.x + 0.5, y: mapped.y + 0.5)
    }

    /// The same mapping for a rectangle in the 0...1 space.
    func map(rect: CGRect) -> CGRect {
        let a = map(rect.origin)
        let b = map(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                      width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    /// The matrix for turns followed by flips, acting on centered coordinates.
    private var matrix: Matrix {
        Matrix.of(turns: quarterTurns, horizontal: flipsHorizontally, vertical: flipsVertically)
    }

    private struct Matrix: Equatable {
        let a: Int, b: Int, c: Int, d: Int

        static let identity = Matrix(a: 1, b: 0, c: 0, d: 1)
        /// (x, y) to (y, -x): a clockwise quarter turn with y pointing up.
        static let clockwise = Matrix(a: 0, b: 1, c: -1, d: 0)
        static let flipHorizontal = Matrix(a: -1, b: 0, c: 0, d: 1)
        static let flipVertical = Matrix(a: 1, b: 0, c: 0, d: -1)

        static func of(turns: Int, horizontal: Bool, vertical: Bool) -> Matrix {
            var result = identity
            for _ in 0..<(((turns % 4) + 4) % 4) { result = clockwise.times(result) }
            if horizontal { result = flipHorizontal.times(result) }
            if vertical { result = flipVertical.times(result) }
            return result
        }

        func times(_ other: Matrix) -> Matrix {
            Matrix(a: a * other.a + b * other.c, b: a * other.b + b * other.d,
                   c: c * other.a + d * other.c, d: c * other.b + d * other.d)
        }

        func apply(_ point: CGPoint) -> CGPoint {
            CGPoint(x: CGFloat(a) * point.x + CGFloat(b) * point.y,
                    y: CGFloat(c) * point.x + CGFloat(d) * point.y)
        }
    }
}
