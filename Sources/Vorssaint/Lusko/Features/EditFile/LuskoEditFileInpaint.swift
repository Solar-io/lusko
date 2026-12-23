// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Exemplar inpainting, written for Lusko from the published methods: PatchMatch nearest-neighbour search (Barnes and
// others, 2009) inside the coarse-to-fine patch voting of Wexler and others (2007). TEST-LINKED, no frameworks.
//
// Patch differences go through Accelerate, which is as fast in the unoptimized build the tests run as in a release.
//
// Every run of the same input gives the same output: the random numbers are seeded, and the parallel work is cut into a
// fixed number of bands whatever the Mac has.

import Accelerate
import Dispatch
import Foundation

enum LuskoEditFileInpaint {
    /// Patches are 7 by 7.
    private static let radius = 3
    /// How much a difference in busyness counts beside a difference in colour.
    private static let textureWeight: Float = 2
    /// How much a patch one hole-width away is marked down against one right beside.
    private static let nearness: Float = 1.5
    /// Smaller copies are made only while the hole is deeper than this: shrinking further loses what surrounds it.
    private static let thin = 10
    /// How hard the blended fill is held to the voted one, and how long the blend is given to settle.
    private static let anchor: Float = 0.01
    private static let sweeps = 120
    private static let bands = 8
    /// Levels with more hole pixels than this take the coarser level's answer and only tidy it.
    private static let fullWork = 120_000

    /// `colors` (rows from the top, channels 0 to 255) with the `hole` pixels replaced. Nil when cancelled or when no
    /// patch anywhere is free of the hole and the hole cannot be smoothed over either.
    static func fill(_ colors: [SIMD4<Float>], hole: [Bool], width: Int, height: Int,
                     isCancelled: () -> Bool) -> [SIMD4<Float>]? {
        guard width > 0, height > 0, colors.count == width * height, hole.count == colors.count,
              hole.contains(false) else { return nil }
        guard hole.contains(true) else { return colors }

        // An opaque picture's fourth channel says nothing, so it carries how busy each place is instead. Without it a
        // blurry first guess finds smooth patches the closest, and texture washes out into flat grey.
        let opaque = colors.indices.allSatisfy { hole[$0] || colors[$0].w >= 254.5 }
        let described = opaque ? textured(colors, hole: hole, width: width, height: height) : colors
        var levels = [Level(colors: described, hole: hole, width: width, height: height)]
        // Smaller copies until the hole is a few patches across.
        while let last = levels.last, last.thickness() > thin, min(last.width, last.height) >= 32 {
            let next = last.halved()
            if next.sources.isEmpty { break }
            levels.append(next)
        }
        // No whole patch outside the hole even at full size: a smooth fill is all there is to give.
        guard let coarsest = levels.last, !coarsest.sources.isEmpty else {
            let level = levels[0]
            level.smoothFill()
            return finished(level.result(), from: colors, opaque: opaque)
        }

        var random = Random(seed: 0x4C75_736B_6F00_0001)
        var coarser: Level?
        for index in stride(from: levels.count - 1, through: 0, by: -1) {
            if isCancelled() { return nil }
            let level = levels[index]
            let full = coarser == nil || level.holes.count <= fullWork
            if let coarser {
                level.adopt(coarser, random: &random)
                level.vote(sharpness: nil)
            } else {
                guard level.peel(isCancelled: isCancelled) else { return nil }
            }
            // Small holes can afford to settle; large ones get fewer rounds the finer the level.
            let settled = level.holes.count < 6_000 ? 10 : level.holes.count < 25_000 ? 6 : 3
            let rounds = !full ? 1 : coarser == nil ? 10 : settled
            for round in 0..<rounds {
                if isCancelled() { return nil }
                level.measure()
                for pass in 0..<(full ? 3 : 1) {
                    level.search(forward: pass % 2 == 0, seed: UInt64(index) << 24 | UInt64(round) << 12 | UInt64(pass),
                                 reach: full ? max(level.width, level.height) : 8)
                }
                // Averaging many patches softens; the last rounds lean on the best ones.
                level.vote(sharpness: round == rounds - 1 ? (index == 0 ? 0.1 : 0.4) : 1)
            }
            coarser = level
            if index + 1 < levels.count { levels[index + 1].release() }
        }
        if isCancelled() { return nil }
        levels[0].blend(isCancelled: isCancelled)
        return isCancelled() ? nil : finished(levels[0].result(), from: colors, opaque: opaque)
    }

