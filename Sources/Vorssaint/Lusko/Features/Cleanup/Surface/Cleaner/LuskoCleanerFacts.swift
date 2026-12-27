// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Solar-io
//
// Cleaner's window, the numbers behind it: what each job holds, what is worth a look, how the disk splits up, and where
// the boxes of the file map go. Pure, from the store's states. TEST-LINKED.

import CoreGraphics
import Foundation

typealias LuskoCleanerStates = [LuskoCleanerJob: LuskoCleanerJobState]

/// Copies of one file, or photos of one moment.
struct LuskoCleanerGroup: Identifiable, Equatable {
    let id: String
    var items: [LuskoCleanerItem]

    /// The one to keep: the suggested one, else the first.
    var keeper: LuskoCleanerItem? { items.first { $0.marks.contains(.suggestedKeep) } ?? items.first }
    /// What going down to one frees.
    var extra: Int64 { items.reduce(0) { $0 + $1.bytes } - (keeper?.bytes ?? 0) }
    var going: Int { items.filter(\.ticked).count }
    /// From the first photo to the last, in seconds.
    var span: TimeInterval? {
        let dates = items.compactMap(\.date)
        guard dates.count == items.count, let first = dates.min(), let last = dates.max() else { return nil }
        return last.timeIntervalSince(first)
    }
}

/// How the disk splits up, in the order the bar draws it.
struct LuskoCleanerDisk: Equatable {
    var total: Int64
    var free: Int64
    var safe: Int64 = 0
    var trash: Int64 = 0
    var look: Int64 = 0

    var used: Int64 { max(0, total - free - safe - trash - look) }
    /// Under a tenth free.
    var isLow: Bool { total > 0 && Double(free) / Double(total) < 0.1 }
}

enum LuskoCleanerFacts {
    /// The jobs worth a look. The ones added later join the list once they have a screen.
    static let looked: [LuskoCleanerJob] = [.backups, .large, .trash, .duplicates, .leftovers, .photos, .screenshots,
                                            .installers, .projects, .docker, .browsers]
    /// The order a scan goes in, for "Looking now" and "Waiting".
    static let scanOrder: [LuskoCleanerJob] = [.leftovers, .junk, .trash, .backups, .screenshots, .docker, .browsers,
                                               .projects, .large, .installers, .duplicates, .photos]
    static let safeSections = ["developer", "safeCaches", "logs", "loginItems"]
    /// The part of Junk that starts unticked.
    static let otherCaches = "otherCaches"

    static func isGrouped(_ job: LuskoCleanerJob) -> Bool { job == .duplicates || job == .photos }

    /// In the order the store has them.
    static func groups(_ items: [LuskoCleanerItem]) -> [LuskoCleanerGroup] {
        var order: [String] = []
        var found: [String: [LuskoCleanerItem]] = [:]
        for item in items {
            if found[item.section] == nil { order.append(item.section) }
            found[item.section, default: []].append(item)
        }
        return order.map { LuskoCleanerGroup(id: $0, items: found[$0] ?? []) }
    }

    static func sum(_ items: some Sequence<LuskoCleanerItem>) -> Int64 { items.reduce(0) { $0 + $1.bytes } }

    /// What cleaning this job can free. One of each group always stays, so it never counts.
    static func bytes(_ job: LuskoCleanerJob, _ states: LuskoCleanerStates) -> Int64 {
        let items = states[job]?.items ?? []
        return isGrouped(job) ? groups(items).reduce(0) { $0 + $1.extra } : sum(items)
    }

    static func safeJunk(_ states: LuskoCleanerStates) -> [LuskoCleanerItem] {
        (states[.junk]?.items ?? []).filter { $0.section != otherCaches }
    }

    /// What Junk still holds, as the sidebar, the Overview and the menu bar all say it: the safe part, and once that
    /// is gone the other caches, which start unticked.
    static func junkLeft(_ states: LuskoCleanerStates) -> Int64 {
        let safe = sum(safeJunk(states))
        return safe > 0 ? safe : bytes(.junk, states)
    }

    static func isReady(_ job: LuskoCleanerJob, _ states: LuskoCleanerStates) -> Bool {
        switch states[job]?.phase {
        case .ready, .cleaning: return true
        default: return false
        }
    }

