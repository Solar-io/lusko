// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// WP-J, slice M2: the measurements held on screen and how one is picked out of
// many to be removed (docs/lusko/MEASURE.md §2 rows 6 and 7, plus the owner's
// request to manage MANY held marks and delete them one at a time).
// TEST-LINKED: no AppKit. Everything here is a decision `Live/` and `Surface/`
// only execute: which mark the pointer is on, whether it is on that mark's
// delete badge, what a removal puts back when it is undone.
//
// All geometry is in the capture's own pixels, top-left origin, on the display
// the mark was made on. The badge radius is given in points and converted with
// that display's scale, so it is the same size on a 1x and a 2x screen.

import CoreGraphics
import Foundation

struct LuskoMeasureHeldItem: Equatable {
    let id: Int
    let mark: LuskoMeasureMark
}

/// What the pointer is on, among the held marks.
enum LuskoMeasureHeldTarget: Equatable {
    /// On the small delete badge of mark `id`: a click removes it.
    case badge(Int)
    /// On the body of mark `id` (inside its box, or on one of its two lines).
    case body(Int)

    var id: Int {
        switch self {
        case .badge(let id), .body(let id): return id
        }
    }
}

struct LuskoMeasureHeldSet: Equatable {
    /// More than this many held marks is refused rather than slowing every redraw.
    static let capacity = 200
    /// The delete badge, in points.
    static let badgeRadiusPoints = 9.0
    /// How close (in points) the pointer must be to a hover run's line to be "on" it.
    static let lineSlopPoints = 3.0
    /// M3: a guide spans the whole display, so its delete badge sits this far (points)
    /// in from the top (vertical guide) or left (horizontal guide) edge.
    static let guideBadgeInsetPoints = 96.0

    /// One removal that can be put back: where it was and what it was.
    struct Entry: Equatable {
        let index: Int
        let item: LuskoMeasureHeldItem
    }

    private(set) var items: [LuskoMeasureHeldItem] = []
    private(set) var lastRemoval: [Entry] = []
    private var nextID = 1

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }
    var canUndo: Bool { !lastRemoval.isEmpty }

    /// Holds `mark`. A mark equal to one already held, or one past `capacity`,
    /// is refused (nil) so a double click does not stack two copies.
    @discardableResult
    mutating func add(_ mark: LuskoMeasureMark) -> LuskoMeasureHeldItem? {
        guard items.count < Self.capacity, !items.contains(where: { $0.mark == mark }) else { return nil }
        let item = LuskoMeasureHeldItem(id: nextID, mark: mark)
        nextID += 1
        items.append(item)
        return item
    }

    /// Removes just the mark `id`. True when it was held.
    @discardableResult
    mutating func remove(id: Int) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        lastRemoval = [Entry(index: index, item: items.remove(at: index))]
        return true
    }

    /// Removes every held mark as ONE undoable step. True when there was any.
    @discardableResult
    mutating func clear() -> Bool {
        guard !items.isEmpty else { return false }
        lastRemoval = items.enumerated().map { Entry(index: $0.offset, item: $0.element) }
        items = []
        return true
    }

    /// Puts back what the last delete (or clear) removed, where it was. True
    /// when something came back. One level: a second undo has nothing to do.
    @discardableResult
    mutating func undo() -> Bool {
        guard !lastRemoval.isEmpty else { return false }
        for entry in lastRemoval.sorted(by: { $0.index < $1.index }) {
            items.insert(entry.item, at: min(entry.index, items.count))
        }
        lastRemoval = []
        return true
    }

    // MARK: Picking one

    /// Where a mark's delete badge is centred, in the capture's pixels. Boxes
    /// carry it on their top-right corner; a hover run on the right end of its
    /// horizontal line.
    /// M3: a guide's badge sits on its line, `guideBadgeInsetPoints` in from the
    /// display's top or left edge, which is why it needs the display's `scale`.
    static func badgeCenter(of mark: LuskoMeasureMark, scale: Double = 1) -> (x: Double, y: Double) {
        switch mark.kind {
        case .guide(let g):
            let inset = guideBadgeInsetPoints * (scale > 0 ? scale : 1)
            return g.axis == .vertical ? (Double(g.position) + 0.5, inset) : (inset, Double(g.position) + 0.5)
        case .area(let r), .object(let r):
            return (Double(r.x + r.width), Double(r.y))
        case .run(let m):
            return (Double(m.left.stop + m.horizontalLength), Double(m.originY) + 0.5)
        }
    }

    /// A smaller number wins when several marks contain the pointer, so a small
    /// mark inside a large one is reachable. A run is two thin lines, so it counts as thin.
    private static func weight(of mark: LuskoMeasureMark) -> Int {
        switch mark.kind {
        case .area(let r), .object(let r): return r.width * r.height
        case .run(let m): return m.horizontalLength + m.verticalLength
        // A guide is one thin line, so it wins over a box it crosses.
        case .guide: return 1
        }
    }

    private static func body(_ mark: LuskoMeasureMark, contains p: LuskoMeasurePixel, scale: Double) -> Bool {
        switch mark.kind {
        case .area(let r), .object(let r):
            return p.x >= r.x && p.x < r.x + r.width && p.y >= r.y && p.y < r.y + r.height
        case .run(let m):
            let slop = max(1, Int((lineSlopPoints * scale).rounded()))
            let onHorizontal = abs(p.y - m.originY) <= slop && p.x >= m.left.stop && p.x <= m.right.stop
            let onVertical = abs(p.x - m.originX) <= slop && p.y >= m.up.stop && p.y <= m.down.stop
            return onHorizontal || onVertical
        case .guide(let g):
            let slop = max(1, Int((lineSlopPoints * scale).rounded()))
            return abs((g.axis == .vertical ? p.x : p.y) - g.position) <= slop
        }
    }

    /// What the pointer is on. A badge beats any body (the topmost badge when
    /// they overlap); otherwise the smallest mark under the pointer, the newest
    /// among equals. nil when the pointer is on nothing held.
    func target(at p: LuskoMeasurePixel, scale: (UInt32) -> Double) -> LuskoMeasureHeldTarget? {
        for item in items.reversed() where item.mark.displayID == p.displayID {
            let s = scale(item.mark.displayID)
            let c = Self.badgeCenter(of: item.mark, scale: s)
            let radius = Self.badgeRadiusPoints * (s > 0 ? s : 1)
            if hypot(Double(p.x) + 0.5 - c.x, Double(p.y) + 0.5 - c.y) <= radius { return .badge(item.id) }
        }
        var best: LuskoMeasureHeldItem?
        for item in items.reversed() where item.mark.displayID == p.displayID {
            let s = scale(item.mark.displayID)
            guard Self.body(item.mark, contains: p, scale: s > 0 ? s : 1) else { continue }
            if best == nil || Self.weight(of: item.mark) < Self.weight(of: best!.mark) { best = item }
        }
        return best.map { .body($0.id) }
    }
}