    private static func finished(_ filled: [SIMD4<Float>], from colors: [SIMD4<Float>], opaque: Bool) -> [SIMD4<Float>] {
        guard opaque else { return filled }
        return filled.indices.map { SIMD4(filled[$0].x, filled[$0].y, filled[$0].z, colors[$0].w >= 254.5 ? colors[$0].w : 255) }
    }

    /// `colors` with the fourth channel replaced by the average change in brightness around each known pixel.
    private static func textured(_ colors: [SIMD4<Float>], hole: [Bool], width: Int, height: Int) -> [SIMD4<Float>] {
        let brightness = colors.map { 0.3 * $0.x + 0.6 * $0.y + 0.1 * $0.z }
        // Summed areas of the change and of the pixels it could be measured at.
        let row = width + 1
        var sums = [Double](repeating: 0, count: row * (height + 1))
        var counts = [Int32](repeating: 0, count: row * (height + 1))
        for y in 0..<height {
            var sum = 0.0, count: Int32 = 0
            for x in 0..<width {
                let i = y * width + x
                let right = x + 1 < width ? i + 1 : i, below = y + 1 < height ? i + width : i
                if !hole[i], !hole[right], !hole[below] {
                    sum += Double(abs(brightness[right] - brightness[i]) + abs(brightness[below] - brightness[i]))
                    count += 1
                }
                sums[(y + 1) * row + x + 1] = sums[y * row + x + 1] + sum
                counts[(y + 1) * row + x + 1] = counts[y * row + x + 1] + count
            }
        }
        var out = colors
        for y in 0..<height {
            let top = max(y - radius, 0), bottom = min(y + radius + 1, height)
            for x in 0..<width {
                let left = max(x - radius, 0), right = min(x + radius + 1, width)
                let count = counts[bottom * row + right] - counts[top * row + right] - counts[bottom * row + left] + counts[top * row + left]
                let sum = sums[bottom * row + right] - sums[top * row + right] - sums[bottom * row + left] + sums[top * row + left]
                out[y * width + x].w = count > 0 ? min(Float(sum / Double(count)) * textureWeight, 255) : 0
            }
        }
        return out
    }

    // MARK: Random

    private struct Random {
        var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

        mutating func below(_ bound: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int((state >> 11) % UInt64(bound))
        }
    }

    // MARK: One level

    /// One size of the picture, with a margin of `radius` repeated edge pixels so a patch never needs a bounds check.
    private final class Level {
        let width: Int, height: Int, stride: Int
        var pixels: [SIMD4<Float>]
        var isHole: [Bool]
        /// Hole pixels, and every pixel whose patch reaches one. Both in reading order.
        var holes: [Int] = []
        var targets: [Int] = []
        /// Centres of patches that are wholly inside the picture and clear of the hole.
        var sources: [Int] = []
        private var isSource: [Bool]
        /// For each target, the source patch it looks like, and how unlike.
        var match: [Int32]
        var distance: [Float]
        /// How much a far-off patch is marked down against a near one, per pixel of distance.
        private var farness: Float = 0
        /// How much a patch centred here is believed: most where it rests on real picture, less further into the hole.
        private var trust: [Float] = []

