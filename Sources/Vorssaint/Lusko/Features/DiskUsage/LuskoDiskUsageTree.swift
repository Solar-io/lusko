// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Disk Usage, the data model: the folder tree, the largest files, and what the chart, table and columns show for
// one folder. PURE (Foundation only, no disk access) so it is tested directly.
//
// Ported from Nolvi's Disk Usage tool (solar.io, Apache-2.0): app/public/js/app/tools/usage/model.js and
// app/browser/tools/tree/source.ts (`UsageAggregator`, `pruneNodes`). The tree holds FOLDERS only, down to
// `maxDepth` levels, plus the largest files; a folder's display items are built from those.

import Foundation

/// One folder of the scanned tree. `rel` is relative to the scanned root ("" is the root).
final class LuskoDUNode: @unchecked Sendable {
    let rel: String
    var bytes: Int64 = 0
    var files = 0
    var dirs = 0
    var children: [LuskoDUNode] = []

    init(rel: String) { self.rel = rel }

    var name: String { LuskoDU.baseName(rel) }

    func copy() -> LuskoDUNode {
        let node = LuskoDUNode(rel: rel)
        node.bytes = bytes; node.files = files; node.dirs = dirs
        return node
    }
}

/// One of the largest files of the scan.
struct LuskoDUFile: Equatable, Sendable {
    var rel: String
    var size: Int64
    var mtime: Date?
}

enum LuskoDU {
    /// Deepest folder level kept as its own node; anything deeper rolls up into its depth-8 ancestor.
    static let maxDepth = 8
    /// What a file counts for: its length, or less when the disk holds less of it (512-byte blocks).
    static func sizeOnDisk(length: Int64, blocks: Int64) -> Int64 { min(length, blocks * 512) }
    /// The largest files a scan keeps: enough to show each folder's own big files as slices.
    static let topFiles = 2000
    /// Nodes in one progress snapshot (the final result is never pruned).
    static let progressNodes = 2000
    /// Smallest share of its folder an item keeps its own slice at (smaller ones go to "Other").
    static let smallShare = 0.01
    /// Most slices one folder shows before the rest go to "Other".
    static let maxItems = 32

    static let otherSuffix = "\u{0}other"
    static let restSuffix = "\u{0}rest"

