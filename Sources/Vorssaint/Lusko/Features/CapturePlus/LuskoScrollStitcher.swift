// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G7. Joining the pictures of an auto-scrolling capture
// (docs/lusko/WPG-SHOTTR.md section 24). TEST-LINKED and PURE.
//
// GEOMETRY. Only the rows a scroll newly revealed are kept, so memory grows with
// the finished picture, not with the number of pictures taken (upstream's own
// joiner does the same).
//
//   down:  first picture rows [0, H-f)           then, for every step of s rows,
//          the new picture's rows [H-f-s, H-f)   and at the end the LAST picture's
//          footer rows [H-f, H).
//   up:    mirror image: first picture rows [h, H), each step's rows [h, h+s), and
//          at the end the LAST picture's header rows [0, h).
//
// h and f are the fixed header and footer, decided once (on the first step) and
// kept: a toolbar is cut off the first picture and every strip and appears once.
//
// LIMITS ARE CHECKED BEFORE ANYTHING IS ALLOCATED, with checked arithmetic. A step
// that would pass the user's height cap or the pixel limit is cut to the rows that
// still fit, and the stitcher says which limit stopped it.

import Foundation

/// 8-bit RGBA, row-major, no padding.
struct LuskoRGBAFrame: Equatable, Sendable {
    /// Wider than any display, taller than the largest finished capture.
    static let maxWidth = 32_768
    static let maxHeight = 262_144
    /// The hard safety limit on one picture's pixels: 80 million (320 MB of RGBA).
    static let maxPixels = 80_000_000

    let width: Int
    let height: Int
    let bytes: [UInt8]

    static func isValidSize(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, width <= maxWidth, height <= maxHeight else { return false }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && count <= maxPixels
    }

    init?(width: Int, height: Int, bytes: [UInt8]) {
        guard Self.isValidSize(width: width, height: height), bytes.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// Builds a picture from a pixel function returning red, green, blue (alpha 255).
    init?(width: Int, height: Int, _ pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8)) {
        guard Self.isValidSize(width: width, height: height) else { return nil }
        var buffer = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let i = (y * width + x) * 4
                buffer[i] = r
                buffer[i + 1] = g
                buffer[i + 2] = b
            }
        }
        self.width = width
        self.height = height
        self.bytes = buffer
    }

    /// A copy of the given rows, or nil when the range is not inside the picture.
    func rows(_ range: Range<Int>) -> LuskoRGBAFrame? {
        guard range.lowerBound >= 0, range.upperBound <= height, !range.isEmpty else { return nil }
        let start = range.lowerBound * width * 4
        let end = range.upperBound * width * 4
        return LuskoRGBAFrame(width: width, height: range.count, bytes: Array(bytes[start..<end]))
    }

    /// The luma of every pixel (integer Rec. 601 weights; alpha is ignored).
    var luma: LuskoLumaFrame? {
        let count = width * height
        var out = [UInt8](repeating: 0, count: count)
        bytes.withUnsafeBufferPointer { px in
            for i in 0..<count {
                let p = i * 4
                let weighted: Int = 77 * Int(px[p]) + 150 * Int(px[p + 1]) + 29 * Int(px[p + 2])
                out[i] = UInt8(weighted >> 8)
            }
        }
        return LuskoLumaFrame(width: width, height: height, pixels: out)
    }

    /// Screen capture can pad a region with a fully transparent outer row or column.
    /// Cutting it keeps every picture of one session the same size and keeps a dark
    /// seam out of the join. Only FULLY transparent outer rows and columns go.
    func trimmingTransparentEdges() -> LuskoRGBAFrame? {
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
        func rowClear(_ y: Int, _ cols: Range<Int>) -> Bool { cols.allSatisfy { alpha($0, y) == 0 } }
        func colClear(_ x: Int, _ rows: Range<Int>) -> Bool { rows.allSatisfy { alpha(x, $0) == 0 } }
        var top = 0, bottom = height, left = 0, right = width
        while top < bottom, rowClear(top, 0..<width) { top += 1 }
        while bottom > top, rowClear(bottom - 1, 0..<width) { bottom -= 1 }
        guard top < bottom else { return nil }
        while left < right, colClear(left, top..<bottom) { left += 1 }
        while right > left, colClear(right - 1, top..<bottom) { right -= 1 }
        guard left < right else { return nil }
        if top == 0, bottom == height, left == 0, right == width { return self }
        let newWidth = right - left, newHeight = bottom - top
        guard Self.isValidSize(width: newWidth, height: newHeight) else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(newWidth * newHeight * 4)
        for y in top..<bottom {
            let start = (y * width + left) * 4
            out.append(contentsOf: bytes[start..<(start + newWidth * 4)])
        }
        return LuskoRGBAFrame(width: newWidth, height: newHeight, bytes: out)
    }
}