        init(colors: [SIMD4<Float>], hole: [Bool], width: Int, height: Int) {
            self.width = width
            self.height = height
            let r = LuskoEditFileInpaint.radius
            stride = width + 2 * r
            let count = stride * (height + 2 * r)
            pixels = [SIMD4<Float>](repeating: .zero, count: count)
            isHole = [Bool](repeating: false, count: count)
            isSource = [Bool](repeating: false, count: count)
            match = [Int32](repeating: -1, count: count)
            distance = [Float](repeating: 0, count: count)
            // Hole pixels per column over the patch's rows, then per patch.
            var reaches = [Bool](repeating: false, count: width * height)
            var column = [Int](repeating: 0, count: width)
            for y in -r..<height {
                for x in 0..<width {
                    if y + r < height, hole[(y + r) * width + x] { column[x] += 1 }
                    if y - r - 1 >= 0, hole[(y - r - 1) * width + x] { column[x] -= 1 }
                }
                guard y >= 0 else { continue }
                var running = 0
                for x in -r..<width {
                    if x + r < width { running += column[x + r] }
                    if x - r - 1 >= 0 { running -= column[x - r - 1] }
                    if x >= 0 { reaches[y * width + x] = running > 0 }
                }
            }
            for y in 0..<height {
                for x in 0..<width {
                    let p = index(x, y), i = y * width + x
                    pixels[p] = colors[i]
                    if hole[i] { isHole[p] = true; holes.append(p) }
                    if reaches[i] {
                        targets.append(p)
                    } else if x >= r, y >= r, x < width - r, y < height - r {
                        isSource[p] = true
                        sources.append(p)
                    }
                }
            }
            var left = width, right = 0, top = height, bottom = 0
            for p in holes {
                let (x, y) = place(p)
                (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
            }
            farness = LuskoEditFileInpaint.nearness / Float(max(32, right - left, bottom - top))
            pad()
            trust = depths().map { max(powf(1.15, -Float($0)), 0.02) }
        }

        @inline(__always) func index(_ x: Int, _ y: Int) -> Int {
            (y + LuskoEditFileInpaint.radius) * stride + x + LuskoEditFileInpaint.radius
        }

        private func place(_ p: Int) -> (x: Int, y: Int) {
            (p % stride - LuskoEditFileInpaint.radius, p / stride - LuskoEditFileInpaint.radius)
        }

        /// Repeats the edge pixels into the margin.
        func pad() {
            let r = LuskoEditFileInpaint.radius
            for y in -r..<(height + r) {
                let inside = y >= 0 && y < height
                for x in -r..<(width + r) {
                    if inside && x >= 0 && x < width { continue }
                    pixels[index(x, y)] = pixels[index(min(max(x, 0), width - 1), min(max(y, 0), height - 1))]
                }
            }
        }

        func release() {
            pixels = []
            isHole = []
            isSource = []
            match = []
            distance = []
            trust = []
        }

        func result() -> [SIMD4<Float>] {
            var out = [SIMD4<Float>](repeating: .zero, count: width * height)
            for y in 0..<height {
                for x in 0..<width { out[y * width + x] = pixels[index(x, y)] }
            }
            return out
        }

        /// How deep inside the hole its innermost pixel lies.
        func thickness() -> Int {
            let depth = depths()
            return Int(min(holes.reduce(0) { max($0, depth[$1]) }, 1 << 20))
        }

        /// Steps from each hole pixel to the nearest known one, 0 outside the hole.
        private func depths() -> [Int32] {
            var depth = [Int32](repeating: 0, count: pixels.count)
            for p in holes { depth[p] = Int32.max / 2 }
            // The picture's own border is not a known neighbour.
            let r = LuskoEditFileInpaint.radius
            for y in -r..<(height + r) {
                for x in -r..<(width + r) where x < 0 || y < 0 || x >= width || y >= height {
                    depth[index(x, y)] = Int32.max / 2
                }
            }
            for p in holes { depth[p] = min(depth[p], min(depth[p - 1], depth[p - stride]) + 1) }
            for p in holes.reversed() { depth[p] = min(depth[p], min(depth[p + 1], depth[p + stride]) + 1) }
            for y in -r..<(height + r) {
                for x in -r..<(width + r) where x < 0 || y < 0 || x >= width || y >= height { depth[index(x, y)] = 0 }
            }
            return depth
        }

        func halved() -> Level {
            let w = (width + 1) / 2, h = (height + 1) / 2
            var colors = [SIMD4<Float>](repeating: .zero, count: w * h)
            var hole = [Bool](repeating: false, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    var sum = SIMD4<Float>.zero, count: Float = 0, holed = false
                    for fy in (2 * y)..<min(2 * y + 2, height) {
                        for fx in (2 * x)..<min(2 * x + 2, width) {
                            let p = index(fx, fy)
                            if isHole[p] { holed = true } else { sum += pixels[p]; count += 1 }
                        }
                    }
                    colors[y * w + x] = count > 0 ? sum / count : .zero
                    hole[y * w + x] = holed
                }
            }
            return Level(colors: colors, hole: hole, width: w, height: h)
        }