    static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : (b.isEmpty ? a : a + "/" + b) }
    static func parentOf(_ rel: String) -> String {
        guard let slash = rel.lastIndex(of: "/") else { return "" }
        return String(rel[rel.startIndex..<slash])
    }
    static func baseName(_ rel: String) -> String {
        guard let slash = rel.lastIndex(of: "/") else { return rel }
        return String(rel[rel.index(after: slash)...])
    }

    static func findNode(_ tree: LuskoDUNode?, _ rel: String) -> LuskoDUNode? {
        guard let tree else { return nil }
        if tree.rel == rel { return tree }
        // Descend only into the child that is a prefix of the target: O(depth), not O(nodes).
        for child in tree.children where rel == child.rel || rel.hasPrefix(child.rel + "/") {
            return findNode(child, rel)
        }
        return nil
    }

    /// Largest first; on a tie the shorter path first (an ancestor is never smaller than its descendants).
    static func nodeOrder(_ a: LuskoDUNode, _ b: LuskoDUNode) -> Bool {
        if a.bytes != b.bytes { return a.bytes > b.bytes }
        if a.rel.count != b.rel.count { return a.rel.count < b.rel.count }
        return a.rel < b.rel
    }

    static func topOrder(_ a: LuskoDUFile, _ b: LuskoDUFile) -> Bool {
        if a.size != b.size { return a.size > b.size }
        return a.rel < b.rel
    }

    /// A detached copy of the `maxNodes` largest nodes, as one connected tree rooted at "". An ancestor's bytes are
    /// never smaller than a descendant's, so the order admits every ancestor before its descendants.
    static func pruneNodes(_ all: [LuskoDUNode], maxNodes: Int) -> LuskoDUNode {
        let picked = all.sorted(by: nodeOrder).prefix(max(1, maxNodes))
        var copies: [String: LuskoDUNode] = [:]
        for node in picked { copies[node.rel] = node.copy() }
        let root = copies[""] ?? LuskoDUNode(rel: "")
        for (rel, node) in copies where !rel.isEmpty { copies[parentOf(rel)]?.children.append(node) }
        for node in copies.values { node.children.sort { $0.rel < $1.rel } }
        return root
    }

    static func fmtCount(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    /// Decimal units like Finder (1 KB = 1000 bytes).
    static func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Display items

enum LuskoDUItemKind: Equatable, Sendable { case dir, file, rest, other }

/// One slice, row or cell: a subfolder, one of the largest files, "N other files", or the grouped small items.
struct LuskoDUItem {
    var kind: LuskoDUItemKind
    var rel: String
    var name: String
    var bytes: Int64
    var files: Int
    var node: LuskoDUNode?
    var mtime: Date?
    var members: [LuskoDUItem] = []

    /// A real file or folder on disk (not the "N other files" or "Other" groupings).
    var isReal: Bool { kind == .dir || kind == .file }
}

extension LuskoDU {
    /// One folder's display items, largest first. `expandOther` lists every item instead of grouping the small ones.
    static func displayItems(_ node: LuskoDUNode?, topFiles: [LuskoDUFile], expandOther: Bool = false,
                             minShare: Double = smallShare, maxItems: Int = LuskoDU.maxItems) -> [LuskoDUItem] {
        guard let node else { return [] }
        var items = node.children.map {
            LuskoDUItem(kind: .dir, rel: $0.rel, name: baseName($0.rel), bytes: $0.bytes, files: $0.files, node: $0)
        }
        var listed = 0
        var listedBytes: Int64 = 0
        for file in topFiles where parentOf(file.rel) == node.rel {
            items.append(LuskoDUItem(kind: .file, rel: file.rel, name: baseName(file.rel), bytes: file.size, files: 1,
                                     node: nil, mtime: file.mtime))
            listed += 1
            listedBytes += file.size
        }
        let dirBytes = node.children.reduce(Int64(0)) { $0 + $1.bytes }
        let dirFiles = node.children.reduce(0) { $0 + $1.files }
        let restBytes = node.bytes - dirBytes - listedBytes
        let restFiles = node.files - dirFiles - listed
        if restBytes > 0 || restFiles > 0 {
            let n = max(0, restFiles)
            items.append(LuskoDUItem(kind: .rest, rel: node.rel + restSuffix,
                                     name: "\(fmtCount(n)) other file\(restFiles == 1 ? "" : "s")",
                                     bytes: max(0, restBytes), files: n, node: nil))
        }
        items.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name.localizedCompare($1.name) == .orderedAscending }
        if expandOther { return items }

        let limit = Double(node.bytes) * minShare
        var small = items.enumerated().filter { $0.offset >= maxItems || Double($0.element.bytes) < limit }.map(\.element)
        // A folder of many EQUAL small files (300 photos) would otherwise be one "Other" holding everything: when
        // the small items are most of the folder, keep the largest few by count.
        if Double(small.reduce(Int64(0)) { $0 + $1.bytes }) > Double(node.bytes) / 2 {
            small = Array(items.dropFirst(maxItems))
        }
        if small.count < 2 { return items }
        let smallRels = Set(small.map(\.rel))
        var kept = items.filter { !smallRels.contains($0.rel) }
        kept.append(LuskoDUItem(kind: .other, rel: node.rel + otherSuffix,
                                name: "Other (\(fmtCount(small.count)) small items)",
                                bytes: small.reduce(Int64(0)) { $0 + $1.bytes }, files: small.reduce(0) { $0 + $1.files },
                                node: nil, members: small))
        return kept
    }
}

// MARK: - Result, snapshots and in-place edits

struct LuskoDUResult {
    var tree: LuskoDUNode
    var topFiles: [LuskoDUFile]
    /// The walk stopped before the end (cancelled, entry limit or deadline): totals are a floor.
    var truncated: Bool
    var stopReason: String?
    /// Protected folders left out because the user has not opened them, relative to the scan root.
    var notOpened: [String]
    /// Folders that could not be read (permission denied), relative to the scan root; capped list.
    var unreadable: [String]
    var unreadableCount: Int
    /// Items `LuskoDUScanOptions.leavesOut` kept out: a folder counts once, not everything in it.
    var leftOut = 0
}