    /// The jobs still being looked at, first the one being looked at now.
    static func scanning(_ states: LuskoCleanerStates, jobs: [LuskoCleanerJob]) -> [LuskoCleanerJob] {
        scanOrder.filter { jobs.contains($0) && states[$0]?.phase == .scanning }
    }

    static func disk(_ disk: (total: Int64, free: Int64)?, _ states: LuskoCleanerStates,
                     jobs: [LuskoCleanerJob]) -> LuskoCleanerDisk? {
        guard let disk else { return nil }
        let look = looked.filter { $0 != .trash && jobs.contains($0) }.reduce(Int64(0)) { $0 + bytes($1, states) }
        return LuskoCleanerDisk(total: disk.total, free: disk.free, safe: sum(safeJunk(states)),
                                trash: bytes(.trash, states), look: look)
    }

    /// Everything worth a look, the Trash included, as the Overview's sentence counts it.
    static func lookTotal(_ states: LuskoCleanerStates, jobs: [LuskoCleanerJob]) -> Int64 {
        looked.filter(jobs.contains).reduce(0) { $0 + bytes($1, states) }
    }

    /// The job to point at when one is done: the safe part of Junk first, then the biggest.
    static func next(after job: LuskoCleanerJob, _ states: LuskoCleanerStates, jobs: [LuskoCleanerJob]) -> LuskoCleanerJob? {
        let least: Int64 = 20_000
        if job != .junk, isReady(.junk, states), sum(safeJunk(states)) > least { return .junk }
        return looked.filter { jobs.contains($0) && $0 != job && $0 != .trash && isReady($0, states)
            && bytes($0, states) > least }
            .max { bytes($0, states) < bytes($1, states) }
    }

    static func days(since date: Date, now: Date = Date()) -> Int { max(0, Int(now.timeIntervalSince(date) / 86_400)) }

    /// 0 under six months, 1 under a year, 2 under two, 3 above.
    static func ageStep(days: Int) -> Int { days < 180 ? 0 : days < 365 ? 1 : days < 730 ? 2 : 3 }

    // MARK: The map of big files

    /// Boxes whose area is the size, as square as they can be, the first at the top left.
    static func boxes(_ sizes: [Int64], in size: CGSize) -> [CGRect] {
        let total = sizes.reduce(0) { $0 + Double(max(1, $1)) }
        guard size.width > 0, size.height > 0, total > 0 else { return sizes.map { _ in .zero } }
        let area = Double(size.width * size.height)
        var left = sizes.map { Double(max(1, $0)) / total * area }[...]
        var (x, y, width, height) = (0.0, 0.0, Double(size.width), Double(size.height))
        var boxes: [CGRect] = []
        func worst(_ row: ArraySlice<Double>, _ side: Double) -> Double {
            let sum = row.reduce(0, +)
            return row.map { max(side * side * $0 / (sum * sum), sum * sum / (side * side * $0)) }.max() ?? .infinity
        }
        while !left.isEmpty {
            let side = max(0.001, min(width, height))
            var count = 1
            while count < left.count, worst(left.prefix(count + 1), side) <= worst(left.prefix(count), side) { count += 1 }
            let row = left.prefix(count)
            let depth = row.reduce(0, +) / side
            var offset = 0.0
            for one in row {
                let length = one / depth
                boxes.append(width >= height ? CGRect(x: x, y: y + offset, width: depth, height: length)
                                             : CGRect(x: x + offset, y: y, width: length, height: depth))
                offset += length
            }
            if width >= height { x += depth; width -= depth } else { y += depth; height -= depth }
            left = left.dropFirst(count)
        }
        return boxes
    }
}

/// The three views of the big-file list.
enum LuskoCleanerLargeFilter: CaseIterable, Sendable {
    case all, huge, old

    func matches(_ item: LuskoCleanerItem, now: Date = Date()) -> Bool {
        switch self {
        case .all: return true
        case .huge: return item.bytes >= 1_000_000_000
        case .old: return item.date.map { LuskoCleanerFacts.days(since: $0, now: now) >= 365 } ?? false
        }
    }
}
