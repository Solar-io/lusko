// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Edit File's straightening: turning a picture by a few degrees and correcting one taken looking up or from the side. The
// middle of the picture stays where it is at its own size, and the largest area of the same shape that has no empty corner is
// what is left. TEST-LINKED. Points are image pixels from the top left.

import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import simd

/// The straighten and tilt sliders, all 0 when nothing is changed.
struct LuskoEditFileLean: Equatable, Sendable {
    static let mostDegrees = 45.0
    /// What a tilt slider's end stands for: the camera pointed this far off.
    static let mostTilt = 32.0

    /// Clockwise, -45 to 45.
    var degrees: Double = 0 { didSet { degrees = Self.kept(degrees, Self.mostDegrees) } }
    /// -1 to 1. Above 0 the top comes nearer, which sets a building upright that was taken from below.
    var upDown: Double = 0 { didSet { upDown = Self.kept(upDown, 1) } }
    /// -1 to 1. Above 0 the right side comes nearer.
    var sideways: Double = 0 { didSet { sideways = Self.kept(sideways, 1) } }

    init(degrees: Double = 0, upDown: Double = 0, sideways: Double = 0) {
        self.degrees = Self.kept(degrees, Self.mostDegrees)
        self.upDown = Self.kept(upDown, 1)
        self.sideways = Self.kept(sideways, 1)
    }

    private static func kept(_ value: Double, _ most: Double) -> Double { value.isFinite ? min(max(value, -most), most) : 0 }

    var isNeutral: Bool { degrees == 0 && upDown == 0 && sideways == 0 }
    var isTilted: Bool { upDown != 0 || sideways != 0 }

    // MARK: The slider

    /// Most pictures need a degree or two, so the middle of the slider moves slowly and its ends quickly.
    static func degrees(at position: Double) -> Double {
        let size = pow(min(abs(position), 1), 1.8) * mostDegrees
        return size < 0.15 ? 0 : (copysign(size, position) * 10).rounded() / 10
    }

    static func position(of degrees: Double) -> Double {
        copysign(pow(min(abs(degrees) / mostDegrees, 1), 1 / 1.8), degrees)
    }
}

/// Where each point of a picture goes when it is leaned.
struct LuskoEditFileLeaning: Equatable, Sendable {
    let from: CGSize
    /// What is left, in whole pixels.
    let size: LuskoPixelSize
    /// From the picture's pixels to the leaned one's.
    let matrix: simd_double3x3

    init(_ lean: LuskoEditFileLean, of from: CGSize) {
        self.from = from
        let whole = LuskoPixelSize(width: Int(from.width), height: Int(from.height))
        guard !lean.isNeutral, from.width >= 1, from.height >= 1 else {
            (size, matrix) = (whole, matrix_identity_double3x3)
            return
        }
        let w = Double(from.width), h = Double(from.height)
        let around = Self.around(lean, longest: max(w, h))
        // The picture's outline once leaned, around its middle.
        let outline = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { Self.through(around, SIMD2($0.0 * w / 2, $0.1 * h / 2)) }
        // How large an area of the picture's shape fits inside, held back a pixel so no edge is blended with nothing. It is a
        // pixel of the small version shown while the slider moves, so that one has the very same outline.
        let spare = max(1, max(w, h) / Double(LuskoEditFilePicture.previewSide))
        var share = 1.0
        for (a, b) in zip(outline, outline.dropFirst() + [outline[0]]) {
            let edge = b - a
            let length = max(simd_length(edge), 1e-9)
            let inward = SIMD2(-edge.y, edge.x) / length
            let room = -simd_dot(inward, a) - spare
            share = min(share, room / (abs(inward.x) * w / 2 + abs(inward.y) * h / 2))
        }
        let left = LuskoPixelSize(width: max(1, Int((w * share).rounded(.down))), height: max(1, Int((h * share).rounded(.down))))
        size = left
        matrix = Self.shift(Double(left.width) / 2, Double(left.height) / 2) * around * Self.shift(-w / 2, -h / 2)
    }