        /// The first guess, at the smallest size: from the hole's edge inwards, each pixel takes the centre of the patch
        /// that best agrees with what is already there. False when cancelled.
        func peel(isCancelled: () -> Bool) -> Bool {
            var filled = [Bool](repeating: false, count: pixels.count)
            for y in 0..<height {
                for x in 0..<width { let p = index(x, y); filled[p] = !isHole[p] }
            }
            // Enough candidates to choose well without a long wait on a large surround.
            let step = max(1, sources.count / 3000)
            var waiting = holes
            while !waiting.isEmpty {
                if isCancelled() { return false }
                let layer = waiting.filter { filled[$0 - 1] || filled[$0 + 1] || filled[$0 - stride] || filled[$0 + stride] }
                if layer.isEmpty { break }
                var chosen: [(Int, Int)] = []
                for p in layer {
                    var around: [Int] = []
                    for dy in -LuskoEditFileInpaint.radius...LuskoEditFileInpaint.radius {
                        for dx in -LuskoEditFileInpaint.radius...LuskoEditFileInpaint.radius {
                            let offset = dy * stride + dx
                            if filled[p + offset] { around.append(offset) }
                        }
                    }
                    var best = Float.greatestFiniteMagnitude, source = sources[0]
                    pixels.withUnsafeBytes { bytes in
                        let floats = bytes.baseAddress!.assumingMemoryBound(to: Float.self)
                        for k in Swift.stride(from: 0, to: sources.count, by: step) {
                            let s = sources[k]
                            var total: Float = 0, one: Float = 0
                            for offset in around {
                                vDSP_distancesq(floats + 4 * (p + offset), 1, floats + 4 * (s + offset), 1, &one, 4)
                                total += one
                                if total >= best { break }
                            }
                            if total < best { best = total; source = s }
                        }
                    }
                    chosen.append((p, source))
                }
                for (p, source) in chosen {
                    pixels[p] = pixels[source]
                    match[p] = Int32(source)
                    filled[p] = true
                }
                waiting.removeAll { filled[$0] }
                pad()
            }
            for p in targets where match[p] < 0 { match[p] = Int32(sources[p % sources.count]) }
            return true
        }

        /// Starts from the smaller level's matches, doubled.
        func adopt(_ coarser: Level, random: inout Random) {
            for p in targets {
                let (x, y) = place(p)
                let from = coarser.match[coarser.index(x / 2, y / 2)]
                var chosen = -1
                if from >= 0 {
                    let (sx, sy) = coarser.place(Int(from))
                    let s = index(min(2 * sx + (x & 1), width - 1), min(2 * sy + (y & 1), height - 1))
                    if isSource[s] { chosen = s }
                }
                match[p] = Int32(chosen >= 0 ? chosen : sources[random.below(sources.count)])
            }
        }

        @inline(__always)
        private func unlikeness(_ pixels: UnsafeBufferPointer<SIMD4<Float>>, _ p: Int, _ s: Int, atMost limit: Float) -> Float {
            let r = LuskoEditFileInpaint.radius
            var total: Float = 0, row: Float = 0
            var a = p - r * stride - r, b = s - r * stride - r
            let floats = UnsafeRawPointer(pixels.baseAddress!).assumingMemoryBound(to: Float.self)
            for _ in 0..<(2 * r + 1) {
                vDSP_distancesq(floats + 4 * a, 1, floats + 4 * b, 1, &row, vDSP_Length(4 * (2 * r + 1)))
                total += row
                if total >= limit { return total }
                a &+= stride
                b &+= stride
            }
            return total
        }

        /// The marking-down of the patch at `s` when it is used for `p`.
        @inline(__always)
        private func cost(_ p: Int, _ s: Int) -> Float {
            let away = abs(p % stride - s % stride) + abs(p / stride - s / stride)
            return 1 + farness * Float(away)
        }

        /// Takes the patch at `s` for `p` if it beats the best so far.
        @inline(__always)
        private func consider(_ s: Int, for p: Int, _ pixels: UnsafeBufferPointer<SIMD4<Float>>, _ best: inout Int,
                              _ bestDistance: inout Float) {
            guard s != best, isSource[s] else { return }
            let factor = cost(p, s)
            let d = unlikeness(pixels, p, s, atMost: bestDistance / factor) * factor
            if d < bestDistance { best = s; bestDistance = d }
        }

        /// How unlike each target is from its match, after the picture has changed.
        func measure() {
            let count = targets.count
            pixels.withUnsafeBufferPointer { pixels in
                match.withUnsafeBufferPointer { match in
                    distance.withUnsafeMutableBufferPointer { distance in
                        targets.withUnsafeBufferPointer { targets in
                            DispatchQueue.concurrentPerform(iterations: LuskoEditFileInpaint.bands) { band in
                                for i in (count * band / LuskoEditFileInpaint.bands)..<(count * (band + 1) / LuskoEditFileInpaint.bands) {
                                    let p = targets[i]
                                    let s = Int(match[p])
                                    distance[p] = unlikeness(pixels, p, s, atMost: .greatestFiniteMagnitude) * cost(p, s)
                                }
                            }
                        }
                    }
                }
            }
        }

