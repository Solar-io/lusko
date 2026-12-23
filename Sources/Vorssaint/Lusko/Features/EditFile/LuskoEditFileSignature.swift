// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// A signature drawn once and kept on this Mac, in a file of its own that no settings backup carries. TEST-LINKED.

import CoreGraphics
import Foundation

struct LuskoEditFileSignature: Equatable, Codable, Sendable {
    /// What was drawn, in the pad's points from its top left.
    var strokes: [[CGPoint]]

    static let line: CGFloat = 2.6
    /// Pixels per pad point, so it stays sharp on a large photo.
    static let detail: CGFloat = 6
    static let mostPoints = 20_000

    static var standardFile: URL {
        LuskoConfigPaths.containerURL.appendingPathComponent("edit-file/signature.json")
    }

    /// A dot alone is no signature.
    var isEmpty: Bool { !strokes.contains { $0.count > 1 } }

    static func load(from file: URL = standardFile) -> LuskoEditFileSignature? {
        guard let data = try? Data(contentsOf: file), data.count < 2_000_000,
              let signature = try? JSONDecoder().decode(LuskoEditFileSignature.self, from: data), !signature.isEmpty,
              signature.strokes.joined().count <= mostPoints else { return nil }
        return signature
    }

    @discardableResult
    func save(to file: URL = standardFile) -> Bool {
        guard !isEmpty else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            return false
        }
    }

    static func delete(_ file: URL = standardFile) {
        try? FileManager.default.removeItem(at: file)
    }

    /// Black ink on nothing, trimmed to what was drawn.
    func picture(ink: CGColor = CGColor(srgbRed: 0.05, green: 0.05, blue: 0.08, alpha: 1)) -> CGImage? {
        let points = strokes.filter { $0.count > 1 }.joined()
        guard let first = points.first else { return nil }
        let bounds = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            .insetBy(dx: -Self.line * 1.5, dy: -Self.line * 1.5)
        let width = Int((bounds.width * Self.detail).rounded(.up)), height = Int((bounds.height * Self.detail).rounded(.up))
        guard width > 0, height > 0, width <= 8_000, height <= 8_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: Self.detail, y: -Self.detail)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.setStrokeColor(ink)
        context.setLineWidth(Self.line)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where stroke.count > 1 {
            context.move(to: stroke[0])
            // Curves through the middles smooth a trackpad's steps.
            for (previous, current) in zip(stroke, stroke.dropFirst()) {
                context.addQuadCurve(to: CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2), control: previous)
            }
            context.addLine(to: stroke[stroke.count - 1])
            context.strokePath()
        }
        return context.makeImage()
    }
}
