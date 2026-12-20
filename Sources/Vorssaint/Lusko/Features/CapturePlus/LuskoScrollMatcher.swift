// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-G, slice G7. Auto-scrolling capture, the pure core (matrix rows C7 and C9;
// docs/lusko/WPG-SHOTTR.md section 4.7 and section 24): given two successive
// pictures of the same region, how far did the page move, and did it move at all?
//
// TEST-LINKED and PURE (Foundation only). Nothing here touches a window, an event
// or the screen: `Live/LuskoAutoScroller.swift` feeds it pictures and acts on the
// answers.
//
// WHAT "MOVED BY s" MEANS. Direction `.down` is the page travelling toward its
// end: new content appears at the BOTTOM of the region and row r of the new picture
// is row r + s of the old one. `.up` is the mirror image (new content at the top).
// `.up` is solved by flipping both pictures and solving `.down`, so the two cannot
// drift apart.
//
// WHY NOT TAKE THE FIRST GOOD MATCH. A page is full of repeats (stripes, table rows,
// blank bands). Several shifts can fit equally well; picking one of them draws a seam
// through the picture. So the matcher looks at every distinct shift, and when two
// fit about equally well it says `.ambiguous` instead of guessing, unless the caller
// knows roughly how far it asked the page to move (`hint`) and exactly one candidate
// is near that.

import Foundation

enum LuskoScrollDirection: String, Equatable, Sendable {
    /// The page travels toward its end: new content appears at the bottom.
    case down
    /// The page travels toward its start: new content appears at the top.
    case up

    var reversed: LuskoScrollDirection { self == .down ? .up : .down }
}

/// Rows at the top and bottom of the region that stay put while the page moves
/// behind them (a toolbar, a tab bar, a composer).
struct LuskoFixedBands: Equatable, Sendable {
    var header = 0
    var footer = 0
    static let none = LuskoFixedBands()
}

/// An 8-bit luma picture, row-major, no padding.
struct LuskoLumaFrame: Equatable, Sendable {
    static let maxSide = 32_768
    static let maxPixels = 100_000_000

    let width: Int
    let height: Int
    let pixels: [UInt8]

    /// Both sides within range and the product within `maxPixels`. Checked before
    /// any buffer is built.
    static func isValidSize(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, width <= maxSide, height <= maxSide else { return false }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && count <= maxPixels
    }

    init?(width: Int, height: Int, pixels: [UInt8]) {
        guard Self.isValidSize(width: width, height: height), pixels.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Builds a picture from a pixel function. The size is checked before the
    /// buffer exists.
    init?(width: Int, height: Int, _ pixel: (_ x: Int, _ y: Int) -> UInt8) {
        guard Self.isValidSize(width: width, height: height) else { return nil }
        var buffer = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width { buffer[y * width + x] = pixel(x, y) }
        }
        self.width = width
        self.height = height
        self.pixels = buffer
    }

    func flippedVertically() -> LuskoLumaFrame {
        var flipped = [UInt8](repeating: 0, count: pixels.count)
        for y in 0..<height {
            let from = y * width
            let to = (height - 1 - y) * width
            for x in 0..<width { flipped[to + x] = pixels[from + x] }
        }
        return LuskoLumaFrame(width: width, height: height, pixels: flipped)!
    }
}

enum LuskoScrollMatch: Equatable, Sendable {
    /// The moving part of the picture did not change.
    case unchanged
    /// The page moved by `shift` rows in the asked direction. `residual` is the mean
    /// absolute difference (0 to 255) over the sampled columns of the rows that
    /// should agree.
    case advanced(shift: Int, residual: Double)
    /// Two or more shifts fit about equally well and nothing says which is right.
    case ambiguous
    /// Nothing fits: the page moved further than the overlap allows, changed under
    /// us, or the pictures do not match in size.
    case unmatched
}