        /// One PatchMatch pass: try what the neighbour before found, then places ever nearer the best so far.
        func search(forward: Bool, seed: UInt64, reach: Int) {
            let count = targets.count
            guard count > 0 else { return }
            // Across a band's edge the neighbour is read as it was before this pass, whichever band runs first.
            let before = match
            pixels.withUnsafeBufferPointer { pixels in
                match.withUnsafeMutableBufferPointer { match in
                    distance.withUnsafeMutableBufferPointer { distance in
                        targets.withUnsafeBufferPointer { targets in
                            DispatchQueue.concurrentPerform(iterations: LuskoEditFileInpaint.bands) { band in
                                let low = count * band / LuskoEditFileInpaint.bands
                                let high = count * (band + 1) / LuskoEditFileInpaint.bands
                                guard low < high else { return }
                                var random = Random(seed: seed &* 31 &+ UInt64(band) &+ 1)
                                let first = targets[low], last = targets[high - 1]
                                let step = forward ? -1 : 1
                                for n in 0..<(high - low) {
                                    let p = targets[forward ? low + n : high - 1 - n]
                                    var best = Int(match[p]), bestDistance = distance[p]
                                    for shift in [step, step * stride] {
                                        let q = p + shift
                                        let found = Int(q >= first && q <= last ? match[q] : before[q])
                                        if found >= 0 { consider(found - shift, for: p, pixels, &best, &bestDistance) }
                                    }
                                    var span = reach
                                    while span >= 1 {
                                        let (bx, by) = place(best)
                                        let x = min(max(bx + random.below(2 * span + 1) - span, 0), width - 1)
                                        let y = min(max(by + random.below(2 * span + 1) - span, 0), height - 1)
                                        consider(index(x, y), for: p, pixels, &best, &bestDistance)
                                        span /= 2
                                    }
                                    match[p] = Int32(best)
                                    distance[p] = bestDistance
                                }
                            }
                        }
                    }
                }
            }
        }

        /// What the patches over pixel `p` say it should be. A nil sharpness takes them all equally.
        @inline(__always)
        private func voted(_ pixels: UnsafeBufferPointer<SIMD4<Float>>, _ p: Int, scale: Float) -> SIMD4<Float>? {
            let r = LuskoEditFileInpaint.radius
            var best = Float.greatestFiniteMagnitude
            if scale > 0 {
                for dy in -r...r {
                    for dx in -r...r {
                        let q = p - dy * stride - dx
                        if match[q] >= 0 { best = min(best, distance[q]) }
                    }
                }
            }
            var sum = SIMD4<Float>.zero, total: Float = 0
            for dy in -r...r {
                for dx in -r...r {
                    let offset = dy * stride + dx
                    let q = p - offset
                    let from = Int(match[q])
                    if from < 0 { continue }
                    let weight = trust[q] * (scale > 0 ? expf(max((best - distance[q]) * scale, -30)) : 1)
                    sum += pixels[from + offset] * weight
                    total += weight
                }
            }
            return total > 0 ? sum / total : nil
        }

        /// Rebuilds the hole from the matches.
        func vote(sharpness: Float?) {
            var scale: Float = 0
            if let sharpness {
                var sample: [Float] = []
                for i in Swift.stride(from: 0, to: targets.count, by: max(1, targets.count / 2048)) {
                    sample.append(distance[targets[i]])
                }
                sample.sort()
                let typical = sample.isEmpty ? 0 : sample[sample.count * 3 / 4]
                scale = 1 / max(typical * sharpness, 25)
            }
            let count = holes.count
            var output = [SIMD4<Float>](repeating: .zero, count: count)
            // Sources are clear of the hole, so reading them while other hole pixels are decided is safe.
            pixels.withUnsafeBufferPointer { pixels in
                output.withUnsafeMutableBufferPointer { output in
                    holes.withUnsafeBufferPointer { holes in
                        DispatchQueue.concurrentPerform(iterations: LuskoEditFileInpaint.bands) { band in
                            for i in (count * band / LuskoEditFileInpaint.bands)..<(count * (band + 1) / LuskoEditFileInpaint.bands) {
                                output[i] = voted(pixels, holes[i], scale: scale) ?? pixels[holes[i]]
                            }
                        }
                    }
                }
            }
            for (i, p) in holes.enumerated() { pixels[p] = output[i] }
            pad()
        }