struct LuskoDUProgress {
    var tree: LuskoDUNode
    var topFiles: [LuskoDUFile]
    var files: Int
    var dirs: Int
    var bytes: Int64
}

extension LuskoDU {
    /// Takes `rel` out of the result in place: every ancestor in the tree loses its bytes, files and folders, and the
    /// largest-files list drops it (and everything under it for a folder). False when it is not in the result.
    @discardableResult
    static func removeFromResult(_ result: inout LuskoDUResult, rel: String, isDir: Bool) -> Bool {
        guard !rel.isEmpty else { return false }
        var bytes: Int64, files: Int, dirs: Int
        if isDir {
            guard let node = findNode(result.tree, rel) else { return false }
            bytes = node.bytes; files = node.files; dirs = node.dirs + 1
        } else {
            guard let file = result.topFiles.first(where: { $0.rel == rel }) else { return false }
            bytes = file.size; files = 1; dirs = 0
        }
        // Ancestors that exist in the (depth-limited) tree, nearest first.
        var parent = parentOf(rel)
        while true {
            if let ancestor = findNode(result.tree, parent) {
                ancestor.bytes = max(0, ancestor.bytes - bytes)
                ancestor.files = max(0, ancestor.files - files)
                ancestor.dirs = max(0, ancestor.dirs - dirs)
                if isDir && parent == parentOf(rel) { ancestor.children.removeAll { $0.rel == rel } }
            }
            if parent.isEmpty { break }
            parent = parentOf(parent)
        }
        result.topFiles.removeAll { $0.rel == rel || (isDir && $0.rel.hasPrefix(rel + "/")) }
        return true
    }
}

// MARK: - Back and forward

struct LuskoDUHistory {
    private var stack: [String]
    private var at = 0

    init(start: String = "") { stack = [start] }

    var current: String { stack[at] }
    var canBack: Bool { at > 0 }
    var canForward: Bool { at < stack.count - 1 }

    @discardableResult
    mutating func go(_ rel: String) -> Bool {
        if rel == stack[at] { return false }
        stack = Array(stack[0...at]) + [rel]
        at = stack.count - 1
        return true
    }
    @discardableResult mutating func back() -> String { if at > 0 { at -= 1 }; return stack[at] }
    @discardableResult mutating func forward() -> String { if at < stack.count - 1 { at += 1 }; return stack[at] }
    mutating func reset(_ rel: String = "") { stack = [rel]; at = 0 }
}

// MARK: - Table and columns

enum LuskoDUSortKey: String, CaseIterable { case name, size, files }

struct LuskoDUSort: Equatable {
    var key: LuskoDUSortKey = .size
    var ascending = false
}

struct LuskoDURow {
    var item: LuskoDUItem
    var depth: Int
    var expandable: Bool
    var expanded: Bool
    var parentBytes: Int64
}

struct LuskoDUColumn {
    var node: LuskoDUNode?
    var parentBytes: Int64
    var title: String
    var items: [LuskoDUItem]
    var selected: String?
}

