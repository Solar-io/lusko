// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// The pages laid out in the Converter: which ones, in what order, turned how, and which are picked. TEST-LINKED and PURE.
//
// One rule for everything: with pages picked, a button is about those pages; with none picked, it is about all of them.
// Taking a page off the board never touches the PDF it came from.

import CoreGraphics
import Foundation
import UniformTypeIdentifiers

struct LuskoConvertPDFCard: Identifiable, Equatable, Sendable {
    let id = UUID()
    let source: URL
    /// Counted from 0, in `source`.
    let index: Int
    /// In points, as the page is shown before any turn made here.
    let size: CGSize
    /// Clockwise degrees turned here. It keeps counting past a full turn, so the picture always turns the way it was asked to.
    var rotation = 0

    var page: LuskoConvertPDFPage { LuskoConvertPDFPage(source: source, index: index, rotation: rotation) }
    var isSideways: Bool { rotation % 180 != 0 }
}

/// What a dragged page carries: a type of its own. A drag that is let go of outside the window says nothing, so the pages
/// it held stay noted; only this type tells them apart from a later drag of text or anything else.
enum LuskoConvertPageDrag {
    static let type = UTType(exportedAs: "cloud.noet.lusko.convert.page")

    static func provider(_ id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }
}

/// How a file looked when its pages were read, so a later change on disk is noticed.
struct LuskoConvertPDFStamp: Equatable, Sendable {
    var bytes: Int
    var modified: Date

    /// Nil when there is no file.
    init?(_ url: URL) {
        let path = url.resolvingSymlinksInPath().path
        guard let found = try? FileManager.default.attributesOfItem(atPath: path),
              let bytes = found[.size] as? Int, let modified = found[.modificationDate] as? Date else { return nil }
        self.bytes = bytes
        self.modified = modified
    }
}

struct LuskoConvertPDFBoard: Equatable, Sendable {
    private(set) var cards: [LuskoConvertPDFCard] = []
    private(set) var picked: Set<UUID> = []
    private var past: [[LuskoConvertPDFCard]] = []
    /// Where a shift-click starts counting.
    private var anchor: UUID?
    private var pageCounts: [URL: Int] = [:]
    private(set) var stamps: [URL: LuskoConvertPDFStamp] = [:]

    private static let undoLimit = 50

    var isEmpty: Bool { cards.isEmpty }
    var canUndo: Bool { !past.isEmpty }
    /// Also with every page taken out, while that can still be undone.
    var isInUse: Bool { !isEmpty || canUndo }

    /// The PDFs the pages come from, in the order they first appear.
    var sources: [URL] {
        var seen: Set<URL> = []
        return cards.map(\.source).filter { seen.insert($0).inserted }
    }

    /// What the buttons act on.
    var chosen: [LuskoConvertPDFCard] { picked.isEmpty ? cards : cards.filter { picked.contains($0.id) } }

    /// The one PDF that `chosen` is, every page in its place and none turned. Nil once anything differs.
    var untouched: URL? {
        let chosen = chosen
        guard let source = chosen.first?.source, chosen.count == pageCounts[source] else { return nil }
        let same = chosen.enumerated().allSatisfy { $0 == $1.index && $1.source == source && $1.rotation % 360 == 0 }
        return same ? source : nil
    }

    // MARK: Pages on and off

    /// Puts a PDF's pages at the end. Added again, it only brings back the pages that were taken off.
    mutating func add(_ source: URL, sizes: [CGSize], stamp: LuskoConvertPDFStamp? = nil) {
        if let old = stamps[source], let stamp, old != stamp { reload(source, sizes: sizes, stamp: stamp) }
        stamps[source] = stamp
        pageCounts[source] = sizes.count
        let there = Set(cards.filter { $0.source == source }.map(\.index))
        let new = sizes.enumerated().filter { !there.contains($0.offset) }
            .map { LuskoConvertPDFCard(source: source, index: $0.offset, size: $0.element) }
        guard !new.isEmpty else { return }
        // The first file on an empty board is not a step anyone would undo. A board emptied by hand is different: without a
        // step of its own, Undo would bring the old pages back in place of these.
        if !cards.isEmpty || canUndo { remember() }
        cards += new
    }

    mutating func remove(_ ids: Set<UUID>) {
        guard cards.contains(where: { ids.contains($0.id) }) else { return }
        remember()
        cards.removeAll { ids.contains($0.id) }
        keepPicksThatExist()
    }

    mutating func clear() { self = LuskoConvertPDFBoard() }

    // MARK: Files that changed

    /// The PDFs that are no longer as they were read. One that is gone is not listed: there is nothing to read again.
    func changedSources() -> [URL] {
        stamps.filter { url, old in LuskoConvertPDFStamp(url).map { $0 != old } ?? false }.map(\.key)
    }