enum LuskoScrollMatcher {
    /// A row agrees when its mean absolute difference over the sampled columns is
    /// at most this many grey levels (compression and anti-aliasing noise).
    static let rowTolerance = 6
    /// Fewest rows a picture must have for any of this to mean something.
    static let minimumFrameHeight = 48
    /// The most columns compared per row.
    static let maxSampledColumns = 48
    /// A pixel counts as changed when it moved by more than this many grey levels.
    static let changedLevel = 16
    /// The share of agreeing rows a candidate needs, in percent.
    static let acceptPercent = 85
    /// The longest unbroken run of agreeing rows a candidate needs, in percent of
    /// the rows compared.
    static let runPercent = 40
    /// Fewest rows (in the picture's own rows) the two pictures must overlap by.
    static func minimumOverlap(bandHeight: Int) -> Int { max(16, bandHeight * 12 / 100) }

    // MARK: Columns

    /// The columns compared. The outer edge is left out so an overlay scroll bar
    /// that fades in and out at the edge of a window does not read as movement.
    static func interiorColumns(width: Int) -> Range<Int> {
        let trim = min(48, width / 16)
        if width - 2 * trim < 8 { return 0..<width }
        return trim..<(width - trim)
    }

    private static func sampledColumns(width: Int) -> [Int] {
        let interior = interiorColumns(width: width)
        let step = max(1, interior.count / maxSampledColumns)
        return Array(stride(from: interior.lowerBound, to: interior.upperBound, by: step).prefix(maxSampledColumns))
    }

    // MARK: Unchanged