extension LuskoDU {
    static func sortItems(_ items: [LuskoDUItem], _ sort: LuskoDUSort) -> [LuskoDUItem] {
        items.sorted { a, b in
            let order: ComparisonResult
            switch sort.key {
            case .name: order = a.name.localizedCompare(b.name)
            case .size: order = a.bytes == b.bytes ? .orderedSame : (a.bytes < b.bytes ? .orderedAscending : .orderedDescending)
            case .files: order = a.files == b.files ? .orderedSame : (a.files < b.files ? .orderedAscending : .orderedDescending)
            }
            if order == .orderedSame { return a.name.localizedCompare(b.name) == .orderedAscending }
            return sort.ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    /// The visible table rows, flattened: the drilled folder's items, and under each EXPANDED folder (or "Other")
    /// its own items one level deeper.
    static func tableRows(tree: LuskoDUNode, topFiles: [LuskoDUFile], rel: String, expanded: Set<String>,
                          sort: LuskoDUSort = LuskoDUSort(), limit: Int = 5000) -> [LuskoDURow] {
        var out: [LuskoDURow] = []
        func walk(_ node: LuskoDUNode, _ items: [LuskoDUItem], _ depth: Int) {
            for item in sortItems(items, sort) {
                if out.count >= limit { return }
                let expandable = item.kind == .other
                    || (item.kind == .dir && ((item.node?.children.isEmpty == false) || (item.node?.files ?? 0) > 0))
                let open = expandable && expanded.contains(item.rel)
                out.append(LuskoDURow(item: item, depth: depth, expandable: expandable, expanded: open, parentBytes: node.bytes))
                guard open else { continue }
                if item.kind == .other { walk(node, item.members, depth + 1) }
                else if let child = item.node { walk(child, displayItems(child, topFiles: topFiles), depth + 1) }
            }
        }
        if let start = findNode(tree, rel) { walk(start, displayItems(start, topFiles: topFiles), 0) }
        return out
    }

    /// Miller columns from the drilled folder down to the selection: column 0 lists the drilled folder's items, and
    /// each selected folder (or "Other") opens the next column.
    static func columns(tree: LuskoDUNode, topFiles: [LuskoDUFile], rel: String, path: [String]) -> [LuskoDUColumn] {
        guard let start = findNode(tree, rel) else { return [] }
        var columns: [LuskoDUColumn] = []
        var node: LuskoDUNode? = start
        var items = displayItems(start, topFiles: topFiles)
        var title = baseName(start.rel)
        var parentBytes = start.bytes
        var index = 0
        while true {
            let selected = index < path.count ? path[index] : nil
            columns.append(LuskoDUColumn(node: node, parentBytes: parentBytes, title: title, items: items, selected: selected))
            guard let selected, let item = items.first(where: { $0.rel == selected }) else { break }
            if item.kind == .dir, let child = item.node {
                node = child; parentBytes = child.bytes; title = child.name
                items = displayItems(child, topFiles: topFiles)
            } else if item.kind == .other {
                items = item.members
                title = "Other"
            } else { break }
            index += 1
        }
        return columns
    }
}

// MARK: - Status

enum LuskoDUStatus {
    static func line(running: Bool, hasResult: Bool, truncated: Bool, stopReason: String?, error: String?,
                     progress: (files: Int, dirs: Int, bytes: Int64)?, notOpened: [String], unreadableCount: Int) -> String {
        if let error { return error }
        var base: String
        if truncated { base = "Stopped (\(stopReason ?? "limit-or-deadline")) — incomplete" }
        else if hasResult && !running { base = "Complete" }
        else if let p = progress {
            base = "Scanning… \(LuskoDU.fmtCount(p.files)) files in \(LuskoDU.fmtCount(p.dirs)) folders, "
                + "\(LuskoDU.formatSize(p.bytes)) so far"
        } else { base = "Scanning…" }
        var notes: [String] = []
        if let line = notOpenedLine(notOpened) { notes.append(line) }
        if unreadableCount > 0 {
            notes.append("\(LuskoDU.fmtCount(unreadableCount)) folder\(unreadableCount == 1 ? "" : "s") could not be read")
        }
        return notes.isEmpty ? base : "\(base) (\(notes.joined(separator: "; ")))"
    }

    private static let friendly = ["Mobile Documents": "iCloud Drive", "CloudStorage": "cloud storage folders",
                                   "Containers": "other apps’ data", "Group Containers": "shared app data"]

    /// `["Desktop", "Library/Mobile Documents"]` becomes "Desktop, iCloud Drive not included — open them first".
    static func notOpenedLine(_ names: [String]) -> String? {
        var seen = Set<String>()
        var list: [String] = []
        for name in names where !name.isEmpty {
            let base = LuskoDU.baseName(name)
            let label = friendly[base] ?? base
            if seen.insert(label).inserted { list.append(label) }
        }
        guard !list.isEmpty else { return nil }
        return "\(list.joined(separator: ", ")) not included — open \(list.count == 1 ? "it" : "them") first"
    }
}