/// The user's cap and the hard limits.
enum LuskoScrollLimits {
    static let defaultHeightCap = 20_000
    static let minimumHeightCap = 2_000
    static let maximumHeightCap = 200_000
    /// The most pictures one capture takes.
    static let maximumFrames = 512
    /// The longest one capture runs, seconds.
    static let maximumDuration: TimeInterval = 180

    static func clampedHeightCap(_ value: Int) -> Int {
        min(max(value, minimumHeightCap), maximumHeightCap)
    }

    /// The most rows a finished capture of this width may have: the user's cap,
    /// but never more than fit in the pixel limit. Never less than `frameHeight`,
    /// so a cap below one picture still gives that picture.
    static func rowLimit(width: Int, frameHeight: Int, heightCap: Int,
                         pixelLimit: Int = LuskoRGBAFrame.maxPixels) -> Int {
        guard width > 0, pixelLimit > 0 else { return frameHeight }
        let byPixels = pixelLimit / width
        let byHeight = min(LuskoRGBAFrame.maxHeight, clampedHeightCap(heightCap))
        return max(frameHeight, min(byHeight, byPixels))
    }
}

enum LuskoScrollRefusal: Error, Equatable, Sendable {
    case frameTooLarge
    case sizeMismatch
    case badShift
    case badBands
    case alreadyStopped
}

enum LuskoScrollStop: Equatable, Sendable {
    /// The user's height cap was reached.
    case heightCap
    /// The hard pixel limit was reached before the user's cap.
    case pixelLimit
}

struct LuskoScrollStitcher {
    let width: Int
    let frameHeight: Int
    let direction: LuskoScrollDirection
    /// The most rows the finished picture may have (see `LuskoScrollLimits.rowLimit`).
    let rowLimit: Int
    /// True when the pixel limit, not the user's cap, set `rowLimit`.
    private let limitIsPixels: Bool

    private var first: LuskoRGBAFrame?
    private var strips: [LuskoRGBAFrame] = []
    private var trailer: LuskoRGBAFrame?
    private var established: LuskoFixedBands?
    private var stripRows = 0
    private(set) var stopped: LuskoScrollStop?

    /// Nil when the first picture cannot be a valid picture.
    /// `pixelLimit` is the hard limit on the finished picture's pixels; only a test
    /// passes anything but the default.
    init?(first: LuskoRGBAFrame, direction: LuskoScrollDirection, heightCap: Int,
          pixelLimit: Int = LuskoRGBAFrame.maxPixels) {
        guard first.height >= LuskoScrollMatcher.minimumFrameHeight else { return nil }
        self.width = first.width
        self.frameHeight = first.height
        self.direction = direction
        self.rowLimit = LuskoScrollLimits.rowLimit(width: first.width, frameHeight: first.height,
                                                   heightCap: heightCap, pixelLimit: pixelLimit)
        self.limitIsPixels = pixelLimit / max(1, first.width)
            < min(LuskoRGBAFrame.maxHeight, LuskoScrollLimits.clampedHeightCap(heightCap))
        self.first = first
    }

