// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, the chart geometry: the ring chart (sunburst) and the squarified treemap, as plain numbers. PURE, so
// the layout and hit testing are tested without a window.
//
// Ported from Nolvi (solar.io, Apache-2.0): app/public/js/app/tools/usage/sunburst.js and treemap.js.

import Foundation

struct LuskoDUArc {
    var item: LuskoDUItem
    var start: Double
    var end: Double
    var inner: Double
    var outer: Double
    var level: Int
    /// The top-level slice this arc descends from; one hue per branch.
    var branch: Int
}

struct LuskoDURect {
    var item: LuskoDUItem
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var level: Int
}

struct LuskoDUColor: Equatable {
    var hue: Double  // degrees
    var saturation: Double  // 0...1
    var lightness: Double  // 0...1
}

enum LuskoDULayout {
    /// Rings drawn outward from the drilled folder (deeper levels stay one click away).
    static let rings = 5
    /// A slice is labelled when its arc and its band leave room for text.
    static let labelArcPx = 56.0
    static let labelBandPx = 14.0

    /// The root pseudo-item for a folder: the folder itself as one dir item.
    static func rootItem(_ node: LuskoDUNode) -> LuskoDUItem {
        LuskoDUItem(kind: .dir, rel: node.rel, name: "", bytes: node.bytes, files: node.files, node: node)
    }

    // MARK: Ring chart

    static func arcs(tree: LuskoDUNode, radius: Double, topFiles: [LuskoDUFile], rings: Int = LuskoDULayout.rings,
                     expandOther: Set<String> = []) -> [LuskoDUArc] {
        func items(of node: LuskoDUNode) -> [LuskoDUItem] {
            let kids = LuskoDU.displayItems(node, topFiles: topFiles,
                                            expandOther: expandOther.contains(node.rel + LuskoDU.otherSuffix))
            return kids.count == 1 && kids[0].kind == .rest ? [] : kids
        }
        // Rings = how deep the display items go (a leaf folder's own big files are a ring too).
        func deep(_ node: LuskoDUNode, _ cap: Int) -> Int {
            if cap <= 0 { return 0 }
            let kids = items(of: node)
            if kids.isEmpty { return 0 }
            return 1 + (kids.filter { $0.kind == .dir }.compactMap(\.node).map { deep($0, cap - 1) }.max() ?? 0)
        }
        let levels = max(1, min(rings, deep(tree, rings)))
        let band = radius / Double(levels + 1)
        var out: [LuskoDUArc] = []

        func walk(_ item: LuskoDUItem, _ start: Double, _ end: Double, _ level: Int, _ branch: Int) {
            if end <= start { return }
            out.append(LuskoDUArc(item: item, start: start, end: end, inner: Double(level) * band,
                                  outer: Double(level + 1) * band, level: level, branch: branch))
            if level >= levels { return }
            guard item.kind == .dir, let node = item.node else { return }
            let kids = items(of: node)
            let total = Double(item.bytes)
            var angle = start
            for (i, child) in kids.enumerated() {
                let next = angle + (end - start) * (total > 0 ? Double(child.bytes) / total : 0)
                walk(child, angle, next, level + 1, level == 0 ? i : branch)
                angle = next
            }
        }
        walk(rootItem(tree), -Double.pi / 2, Double.pi * 1.5, 0, 0)
        return out
    }

    /// Slice colour: a hue per top-level branch, lighter with depth; "Other" and "N other files" are neutral grey.
    static func color(_ arc: LuskoDUArc) -> LuskoDUColor {
        if arc.level == 0 { return LuskoDUColor(hue: 220, saturation: 0.10, lightness: 0.30) }
        if arc.item.kind == .other || arc.item.kind == .rest {
            return LuskoDUColor(hue: 220, saturation: 0.08, lightness: (46 + Double(arc.level) * 6) / 100)
        }
        let hue = (Double(arc.branch) * 137.508 + 205).truncatingRemainder(dividingBy: 360)
        return LuskoDUColor(hue: hue, saturation: arc.item.kind == .file ? 0.45 : 0.58,
                            lightness: min(74, 40 + Double(arc.level) * 7) / 100)
    }

