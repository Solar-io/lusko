// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Clipboard Organizer, Q6 (docs/lusko/WPQ-CLIPBOARD.md §8.5, §10.5 item 6). What the "Ready to review" page needs from `LuskoClipAIReviewModel`: that model
// touches the store on every call, so here each call runs on the store queue and the answers are published on the main thread, grouped by where the items
// would go, because the question a person answers at a glance is "does this pile belong in Invoices?", not one item at a time. TEST-LINKED.

import Combine
import Foundation

/// The items a proposal would put in one place.
struct LuskoClipReviewGroup: Equatable, Identifiable {
    var name: String
    /// The place does not exist yet: accepting creates it.
    var isNew: Bool
    var entries: [LuskoClipAIReviewModel.Entry]

    var id: String { (isNew ? "new:" : "old:") + name }
}

final class LuskoClipReviewQueue: ObservableObject {
    @Published private(set) var groups: [LuskoClipReviewGroup] = []
    @Published private(set) var filed: [LuskoClipAIReviewModel.Entry] = []
    /// The proposal the keyboard is on.
    @Published private(set) var highlight: String?

    var readyCount: Int { groups.reduce(0) { $0 + $1.entries.count } }
    /// Everything waiting for the person, the Collections column's and the panel section's number.
    var total: Int { readyCount + filed.count }

    private let store: LuskoClipStore
    private let queue: DispatchQueue
    private let changed: () -> Void
    private var model: LuskoClipAIReviewModel?

    /// `changed` runs on the main thread after anything moved, so the browser can reload its counts.
    init(store: LuskoClipStore, queue: DispatchQueue, changed: @escaping () -> Void = {}) {
        self.store = store
        self.queue = queue
        self.changed = changed
    }

    static func grouped(_ ready: [LuskoClipAIReviewModel.Entry]) -> [LuskoClipReviewGroup] {
        var order: [String] = []
        var groups: [String: LuskoClipReviewGroup] = [:]
        for entry in ready {
            let isNew = entry.collectionName == nil
            let name = entry.collectionName ?? entry.newName ?? ""
            let key = (isNew ? "new:" : "old:") + name
            if groups[key] == nil {
                order.append(key)
                groups[key] = LuskoClipReviewGroup(name: name, isNew: isNew, entries: [])
            }
            groups[key]?.entries.append(entry)
        }
        // The biggest pile first: that is the one answer that clears the most.
        return order.compactMap { groups[$0] }.enumerated()
            .sorted { $0.element.entries.count != $1.element.entries.count ? $0.element.entries.count > $1.element.entries.count : $0.offset < $1.offset }
            .map(\.element)
    }

    func reload() { on { _ in } }

    func accept(_ proposalID: String) { on { $0.accept(proposalID) } }
    func dismiss(_ proposalID: String) { on { $0.dismiss(proposalID) } }
    func acceptAll(_ proposalIDs: [String]? = nil) { on { _ = $0.acceptAll(proposalIDs) } }
    func dismissAll(_ proposalIDs: [String]? = nil) { on { $0.dismissAll(proposalIDs) } }
    func keep(_ proposalID: String) { on { $0.confirm(proposalID) } }
    func keepAll() { on { $0.confirmAll() } }
    func undo(_ proposalID: String) { on { $0.undo(proposalID) } }
    func undoAll() { on { $0.undoAll() } }

    /// The keys, while the page is open: arrows move, Return accepts, ⌥⌫ dismisses. True when the key was the page's. Main thread.
    func perform(_ command: LuskoClipCommand) -> Bool {
        let order = groups.flatMap(\.entries).map(\.proposalID)
        switch command {
        case .move(let delta):
            guard !order.isEmpty else { return true }
            let index = highlight.flatMap { order.firstIndex(of: $0) } ?? (delta > 0 ? -1 : order.count)
            highlight = order[min(max(index + delta, 0), order.count - 1)]
            return true
        case .activate:
            if let highlight { accept(highlight) }
            return true
        case .delete:
            if let highlight { dismiss(highlight) }
            return true
        default:
            return false
        }
    }

    private func on(_ work: @escaping (LuskoClipAIReviewModel) -> Void) {
        queue.async { [self] in
            let review = model ?? LuskoClipAIReviewModel(store: store)
            model = review
            work(review)
            review.reload()
            let (ready, filed) = (review.ready, review.filed)
            DispatchQueue.main.async { self.publish(ready: ready, filed: filed) }
        }
    }

    private func publish(ready: [LuskoClipAIReviewModel.Entry], filed: [LuskoClipAIReviewModel.Entry]) {
        // Staying on the same place in the list when the highlighted item goes.
        let before = groups.flatMap(\.entries).map(\.proposalID)
        let position = highlight.flatMap { before.firstIndex(of: $0) }
        let fresh = Self.grouped(ready)
        let moved = fresh != groups || filed != self.filed
        groups = fresh
        self.filed = filed
        let after = groups.flatMap(\.entries).map(\.proposalID)
        if let highlight, after.contains(highlight) {
            // Still there.
        } else if let position, !after.isEmpty {
            highlight = after[min(position, after.count - 1)]
        } else if highlight == nil {
            highlight = after.first
        } else {
            highlight = nil
        }
        // A reload that found the same list costs the browser nothing.
        if moved { changed() }
    }
}