    /// True when the rows between the fixed bands did not change. A handful of
    /// pixels may (a blinking caret, a clock); a line of text that slid a few pixels
    /// may not.
    static func isUnchanged(_ a: LuskoLumaFrame, _ b: LuskoLumaFrame, bands: LuskoFixedBands = .none) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        var top = max(0, bands.header)
        var bottom = a.height - max(0, bands.footer)
        if bottom - top < 8 {
            top = 0
            bottom = a.height
        }
        let columns = interiorColumns(width: a.width)
        let total = (bottom - top) * columns.count
        var changed = 0
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                for y in top..<bottom {
                    let base = y * a.width
                    for x in columns {
                        let d = Int(pa[base + x]) - Int(pb[base + x])
                        if d > changedLevel || d < -changedLevel { changed += 1 }
                    }
                }
            }
        }
        return changed <= max(8, total / 50_000)
    }

    // MARK: Fixed bands

    /// Rows that are the same in both pictures at the top and bottom, but only
    /// where they hold something (a row of one flat colour is page, not chrome).
    /// A result that would leave less than 40 percent of the picture moving is
    /// dropped: a mostly blank page is not a header and a footer.
    static func detectBands(previous: LuskoLumaFrame, current: LuskoLumaFrame) -> LuskoFixedBands {
        guard previous.width == current.width, previous.height == current.height,
              previous.height >= minimumFrameHeight else { return .none }
        let w = previous.width, h = previous.height
        let columns = interiorColumns(width: w)
        func rowSame(_ y: Int) -> Bool {
            var sum = 0
            for x in columns { sum += abs(Int(previous.pixels[y * w + x]) - Int(current.pixels[y * w + x])) }
            return sum <= columns.count   // mean difference of one grey level
        }
        func rowHasInk(_ y: Int) -> Bool {
            var lo = 255, hi = 0
            for x in columns {
                let v = Int(previous.pixels[y * w + x])
                if v < lo { lo = v }
                if v > hi { hi = v }
            }
            return hi - lo >= 24
        }
        let limit = h * 4 / 10
        var header = 0
        while header < limit, rowSame(header) { header += 1 }
        var footer = 0
        while footer < limit, rowSame(h - 1 - footer) { footer += 1 }
        // Each side is capped at 40 percent, so the two cannot meet.
        while header > 0, !rowHasInk(header - 1) { header -= 1 }
        while footer > 0, !rowHasInk(h - footer) { footer -= 1 }
        if header < 2 { header = 0 }
        if footer < 2 { footer = 0 }
        if h - header - footer < h * 4 / 10 { return .none }
        return LuskoFixedBands(header: header, footer: footer)
    }

    // MARK: Estimate

    /// How far the page moved between `previous` and `current`.
    ///
    /// - `bands`: rows that do not move (see `detectBands`); they take no part.
    /// - `hint`: roughly how far the caller asked the page to move, in rows. Only
    ///   used to choose between candidates that fit equally well.
    /// - `maxShift`: the largest shift worth considering.
    static func estimate(previous: LuskoLumaFrame, current: LuskoLumaFrame,
                         direction: LuskoScrollDirection,
                         bands: LuskoFixedBands = .none,
                         hint: Int? = nil, maxShift: Int? = nil) -> LuskoScrollMatch {
        guard previous.width == current.width, previous.height == current.height,
              previous.width >= 8, previous.height >= minimumFrameHeight else { return .unmatched }
        if direction == .up {
            return estimate(previous: previous.flippedVertically(), current: current.flippedVertically(),
                            direction: .down,
                            bands: LuskoFixedBands(header: bands.footer, footer: bands.header),
                            hint: hint, maxShift: maxShift)
        }
        let height = previous.height
        let top = max(0, bands.header)
        let bottom = height - max(0, bands.footer)
        let bandHeight = bottom - top
        guard bandHeight >= 32 else { return .unmatched }
        if isUnchanged(previous, current, bands: bands) { return .unchanged }

        let overlap = minimumOverlap(bandHeight: bandHeight)
        let highest = min(maxShift ?? Int.max, bandHeight - overlap)
        guard highest >= 1 else { return .unmatched }

        let prepared = Prepared(previous: previous, current: current)
        // Coarse: every shift, a subset of the rows.
        let stride = max(1, bandHeight / 200)
        var coarse: [Score] = []
        coarse.reserveCapacity(highest)
        for shift in 1...highest {
            coarse.append(prepared.score(shift: shift, top: top, bottom: bottom, rowStride: stride))
        }
        // Distinct peaks: the best, then the best that is not next to one already
        // taken. Neighbouring shifts are one peak, not rivals.
        var order = coarse.indices.sorted { better(coarse[$0], coarse[$1]) }
        var peaks: [Int] = []
        while peaks.count < 8, !order.isEmpty {
            let index = order.removeFirst()
            let shift = coarse[index].shift
            if peaks.allSatisfy({ abs($0 - shift) > 2 }) { peaks.append(shift) }
        }
        // Fine: all rows, around each peak.
        var refined: [Score] = []
        for peak in peaks {
            var around: [Score] = []
            for shift in max(1, peak - 2)...min(highest, peak + 2) {
                around.append(prepared.score(shift: shift, top: top, bottom: bottom, rowStride: 1))
            }
            // Within a peak, shifts that agree about equally (a page that moved by a
            // fraction of a row agrees at the row either side) are told apart by how
            // closely they agree, not by which has a row more to compare.
            guard let top1 = around.min(by: { better($0, $1) }) else { continue }
            let close = around.filter { quality($0) >= quality(top1) - Self.peakTieRows }
            let best = close.min(by: { $0.meanDiff < $1.meanDiff }) ?? top1
            if !refined.contains(where: { abs($0.shift - best.shift) <= 2 }) { refined.append(best) }
        }
        refined.sort(by: better)
        let accepted = refined.filter(isAcceptable)
        guard let best = accepted.first else { return .unmatched }

        // A rival must be nearly as good on the share of rows that agree AND have at
        // least half the evidence (rows that agree). A shift whose overlap is a few
        // blank rows can agree perfectly and proves nothing.
        let bestShare = Double(best.matched) / Double(max(1, best.total))
        let rivals = accepted.dropFirst().filter {
            abs($0.shift - best.shift) > 2
                && $0.matched * 2 >= best.matched
                && Double($0.matched) / Double(max(1, $0.total)) >= bestShare - 0.03
                && $0.meanDiff <= best.meanDiff + 0.75
        }
        if rivals.isEmpty { return .advanced(shift: best.shift, residual: best.meanDiff) }

        // Equally good candidates. Only a caller's estimate can choose between them.
        if let hint, hint > 0 {
            let contenders = ([best] + rivals).sorted { abs($0.shift - hint) < abs($1.shift - hint) }
            let nearest = contenders[0]
            let distance = abs(nearest.shift - hint)
            let tolerance = max(3, hint / 4)
            let next = abs(contenders[1].shift - hint)
            if distance <= tolerance, next > 2 * distance + 2 {
                return .advanced(shift: nearest.shift, residual: nearest.meanDiff)
            }
        }
        return .ambiguous
    }

    // MARK: Scoring

    private struct Score {
        var shift: Int
        var matched: Int
        var total: Int
        var longest: Int
        var meanDiff: Double
    }

    /// Rows that agree count for a candidate and rows that do not count heavily
    /// against it, so a small shift whose overlap is long but wrong in a few rows does
    /// not outrank the shift that is right everywhere, and a shift whose overlap is a
    /// few blank rows does not outrank either.
    private static let mismatchWeight = 8
    private static let peakTieRows = 3
    private static func quality(_ s: Score) -> Int { s.matched - mismatchWeight * (s.total - s.matched) }

    private static func better(_ a: Score, _ b: Score) -> Bool {
        let qa = quality(a), qb = quality(b)
        if qa != qb { return qa > qb }
        return a.meanDiff < b.meanDiff
    }

    private static func isAcceptable(_ score: Score) -> Bool {
        // `minimumOverlap` already keeps every candidate's overlap above 16 rows.
        score.matched * 100 >= score.total * acceptPercent
            && score.longest * 100 >= score.total * runPercent
    }

    /// The two pictures reduced to the sampled columns and smoothed one row either
    /// way, so a page that moved by half a pixel (a Retina display scrolling by a
    /// fraction of a point) still agrees with itself within the tolerance.
    private struct Prepared {
        let height: Int
        let columns: Int
        let previous: [UInt8]
        let current: [UInt8]

        init(previous: LuskoLumaFrame, current: LuskoLumaFrame) {
            let cols = LuskoScrollMatcher.sampledColumns(width: previous.width)
            height = previous.height
            columns = cols.count
            self.previous = Prepared.reduce(previous, cols)
            self.current = Prepared.reduce(current, cols)
        }

        private static func reduce(_ frame: LuskoLumaFrame, _ cols: [Int]) -> [UInt8] {
            let h = frame.height, w = frame.width
            var out = [UInt8](repeating: 0, count: h * cols.count)
            for y in 0..<h {
                let above = max(0, y - 1) * w, here = y * w, below = min(h - 1, y + 1) * w
                for (i, x) in cols.enumerated() {
                    let v = Int(frame.pixels[above + x]) + 2 * Int(frame.pixels[here + x]) + Int(frame.pixels[below + x])
                    out[y * cols.count + i] = UInt8((v + 2) / 4)
                }
            }
            return out
        }

        func score(shift: Int, top: Int, bottom: Int, rowStride: Int) -> Score {
            var matched = 0, total = 0, longest = 0, run = 0
            var diffSum = 0
            let limit = rowTolerance * columns
            previous.withUnsafeBufferPointer { pp in
                current.withUnsafeBufferPointer { cp in
                    var y = top
                    while y < bottom - shift {
                        var sum = 0
                        let cBase = y * columns, pBase = (y + shift) * columns
                        for i in 0..<columns {
                            let d = Int(cp[cBase + i]) - Int(pp[pBase + i])
                            sum += d < 0 ? -d : d
                        }
                        total += 1
                        diffSum += sum
                        if sum <= limit {
                            matched += 1
                            run += 1
                            if run > longest { longest = run }
                        } else {
                            run = 0
                        }
                        y += rowStride
                    }
                }
            }
            let mean = total > 0 ? Double(diffSum) / Double(total * columns) : 255
            return Score(shift: shift, matched: matched, total: total, longest: longest, meanDiff: mean)
        }
    }
}