    static func treemapColor(index: Int, item: LuskoDUItem) -> LuskoDUColor {
        if item.kind == .other || item.kind == .rest { return LuskoDUColor(hue: 220, saturation: 0.08, lightness: 0.52) }
        return LuskoDUColor(hue: (Double(index) * 137.508 + 205).truncatingRemainder(dividingBy: 360),
                            saturation: 0.55, lightness: 0.48)
    }

    /// The slices worth a label: wide enough along the arc and across the band.
    static func labelled(_ arcs: [LuskoDUArc]) -> [LuskoDUArc] {
        arcs.filter {
            $0.level > 0 && ($0.end - $0.start) * (($0.inner + $0.outer) / 2) >= labelArcPx && $0.outer - $0.inner >= labelBandPx
        }
    }

    /// The arc under a point, `x`/`y` measured from the top-left of a `width` by `height` chart.
    static func hitArc(_ arcs: [LuskoDUArc], x: Double, y: Double, width: Double, height: Double) -> LuskoDUArc? {
        let px = x - width / 2, py = y - height / 2
        let r = (px * px + py * py).squareRoot()
        var angle = atan2(py, px)
        if angle < -Double.pi / 2 { angle += Double.pi * 2 }
        return arcs.first { r >= $0.inner && r < $0.outer && angle >= $0.start && angle <= $0.end }
    }

    // MARK: Treemap

    /// Squarified layout of display items; small items share one "Other" rectangle.
    static func rectangles(tree: LuskoDUNode, width: Double, height: Double, topFiles: [LuskoDUFile],
                           maxLevel: Int = 4) -> [LuskoDURect] {
        var out: [LuskoDURect] = []

        func layout(_ item: LuskoDUItem, _ x0: Double, _ y0: Double, _ w0: Double, _ h0: Double, _ level: Int) {
            if w0 <= 0 || h0 <= 0 { return }
            out.append(LuskoDURect(item: item, x: x0, y: y0, w: w0, h: h0, level: level))
            if level >= maxLevel { return }
            guard item.kind == .dir, let node = item.node else { return }
            var items = LuskoDU.displayItems(node, topFiles: topFiles)
            if items.count == 1 && items[0].kind == .rest { items = [] }
            var kids = items.filter { $0.bytes > 0 }
                .map { (item: $0, area: w0 * h0 * Double($0.bytes) / Double(max(item.bytes, 1))) }
            kids.sort { $0.area > $1.area }

            var x = x0, y = y0, w = w0, h = h0
            var row: [(item: LuskoDUItem, area: Double)] = []
            func worst(_ r: [(item: LuskoDUItem, area: Double)], _ side: Double) -> Double {
                guard let first = r.first, let last = r.last, side > 0 else { return .infinity }
                let sum = r.reduce(0) { $0 + $1.area }
                return max(side * side * first.area / (sum * sum), sum * sum / (side * side * last.area))
            }
            func strip() {
                let sum = row.reduce(0) { $0 + $1.area }
                let vertical = w >= h
                let side = vertical ? h : w
                let thick = sum / side
                var at = 0.0
                for a in row {
                    let length = a.area / thick
                    layout(a.item, x + (vertical ? 0 : at), y + (vertical ? at : 0),
                           vertical ? thick : length, vertical ? length : thick, level + 1)
                    at += length
                }
                if vertical { x += thick; w -= thick } else { y += thick; h -= thick }
                row = []
            }
            for kid in kids {
                if !row.isEmpty && worst(row + [kid], min(w, h)) > worst(row, min(w, h)) { strip() }
                row.append(kid)
            }
            if !row.isEmpty { strip() }
        }
        layout(rootItem(tree), 0, 0, width, height, 0)
        return out
    }

    /// The deepest rectangle under a point.
    static func hitRect(_ rects: [LuskoDURect], x: Double, y: Double) -> LuskoDURect? {
        rects.last { x >= $0.x && x <= $0.x + $0.w && y >= $0.y && y <= $0.y + $0.h }
    }
}