    /// Rows the finished picture has now.
    var height: Int {
        guard let established else { return frameHeight }
        return stripRows + trailerRows(established)
    }

    var bands: LuskoFixedBands? { established }

    private func trailerRows(_ bands: LuskoFixedBands) -> Int {
        direction == .down ? bands.footer : bands.header
    }

    /// Adds the rows `current` revealed, `shift` rows of new content, with the fixed
    /// bands the matcher found. Returns a stop when a limit was reached (the rows that
    /// still fit have been added), nil when the capture can go on.
    mutating func advance(current: LuskoRGBAFrame, shift: Int, bands: LuskoFixedBands) -> Result<LuskoScrollStop?, LuskoScrollRefusal> {
        if stopped != nil { return .failure(.alreadyStopped) }
        guard current.width == width, current.height == frameHeight else { return .failure(.sizeMismatch) }
        let bands = established ?? bands
        guard bands.header >= 0, bands.footer >= 0, bands.header + bands.footer < frameHeight else {
            return .failure(.badBands)
        }
        let moving = frameHeight - bands.header - bands.footer
        guard shift >= 1, shift < moving else { return .failure(.badShift) }

        // Establish the bands: cut the first picture down to its moving part plus
        // (for the direction of travel) nothing; the other side is the trailer.
        var firstSlice: LuskoRGBAFrame?
        if established == nil {
            let range = direction == .down ? 0..<(frameHeight - bands.footer) : bands.header..<frameHeight
            guard let cut = first?.rows(range) else { return .failure(.badBands) }
            firstSlice = cut
        }
        let trailerRange = direction == .down ? (frameHeight - bands.footer)..<frameHeight : 0..<bands.header
        let newTrailer = trailerRange.isEmpty ? nil : current.rows(trailerRange)

        // Rows still allowed, before anything is copied.
        let baseRows = firstSlice?.height ?? stripRows
        let (withTrailer, overflow) = baseRows.addingReportingOverflow(trailerRows(bands))
        guard !overflow else { return .failure(.frameTooLarge) }
        let room = rowLimit - withTrailer
        let take = min(shift, max(0, room))
        // A strip cut short keeps the rows next to what is already there: the top of
        // a downward strip, the bottom of an upward one.
        let stripRange: Range<Int> = direction == .down
            ? (frameHeight - bands.footer - shift)..<(frameHeight - bands.footer - shift + take)
            : (bands.header + shift - take)..<(bands.header + shift)
        let strip: LuskoRGBAFrame? = take > 0 ? current.rows(stripRange) : nil
        if take > 0, strip == nil { return .failure(.badShift) }

        if let firstSlice {
            strips = [firstSlice]
            stripRows = firstSlice.height
            established = bands
            first = nil
        }
        if let strip {
            strips.append(strip)
            stripRows += strip.height
        }
        trailer = newTrailer
        if take < shift {
            stopped = limitIsPixels ? .pixelLimit : .heightCap
            return .success(stopped)
        }
        if height >= rowLimit {
            stopped = limitIsPixels ? .pixelLimit : .heightCap
            return .success(stopped)
        }
        return .success(nil)
    }

    /// The finished picture. With no step taken, the first picture as it was.
    func finish() -> LuskoRGBAFrame? {
        guard established != nil else { return first }
        var ordered = direction == .down ? strips : strips.reversed()
        if let trailer {
            if direction == .down { ordered.append(trailer) } else { ordered.insert(trailer, at: 0) }
        }
        var rows = 0
        for piece in ordered {
            let (sum, overflow) = rows.addingReportingOverflow(piece.height)
            guard !overflow else { return nil }
            rows = sum
        }
        guard LuskoRGBAFrame.isValidSize(width: width, height: rows) else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(width * rows * 4)
        for piece in ordered { out.append(contentsOf: piece.bytes) }
        return LuskoRGBAFrame(width: width, height: rows, bytes: out)
    }
}