    /// A PDF read again. With as many pages as before, their order, turns and picks stay; otherwise its pages start over
    /// where its first one stood. Undo starts over too: its steps show the old file. The pages get new identities, so
    /// their pictures are drawn again.
    mutating func reload(_ source: URL, sizes: [CGSize], stamp: LuskoConvertPDFStamp?) {
        let samePages = pageCounts[source] == sizes.count
        pageCounts[source] = sizes.count
        stamps[source] = stamp
        past = []
        guard let first = cards.firstIndex(where: { $0.source == source }) else { return }
        if samePages {
            for place in cards.indices where cards[place].source == source {
                let old = cards[place]
                cards[place] = LuskoConvertPDFCard(source: source, index: old.index, size: sizes[old.index],
                                                   rotation: old.rotation)
                if picked.remove(old.id) != nil { picked.insert(cards[place].id) }
                if anchor == old.id { anchor = cards[place].id }
            }
        } else {
            cards.removeAll { $0.source == source }
            cards.insert(contentsOf: sizes.enumerated().map {
                LuskoConvertPDFCard(source: source, index: $0.offset, size: $0.element)
            }, at: first)
            keepPicksThatExist()
        }
    }

    // MARK: Picking

    mutating func toggle(_ id: UUID) {
        guard cards.contains(where: { $0.id == id }) else { return }
        if picked.remove(id) == nil { picked.insert(id) }
        anchor = id
    }

    /// Picks everything between the page clicked last and this one.
    mutating func extend(to id: UUID) {
        guard let end = place(of: id) else { return }
        guard let start = anchor.flatMap(place) else { return toggle(id) }
        picked.formUnion(cards[min(start, end)...max(start, end)].map(\.id))
    }

    mutating func pickAll() { picked = Set(cards.map(\.id)) }

    mutating func pickNone() {
        picked = []
        anchor = nil
    }

    // MARK: Turning and moving

    /// Clockwise, in quarter turns.
    mutating func turn(_ ids: Set<UUID>, by degrees: Int) {
        guard degrees % 90 == 0, cards.contains(where: { ids.contains($0.id) }) else { return }
        remember()
        for index in cards.indices where ids.contains(cards[index].id) { cards[index].rotation += degrees }
    }

    /// Moves pages, together and in the order they have, to just before or after another one. With no `target` they were
    /// let go below the last page and go to the end, even when the last page is one of them.
    mutating func move(_ ids: Set<UUID>, _ side: Side, _ target: UUID?) {
        guard let target else { return send(ids, .after) }
        guard !ids.contains(target) else { return }
        let moving = cards.filter { ids.contains($0.id) }
        var rest = cards.filter { !ids.contains($0.id) }
        guard !moving.isEmpty, let place = rest.firstIndex(where: { $0.id == target }) else { return }
        rest.insert(contentsOf: moving, at: side == .before ? place : place + 1)
        replace(with: rest)
    }

    enum Side: Equatable, Sendable { case before, after }

    /// One place earlier or later. Pages already at the end they are heading for stay there.
    mutating func step(_ ids: Set<UUID>, _ side: Side) {
        var new = cards
        let order = side == .before ? Array(new.indices) : new.indices.reversed()
        for index in order where ids.contains(new[index].id) {
            let next = side == .before ? index - 1 : index + 1
            guard new.indices.contains(next), !ids.contains(new[next].id) else { continue }
            new.swapAt(index, next)
        }
        replace(with: new)
    }

    /// All the way to the start or the end.
    mutating func send(_ ids: Set<UUID>, _ side: Side) {
        let moving = cards.filter { ids.contains($0.id) }, rest = cards.filter { !ids.contains($0.id) }
        replace(with: side == .before ? moving + rest : rest + moving)
    }

    // MARK: Undo

    mutating func undo() {
        guard let last = past.popLast() else { return }
        cards = last
        keepPicksThatExist()
    }

    private mutating func replace(with new: [LuskoConvertPDFCard]) {
        guard new != cards else { return }
        remember()
        cards = new
    }

    private mutating func remember() {
        past.append(cards)
        if past.count > Self.undoLimit { past.removeFirst() }
    }

    private mutating func keepPicksThatExist() { picked.formIntersection(cards.map(\.id)) }

    private func place(of id: UUID) -> Int? { cards.firstIndex { $0.id == id } }
}

/// The PDFs still being read. Clear forgets them, so one that finishes afterwards does not put its pages back.
struct LuskoConvertPDFReads {
    private(set) var count = 0
    private var round = 0

    /// Hand what this returns to `finish` when the read is done.
    mutating func start() -> Int {
        count += 1
        return round
    }

    /// False for a read begun before the last Clear: what it found is not wanted.
    mutating func finish(_ started: Int) -> Bool {
        guard started == round else { return false }
        count -= 1
        return true
    }

    mutating func clear() {
        round += 1
        count = 0
    }
}

/// PDFs that finished opening while the pages were being saved, or while a question about them was open: they wait, and
/// go onto the board afterwards.
struct LuskoConvertPDFWaiting {
    private var files: [(url: URL, sizes: [CGSize], stamp: LuskoConvertPDFStamp?)] = []

    mutating func hold(_ url: URL, sizes: [CGSize], stamp: LuskoConvertPDFStamp? = nil) { files.append((url, sizes, stamp)) }

    mutating func drain(into board: inout LuskoConvertPDFBoard) {
        for file in files { board.add(file.url, sizes: file.sizes, stamp: file.stamp) }
        files = []
    }

    var isEmpty: Bool { files.isEmpty }
}