    /// The turn and the tilts around the middle, seen from as far away as an ordinary lens would be.
    private static func around(_ lean: LuskoEditFileLean, longest: Double) -> simd_double3x3 {
        let turn = lean.degrees * .pi / 180
        let up = lean.upDown * LuskoEditFileLean.mostTilt * .pi / 180, side = lean.sideways * LuskoEditFileLean.mostTilt * .pi / 180
        let distance = longest * 1.25
        // Each point as x, y and depth, first turned, then tilted up or down, then sideways. A larger depth is further away.
        func seen(_ x: Double, _ y: Double) -> SIMD3<Double> {
            let turned = SIMD2(x * cos(turn) - y * sin(turn), x * sin(turn) + y * cos(turn))
            let (across, down, depth) = (turned.x, turned.y * cos(up), turned.y * sin(up))
            return SIMD3(across * cos(side) + depth * sin(side), down, depth * cos(side) - across * sin(side))
        }
        let x = seen(1, 0), y = seen(0, 1)
        return simd_double3x3(columns: (SIMD3(x.x, x.y, x.z / distance), SIMD3(y.x, y.y, y.z / distance), SIMD3(0, 0, 1)))
    }

    private static func shift(_ x: Double, _ y: Double) -> simd_double3x3 {
        simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(x, y, 1)))
    }

    static func through(_ matrix: simd_double3x3, _ point: SIMD2<Double>) -> SIMD2<Double> {
        let p = matrix * SIMD3(point.x, point.y, 1)
        // Never through the eye itself.
        return SIMD2(p.x, p.y) / max(p.z, 1e-6)
    }

    static func through(_ matrix: simd_double3x3, _ point: CGPoint) -> CGPoint {
        let p = through(matrix, SIMD2(Double(point.x), Double(point.y)))
        return CGPoint(x: p.x, y: p.y)
    }

    func point(_ point: CGPoint) -> CGPoint { Self.through(matrix, point) }
}

extension LuskoEditFilePicture {
    static func leaned(_ image: CGImage, _ lean: LuskoEditFileLean) -> CGImage? {
        guard !lean.isNeutral else { return image }
        let leaning = LuskoEditFileLeaning(lean, of: CGSize(width: image.width, height: image.height))
        return lean.isTilted ? tilted(image, leaning) : straightened(image, leaning)
    }

    /// A turn alone. Core Graphics keeps fine detail better than Core Image's tilt does.
    private static func straightened(_ image: CGImage, _ leaning: LuskoEditFileLeaning) -> CGImage? {
        guard let context = canvas(leaning.size.width, leaning.size.height, like: image) else { return nil }
        let m = leaning.matrix.columns
        context.translateBy(x: 0, y: CGFloat(leaning.size.height))
        context.scaleBy(x: 1, y: -1)
        context.concatenate(CGAffineTransform(a: m.0.x, b: m.0.y, c: m.1.x, d: m.1.y, tx: m.2.x, ty: m.2.y))
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    private static func tilted(_ image: CGImage, _ leaning: LuskoEditFileLeaning) -> CGImage? {
        let (w, h) = (CGFloat(image.width), CGFloat(image.height))
        // Core Image counts from the bottom.
        func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let p = leaning.point(CGPoint(x: x, y: y))
            return CGPoint(x: p.x, y: CGFloat(leaning.size.height) - p.y)
        }
        let filter = CIFilter.perspectiveTransform()
        filter.inputImage = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
        filter.topLeft = corner(0, 0)
        filter.topRight = corner(w, 0)
        filter.bottomRight = corner(w, h)
        filter.bottomLeft = corner(0, h)
        return filter.outputImage.flatMap { rendered($0, like: image, size: leaning.size, plainContext) }
    }
}