        /// Joins the copied pieces without seams. Each hole pixel takes the change from its neighbours that its own source
        /// patch shows there, and the levels then follow from the real picture around the hole: a step where two pieces
        /// meet, or between a piece and its surroundings, has nothing to hold it up. A light pull towards the voted
        /// picture stops levels drifting across a wide hole. Solved by over-relaxed Gauss-Seidel on a checkerboard.
        func blend(isCancelled: () -> Bool) {
            let count = holes.count
            guard count > 0 else { return }
            let steps = [-1, 1, -stride, stride]
            let pull = LuskoEditFileInpaint.anchor
            var wanted = [SIMD4<Float>](repeating: .zero, count: count)
            var around = [UInt8](repeating: 0, count: count)
            for (i, p) in holes.enumerated() {
                let (x, y) = place(p)
                let mine = Int(match[p])
                var sum = pixels[p] * pull
                for (k, step) in steps.enumerated() {
                    let inside = k == 0 ? x > 0 : k == 1 ? x < width - 1 : k == 2 ? y > 0 : y < height - 1
                    guard inside else { continue }
                    let q = p + step
                    around[i] |= 1 << k
                    // The change from q to p, as the source of each shows it.
                    var change = SIMD4<Float>.zero, shown: Float = 0
                    if mine >= 0 { change += pixels[mine] - pixels[mine + step]; shown += 1 }
                    let theirs = Int(match[q])
                    if theirs >= 0 { change += pixels[theirs - step] - pixels[theirs]; shown += 1 }
                    if shown > 0 { sum += change / shown }
                }
                wanted[i] = sum
            }
            var odd: [Int] = [], even: [Int] = []
            for i in 0..<count {
                let (x, y) = place(holes[i])
                if (x + y) % 2 == 0 { even.append(i) } else { odd.append(i) }
            }
            let over: Float = 1.8
            for _ in 0..<LuskoEditFileInpaint.sweeps {
                if isCancelled() { return }
                for colour in [even, odd] {
                    for i in colour {
                        let p = holes[i]
                        var sum = wanted[i], n: Float = pull
                        for k in 0..<4 where around[i] & (1 << k) != 0 {
                            sum += pixels[p + steps[k]]
                            n += 1
                        }
                        pixels[p] += (sum / n - pixels[p]) * over
                    }
                }
            }
            for p in holes {
                pixels[p] = pixels[p].clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
            }
            pad()
        }

        /// A smooth fill from the edges, for a hole nothing can be copied into.
        func smoothFill() {
            var values = result()
            var weight = [Float](repeating: 1, count: width * height)
            for p in holes {
                let (x, y) = place(p)
                weight[y * width + x] = 0
            }
            Self.spread(&values, &weight, width, height)
            for p in holes {
                let (x, y) = place(p)
                pixels[p] = values[y * width + x]
            }
        }

        /// Fills every value of zero weight from the weighted ones: average down until all is covered, then back up.
        private static func spread(_ values: inout [SIMD4<Float>], _ weight: inout [Float], _ width: Int, _ height: Int) {
            guard width > 1 || height > 1, weight.contains(0) else { return }
            let w = (width + 1) / 2, h = (height + 1) / 2
            var small = [SIMD4<Float>](repeating: .zero, count: w * h)
            var smallWeight = [Float](repeating: 0, count: w * h)
            for y in 0..<height {
                for x in 0..<width where weight[y * width + x] > 0 {
                    let i = y / 2 * w + x / 2
                    small[i] += values[y * width + x]
                    smallWeight[i] += 1
                }
            }
            for i in 0..<(w * h) where smallWeight[i] > 0 {
                small[i] /= smallWeight[i]
                smallWeight[i] = 1
            }
            spread(&small, &smallWeight, w, h)
            for y in 0..<height {
                for x in 0..<width where weight[y * width + x] == 0 {
                    let fx = min(max((Float(x) - 0.5) / 2, 0), Float(w - 1))
                    let fy = min(max((Float(y) - 0.5) / 2, 0), Float(h - 1))
                    let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
                    let ax = fx - Float(x0), ay = fy - Float(y0)
                    let top = small[y0 * w + x0] * (1 - ax) + small[y0 * w + x1] * ax
                    let bottom = small[y1 * w + x0] * (1 - ax) + small[y1 * w + x1] * ax
                    values[y * width + x] = top * (1 - ay) + bottom * ay
                }
            }
        }
    }
}
